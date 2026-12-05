-- In-game tests: `/polestar test <name>` sets a feature up from a known start
-- in a profile of its own ("Test: <name>"), so the player's own settings are
-- never written; `/polestar test off` (or `back`) goes back.
--
--   T.Register(name, { help = text, profile = "fresh" | "copy", run = fn(ctx) })
--                                  -> true | false, why. name: lower case letters,
--                                  digits and `_`. "fresh" (the default): the test
--                                  profile at every default, made again on each run;
--                                  "copy": a copy of the profile the player came
--                                  from, made again on each run. run is called once
--                                  the test profile is in use (ns.Set lands there);
--                                  ctx = { name, profile, from }.
--   T.List() -> { { name, help }, ... }  by name
--   T.Run(name) -> profile | nil, why
--   T.Back() -> profile | nil      the profile the player is back on, nil when no test ran
--   T.From() -> profile | nil      the profile the first test left, while one runs
--
-- The switch is this character's own (Profiles.lua, P.UseForCharacter): the
-- account's and the class's profile never change, so other characters keep
-- theirs. PolestarCharDB.testFrom = { profile, own } remembers where the
-- first test started (own: the character's own choice then, nil while it
-- followed its class's or the account's); a second test keeps it, Back puts
-- it back and forgets it. The test profiles stay, for another run or for
-- Settings > Profiles to delete. Only settings are in a profile: the guide's
-- progress, the guide open and Free mode are the character's and stay.

local ADDON, ns = ...
local L = ns.L

local type, pairs, sort = type, pairs, table.sort

local P = ns.Profiles
local T = {}
ns.Test = T

local PREFIX = "Test: "
local tests = {}

function T.Register(name, def)
	if type(name) ~= "string" or not name:match("^[%l%d_]+$") then return false, "Test.Register: name must be lower case letters, digits or _" end
	if name == "off" or name == "back" then return false, "Test.Register: " .. name .. " is the way back" end
	if type(def) ~= "table" or type(def.run) ~= "function" then return false, "Test.Register: def.run must be a function" end
	local mode = def.profile or "fresh"
	if mode ~= "fresh" and mode ~= "copy" then return false, "Test.Register: def.profile must be \"fresh\" or \"copy\"" end
	tests[name] = { help = def.help, profile = mode, run = def.run }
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
	local char = ns.CharState()
	local from = T.From() or P.Active()
	local profile = PREFIX .. name
	local ok, why = rebuild(profile, t.profile, from)
	if not ok then return nil, why end
	if type(char.testFrom) ~= "table" then char.testFrom = { profile = from, own = char.profile } end
	if not P.ForCharacter() then P.UseForCharacter(true) end
	P.Switch(profile)
	t.run({ name = name, profile = profile, from = from })
	return profile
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

-- Install's "How do you play?" and the rest, as a new player meets them.
T.Register("setup_window", {
	help = L["A fresh profile at every default, then Install opens"],
	run = function() ns.Fire("SHOW_WELCOME") end,
})

---------------------------------------------------------------------------
-- /polestar test [name | off | back]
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
	local profile, why = T.Run(name)
	if not profile then
		ns.Print(why)
		return
	end
	ns.Print((L["Test %s in profile %s. /polestar test off goes back to %s."]):format(name, P.Label(profile), P.Label(T.From())))
end, L["Test a feature from a known start, in a profile of its own: /polestar test <name>, /polestar test off"])
