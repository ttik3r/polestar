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
		local p = { enabled = true, showAvailableQuests = true, enableTooltips = true, enableTooltipDroprates = false, showQuestsInNpcTooltip = true,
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

// Questie draws nothing while it is hidden ("Hide Questie": enabled off), its
// available quests need showAvailableQuests, it announces nothing while muted,
// and it adds no tooltip lines in a group of more than 6.
test('Polestar keeps its own where Questie is hidden, muted or in a big group', () => {
	const out = runAddon({
		addons: [{ name: 'Polestar', files: ['Core/Init.lua', 'Quests/QuestieYield.lua'] }],
		script: `
		local Y = Polestar.QuestieYield
		local p = { enabled = true, enableTooltips = true, enableTooltipDroprates = true, showQuestsInNpcTooltip = true,
			enableMapIcons = true, enableMiniMapIcons = true, enableObjectives = true, enableTurnins = true,
			enableAvailable = true, showAvailableQuests = true,
			questAnnounceObjectives = true, questAnnounceItems = true, questAnnounceChannel = "party", nameplateEnabled = true }
		Questie = { db = { profile = p } }
		local function all()
			local r = {}
			for what in pairs(Y.OVERLAPS) do r[what] = Y.Yields(what) end
			return r
		end
		local function yieldsNone(r) for _, v in pairs(r) do if v then return false end end return true end
		local function only(r, ...)
			for _, what in ipairs({ ... }) do if r[what] then return false end end
			return true
		end
		local base = all()
		p.enabled = false
		local hidden = all()
		local plates = Y.QuestieNameplates()
		p.enabled = true
		p.showAvailableQuests = false
		local noAvail = all()
		p.showAvailableQuests = true
		p.questieShutUp = true
		local muted = all()
		p.questieShutUp = false
		GetNumGroupMembers = function() return 7 end
		local big = all()
		GetNumGroupMembers = function() return 6 end
		local six = all()
		emit({ base = base, hiddenNone = only(hidden, "mapObjectives", "minimapObjectives", "mapTurnIns", "minimapTurnIns", "mapAvailable", "minimapAvailable"),
			hiddenParty = hidden.partyObjectives, plates = plates,
			noAvail = { map = noAvail.mapAvailable, mini = noAvail.minimapAvailable, objectives = noAvail.mapObjectives },
			muted = { obj = muted.partyObjectives, loot = muted.partyLoot, tips = muted.tooltips },
			big = { tooltips = big.tooltips, drop = big.dropChance, npc = big.npcTooltips, map = big.mapObjectives, party = big.partyObjectives },
			six = six.tooltips })
		`,
	}).emitted[0];
	assert.ok(Object.values(out.base).every(Boolean));
	assert.equal(out.hiddenNone, true);
	assert.equal(out.hiddenParty, true);
	assert.equal(out.plates, false);
	assert.deepEqual(out.noAvail, { map: false, mini: false, objectives: true });
	assert.deepEqual(out.muted, { obj: false, loot: false, tips: true });
	assert.deepEqual(out.big, { tooltips: false, drop: false, npc: false, map: true, party: true });
	assert.equal(out.six, true);
});
