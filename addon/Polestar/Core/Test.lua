-- In-game tests: `/polestar test <name>` sets a feature up from a known start
-- in a profile of its own ("Test: <name>"), so the player's own settings are
-- never written; `/polestar test off` (or `back`) goes back.
--
--   T.Register(name, { help = text, profile = "fresh" | "copy", ready = fn(), run = fn(ctx) })
--                                  -> true | false, why. name: lower case letters,
--                                  digits and `_`. "fresh" (the default): the test
--                                  profile at every default, made again on each run;
--                                  "copy": a copy of the profile the player came
--                                  from, made again on each run. ready (optional)
--                                  -> true | nil, why: asked first, a test this build
--                                  cannot run changes nothing. run is called once
--                                  the test profile is in use (ns.Set lands there);
--                                  ctx = { name, profile, from }; it may return a
--                                  line for chat.
--   T.List() -> { { name, help }, ... }  by name
--   T.Run(name) -> profile, note | nil, why
--   T.Back() -> profile | nil      the profile the player is back on, nil when no test ran
--   T.From() -> profile | nil      the profile the first test left, while one runs
--   T.Clean() -> { name, ... }, back   every "Test: " profile deleted (back first
--                                  when a test runs; back: the profile it went to)
--
-- The switch is this character's own (Profiles.lua, P.UseForCharacter): the
-- account's and the class's profile never change, so other characters keep
-- theirs. PolestarCharDB.testFrom = { profile, own } remembers where the
-- first test started (own: the character's own choice then, nil while it
-- followed its class's or the account's); a second test keeps it, Back puts
-- it back and forgets it. The test profiles stay, for another run, for
-- Settings > Profiles or `/polestar test clean` to delete. Only settings are
-- in a profile: the guide's progress, the guide open and Free mode are the
-- character's and stay.

local ADDON, ns = ...
local L = ns.L

local type, pairs, ipairs, sort, select, tostring = type, pairs, ipairs, table.sort, select, tostring
local floor, max, min = math.floor, math.max, math.min

local P = ns.Profiles
local T = {}
ns.Test = T

local PREFIX = "Test: "
local tests = {}

function T.Register(name, def)
	if type(name) ~= "string" or not name:match("^[%l%d_]+$") then return false, "Test.Register: name must be lower case letters, digits or _" end
	if name == "off" or name == "back" or name == "clean" then return false, "Test.Register: " .. name .. " is a word of the command" end
	if type(def) ~= "table" or type(def.run) ~= "function" then return false, "Test.Register: def.run must be a function" end
	if def.ready ~= nil and type(def.ready) ~= "function" then return false, "Test.Register: def.ready must be a function" end
	local mode = def.profile or "fresh"
	if mode ~= "fresh" and mode ~= "copy" then return false, "Test.Register: def.profile must be \"fresh\" or \"copy\"" end
	tests[name] = { help = def.help, profile = mode, ready = def.ready, run = def.run }
	return true
end

function T.List()
	local out = {}
	for name, t in pairs(tests) do out[#out + 1] = { name = name, help = t.help } end
	sort(out, function(a, b) return a.name < b.name end)
	return out
end

function T.From()
	local from = ns.CharState().testFrom
	return type(from) == "table" and from.profile or nil
end

-- The test's profile, made again: at every default, or a copy of `from`.
local function rebuild(profile, mode, from)
	if mode == "copy" then return P.Copy(from, profile) end
	if profile == P.Active() then
		ns.ResetSettings()
		return true
	end
	if P.Exists(profile) then
		local ok, why = P.Delete(profile)
		if not ok then return nil, why end
	end
	return P.New(profile)
end

function T.Run(name)
	local t = tests[name]
	if not t then return nil, (L["There is no test called %s."]):format(ns.EscapeText(tostring(name))) end
	if t.ready then
		local ready, why = t.ready()
		if not ready then return nil, why end
	end
	local char = ns.CharState()
	local from = T.From() or P.Active()
	local profile = PREFIX .. name
	local ok, why = rebuild(profile, t.profile, from)
	if not ok then return nil, why end
	if type(char.testFrom) ~= "table" then char.testFrom = { profile = from, own = char.profile } end
	if not P.ForCharacter() then P.UseForCharacter(true) end
	P.Switch(profile)
	local note = t.run({ name = name, profile = profile, from = from })
	return profile, type(note) == "string" and note or nil
end

function T.Back()
	local char = ns.CharState()
	local from = char.testFrom
	if type(from) ~= "table" then return nil end
	char.testFrom = nil
	if type(from.own) == "string" and P.Exists(from.own) then
		if not P.ForCharacter() then P.UseForCharacter(true) end
		P.Switch(from.own)
	else
		P.UseForCharacter(false)
	end
	return P.Active()
end

function T.Clean()
	local back = T.Back()
	local gone = {}
	for _, name in ipairs(P.List()) do
		if name:sub(1, #PREFIX) == PREFIX and name ~= P.Active() and P.Delete(name) then gone[#gone + 1] = name end
	end
	return gone, back
end

-- Install's "How do you play?" and the rest, as a new player meets them.
T.Register("setup_window", {
	help = L["A fresh profile at every default, then Install opens"],
	run = function() ns.Fire("SHOW_WELCOME") end,
})

-- The Atlas layout's cards round the guide window (folded cards stay folded).
T.Register("atlas", {
	help = L["A fresh profile on the Atlas layout, guide window open"],
	ready = function()
		local Theme = ns.Theme
		local ok, why = false, "no layouts"
		if Theme and Theme.LoadLayoutAddon then ok, why = Theme.LoadLayoutAddon("atlas") end
		if ok then return true end
		return nil, (L["Atlas can't be used: %s."]):format(tostring(why))
	end,
	run = function()
		ns.Theme.SetLayout("atlas")
		ns.Fire("SHOW_FRAME")
	end,
})

-- The guide tabs down the window's right side (a build with that style
-- reaches out on the right for it, UI/TabStyles/TabStyles.lua).
T.Register("tabs_right", {
	help = L["A fresh profile with the guide tabs down the window's right side (open a few guides)"],
	ready = function()
		local GF = ns.UI and ns.UI.GuideFrame
		if GF and GF.TabStyleReach and select(3, GF.TabStyleReach("stripRight")) then return true end
		return nil, L["This build has no tabs down the right side."]
	end,
	run = function()
		ns.Set("guideWindow.tabStyle", "stripRight")
		ns.Fire("SHOW_FRAME")
	end,
})

-- Settings > Integrations > Questie from your own setup, its switches as a
-- new player has them.
local QUESTIE_SWITCHES = { "qol.questieTooltips", "qol.questieDropChance", "qol.questieNpcTooltips", "qol.questieMarkers", "qol.questiePartyChat", "qol.nameplateIcons" }
T.Register("questie", {
	help = L["A copy of your profile with the Questie switches at their defaults, Settings open on Integrations"],
	profile = "copy",
	ready = function()
		if ns.QuestieYield then return true end
		return nil, L["This build has no Questie switches."]
	end,
	run = function()
		ns.Batch(function()
			for _, k in ipairs(QUESTIE_SWITCHES) do
				if ns.GetDefault(k) ~= nil then ns.Set(k, nil) end
			end
		end)
		ns.Fire("SHOW_OPTIONS", "integrations")
		if not _G.Questie then return L["Questie is not loaded: its switches change nothing until it is."] end
	end,
})

-- The Free mode play style without going through Install.
T.Register("free_mode", {
	help = L["A fresh profile on the Free mode play style, Settings open on Quests"],
	ready = function()
		if ns.Automation and ns.Automation.ApplyStyle then return true end
		return nil, L["This build has no play styles."]
	end,
	run = function()
		ns.Automation.ApplyStyle("free")
		ns.Fire("SHOW_OPTIONS", "quests")
	end,
})

-- Polestar's windows as a screen 768 units tall draws them (a laptop at the
-- game's UI scale 1): this screen's height over 768, in the scale sliders'
-- steps, up to each slider's top.
local SMALL_H = 768
local function smallScale(top)
	local h = UIParent and UIParent:GetHeight() or SMALL_H
	return max(1, min(top, floor(h / SMALL_H * 20 + 0.5) / 20))
end
T.Register("small_screen", {
	help = L["A fresh profile with Polestar's windows as large as a small screen shows them, guide menu open"],
	run = function()
		local menu = smallScale(1.4)
		ns.Batch(function()
			ns.Set("ui.pickerScale", menu)
			ns.Set("ui.menuScale", menu)
			ns.Set("ui.scale", smallScale(1.6))
		end)
		ns.Fire("SHOW_PICKER")
		return (L["Guide menu and Settings at %d%%, as a screen 768 tall shows them."]):format(floor(menu * 100 + 0.5))
	end,
})

---------------------------------------------------------------------------
-- /polestar test [name | off | back | clean]
---------------------------------------------------------------------------

ns.RegisterCommand("test", function(rest)
	local name = (rest or ""):match("^%s*(%S*)"):lower()
	if name == "" then
		ns.Print(L["Tests, each in a profile of its own (settings only: guide progress, the guide open and Free mode stay this character's):"])
		for _, t in ipairs(T.List()) do
			DEFAULT_CHAT_FRAME:AddMessage(("  /polestar test %s  |cff8a8f98%s|r"):format(t.name, t.help or ""))
		end
		DEFAULT_CHAT_FRAME:AddMessage("  " .. (L["Profile in use: %s."]):format(P.Label(P.Active())))
		return
	end
	if name == "off" or name == "back" then
		local back = T.Back()
		if back then
			ns.Print((L["Back on profile %s. The test profiles stay in Settings > Profiles."]):format(P.Label(back)))
		else
			ns.Print(L["No test is running."], (L["Profile in use: %s."]):format(P.Label(P.Active())))
		end
		return
	end
	if name == "clean" then
		local gone, back = T.Clean()
		if back then ns.Print((L["Back on profile %s."]):format(P.Label(back))) end
		local names = {}
		for i, n in ipairs(gone) do names[i] = P.Label(n) end
		ns.Print(#gone == 0 and L["No test profiles to delete."] or (L["Deleted %d test profiles: %s."]):format(#gone, table.concat(names, ", ")))
		return
	end
	local profile, why = T.Run(name)
	if not profile then
		ns.Print(why)
		return
	end
	ns.Print((L["Test %s in profile %s. /polestar test off goes back to %s."]):format(name, P.Label(profile), P.Label(T.From())))
	if why then ns.Print(why) end
end, L["Test a feature from a known start, in a profile of its own: /polestar test <name>, /polestar test off, /polestar test clean"])

-- Dev probe (fork only): the chat channels' order through a login, a character switch or a /reload, for the
-- Group Finder's /1 question (#6447). From this file's load: every channel notice, join and leave call, and the
-- channel list each time it changes (polled every 0.25 s for 60 s); saved at logout as
-- PolestarDB.devChannelTrace[<character>] (the last one per character).
if GetChannelList and hooksecurefunc and C_Timer then
	local t0, trace, last = GetTime(), {}, nil
	local function list()
		local out, l = {}, { GetChannelList() }
		for i = 1, #l, 3 do out[#out + 1] = tostring(l[i]) .. ":" .. tostring(l[i + 1]) .. (l[i + 2] and "(off)" or "") end
		return table.concat(out, " ")
	end
	local function add(what)
		trace[#trace + 1] = string.format("%6.2f %s | %s", GetTime() - t0, what, list())
	end
	local f = CreateFrame("Frame")
	for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "CHAT_MSG_CHANNEL_NOTICE", "CHANNEL_UI_UPDATE", "PLAYER_LOGOUT" }) do
		f:RegisterEvent(e)
	end
	f:SetScript("OnEvent", function(_, e, a1, a2, a3, a4)
		if e == "ADDON_LOADED" then
			if a1 == "Polestar" then add("ADDON_LOADED") end
		elseif e == "PLAYER_ENTERING_WORLD" then
			add("PEW login=" .. tostring(a1) .. " reload=" .. tostring(a2))
		elseif e == "CHAT_MSG_CHANNEL_NOTICE" then
			add("NOTICE " .. tostring(a1) .. " " .. tostring(a4))
		elseif e == "PLAYER_LOGOUT" then
			add("LOGOUT")
			if type(PolestarDB) == "table" then
				PolestarDB.devChannelTrace = PolestarDB.devChannelTrace or {}
				PolestarDB.devChannelTrace[(UnitName("player") or "?") .. "-" .. (GetRealmName() or "?")] = trace
			end
		else
			add(e)
		end
	end)
	for _, fn in ipairs({ "JoinTemporaryChannel", "JoinChannelByName", "LeaveChannelByName" }) do
		if _G[fn] then hooksecurefunc(fn, function(name) add(fn .. " " .. tostring(name)) end) end
	end
	local polls = 0
	local function poll()
		polls = polls + 1
		local now = list()
		if now ~= last then last = now trace[#trace + 1] = string.format("%6.2f list", GetTime() - t0) .. " | " .. now end
		if polls < 240 then C_Timer.After(0.25, poll) end
	end
	poll()
end
