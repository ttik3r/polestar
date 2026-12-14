-- The Dungeons rows on the Discovery page (docs/ARCHITECTURE.md, "Options
-- registry"): the dungeon pages' switch heading their card on the Lookup tab,
-- with their heads-up, before the Characters page's (Alts/Options.lua); the dungeons a leveling
-- guide's `when dungeon` steps can be for; the group quests of this
-- character's guides. Part of the settings' addon: none of it is in memory
-- before the settings open.

local ns = Polestar
local Dungeons = ns.Dungeons
local L = ns.L

if not (Dungeons and ns.RegisterOptions) then return end

-- The module's switch in its card's header (the card folds while it is off).
local JOURNAL = ENCOUNTER_JOURNAL or L["Dungeons"]
local ok, err = ns.RegisterOptions({
	page = L["Discovery"], tab = L["Lookup"], section = JOURNAL,
	toggle = { kind = "toggle", key = "dungeons.enabled", label = JOURNAL,
		help = L["A page per dungeon and raid: every quest with where to get it, its chain and rewards, the bosses and the entrance."] },
	controls = {
		{ kind = "toggle", key = "dungeons.headsUp", label = L["Tell me when a dungeon opens up"], disabled = function() return not ns.Get("dungeons.enabled") end,
			search = "dungeon, heads up, notification, card",
			help = L["When a level-up opens a dungeon's quests to this character, a card on the guide window says so, once per dungeon, with a button that picks up its quests in a new tab. On a step that grinds to a level, a line under it names a dungeon at your level and its quests."] },
	},
})
if not ok and geterrorhandler then geterrorhandler()(err) end

-- The dungeons a leveling guide's `when dungeon` steps can be for, an
-- answer each: Run it, Skip it, or As for all dungeons (none: "Dungeons in
-- my route", behavior.dungeons, answers; Skip by default, the solo route).
-- The Classic dungeons of the Codex's instances (data/codex/entrances.json)
-- and Forever's new ones, by level, as Map id and English name; the name
-- shows in the client's language when it has one (Names.Instance). The
-- answer is per character (Engine.ChooseDungeon), the one the guide
-- window's question gives. Only the dungeons this character's guides have
-- steps for get a row (Engine.GuideDungeons, read once logged in and again
-- when more guides load; none: no section, as while dungeons in the route
-- are held back, ns.dungeonRoute); an answer saved for one without a row is
-- kept.
local ROUTE = {
	{ 389, "Ragefire Chasm" }, { 3065, "The Hall of Thanes" }, { 2999, "Ruins of Lordaeron" }, { 36, "The Deadmines" },
	{ 43, "Wailing Caverns" }, { 33, "Shadowfang Keep" }, { 48, "Blackfathom Deeps" }, { 34, "The Stockade" },
	{ 90, "Gnomeregan" }, { 47, "Razorfen Kraul" }, { 2998, "Excavation Site: Wetlands" }, { 2959, "City of Dalaran" },
	{ 189, "Scarlet Monastery" }, { 2970, "The Drowned City" }, { 129, "Razorfen Downs" }, { 70, "Uldaman" },
	{ 3039, "Krol'dok Stronghold" }, { 209, "Zul'Farrak" }, { 349, "Maraudon" }, { 109, "Sunken Temple" },
	{ 2994, "Alcaz Prison" }, { 230, "Blackrock Depths" }, { 229, "Blackrock Spire" }, { 429, "Dire Maul" },
	{ 2974, "Blackmaw Hold" }, { 329, "Stratholme" }, { 289, "Scholomance" }, { 3001, "The Shaper's Terrace" },
}
Dungeons.ROUTE = ROUTE
local ANSWER = { run = true, skip = false }
local CHOICES = { { value = "all", label = L["As for all dungeons"] }, { value = "run", label = L["Run it"] }, { value = "skip", label = L["Skip it"] } }
local HELP = L["Run it: the leveling guide picks up its quests on the way and takes you to the door. Skip it: the guide keeps to the solo route. As for all dungeons: Guide, Automation, Dungeons in my route answers."]
local rowFor = {} -- map -> true once its row is registered
local function routeRows()
	if not ns.dungeonRoute then return end
	local E = ns.Engine
	local have = E and E.GuideDungeons and E.GuideDungeons() or {}
	local controls = {}
	for _, d in ipairs(ROUTE) do
		local map, name = d[1], d[2]
		if have[map] and not rowFor[map] then
			rowFor[map] = true
			controls[#controls + 1] = { kind = "dropdown", help = HELP, choices = CHOICES,
				label = function() return ns.Names and ns.Names.Instance and ns.Names.Instance(map) or name end,
				get = function()
					local a = ns.CharState().dungeons[map]
					return a == true and "run" or (a == false and "skip") or "all"
				end,
				set = function(v) E.ChooseDungeon(map, ANSWER[v]) end }
		end
	end
	if #controls == 0 then return end
	local done, why = ns.RegisterOptions({ page = L["Discovery"], tab = L["Dungeons"], section = L["Dungeons in leveling guides"], controls = controls })
	if not done and geterrorhandler then geterrorhandler()(why) end
end
ns.OnLogin(routeRows)
ns.On("GUIDES_REGISTERED", function() if ns.IsLoggedIn() then routeRows() end end)

-- The group quests of this character's guides (`when group`), one toggle
-- each: on, do it with a group; off, skip it. Per character
-- (Engine.AnswerGroup). A quest not answered shows what Guide, Automation,
-- Group quests answers for it, and reads nil while that asks, so a reset's
-- Undo puts back an answer, or none, as it was. A reset (right-click, the
-- section's or the page's) forgets the answer; a write answers only what
-- the quest does not do already. Read once logged in; none: no tab.
-- The quests stand in cards, by the zone their work is in (route order, each
-- titled with its quests' levels) or by ten levels (Engine.GroupQuests' map
-- and level), as ui.groupQuestsBy says at the tab's head: each quest has a
-- row in both groupings, the other's cards hidden (their sections' shown()).
ns.OnLogin(function()
	local E = ns.Engine
	local list = E and E.GroupQuests and E.GroupQuests() or {}
	if #list == 0 then return end
	local PAGE, TAB = L["Discovery"], L["Group quests"]
	local HELP = L["Off: the guide skips this group quest and keeps to the solo route. Until you choose, Guide, Automation, Group quests answers for it; by default the guide asks when it gets there."]
	local function row(gq)
		local q = gq.quest
		return { kind = "toggle",
			label = function() return ns.Names and ns.Names.Quest and ns.Names.Quest(q) or gq.title or ("#" .. q) end,
			help = HELP,
			get = function()
				local a = E.GroupAnswer(q)
				if a == nil then return nil end
				return a == "do"
			end,
			set = function(on)
				if on == nil then E.AnswerGroup(q, nil) return end
				local want = on and "do" or "skip"
				if E.GroupAnswer(q) ~= want then E.AnswerGroup(q, want) end
			end }
	end
	local function register(spec)
		spec.page, spec.tab = PAGE, TAB
		local done, why = ns.RegisterOptions(spec)
		if not done and geterrorhandler then geterrorhandler()(why) end
	end
	register({ section = L["Group quests in leveling guides"], controls = { { kind = "dropdown", key = "ui.groupQuestsBy", label = L["Group by"],
		search = "group quests by zone, level range, sort, order",
		help = L["The group quests below in cards: by the zone they are done in, or by their level, ten levels a card."],
		choices = { { value = "zone", label = L["Zone"] }, { value = "level", label = L["Level range"] } } } } })
	-- The cards of one grouping: list's quests by keyOf(gq) -> key, sort key
	-- (nil: last), in their first quest's order, then by sort key.
	local function cards(keyOf)
		local out, byKey = {}, {}
		for i, gq in ipairs(list) do
			local key, at = keyOf(gq)
			local c = byKey[key]
			if not c then
				c = { key = key, at = at, first = i, quests = {} }
				byKey[key], out[#out + 1] = c, c
			end
			c.quests[#c.quests + 1] = gq
		end
		table.sort(out, function(a, b)
			if (a.at == nil) ~= (b.at == nil) then return b.at == nil end
			if a.at ~= b.at then return a.at < b.at end
			return a.first < b.first
		end)
		return out
	end
	local function byZone() return ns.Get("ui.groupQuestsBy") ~= "level" end
	local function byLevel() return ns.Get("ui.groupQuestsBy") == "level" end
	for _, c in ipairs(cards(function(gq)
		local name = gq.map and ns.Compat.GetMapName(gq.map)
		return name or L["Unknown zone"], name and 0 or nil
	end)) do
		local lo, hi, controls = nil, nil, {}
		for _, gq in ipairs(c.quests) do
			if gq.level then lo, hi = math.min(lo or gq.level, gq.level), math.max(hi or gq.level, gq.level) end
			controls[#controls + 1] = row(gq)
		end
		local span = lo and (lo == hi and tostring(lo) or (lo .. "–" .. hi))
		register({ section = span and ("%s (%s)"):format(c.key, span) or c.key, shown = byZone, controls = controls })
	end
	local top = 0
	for _, gq in ipairs(list) do top = math.max(top, gq.level or 0) end
	for _, c in ipairs(cards(function(gq)
		local b = gq.level and math.floor(gq.level / 10)
		return b or "", b
	end)) do
		local quests = {}
		for i, gq in ipairs(c.quests) do quests[i] = { gq = gq, i = i } end
		table.sort(quests, function(a, b)
			local la, lb = a.gq.level or 0, b.gq.level or 0
			if la ~= lb then return la < lb end
			return a.i < b.i
		end)
		local controls = {}
		for i, x in ipairs(quests) do controls[i] = row(x.gq) end
		local section = L["Level unknown"]
		if c.at then
			local lo, hi = math.max(1, c.at * 10), math.min(c.at * 10 + 9, top)
			section = lo == hi and L["Level %d"]:format(lo) or L["Levels %d–%d"]:format(lo, hi)
		end
		register({ section = section, shown = byLevel, controls = controls })
	end
end)
