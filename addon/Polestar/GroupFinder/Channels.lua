-- Polestar Group Finder: which channels carry our messages, and sending
-- on them.
--
-- Searches go on CHANNEL only: the hidden PSGroupFinder channel that every
-- player running the finder joins. WHISPER carries the answers and the
-- updates to the players found. No SAY or YELL (Forever's client refuses
-- addon messages there) and no GUILD (the finder talks to the players who
-- run it, wherever their guild). Channels.status says what the channel did:
-- "ok" (our message came back), "sent" (the client took it, no echo yet),
-- "fail" (refused, with the code) or "skip" (not joined yet). Nothing is sent to test them unless the player asks
-- (Channels.Test: the Test button, /polestar finder test); the first search tells too.

local ns = select(2, ...).GroupFinder.Private
local L = ns.L
local Throttle = ns.Throttle
local Protocol = ns.Protocol

local Channels = {}
ns.Channels = Channels

Channels.NAME = "PSGroupFinder"
Channels.ORDER = { "CHANNEL" }
Channels.status = {} -- chatType -> { state, code, at }

local PROBE_WAIT = 4       -- seconds to wait for a probe's echo
local JOIN_DELAY = 6       -- seconds after login before joining (keeps /1, /2 for the game's)
local LOGIN_POLL = 2       -- seconds between checks for default zone channels on heavy logins
local MAX_LOGIN_WAIT = 30  -- cap on waiting for default channels (in case the player left them all)
local REPAIR_COOLDOWN = 30 -- seconds between automatic leave/rejoin repairs (InvalidChannel, a greyed-out channel)
local LEAVE_POLL = 0.5     -- a repair checks this often whether the game has dropped the channel (leaving takes a moment)
local LEAVE_WAIT = 5       -- and gives up after this long: the game keeps the channel (locked, #6576)
local MAX_WHISPERS = 8     -- players told by whisper when a search changes
local MAX_CHANNELS = 10    -- joined-channel cap when the client doesn't say (Forever's says 20)
local SAID_EVERY = 10      -- seconds: the same notice (about the same player) is said once
local prefixReady = false
local waitingLogin, loginDeadline, loginToken = false, 0, 0
-- In the world yet (the first PLAYER_ENTERING_WORLD), and a login, not a /reload, whose join is still to
-- come: then the game's own channels are still arriving, and /1 must stay free for General (#6447).
local entered, freshLogin = false, false
local tryLoginJoin
local lastRepair = -math.huge
-- The game refuses the finder's channel to this character (NOT_ALLOWED_IN_CHANNEL, or a greyed-out
-- channel it won't let go of, #6576): said once, cleared when the channel works again.
local locked = false
local lockSaid = -math.huge

function Channels.SetStatus(chatType, state, code)
	local old = Channels.status[chatType]
	-- An echo is proof: a later "sent" does not take it back.
	if old and old.state == "ok" and state == "sent" then return end
	if chatType == "CHANNEL" and state == "ok" then locked = false end
	Channels.status[chatType] = { state = state, code = code, at = ns.Now() }
	ns.Fire("CHANNELS")
end

function Channels.RegisterPrefix()
	if prefixReady or not (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) then return end
	prefixReady = pcall(C_ChatInfo.RegisterAddonMessagePrefix, Protocol.PREFIX)
end

---------------------------------------------------------------------------
-- The hidden channel
---------------------------------------------------------------------------

-- Scan GetChannelList() triples (id, name, disabled): total count, whether any
-- non-finder channel is already joined, and the finder channel's id + disabled flag.
local function scanChannels(...)
	local n, count, other, ourId, ourDisabled = select("#", ...), 0, false, nil, false
	local i = 1
	while i <= n - 1 do
		local id, name, disabled = select(i, ...)
		if type(id) == "number" and type(name) == "string" then
			count = count + 1
			if name == Channels.NAME then
				ourId, ourDisabled = id, disabled == true
			else
				other = true
			end
			i = i + 3
		else
			i = i + 1
		end
	end
	return count, other, ourId, ourDisabled
end

local function rawChannelId()
	if GetChannelName then
		local id = ns.Readable(GetChannelName(Channels.NAME))
		if type(id) == "number" and id > 0 then return id end
	end
	if GetChannelList then
		local _, _, ourId = scanChannels(GetChannelList())
		if ourId and ourId > 0 then return ourId end
	end
	return nil
end

function Channels.IsDisabled()
	if not GetChannelList then return false end
	local _, _, ourId, disabled = scanChannels(GetChannelList())
	return ourId ~= nil and disabled == true
end

function Channels.ChannelId()
	if Channels.IsDisabled() then return nil end
	if not GetChannelName then return nil end
	local id = ns.Readable(GetChannelName(Channels.NAME))
	return (type(id) == "number" and id > 0) and id or nil
end

local function hasOtherChannel()
	if not GetChannelList then return true end
	local _, other = scanChannels(GetChannelList())
	return other
end
-- The game's first slot is held by another channel (General, as a rule).
local function slotOneTaken()
	if not GetChannelList then return true end
	local list = { GetChannelList() }
	for i = 1, #list - 1 do
		if list[i] == 1 and type(list[i + 1]) == "string" then return list[i + 1] ~= Channels.NAME end
	end
	return false
end
-- Forever's client: Constants.ChatFrameConstants.MaxChatChannels (20); MAX_WOW_CHAT_CHANNELS is its
-- deprecated alias.
local function channelLimit()
	local c = Constants and Constants.ChatFrameConstants and Constants.ChatFrameConstants.MaxChatChannels
	if type(c) == "number" and c > 0 then return c end
	return (type(MAX_WOW_CHAT_CHANNELS) == "number" and MAX_WOW_CHAT_CHANNELS > 0) and MAX_WOW_CHAT_CHANNELS or MAX_CHANNELS
end
-- Every chat slot is taken by another channel. The finder's own entry, greyed out or not, doesn't
-- count: rejoining frees it first.
local function full()
	if not GetChannelList then return false end
	local count, _, ourId = scanChannels(GetChannelList())
	return count - (ourId and 1 or 0) >= channelLimit()
end
local function sayFull()
	local limit = channelLimit()
	Channels.SetStatus("CHANNEL", "skip", L["all %d chat channels are full"]:format(limit))
	ns.Print(L["The group finder could not join its channel %s: all %d chat channels are full. Leave one custom channel, then try Find a group or Test again."], Channels.NAME, limit)
end

local function hideChannel()
	if not ChatFrame_RemoveChannel then return end
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		local f = _G["ChatFrame" .. i]
		if f then pcall(ChatFrame_RemoveChannel, f, Channels.NAME) end
	end
end

local pending = {} -- explicit Find and Test requests waiting for channel membership
local joining, loginJoin

local function resumeRequests()
	local actions = pending
	pending = {}
	for _, action in pairs(actions) do action() end
end

function Channels.Locked() return locked end

-- Says the channel is locked, once per SAID_EVERY (the lock and the click that ran into it).
function Channels.SayLocked()
	local now = ns.Now()
	if now - lockSaid < SAID_EVERY then return end
	lockSaid = now
	ns.Print(L["The game does not allow the group finder's channel %s for this character, so searches can't go out. Polestar can't lift this; whisper replies still work."], Channels.NAME)
end

local function lock()
	Channels.SetStatus("CHANNEL", "fail", "NotAllowed")
	if locked then return end
	locked = true
	Channels.SayLocked()
end

-- Leaves the channel, waits until the game has dropped it (leaving is not instant), then joins
-- again. A channel the game keeps (greyed out, #6576) is locked: said once, not retried in a loop.
local function rejoin()
	local attempt, waited = {}, 0
	joining = attempt
	if LeaveChannelByName then pcall(LeaveChannelByName, Channels.NAME) end
	local function check()
		if joining ~= attempt then return end
		if not ns.Get("enabled") then joining = nil return end
		if not rawChannelId() then
			joining = nil
			Channels.Join()
		elseif waited >= LEAVE_WAIT then
			joining = nil
			lock()
			resumeRequests()
		else
			waited = waited + LEAVE_POLL
			ns.After(LEAVE_POLL, check)
		end
	end
	ns.After(LEAVE_POLL, check)
end

-- Joins the hidden channel. A custom channel belongs to whoever made it
-- first, who can set a password on it, ban or kick: then the join fails, and
-- the finder says why (Channels.OnNotice). A moment later, a line says the
-- finder could not join, so it never fails unseen.
function Channels.Join()
	waitingLogin = false
	if joining then return end
	if Channels.ChannelId() then
		locked = false
		hideChannel()
		resumeRequests()
		return
	end
	if Channels.IsDisabled() then
		local now = ns.Now()
		if now - lastRepair >= REPAIR_COOLDOWN then
			lastRepair = now
			rejoin()
		else
			resumeRequests()
		end
		return
	end
	if full() then
		sayFull()
		resumeRequests()
		return
	end
	local join = JoinTemporaryChannel or JoinChannelByName
	if not join then resumeRequests() return end
	local attempt = {}
	joining = attempt
	pcall(join, Channels.NAME)
	if Channels.ChannelId() then resumeRequests() end
	ns.After(1, hideChannel)
	ns.After(3, function()
		if not ns.Get("enabled") then Channels.Leave() return end
		if joining ~= attempt then return end
		joining = nil
		if Channels.ChannelId() then
			locked = false
			hideChannel()
		elseif full() then
			sayFull()
		elseif not locked then
			ns.Print(L["The group finder could not join its channel %s. If a line above says why (a password, a ban), the finder can't search until that is lifted."], Channels.NAME)
		end
		resumeRequests()
	end)
end

-- Retry membership only for an explicit action. A login join already scheduled
-- keeps its delay so the game's General and Trade slots still come first.
function Channels.WaitForJoin(kind, action)
	if Channels.ChannelId() or full() then return false end
	pending[kind] = action
	if not loginJoin then Channels.Join() end
	return true
end

function Channels.CancelSearch()
	pending.search = nil
end

---------------------------------------------------------------------------
-- The channel's notices
---------------------------------------------------------------------------

-- Our own join, leave and change: only our traffic (ChatFilter.lua hides them).
Channels.ROUTINE = { YOU_JOINED = true, YOU_LEFT = true, YOU_CHANGED = true }

-- True when a notice's arguments name the finder's channel ("5. PSGroupFinder"
-- or the base name, depending on the client).
function Channels.Names(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if type(v) == "string" and v:find(Channels.NAME, 1, true) then return true end
	end
	return false
end

local NOTICE = {
	WRONG_PASSWORD = L["it has a password: the finder can't join it"],
	PASSWORD_CHANGED = L["a password was set on it"],
	BANNED = L["you are banned from it: the finder can't search there"],
	PLAYER_BANNED = L["a player was banned"],
	PLAYER_KICKED = L["a player was kicked"],
	OWNER_CHANGED = L["it has a new owner"],
	CHANNELS_FULL = L["all %d chat channels are full"],
}
local said = {}

-- Every other notice about the channel (a password, a ban, a kick, a new
-- owner): whoever owns a custom channel can lock the finder out for everyone,
-- and the game may not show it, as no chat window lists the hidden channel.
-- So the finder says it itself, once per SAID_EVERY seconds for the same one.
function Channels.OnNotice(event, kind, who, ...)
	if not ns.Get("enabled") or type(kind) ~= "string" then return end
	if Channels.ROUTINE[kind] then
		-- A heavy login just finished joining a default zone channel (General/Trade):
		-- if our login join was waiting so we don't steal /1, join shortly after (#6447).
		-- Forever's client says YOU_CHANGED for a join.
		local joined = kind == "YOU_JOINED" or kind == "YOU_CHANGED"
		if waitingLogin and joined and not Channels.Names(who, ...) then
			waitingLogin = false
			loginToken = loginToken + 1
			local tok = loginToken
			ns.After(1, function() tryLoginJoin(tok) end)
		elseif joined and Channels.Names(who, ...) and Channels.ChannelId() then
			locked = false
			if next(pending) then resumeRequests() end
		end
		return
	end
	if not Channels.Names(who, ...) then return end
	-- "That operation is not permitted in this channel": the game's rule, not the channel owner's.
	if kind == "NOT_ALLOWED_IN_CHANNEL" then lock() return end
	local player = event == "CHAT_MSG_CHANNEL_NOTICE_USER" and type(who) == "string" and who ~= "" and who or nil
	local key, now = kind .. "|" .. (player or ""), ns.Now()
	if said[key] and now - said[key] < SAID_EVERY then return end
	said[key] = now
	local what = kind == "CHANNELS_FULL" and NOTICE.CHANNELS_FULL:format(channelLimit()) or NOTICE[kind] or kind:lower():gsub("_", " ")
	if player then what = what .. " (" .. player .. ")" end
	ns.Print(L["The group finder's channel %s: %s."], Channels.NAME, what)
end
ns.RegisterEvent("CHAT_MSG_CHANNEL_NOTICE", Channels.OnNotice)
ns.RegisterEvent("CHAT_MSG_CHANNEL_NOTICE_USER", Channels.OnNotice)

function Channels.Leave()
	if rawChannelId() and LeaveChannelByName then pcall(LeaveChannelByName, Channels.NAME) end
end

-- Leave and rejoin once when the server reports InvalidChannel (e.g. a channel
-- stuck disabled or invalidated in a slot after login, #6447).
local function repairInvalidChannel()
	local now = ns.Now()
	if not ns.Get("enabled") or joining or now - lastRepair < REPAIR_COOLDOWN then return end
	lastRepair = now
	rejoin()
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

-- The target argument for a chat type, or nil plus why it cannot be used.
local function targetFor(chatType)
	if chatType == "CHANNEL" then
		local id = Channels.ChannelId()
		if not id then
			if locked then return nil, L["the game does not allow it"] end
			if full() then return nil, L["all %d chat channels are full"]:format(channelLimit()) end
			return nil, L["channel not joined"]
		end
		return id
	end
	return false
end

local function trySend(chatType, text)
	local target, why = targetFor(chatType)
	if target == nil then
		Channels.SetStatus(chatType, "skip", why)
		return false
	end
	local ok, code = Throttle.SendNow(Protocol.PREFIX, text, chatType, target or nil)
	local name = ok and "ok" or Throttle.ResultName(code)
	if ok then
		Channels.SetStatus(chatType, "sent")
	else
		Channels.SetStatus(chatType, "fail", name)
		if chatType == "CHANNEL" and name == "InvalidChannel" then repairInvalidChannel() end
	end
	ns.Debug("-> %s on %s: %s", text:sub(1, 1), chatType, name)
	return ok
end

-- The channel searches go out on, unless the client refused it.
function Channels.Best()
	local s = Channels.status.CHANNEL
	if not Channels.ChannelId() or (s and s.state == "fail") then return nil end
	return "CHANNEL"
end

-- A search, on the finder's channel. Returns the chat
-- types it went out on (empty when it could not).
function Channels.SendPublic(text)
	Channels.RegisterPrefix()
	return trySend("CHANNEL", text) and { "CHANNEL" } or {}
end

-- An update of your own search (a quest left it, or it ended): on the
-- channel, and by whisper to each player found. `whispered`: the text for
-- the players found (our position goes only to them), else `text`.
function Channels.SendQuiet(text, whispered)
	Channels.RegisterPrefix()
	local sent = trySend("CHANNEL", text)
	local names = ns.Matcher.Names()
	for i = 1, math.min(#names, MAX_WHISPERS) do
		Channels.Whisper(whispered or text, names[i])
		sent = true
	end
	return sent
end

-- Through the queue: answers, group requests, updates.
function Channels.Whisper(text, name)
	Channels.RegisterPrefix()
	ns.Debug("-> %s whispered to %s", text:sub(1, 1), name)
	if ns.ChatFilter then ns.ChatFilter.NoteWhisper(name) end
	return Throttle.Send(Protocol.PREFIX, text, "WHISPER", name)
end

---------------------------------------------------------------------------
-- Channel test
---------------------------------------------------------------------------

-- Only when the player asks: the Test button or /polestar finder test.
local probing = false
function Channels.Test(afterJoin)
	if probing then return end
	if not ns.Get("enabled") then ns.Print(L["The group finder is off. Turn it on in its panel or in Polestar's settings."]) return end
	if not afterJoin and Channels.WaitForJoin("test", function() Channels.Test(true) end) then return end
	Channels.RegisterPrefix()
	probing = true
	local text = Protocol.Probe(string.format("%x", math.random(0, 0xfffff)))
	ns.Print(L["Testing the channels, results in %d s..."], PROBE_WAIT)
	for _, ct in ipairs(Channels.ORDER) do
		local s = Channels.status[ct]
		if s and s.state == "ok" then s.state = "sent" end -- prove it again
		trySend(ct, text)
	end
	ns.After(PROBE_WAIT, function()
		probing = false
		Channels.Report(true)
	end)
end

-- `verbose`: one chat line per channel and the one in use; otherwise only in
-- debug mode. The panel shows the colours either way.
function Channels.Report(verbose)
	local say = verbose and ns.Print or ns.Debug
	local any = false
	for _, ct in ipairs(Channels.ORDER) do
		local s = Channels.status[ct]
		if s then
			if s.state == "ok" then any = true end
			if s.state == "ok" then say(L["%s: works (message came back)."], ct)
			elseif s.state == "sent" then say(L["%s: accepted, no echo (unsure)."], ct)
			elseif s.state == "fail" then say(L["%s: refused (%s)."], ct, tostring(s.code))
			else say(L["%s: not available (%s)."], ct, tostring(s.code)) end
		end
	end
	local best = Channels.Best()
	if best then say(L["Search channel in use: %s."], best) elseif not any then say(L["No channel answered. Only whisper replies will work."]) end
	ns.Fire("CHANNELS")
end

-- Joins once the game's channels are in: on a login, General in /1 (or MAX_LOGIN_WAIT after entering
-- the world, for a player who left it); otherwise any channel of the player's.
function tryLoginJoin(tok)
	if tok ~= loginToken or not ns.Get("enabled") then return end
	local ready = Channels.ChannelId()
	if not ready and entered then
		if freshLogin then ready = slotOneTaken() else ready = hasOtherChannel() end
		ready = ready or ns.Now() >= loginDeadline
	end
	if ready then
		waitingLogin, freshLogin, loginJoin = false, false, nil
		Channels.Join()
		return
	end
	waitingLogin = true
	ns.After(LOGIN_POLL, function() tryLoginJoin(tok) end)
end

-- A loading screen can outlast MAX_LOGIN_WAIT, and the game's channels come after it: the wait starts
-- here (a character switch, #6447).
ns.RegisterEvent("PLAYER_ENTERING_WORLD", function(_, isLogin)
	if entered then return end
	entered, freshLogin = true, isLogin and true or false
	loginDeadline = ns.Now() + MAX_LOGIN_WAIT
end)

ns.On("ENABLED", function(on)
	loginToken = loginToken + 1
	waitingLogin = false
	if on then
		Channels.RegisterPrefix()
		local tok = loginToken
		local scheduled = {}
		loginJoin = scheduled
		loginDeadline = ns.Now() + MAX_LOGIN_WAIT
		ns.After(JOIN_DELAY, function()
			if loginJoin == scheduled then tryLoginJoin(tok) end
		end)
	else
		loginJoin, joining, pending, locked = nil, nil, {}, false
		Channels.Leave()
		wipe(Channels.status)
		ns.Fire("CHANNELS")
	end
end)
