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
