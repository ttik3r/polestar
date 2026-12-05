-- PathLab walks the arrow's paths (nav.pathlabWalk; an option, off by
-- default). Contract: docs/ARCHITECTURE.md, "PathLab walks the paths".
--
-- PathLab (JomDarbert, on CurseForge) is asked through its global PathlabAPI
-- only: FindWorldPath(map, startX, startY, goalX, goalY, callback), checked
-- before each call and called under pcall; its points are world yards, as
-- Polestar's (C_Map.GetWorldPosFromMapPos).
--
--   Polestar still plans the trip (flights, boats, the journey steps, the
--   travel button) and its walking engine still prices the walks. The walk
--   the arrow is on is PathLab's path (Nav/Walk.lua's Walk.SetSource): the
--   arrow, its yards left, the route lines on the map and the minimap and the
--   trail follow it. A walk PathLab finds no way for, or does not answer in
--   WAIT seconds, is the engine's until the goal changes.
--   Polestar never sets PathLab's goal, writes its settings or touches its
--   frames: PathLab follows Polestar's target itself (Nav.API.Target), and its
--   own line is its own option ("Show on minimap").
--   PathLab.Available() -> bool   PathlabAPI.FindWorldPath answers
--   PathLab.Walking() -> bool     on and PathLab there: the arrow's walks are asked of it

local ADDON, ns = ...
local Nav = ns.Nav

local type, pcall = type, pcall

local PathLab = {}
Nav.pathlab = PathLab

ns.RegisterDefaults("nav", { pathlabWalk = false })

local WAIT = 10 -- seconds PathLab may take for a walk before the engine searches it

local function api()
	local A = _G.PathlabAPI
	if type(A) ~= "table" or type(A.FindWorldPath) ~= "function" then return nil end
	return A
end

function PathLab.Available()
	return api() ~= nil
end

function PathLab.Walking()
	return ns.Get("nav.pathlabWalk") and api() ~= nil or false
end

-- Walk.SetSource's find: the walk from (px, py) to (gx, gy) on map c, its
-- points to done once (nil: no way, or none in WAIT seconds).
local function find(c, px, py, gx, gy, done)
	local A = api()
	if not A then return false end
	local live = true
	local function once(points)
		if not live then return end
		live = false
		done(points)
	end
	local ok, started = pcall(A.FindWorldPath, c, px, py, gx, gy, function(path)
		once(type(path) == "table" and type(path.points) == "table" and path.points or nil)
	end)
	if not (ok and started) then
		live = false
		return false
	end
	if live and C_Timer and C_Timer.After then C_Timer.After(WAIT, function() once(nil) end) end
	return true
end

-- PathLab loads in any order with Polestar and may come later: checked at
-- every settings change and on entering the world.
local function sync()
	local W = Nav.walk
	if W and W.SetSource then W.SetSource(PathLab.Walking() and find or nil) end
end
PathLab.Sync = sync

function PathLab:OnSettings() sync() end

Nav.RegisterModule(PathLab)
ns.RegisterEvent("PLAYER_ENTERING_WORLD", sync)
