-- The fake player (tools/play): plays the open guide the way a person would, one visible event (a beat) per
-- call, on the stub world, so the guide window, the arrow, the pins and the banners can be watched reacting.
-- Loaded after driver.lua and play.installSim; its goal logic is tests/lua/simulate.lua's (act, objectivesFor).
--
--   play.fake.beat()   -> { kind, text, step, goal, result }: one beat
--   play.fake.toStep() -> the last beat, beating until the step changes (400 at most: "stuck")
--   play.fake.reset()  -- forget the goal in hand
--
-- kind: walk | travel | panel | accept | progress | loot | turnin | xp | level | act | tick | skip
-- result: beat | advanced (the step changed) | stuck | complete (the guide ended) | noguide

local fake = {}
play.fake = fake

local STRIDE, RUN, PAUSE, CAP = 20, 7, 0.6, 400 -- yards a walk beat, yards a second, seconds a beat, beats a step
local DEFAULT_R = 8
local ceil, min, max, sqrt, atan2, pi = math.ceil, math.min, math.max, math.sqrt, math.atan2, math.pi

-- simulate.lua's act and objectivesFor, loaded for the guide they read.
local sim = {}
local function simFor(G)
	if sim.G ~= G then
		local fn, err = loadstring(play.simSource() .. "\nreturn act, objectivesFor")
		if not fn then error(err) end
		sim.act, sim.objectivesFor = fn()
		sim.G = G
	end
	return sim
end

-- The goal in hand: { G (the guide's id), step, goal, open (view goal), r (guide record), queue, walked, hold
-- (a quest panel is open: its next beat runs whatever happened), ticked }.
-- skipped: the step's goals passed over ({ G = id, step, [goal] = true }).
local cur, skipped

-- Forgets the goal in hand; a quest panel its next beat would have closed is closed now.
function fake.reset()
	if cur and cur.hold then stub.world.close() end
	cur, skipped = nil, nil
end

-- A goal the step waits on (play.doGoal's rule).
local function counts(g)
	return g and g.status ~= "done" and g.status ~= "na" and g.status ~= "skipped" and not g.optional and g.t ~= "note"
end

local function goalText(g)
	local ok, text = pcall(Polestar.UI.PlainGoalText, g)
	return ok and text or tostring(g.t)
end

local function titleOf(g, r)
	return r.title or g.subject or ("Quest " .. tostring(g.quest))
end

---------------------------------------------------------------------------
-- Experience
---------------------------------------------------------------------------

-- XP the guide knows for a quest: the first of its goals with an xp.
local function questXP(G, q)
	for _, s in ipairs(G.steps) do
		for _, g in ipairs(s.goals) do
			if g.quest == q and g.xp then return g.xp end
		end
	end
end

-- Adds XP, levelling up at each bar it passes. The bar is the level's (LEVEL_XP), whatever set the level last,
-- and the XP state is the new level's before PLAYER_LEVEL_UP fires.
local function gainXP(n)
	local w, LX = stub.world, Polestar.Levels.LEVEL_XP
	local xp = w.xp + n
	while LX[w.level] and xp >= LX[w.level] do
		xp = xp - LX[w.level]
		local bar = LX[w.level + 1]
		w.xp, w.xpMax = bar and xp < bar and xp or 0, bar or w.xpMax
		w.setLevel(w.level + 1)
	end
	if not LX[w.level] then xp = 0 end
	w.setXP(xp, LX[w.level] or w.xpMax)
end

-- XP from where the player is to `level` and `xp` into it.
local function xpTo(level, xp)
	local w, LX = stub.world, Polestar.Levels.LEVEL_XP
	if w.level > level or (w.level == level and w.xp >= xp) then return 0 end
	local need = xp - w.xp
	for l = w.level, level - 1 do need = need + (LX[l] or 0) end
	return need
end

---------------------------------------------------------------------------
-- Walking
---------------------------------------------------------------------------

-- Where the goal leads: the arrow while it points at this goal (a via point first), else the record's place.
local function target()
	local wp = Polestar.Engine.GetWaypoint()
	if wp and wp.stepIndex == cur.step and wp.goalIndex == cur.goal and wp.map and wp.x and wp.y then return wp end
	local r = cur.r
	if r.map and r.x and r.y then return { map = r.map, x = r.x, y = r.y, z = r.z, f = r.f, r = r.r } end
end

local function placeName(t)
	local g, r = cur.open, cur.r
	return r.npcName or g.npcName or r.target or r.itemName or t.label or goalText(g)
end

-- Live map percent of a world point: on `prefer` while it lies on it, else on `map`.
local function mapPos(c, wx, wy, prefer, map)
	local v = CreateVector2D(wx, wy)
	for _, m in ipairs({ prefer, map }) do
		local got, pos = C_Map.GetMapPosFromWorldPos(c, v, m)
		if got and pos.x >= 0 and pos.x <= 1 and pos.y >= 0 and pos.y <= 1 then return got, pos.x * 100, pos.y * 100 end
	end
end

-- One walk or travel beat toward `t`, or nil when the player is there.
local function walkBeat(t)
	local w, Compat = stub.world, Polestar.Compat
	local tc, tx, ty = Compat.MapToWorld(t.map, t.x, t.y, t.f)
	local pc, px, py
	if w.map then pc, px, py = Compat.MapToWorld(w.map, w.x, w.y) end
	local radius = t.r or DEFAULT_R
	local name = placeName(t)
	if tc and pc == tc then
		local dx, dy = tx - px, ty - py
		local d = sqrt(dx * dx + dy * dy)
		if d <= radius then return nil end
		local step = min(STRIDE, d)
		local k = step / d
		local m, x, y = mapPos(tc, px + dx * k, py + dy * k, w.map, t.map)
		if m then
			-- World x points north, y west: facing 0 is north, turning anticlockwise.
			w.facing = atan2(dy, dx) % (2 * pi)
			local left = d - step
			-- There: the walk ends, unless this was a leg of the way (a via, a flight master). A search area's
			-- arrow moves on to its next spot on arrival, which would keep the player touring them.
			if left <= radius and not (t.via or t.travel) then cur.walked = true end
			local z = (left <= radius and t.z) or (w.z and t.z and w.z + (t.z - w.z) * k) or nil
			w.moveTo(m, x, y, z)
			play.syncZone()
			stub.advance(step / RUN)
			return "walk", ("Walk %d yd to %s (%d yd left)"):format(math.floor(step + 0.5), name, math.floor(left + 0.5))
		end
	end
	-- Another continent, or a place the world map cannot put on a line: there in one go.
	if not tc and w.map == t.map and w.x == t.x and w.y == t.y then return nil end
	local m, x, y = t.map, t.x, t.y
	if tc then m, x, y = mapPos(tc, tx, ty, t.map, t.map) end
	if not m then m, x, y = t.map, t.x, t.y end
	w.moveTo(m, x, y, t.z)
	if not (t.via or t.travel) then cur.walked = true end
	play.syncZone()
	stub.advance(PAUSE)
	local info = C_Map.GetMapInfo(m)
	return "travel", ("Travel to %s"):format(info and info.name or name)
end

---------------------------------------------------------------------------
-- A goal's beats: functions returning kind, text and, for a beat that repeats, true while more are due
---------------------------------------------------------------------------

-- The quest panel of that kind open for q.
local function panelOf(kind, q)
	local f = stub.world.frame
	return f and f.kind == kind and f.questID == q
end

-- n/N in steps of ceil(N / 12).
local function nextCount(have, need)
	return min(need, have + ceil(need / 12))
end

local function beatsFor(G, i, g, r)
	local w, t, q = stub.world, g.t, g.quest or r.quest
	local s = simFor(G)
	local function actBeat()
		s.act(i, g, r)
		return "act", goalText(g)
	end
	if t == "accept" and q and not w.log[q] and not w.completed[q] then
		local title = titleOf(g, r)
		return {
			function()
				w.questDetail(r.npc or 0, q, { objectives = s.objectivesFor(q), title = title })
				stub.advance(PAUSE)
				return "panel", ("%s: %s"):format(r.npcName or g.npcName or "Quest", title), false, true
			end,
			function()
				-- Polestar may have closed the panel (an escort it leaves to the player): accepted as by hand.
				if not w.log[q] then
					if panelOf("detail", q) then AcceptQuest() else w.accept(q, s.objectivesFor(q), title) end
				end
				w.close()
				stub.advance(PAUSE)
				return "accept", "Accept: " .. title
			end,
		}
	end
	if t == "turnin" and q then
		local title, was = titleOf(g, r), nil
		return {
			function()
				was = w.completed[q]
				if w.log[q] then w.finish(q) end
				w.questComplete(r.npc or 0, q)
				stub.advance(PAUSE)
				return "panel", ("%s: %s"):format(r.npcName or g.npcName or "Quest", title), false, true
			end,
			function()
				if not w.completed[q] then
					if panelOf("complete", q) then GetQuestReward(1) else w.turnIn(q) end
				end
				local xp = not was and w.completed[q] and questXP(G, q)
				w.close()
				if xp then gainXP(xp) end
				stub.advance(PAUSE)
				return "turnin", ("Turn in: %s%s"):format(title, xp and (" +" .. xp .. " XP") or "")
			end,
		}
	end
	local oi = g.oi or r.oi
	if q and oi and w.log[q] and w.log[q].objectives[oi]
		and (t == "kill" or t == "interact" or t == "use" or t == "talk" or t == "collect") then
		local loot, item = t == "collect", r.item or g.item
		local name = r.target or r.itemName or titleOf(g, r)
		return {
			function()
				local o = w.log[q] and w.log[q].objectives[oi]
				if not o then return actBeat() end
				local n = nextCount(o.numFulfilled, o.numRequired)
				if loot and item then w.addItem(item, n - o.numFulfilled) end
				w.progress(q, oi, n)
				stub.advance(PAUSE)
				return loot and "loot" or "progress", ("%s %d/%d"):format(name, n, o.numRequired), n < o.numRequired
			end,
		}
	end
	if t == "collect" and not q and (r.item or g.item) then
		local item = r.item or g.item
		local need = r.count or (g.progress and g.progress.max) or 1
		local name = r.itemName or ("Item " .. item)
		return {
			function()
				local have = w.items[item] or 0
				local n = nextCount(have, need)
				if n > have then w.addItem(item, n - have) end
				stub.advance(PAUSE)
				return "loot", ("%s %d/%d"):format(name, n, need), n < need
			end,
		}
	end
	if t == "level" then
		local LX = Polestar.Levels.LEVEL_XP
		local level = r.level or tonumber((g.subject or ""):match("%d+"))
		if level then
			local want = r.frac and LX[level] and ceil(r.frac * LX[level]) or 0
			local chunk = ceil(xpTo(level, want) / 8)
			if chunk > 0 then
				return {
					function()
						local left = xpTo(level, want)
						local n = min(chunk, left)
						gainXP(n)
						stub.advance(PAUSE)
						if n >= left then return "level", r.frac and ("Level %d (%d%%)"):format(level, math.floor(r.frac * 100 + 0.5)) or ("Level " .. level) end
						return "xp", ("+%d XP (level %d)"):format(n, stub.world.level), true
					end,
				}
			end
		end
	end
	return { actBeat }
end

---------------------------------------------------------------------------
-- The beat
---------------------------------------------------------------------------

local function beatOut(kind, text, i, gi, result)
	return { kind = kind, text = text, step = i, goal = gi, result = result or "beat" }
end

-- A quest goal the player cannot work on here: its quest neither in the log nor turned in. A direct turn-in
-- (a give-item quest, handed in without ever being taken) needs no log entry.
local function unplayable(g, r)
	local q, w = g.quest or r.quest, stub.world
	return q and g.t ~= "accept" and not (g.t == "turnin" and r.direct) and not w.log[q] and not w.completed[q]
end

-- The goal to play on step i: the arrow's while it points at this step, else the first open one; nil and
-- whether every open goal was skipped. A skip holds only while its goal still cannot be played: a goal skipped
-- before its quest's accept is played once the quest is taken.
local function pick(E, G, i)
	local view = E.GetStepView(i)
	if not (skipped and skipped.G == G.id and skipped.step == i) then skipped = { G = G.id, step = i } end
	local goals = G.steps[i].goals
	local function passed(g) return skipped[g.index] and unplayable(g, goals[g.index]) end
	local wp = E.GetWaypoint()
	if wp and wp.stepIndex == i then
		local g = view.goals[wp.goalIndex]
		if counts(g) and not passed(g) then return g end
	end
	local any = false
	for _, g in ipairs(view.goals) do
		if counts(g) then
			any = true
			if not passed(g) then return g end
		end
	end
	return nil, any
end

-- The guide is known by its id: the engine rebuilds its table as the character changes.
local function play1(E, G, i)
	local view = E.GetStepView(i)
	-- An open quest panel is always closed by its next beat, even after Polestar's auto-accept or auto-turn-in
	-- finished the goal (and moved the step, or ended the guide) on the panel's event.
	if cur and not cur.hold and (cur.G ~= G.id or cur.step ~= i or not counts(view.goals[cur.goal])) then
		cur = nil
	end
	if not cur then
		local g, allSkipped = pick(E, G, i)
		if not g then
			if allSkipped then return beatOut("skip", "Every goal here waits on a quest not in the log", i, nil, "stuck") end
			-- Nothing left to do: the step moves on now, or never (play.doGoal's and simulate's stuck).
			stub.advance(PAUSE)
			local now = E.GetGuide()
			local still = now and now.id == G.id and E.GetStepIndex() == i
			return beatOut("tick", still and "Step done but it does not move on" or "Step done", i, nil, still and "stuck" or nil)
		end
		local r = G.steps[i].goals[g.index]
		if unplayable(g, r) then
			skipped[g.index] = true
			stub.advance(PAUSE)
			return beatOut("skip", "Skip: " .. goalText(g), i, g.index)
		end
		cur = { G = G.id, step = i, goal = g.index, open = g, r = r, queue = beatsFor(G, i, g, r) }
	end
	local gi = cur.goal
	if not cur.walked then
		local t = target()
		local kind, text = nil, nil
		if t then kind, text = walkBeat(t) end
		if kind then return beatOut(kind, text, i, gi) end
		cur.walked = true
	end
	local fn = cur.queue[1]
	if fn then
		local kind, text, again, hold = fn()
		if not again then table.remove(cur.queue, 1) end
		cur.hold = hold
		return beatOut(kind, text, cur.step, gi)
	end
	-- The goal's beats are done and it is still open: a hand-checked goal is ticked, as its row is clicked.
	if cur.open.manual and not cur.ticked then
		cur.ticked = true
		E.ToggleGoal(i, gi)
		stub.advance(PAUSE)
		return beatOut("tick", "Tick: " .. goalText(cur.open), i, gi)
	end
	-- Some goals are done on a later tick (a goto's arrival check): one wait before giving up.
	if not cur.waited then
		cur.waited = true
		stub.advance(PAUSE)
		local now = E.GetGuide()
		if not (now and now.id == G.id and E.GetStepIndex() == i and counts(E.GetStepView(i).goals[gi])) then
			return beatOut("tick", "Done: " .. goalText(cur.open), i, gi)
		end
	end
	return beatOut("tick", "Stuck on: " .. goalText(cur.open), i, gi, "stuck")
end

function fake.beat()
	local E = Polestar.Engine
	local G, i = E.GetGuide(), E.GetStepIndex()
	-- A quest panel left open when its event ended the guide (auto turn-in of the last quest): its closing beat
	-- (the turn-in line and its XP) runs before the guide's end is told.
	if cur and cur.hold and not (G and i and G.id == cur.G) then
		local kind, text, again, hold = cur.queue[1]()
		if not again then table.remove(cur.queue, 1) end
		cur.hold = hold
		play.syncZone()
		return beatOut(kind, text, cur.step, cur.goal, "complete")
	end
	if not G then
		fake.reset()
		return beatOut("tick", "No guide", nil, nil, "noguide")
	end
	if not i then
		fake.reset()
		return beatOut("tick", "Guide complete", nil, nil, "complete")
	end
	local out = play1(E, G, i)
	play.syncZone()
	if out.result == "beat" then
		local now = E.GetGuide()
		if not (now and now.id == G.id and E.GetStepIndex()) then
			-- A panel still open gets its closing beat first; that beat tells the guide's end.
			if not (cur and cur.hold) then out.result = "complete" end
		elseif E.GetStepIndex() ~= i then out.result = "advanced" end
	end
	return out
end

function fake.toStep()
	local out
	for _ = 1, CAP do
		out = fake.beat()
		if out.result ~= "beat" then return out end
	end
	out.result = "stuck"
	return out
end
