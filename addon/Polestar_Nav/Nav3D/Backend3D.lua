-- Polestar_Nav/Nav3D/Backend3D.lua
-- Complete 3D navmesh Backend adapter implementing the format-6 Polestar_NavEngine contract.
-- Wires TileStore, Scratch, Spatial, Raycast, Funnel, LocalAStar, and MacroGraph cleanly.
-- Copyright (c) 2026 The Polestar authors. GPL-3.0-or-later (LICENSE).

local _, ns = ...

local floor, abs, sqrt, min, max = math.floor, math.abs, math.sqrt, math.min, math.max

local TileStore = ns.Nav3DTileStore
local Scratch = ns.Nav3DScratch
local Spatial = ns.Nav3DSpatial
local Raycast = ns.Nav3DRaycast
local Local = ns.Nav3DLocal
local Macro = ns.Nav3DMacro

local TRAIL_STEP = 6.0
local TRAIL_DETOUR = 3.0
local TRAIL_SLACK = 4.0

local trailVersion = 0

local Backend = {
	format = 6,
	FloorHMM = Spatial.FloorHMM,
}
ns.Nav3DBackend = Backend

function Backend.FloorStep(map, wx, wy, dObs, vMax, dt, indoors, swimming, subzoneId, reset, falling)
	return Spatial.FloorHMM.Step(map, wx, wy, dObs, vMax, dt, indoors, swimming, subzoneId, reset, falling)
end

function Backend.FloorReset()
	Spatial.FloorHMM.Reset()
end

function Backend.FloorAnchor(z)
	Spatial.FloorHMM.Anchor(z)
end

-- Lifecycle & memory management.
function Backend.InitMap(map, D)
	return TileStore.InitMap(map, D)
end

function Backend.ValidateMap(map, D)
	return TileStore.ValidateMap(map, D)
end

function Backend.State(map)
	return TileStore.State(map)
end

function Backend.HasData(map)
	local D = PolestarPathData and PolestarPathData[map]
	return D ~= nil and D.format == 6
end

function Backend.Resident(map)
	local D = PolestarPathData and PolestarPathData[map]
	if not D or D.format ~= 6 then
		return false
	end
	if (not D.part) or (D.partReady == true) then
		return true
	end
	if TileStore.WholeCounts and TileStore.WholeCounts(D) then
		D.partReady = true
		return true
	end
	return false
end

function Backend.IsLoaded(map)
	return Backend.Resident(map)
end

function Backend.ClearCaches()
	TileStore.ClearCaches()
	Scratch.Release()
	Spatial.FloorHMM.Reset()
end

function Backend.Rest(releaseFn, limit)
	return TileStore.Rest(releaseFn, limit)
end

function Backend.Idle(limit)
	Scratch.Release()
	return TileStore.Idle(limit)
end

function Backend.Reset()
	TileStore.Reset()
	Scratch.Release()
	Spatial.FloorHMM.Reset()
end

function Backend.TrimRegions(keep, limit)
	return TileStore.TrimRegions(keep, limit)
end

function Backend.Spare(keep)
	Scratch.Spare(keep)
end

function Backend.Scratch(saved)
	return Scratch.Swap(saved)
end

function Backend.Release()
	Scratch.Release()
end

function Backend.DropRead()
	TileStore.DropReader()
end

-- Search steppers (driven cooperatively via Path.Checkpoint() by PathJobs.lua or synchronously).
function Backend.NewFind(map, from, to, opts, coarse, costOnly, whole)
	return {
		kind = "find",
		map = map,
		from = from,
		to = to,
		opts = opts,
		coarse = coarse and true or false,
		costOnly = costOnly and true or false,
		whole = whole and true or false,
		fullRefine = true,
		done = false,
		expansions = 0,
		yards = 0,
		hubs = nil,
		reached = nil,
		reason = nil,
		blockedReason = nil,
		walkChecked = nil,
		job = nil,
	}
end

function Backend.NewFindMany(map, from, targets, opts, reverse, progress)
	return {
		kind = "many",
		map = map,
		from = from,
		targets = targets,
		opts = opts,
		reverse = reverse and true or false,
		progress = progress,
		done = false,
		expansions = 0,
		costs = {},
		yards = {},
		floors = {},
		radius = 0,
		revision = 0,
		job = nil,
	}
end

local function mirrorJobFields(state)
	local job = state.job
	if not job or job == state then
		return
	end
	job.yards = state.yards
	job.hubs = state.hubs
	job.avoided = state.avoided
	job.reached = state.reached
	job.walkChecked = state.walkChecked
	job.reason = state.reason
	job.blockedReason = state.blockedReason
	job.expansions = (job.expansions or 0) + (state.expansions or 0)
	if state.kind == "many" then
		job.costs = state.costs
		job.floors = state.floors
		job.radius = state.radius
		job.revision = state.revision
		job.capped = state.capped
		job.pruned = state.pruned
		job.unjoined = state.unjoined
		job.dry = state.dry
		job._manyState = state._manyState
	end
end

local function nearLiftChoke(map, x, y, z)
	local list = PolestarNavChokepoints and PolestarNavChokepoints[map]
	if type(list) ~= "table" then return false end
	for i = 1, #list do
		local ch = list[i]
		if ch and ch.kind == "lift" and ch.wx and ch.wy then
			local dx, dy = ch.wx - x, ch.wy - y
			if dx * dx + dy * dy <= 400.0 and (not z or not ch.z or abs(ch.z - z) <= 12.0) then
				return true
			end
		end
	end
	return false
end

-- Strict departure check matching Path.lua Safe.departure: prevents off-mesh/wrong-floor starts
-- from inventing a first segment through walls or across floors when walkLevel ~= nil.
local function checkSafeDeparture(st, sTile, sPoly, sx, sy, sz, sRescued, from, nextPt)
	local dx, dy = sx - from.x, sy - from.y
	local dz = from.z and abs(sz - from.z) or 0
	if dx * dx + dy * dy + dz * dz <= 25.0 then
		return true
	end
	if (not sRescued) and dz <= 5.0 then
		return true
	end
	if from.z and nextPt and nextPt.z then
		if Raycast.FinalDrySight(st.map, from.x, from.y, from.z, nextPt.x, nextPt.y, nextPt.z)
			or Raycast.FootprintDrySight(st.map, from.x, from.y, from.z, nextPt.x, nextPt.y, nextPt.z) then
			return true
		end
	end
	local T = Polestar and Polestar.Nav and Polestar.Nav.travel
	if T and T.CuratedEnd and T.CuratedEnd(st.map, from.x, from.y) then
		return true
	end
	local flat = sqrt(dx * dx + dy * dy)
	if flat <= 4.0 and dz <= 6.5 and nearLiftChoke(st.map, from.x, from.y, from.z) then
		return true
	end
	local attr = sTile.pa[sPoly]
	local cls = attr % 8
	local cov = floor(attr / 32) % 2
	if cls == 4 or cls == 5 or cov == 1 then
		return false
	end
	if flat > 8.84 or dz > 2.0 + 1.2 * flat then
		return false
	end
	return true
end

local function solvePair(st, sTile, sPoly, sx, sy, sz, sRescued, gTile, gPoly, gx, gy, gz, from, to, opts, state, strict, directOnly)
	-- Fast rejection of invalid indoor/off-mesh departure when no FinalDrySight is possible.
	if strict and (not from.z) and sRescued and not checkSafeDeparture(st, sTile, sPoly, sx, sy, sz, sRescued, from, nil) then
		return "unsafe", nil, "no safe walking route"
	end
	if strict and to.z ~= nil and (not to.reach) and abs(gz - to.z) > 6.5 then
		return "unsafe", nil, "no safe walking route"
	end

	local dx, dy = gx - sx, gy - sy
	local dist2D = sqrt(dx * dx + dy * dy)
	local sameChunk = TileStore.ChunkKeyOf(sTile.tx, sTile.ty) == TileStore.ChunkKeyOf(gTile.tx, gTile.ty)

	local localOpts = opts
	if to.reach or not directOnly then
		localOpts = type(opts) == "table" and {} or { waterWalking = opts == true }
		if type(opts) == "table" then
			for k, v in pairs(opts) do localOpts[k] = v end
		end
		if to.reach then localOpts.reach = to.reach end
		if not directOnly then localOpts.escalateExp = Local.LOCAL_ESCALATE_EXP end
	end

	local status, res, cost, exp
	local triedLocal = false
	if directOnly or sameChunk or dist2D <= Macro.LOCAL_DIRECT_MAX then
		triedLocal = true
		status, res, cost, exp =
			Local.Find(st, sTile, sPoly, sx, sy, sz, gTile, gPoly, gx, gy, gz, localOpts, state.costOnly, nil, state)
		state.expansions = (state.expansions or 0) + (exp or 0)
		if status == "unsafe" or status == "budget" then
			return status, nil, status == "unsafe" and "no safe walking route" or status
		elseif status ~= "ok" and (directOnly or (sameChunk and status == "unreachable")) then
			return "unreachable", nil, "unreachable"
		end
	end

	if status ~= "ok" then
		status, res, cost, exp =
			Macro.Find(st, sTile, sPoly, sx, sy, sz, gTile, gPoly, gx, gy, gz, opts, state.costOnly, state.fullRefine, state)
		state.expansions = (state.expansions or 0) + (exp or 0)
		if status == "unsafe" then
			return "unsafe", nil, "no safe walking route"
		end
		local span = (st.macro and st.macro.macroSpan) or 10
		local scx, scy = floor(sTile.tx / span), floor(sTile.ty / span)
		local gcx, gcy = floor(gTile.tx / span), floor(gTile.ty / span)
		local adjMacro = abs(scx - gcx) <= 1 and abs(scy - gcy) <= 1
		if status ~= "ok" and dist2D <= 1500.0 and not sameChunk and not (status == "disconnected" and not adjMacro) then
			local fbOpts = type(opts) == "table" and {} or { waterWalking = opts == true }
			if type(opts) == "table" then
				for k, v in pairs(opts) do fbOpts[k] = v end
			end
			if to.reach then fbOpts.reach = to.reach end
			fbOpts.escalateExp = nil
			fbOpts.maxExp = fbOpts.maxExp or 32000
			fbOpts.corridorBox = {
				minTx = min(sTile.tx, gTile.tx) - 12,
				maxTx = max(sTile.tx, gTile.tx) + 12,
				minTy = min(sTile.ty, gTile.ty) - 12,
				maxTy = max(sTile.ty, gTile.ty) + 12,
			}
			status, res, cost, exp =
				Local.Find(st, sTile, sPoly, sx, sy, sz, gTile, gPoly, gx, gy, gz, fbOpts, state.costOnly, nil, state)
			state.expansions = (state.expansions or 0) + (exp or 0)
			if status == "unsafe" then
				return "unsafe", nil, "no safe walking route"
			end
		end
	end

	if status ~= "ok" then
		if status == "nomacro" or status == "disconnected" then
			return "unreachable", nil, "unreachable"
		end
		return status or "unreachable", nil, status
	end

	if strict then
		local nextPt = type(res) == "table" and res[2] or nil
		if not checkSafeDeparture(st, sTile, sPoly, sx, sy, sz, sRescued, from, nextPt) then
			return "unsafe", nil, "no safe walking route"
		end
		if type(res) == "table" and #res >= 2 and not state.reached then
			local first, last = res[1], res[#res]
			first.x, first.y = from.x, from.y
			if from.z and abs(sz - from.z) <= 5.0 then
				first.z = from.z
			end
			last.x, last.y = to.x, to.y
			if to.z and abs(gz - to.z) <= 5.0 then
				last.z = to.z
			end
		end
	end
	return "ok", res, cost
end

local function runFind(state)
	local st = TileStore.State(state.map)
	if not st then
		state.done, state.reason = true, "nodata"
		mirrorJobFields(state)
		return true, nil, "nodata"
	end
	local from, to, opts = state.from, state.to, state.opts
	if not (from and to and from.x and from.y and to.x and to.y) then
		state.done, state.reason = true, "outside"
		mirrorJobFields(state)
		return true, nil, "outside"
	end

	local strict = type(opts) == "table" and opts.walkLevel ~= nil

	-- Fast macro sketch (0 tiles unpacked) when coarse == true.
	if state.coarse then
		local pts, costOrReason, exp = Macro.FindCoarse(st, from, to, opts, state.whole, state)
		state.expansions = (state.expansions or 0) + (exp or 0)
		if pts then
			state.done = true
			mirrorJobFields(state)
			return true, pts, costOrReason
		end
		if not (costOrReason == "cluster" and state.whole) then
			local why = costOrReason or "unreachable"
			if strict and why ~= "budget" and why ~= "nodata" and why ~= "outside" then
				why = "no safe walking route"
			end
			state.done, state.reason = true, why
			mirrorJobFields(state)
			return true, nil, why
		end
	end

	local sTile, sPoly, sx, sy, sz, sRescued = Spatial.SnapPoly(st, from.x, from.y, from.z, from)
	if not sTile then
		local why = strict and "no safe walking route" or "offmesh"
		state.done, state.reason = true, why
		mirrorJobFields(state)
		return true, nil, why
	end
	local gTile, gPoly, gx, gy, gz = Spatial.SnapPoly(st, to.x, to.y, to.z, to)
	if not gTile then
		local why = strict and "no safe walking route" or "offmesh"
		state.done, state.reason = true, why
		mirrorJobFields(state)
		return true, nil, why
	end

	local P = ns.Path
	local D = st.D
	local hasMacro = (st.macro ~= false) and (st.macro ~= nil or (D ~= nil and (D.macro ~= nil or (D.packed ~= nil and D.packed.macro ~= nil))))
	local directOnly = (P and P.direct == true) or (not hasMacro)

	local status, res, cost = solvePair(st, sTile, sPoly, sx, sy, sz, sRescued, gTile, gPoly, gx, gy, gz, from, to, opts, state, strict, directOnly)

	-- Multi-surface fallback: if primary surface was an isolated roof/balcony/vault pocket,
	-- retry alternative distinct-Z walkable floors (unless start explicitly locked `from.strictZ`).
	-- When `from.z` is known, cap retries to `<= 15 yd` vertically so heighted queries never
	-- teleport through solid ceilings or mountains onto unrelated floors.
	if status == "unreachable" or status == "disconnected" then
		if not from.strictZ then
			local altS = Spatial.OtherSurfaces(st, from.x, from.y, sTile, sPoly, from, from.z)
			if altS then
				for i = 1, #altS do
					local c = altS[i]
					if from.z == nil or abs(c.z - from.z) <= 15.0 then
						local altFrom = from
						if from.z ~= nil then
							altFrom = {}
							for k, v in pairs(from) do altFrom[k] = v end
							altFrom.z = c.z
						end
						status, res, cost = solvePair(st, c.tile, c.poly, c.x, c.y, c.z, c.rescued, gTile, gPoly, gx, gy, gz, altFrom, to, opts, state, strict, directOnly)
						if status == "ok" or status == "budget" then break end
					end
				end
			end
		end
		if status ~= "ok" and status ~= "budget" and to.z == nil then
			local altG = Spatial.OtherSurfaces(st, to.x, to.y, gTile, gPoly, to, nil)
			if altG then
				for i = 1, #altG do
					local c = altG[i]
					status, res, cost = solvePair(st, sTile, sPoly, sx, sy, sz, sRescued, c.tile, c.poly, c.x, c.y, c.z, from, to, opts, state, strict, directOnly)
					if status == "ok" or status == "budget" then break end
				end
			end
		end
	end

	if status == "ok" then
		state.done = true
		mirrorJobFields(state)
		return true, res, cost
	end
	local why = status == "unsafe" and "no safe walking route" or (status or "unreachable")
	if strict and why ~= "budget" and why ~= "nodata" and why ~= "outside" then
		why = "no safe walking route"
	end
	state.done, state.reason = true, why
	mirrorJobFields(state)
	return true, nil, why
end

local function runFindMany(state)
	local st = TileStore.State(state.map)
	if not st then
		local costs = state.costs
		for i = 1, #(state.targets or {}) do
			costs[i] = false
		end
		state.done, state.reason = true, "nodata"
		mirrorJobFields(state)
		return true, costs, "nodata"
	end
	local costs, reason, exp, yards, floors =
		Macro.FindMany(st, state.from, state.targets, state.opts, state.reverse, state.progress, state)
	state.expansions = (state.expansions or 0) + (exp or 0)
	state.costs, state.yards, state.floors = costs, yards, floors
	state.done, state.reason = true, reason
	mirrorJobFields(state)
	return true, costs, reason
end

function Backend.Step(state)
	if not state or state.done then
		return true, nil, state and state.reason or "error"
	end
	if state.kind == "many" then
		return runFindMany(state)
	end
	return runFind(state)
end

-- Synchronous convenience wrappers (fullRefine = true for offline tests & parity checks).
function Backend.FindSync(map, from, to, opts)
	local state = Backend.NewFind(map, from, to, opts, false, false, false)
	state.fullRefine = true
	local _, points, costOrReason = Backend.Step(state)
	return points, costOrReason, state.expansions, state
end

function Backend.FindManySync(map, from, targets, opts, reverse)
	local state = Backend.NewFindMany(map, from, targets, opts, reverse, nil)
	local _, costs, reason = Backend.Step(state)
	return costs, reason, state.expansions, state.yards, state.floors
end

function Backend.ReuseMany(job, point, profile, style, danger, walkLevel, swimFactor)
	return Macro.ReuseMany(job, point, profile, style, danger, walkLevel, swimFactor)
end

function Backend.ReleaseMany(job)
	Macro.ReleaseMany(job)
end

-- Synchronous spatial, metadata, and safety queries (never load non-resident continent part addons!).
function Backend.LowerBound(map, from, to, style)
	if not (from and to and from.x and from.y and to.x and to.y) then
		return 0
	end
	local st = TileStore.StateIfResident(map)
	if st then
		return Macro.LowerBound(st, from, to, style)
	end
	local _, _, sMin = Local.ResolveStyle(style)
	local dx, dy = to.x - from.x, to.y - from.y
	return sqrt(dx * dx + dy * dy) * sMin
end

function Backend.Sight(map, x1, y1, z1, x2, y2, z2, profile, walls, visit)
	return Raycast.Sight(map, x1, y1, z1, x2, y2, z2, profile, walls, visit)
end

function Backend.SightClear(map, x1, y1, z1, x2, y2, z2, profile, walls, clearanceR)
	return Raycast.SightClear(map, x1, y1, z1, x2, y2, z2, profile, walls, clearanceR)
end

function Backend.ZoneAt(map, x, y)
	return TileStore.ZoneAtMap(map, x, y)
end

function Backend.ZoneTile(map, x, y)
	return TileStore.ZoneTileMap(map, x, y)
end

function Backend.HubAt(map, x, y, profile)
	return TileStore.HubAtMap(map, x, y, profile)
end

function Backend.SurfacesAt(map, x, y, out, areas, allowPrefetch)
	return Spatial.SurfacesAt(map, x, y, out, areas, allowPrefetch)
end

function Backend.SurfacesLoaded(map, x, y, out)
	return Spatial.SurfacesLoaded(map, x, y, out)
end

function Backend.Prefetch(map, x, y)
	return TileStore.Prefetch(map, x, y)
end

function Backend.ReleaseSurfaces()
	TileStore.DropReader()
end

function Backend.AreaFormat(map)
	local D = PolestarPathData and PolestarPathData[map]
	if D and D.format == 6 then
		return 3
	end
	return nil
end

function Backend.AreaName(map, id)
	local D = PolestarPathData and PolestarPathData[map]
	local name = D and D.areaNames and D.areaNames[id]
	return (name and name ~= "") and name or nil
end

function Backend.GroundAt(map, x, y, nearZ)
	return Spatial.GroundAt(map, x, y, nearZ)
end

function Backend.SurfaceHeight(map, x, y, nearZ)
	return Spatial.SurfaceHeight(map, x, y, nearZ)
end

-- All 5 Nav.lua terminal arrival safety predicates natively on 3D mesh.
function Backend.FinalDrySight(map, x, y, z, gx, gy, gz)
	return Raycast.FinalDrySight(map, x, y, z, gx, gy, gz)
end

function Backend.FootprintDrySight(map, x, y, z, gx, gy, gz)
	return Raycast.FootprintDrySight(map, x, y, z, gx, gy, gz)
end

function Backend.FinalBodyBlocked(map, x, y, z, ax, ay, limit, az)
	return Raycast.FinalBodyBlocked(map, x, y, z, ax, ay, limit, az)
end

function Backend.ContradictsPointFloor(map, x, y, z, gx, gy, gz)
	return Raycast.ContradictsPointFloor(map, x, y, z, gx, gy, gz)
end

function Backend.OnSeparateLocalFloors(map, x, y, z, gx, gy, gz)
	return Raycast.OnSeparateLocalFloors(map, x, y, z, gx, gy, gz)
end

-- Dynamic player walked trail overlay (strictly read-only on cached tiles — never decodes!).
function Backend.SetTrail(map, samples)
	local st = TileStore.StateIfResident(map)
	if not st then
		return 0
	end
	if not samples or #samples < 6 then
		st.trail = nil
		return 0
	end

	local P = ns.Path
	local trailRise = (P and P.trailRise) or 1.2
	local trailPad = (P and P.trailPad) or 3.0
	st.trail = nil

	local links, seen = {}, {}
	local gaps, gx, gy = 0, nil, nil
	local roOpts = { readOnly = true }
	local checkOpts = { walkOnly = true, readOnly = true, maxExp = 256 }

	local prevTile, prevPoly, px, py, pz = nil, nil, nil, nil, nil
	for i = 1, #samples - 2, 3 do
		local x, y, z = samples[i], samples[i + 1], samples[i + 2]
		if z == false then z = nil end
		local h = z or pz
		local tile, poly, _, _, sz = Spatial.SnapPoly(st, x, y, h, roOpts)
		if tile and poly then
			if prevTile and not (tile == prevTile and poly == prevPoly) then
				local dx, dy = x - px, y - py
				local d2 = dx * dx + dy * dy
				if d2 <= TRAIL_STEP * TRAIL_STEP and abs(sz - pz) <= trailRise * (abs(dx) + abs(dy)) + trailPad then
					local d = sqrt(d2)
					local kA = prevTile.key * 4096 + prevPoly
					local kB = tile.key * 4096 + poly
					local pairKey = kA < kB and (kA .. ":" .. kB) or (kB .. ":" .. kA)
					if not seen[pairKey] then
						seen[pairKey] = true
						-- Check whether static mesh already connects them within TRAIL_DETOUR * d + TRAIL_SLACK.
						local targets = { { id = 1, tileKey = tile.key, poly = poly, x = x, y = y, z = sz } }
						local maxC = TRAIL_DETOUR * d + TRAIL_SLACK
						local lc = Local.DijkstraTargets(st, prevTile, prevPoly, px, py, pz, targets, checkOpts, false, maxC, 256)
						if lc[1] == nil then
							local byA = links[prevTile.key]
							if not byA then byA = {}; links[prevTile.key] = byA end
							local listA = byA[prevPoly]
							if not listA then listA = {}; byA[prevPoly] = listA end
							local nA = #listA
							listA[nA + 1] = tile.tx
							listA[nA + 2] = tile.ty
							listA[nA + 3] = poly
							listA[nA + 4] = d
							listA[nA + 5] = px
							listA[nA + 6] = py
							listA[nA + 7] = pz
							listA[nA + 8] = x
							listA[nA + 9] = y
							listA[nA + 10] = sz

							local byB = links[tile.key]
							if not byB then byB = {}; links[tile.key] = byB end
							local listB = byB[poly]
							if not listB then listB = {}; byB[poly] = listB end
							local nB = #listB
							listB[nB + 1] = prevTile.tx
							listB[nB + 2] = prevTile.ty
							listB[nB + 3] = prevPoly
							listB[nB + 4] = d
							listB[nB + 5] = x
							listB[nB + 6] = y
							listB[nB + 7] = sz
							listB[nB + 8] = px
							listB[nB + 9] = py
							listB[nB + 10] = pz

							gaps = gaps + 1
							if not gx then
								gx, gy = (x + px) * 0.5, (y + py) * 0.5
							end
						end
					end
				end
			end
			prevTile, prevPoly, px, py, pz = tile, poly, x, y, sz
		else
			prevTile, prevPoly = nil, nil
		end
	end

	if gaps == 0 then
		st.trail = nil
		return 0
	end
	trailVersion = trailVersion + 1
	st.trail = { version = trailVersion, links = links }
	return gaps, gx, gy
end

function Backend.TrailFloor(map, x, y, reach, near, subzoneId, indoors)
	return Spatial.TrailFloor(map, x, y, reach, near, subzoneId, indoors)
end

function Backend.HasTrails(map)
	local st = TileStore.StateIfResident(map)
	if st then
		if st.nFloorPriors and st.nFloorPriors > 0 then
			return true
		end
		local D = st.D
		if D and (D.floorPriors ~= nil or (D.packed ~= nil and D.packed.floorPriors ~= nil)) then
			return true
		end
	end
	return ns.PathTrails ~= nil and ns.PathTrails[map] ~= nil
end
