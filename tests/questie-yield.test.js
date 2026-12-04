'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

// Quests/QuestieYield.lua: Polestar leaves an overlap to Questie only while its
// own setting is on and Questie's matching switches are on; Questie's profile
// is read, never written.
test('Polestar leaves an overlap to Questie only while Questie shows it', () => {
	const out = runAddon({
		addons: [{ name: 'Polestar', files: ['Core/Init.lua', 'Quests/QuestieYield.lua'] }],
		script: `
		local Y = Polestar.QuestieYield
		emit({ noQuestie = Y.Yields("tooltips") })
		local p = { enableTooltips = true, enableTooltipDroprates = false, showQuestsInNpcTooltip = true,
			enableMapIcons = true, enableMiniMapIcons = false, enableObjectives = true, enableTurnins = true, enableAvailable = false,
			questAnnounceObjectives = true, questAnnounceItems = true, questAnnounceChannel = "raid", nameplateEnabled = true }
		Questie = { db = { profile = p } }
		local before = {}
		for k, v in pairs(p) do before[k] = v end
		local function all()
			local r = {}
			for what in pairs(Y.OVERLAPS) do r[what] = Y.Yields(what) end
			return r
		end
		emit(all())
		p.questAnnounceChannel = "both"
		Polestar.Set("qol.questieTooltips", false)
		Polestar.Set("qol.questieMarkers", false)
		emit(all())
		local same = true
		for k, v in pairs(before) do if k ~= "questAnnounceChannel" and p[k] ~= v then same = false end end
		emit({ untouched = same, plates = Y.QuestieNameplates() })
		`,
	}).emitted;
	assert.deepEqual(out[0], { noQuestie: false });
	assert.deepEqual(out[1], {
		tooltips: true, dropChance: false, npcTooltips: true,
		mapObjectives: true, minimapObjectives: false, mapTurnIns: true, minimapTurnIns: false,
		mapAvailable: false, minimapAvailable: false,
		partyObjectives: false, partyLoot: false,
	});
	assert.deepEqual(out[2], {
		tooltips: false, dropChance: false, npcTooltips: true,
		mapObjectives: false, minimapObjectives: false, mapTurnIns: false, minimapTurnIns: false,
		mapAvailable: false, minimapAvailable: false,
		partyObjectives: true, partyLoot: true,
	});
	assert.deepEqual(out[3], { untouched: true, plates: true });
});

// The guide window's collect goal ends in its item's drop chance (UI.GoalDropChance):
// the goal's own mob first, else the range over droppers the data places; shown with
// Questie too (nothing of Questie's in the guide window to duplicate).
test('a collect goal shows its drop chance unless Questie shows drop rates', () => {
	const fixture = require('node:path').join(__dirname, 'fixtures', 'questdb', 'expected');
	const f = (n) => JSON.stringify(require('node:path').join(fixture, n).replace(/\\/g, '/'));
	const out = runAddon({
		stubs: ['stub_ui.lua'],
		addons: [{ name: 'Polestar', files: ['Core/Init.lua', 'Core/LuaChunks.lua', 'Quests/QuestDB.lua', 'Quests/QuestieYield.lua'] }],
		script: `
		local Q = Polestar.QuestDB
		dofile(${f('Items.lua')})
		dofile(${f('Npcs.lua')})
		Q.SetMeta({})
		Q.IsRunning = function() return true end
		-- Item 750 (Tough Wolf Meat): Young Wolf 299 at 80%, placed; two more, one placed at 5%, one never placed at 100%.
		local function npc(id, placed)
			local fields = { "'Mob " .. id, "1", "0", "1" }
			if placed then fields[5], fields[6], fields[7] = "45.3", "30.3", "11" end
			Q.AddChunk("npcs", id, id, string.char(10) .. id .. string.char(9) .. table.concat(fields, ";") .. string.char(10))
		end
		npc(901001, true); npc(901002, false)
		Q.AddChunk("items", 901000, 901000, string.char(10) .. "901000" .. string.char(9) .. "'Pelt;3;299;80;901001;5;901002;100;0" .. string.char(10))
		emit({ one = { Q.DropChanceRange(750) }, range = { Q.DropChanceRange(901000) }, own = { Q.DropChanceRange(901000, 901001) },
			texts = { Q.ChanceText(20), Q.ChanceText(5, 80), Q.ChanceText(0.25), Q.ChanceText(4.5, 4.5) } })
		`,
	}).emitted;
	assert.deepEqual(out[0], { one: [80, 80], range: [5, 80], own: [5, 5], texts: ['20%', '5–80%', '0.25%', '4.5%'] });
});

test('the goal line puts the drop chance in front of its count, with Questie showing drop rates too', () => {
	const out = runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar'],
		script: `
		local Q, UI = Polestar.QuestDB, Polestar.UI
		Q.SetMeta({})
		Q.IsRunning = function() return true end
		Q.AddChunk("npcs", 299, 299, string.char(10) .. "299" .. string.char(9) .. "'Young Wolf;1429;0;1;45.3;30.3;11" .. string.char(10))
		Q.AddChunk("items", 750, 750, string.char(10) .. "750" .. string.char(9) .. "'Tough Wolf Meat;1;299;20;0" .. string.char(10))
		local goal = { t = "collect", item = 750, quest = 33, text = "Tough Wolf Meat", status = "active", progress = { cur = 3, max = 8 } }
		local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
		emit(UI.GoalDropChance(goal) or false)
		emit(plain(UI.GoalLine(goal)):find("20% · 3/8", 1, true) ~= nil)
		emit(plain(UI.GoalLine(goal, nil, nil, true)):sub(-5) == "  20%")
		Questie = { db = { profile = { enableTooltips = true, enableTooltipDroprates = true } } }
		emit(UI.GoalDropChance(goal) or false)
		Polestar.Set("qol.questieDropChance", false)
		emit(UI.GoalDropChance(goal) or false)
		Polestar.Set("ui.goalDropChance", false)
		emit(UI.GoalDropChance(goal) or false)
		goal.status = "done"
		Polestar.Set("ui.goalDropChance", true)
		emit(plain(UI.GoalLine(goal)):find("%", 1, true) ~= nil)
		`,
	}).emitted;
	assert.deepEqual(out, ['20%', true, true, '20%', '20%', false, false]);
});
