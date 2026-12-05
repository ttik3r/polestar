-- PathLab plans the route to Polestar's target (nav.pathlabRoute; an option,
-- off by default). Contract: docs/ARCHITECTURE.md, "PathLab plans the route".
--
-- PathLab (JomDarbert, on CurseForge) is driven only through its global
-- PathlabAPI, each function checked before it is called and every call under
-- pcall: SetGoal(uiMapID, x, y, title) with x, y from 0 to 1, ClearGoal() and
-- HasRoute(). It sends no news of its route, so Nav's once-a-second tick asks.
--
--   While it plans (PathLab.Planning), Nav.RouteHandedOff() holds: the travel
--   planner, the walking engine, the route lines and the trail step aside
--   (so no journey steps, travel button or transport alerts either). The arrow
--   stays and points straight at the target; pins, the guide window and
--   everything else stay.
--   PathLab.Available() -> bool   PathlabAPI answers
--   PathLab.Planning() -> bool    on, PathLab there, and it holds the target
--
-- The target goes as its live map point with its label as the title, sent
-- again only when either changes. ClearGoal (only for a goal Polestar set)
-- when the target clears, Polestar is hidden, Shortest Path Forever takes the
-- guiding (Nav/Handoff.lua comes first) or the option turns off. A send that
-- errors or says false, a target with no point on a map, or one PathLab finds
-- no way to (no route WAIT seconds out of combat after the send: its goal must
-- be within 20 yd of ground) is Polestar's to route until the target changes.

local ADDON, ns = ...
local Nav = ns.Nav

local type, pcall, tostring, format = type, pcall, tostring, string.format

local PathLab = {}
Nav.pathlab = PathLab

ns.RegisterDefaults("nav", { pathlabRoute = false })

local WAIT = 15 -- seconds out of combat PathLab may take to find a way before Polestar routes the target itself

local function api()
	local A = _G.PathlabAPI
	if type(A) ~= "table" or type(A.SetGoal) ~= "function" or type(A.ClearGoal) ~= "function" then return nil end
	return A
end

function PathLab.Available()
	return api() ~= nil
end

local function engaged()
	return ns.Get("nav.pathlabRoute") and not ns.ArrowHidden() and not (Nav.HandedOff and Nav.HandedOff())
		and api() ~= nil or false
end

local worldUp = false -- PLAYER_ENTERING_WORLD seen: nothing is sent before
local sentKey         -- the goal PathLab holds from Polestar ("map:x:y:title"), nil when none
local refusedKey      -- the target (its key, or the target itself) Polestar routes on its own
local since           -- GetTime() since when PathLab has had the goal, out of combat, without a route
local routed = false  -- PathLab answered the goal with a route: it is PathLab's from then on
local told = false    -- Planning() as Nav last heard it (Nav.Reapply)
local wasEngaged = false

function PathLab.Planning()
	return sentKey ~= nil and engaged()
end
Nav.RegisterRoutePlanner(PathLab.Planning)

local function inCombat()
	local C = ns.Compat
	if C and C.InCombat then return C.InCombat() end
	return InCombatLockdown ~= nil and InCombatLockdown() and true or false
end

-- The target as PathLab takes it: its key, then uiMapID and live-frame 0-1 x, y.
local function goalOf(t)
	local map, x, y = Nav.LiveCoords(t)
	x, y = x and x / 100, y and y / 100
	if not (map and x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1) then return nil end
	return format("%d:%.4f:%.4f:%s", map, x, y, tostring(t.label or "")), map, x, y
end

local function clear(A)
	if sentKey and A then pcall(A.ClearGoal) end
	sentKey, since, routed = nil, nil, false
end

local function step()
	local A = api()
	if not engaged() then
		clear(A)
		refusedKey = nil
		return
	end
	if not worldUp then return end
	local t = Nav.GetTarget()
	if not t then
		clear(A)
		refusedKey = nil
		return
	end
	local key, map, x, y = goalOf(t)
	if key ~= nil and key == sentKey then return end
	if (key or t) == refusedKey then return end
	if key then
		local ok, took = pcall(A.SetGoal, map, x, y, t.label)
		if ok and took ~= false then
			sentKey, refusedKey, routed = key, nil, false
			since = GetTime()
			return
		end
	end
	-- Refused, or nowhere PathLab can take: its goal for an earlier target goes too.
	clear(A)
	refusedKey = key or t
end

-- Nav hears when Planning() flips, so Polestar's route goes or comes back.
local syncing = false
local function sync()
	if syncing then return end
	syncing = true
	local ok, err = pcall(step)
	syncing = false
	if not ok then error(err, 0) end
	local now = PathLab.Planning()
	if now ~= told then
		told = now
		Nav.Reapply()
	end
end
PathLab.Sync = sync

-- PathLab found no way there in time (or its HasRoute errors): Polestar routes this target itself.
local function giveUp()
	refusedKey = sentKey
	clear(api())
	sync()
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------

function PathLab:OnTarget()
	sync()
end

-- Nav's once-a-second tick (and zone and taxi changes): has PathLab found a way yet?
function PathLab:Refresh()
	if routed or not PathLab.Planning() then return end
	local A = api()
	if type(A.HasRoute) ~= "function" then return end
	-- It plans nothing in combat: the wait starts again when combat ends.
	if inCombat() then
		since = GetTime()
		return
	end
	local ok, has = pcall(A.HasRoute)
	if not ok then return giveUp() end
	if has then
		routed = true
	elseif GetTime() - (since or GetTime()) >= WAIT then
		giveUp()
	end
end

function PathLab:OnSettings()
	local now = engaged()
	if now == wasEngaged then return end
	wasEngaged = now
	-- On again: every target is offered anew, one refused before included.
	if now then refusedKey = nil end
	sync()
end

Nav.RegisterModule(PathLab)
ns.On("POLESTAR_HIDDEN", function() PathLab:OnSettings() end)

ns.RegisterEvent("PLAYER_ENTERING_WORLD", function()
	worldUp = true
	wasEngaged = engaged()
	sync()
end)
