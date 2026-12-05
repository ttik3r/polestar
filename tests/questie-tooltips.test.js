'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

// Quests/Tooltips.lua with Questie: Polestar leaves out only the lines Questie
// shows too, and only while Questie's tooltips are on. Questie's profile is
// read on every hover, never written.
const SETUP = `
	local ns, w, sq = Polestar, stub.world, stub.quests
	local Q = ns.QuestDB
	Q.IsRunning = function() return true end
	local quest = { entry = { title = "Kobold Camp Cleanup" }, q = 7 }
	Q.ProgressText = function() return "3/10" end
	Q.ObjectivesForNpc = function(id)
		if id == 6 then return { { q = 7, kind = 1, id = 6, name = "Kobold Vermin", entry = quest.entry },
			{ q = 7, kind = 2, id = 5, name = "Large Candle", entry = quest.entry } } end
	end
	Q.ObjectivesForTalk = function() return nil end
	Q.ObjectivesForItem = function(id)
		if id == 5 then return { { q = 7, kind = 2, id = 5, name = "Large Candle", entry = quest.entry } } end
	end
	Q.ObjectivesForObject = function(id)
		if id == 9 then return { { q = 7, kind = 2, id = 5, name = "Large Candle", entry = quest.entry } } end
	end
	Q.ObjectivesForObjectName = function() return nil end
	Q.GetDropChance = function() return 20 end
	Q.GetObjectDropChance = function() return 30 end
	Q.GetQuestTitle = function(id) return id == 9 and "Candle Supply" or nil end
	Q.StartedBy = function() return nil end
	-- A quest ahead on the guide that wants item 5.
	local E = ns.Engine
	E.GetLiveStep = function() return 1 end
	E.GetGuide = function() return { steps = { { goals = { { quest = 9 } } } } } end
	E.Applies = function() return true end
	ns.Compat.IsQuestCompleted = function() return false end
	ns.Compat.IsOnQuest = function() return false end
	local getQuest = Q.GetQuest
	Q.GetQuest = function(id) if id == 9 then return { objectives = { { kind = "item", id = 5, count = 3 } } } end return getQuest(id) end
	ns.Set("qol.questDropChance", true)
	local p = { enableTooltips = true, enableTooltipDroprates = true, showQuestsInNpcTooltip = true }
	Questie = { db = { profile = p } }
	ns.Fire("QUESTDB_UPDATED")
	local function text(lines) return table.concat(lines, " / ") end
`;

test('with Questie tooltips on, only the lines Questie shows too are left out', () => {
	const { emitted } = runAddon({
		stubs: ['stub_world.lua', 'stub_quests.lua'], addons: ['Polestar'], login: true,
		script: SETUP + `
		emit({ unit = text(sq.hoverUnit(6)), item = text(sq.hoverItem(5)), object = text(sq.hoverObject(9, "Crate")) })
		`,
	});
	const [r] = emitted;
	assert.ok(!/Kobold Camp Cleanup/.test(r.unit), r.unit);
	assert.ok(!/Kobold Camp Cleanup/.test(r.item), r.item);
	assert.ok(!/Kobold Camp Cleanup/.test(r.object), r.object);
	assert.match(r.item, /Candle Supply:/);
	assert.match(r.item, /0\/3/);
});

test('turning Questie tooltips off brings the lines back on the next hover', () => {
	const { emitted } = runAddon({
		stubs: ['stub_world.lua', 'stub_quests.lua'], addons: ['Polestar'], login: true,
		script: SETUP + `
		local before = text(sq.hoverUnit(6))
		p.enableTooltips = false
		emit({ before = before, unit = text(sq.hoverUnit(6)), item = text(sq.hoverItem(5)), object = text(sq.hoverObject(9, "Crate")) })
		`,
	});
	const [r] = emitted;
	assert.ok(!/Kobold Camp Cleanup/.test(r.before));
	assert.match(r.unit, /Kobold Camp Cleanup/);
	assert.match(r.item, /Kobold Camp Cleanup/);
	assert.match(r.item, /Candle Supply:/);
	assert.match(r.object, /Kobold Camp Cleanup/);
});

test('the drop chance leaves mob tooltips only while Questie shows drop rates', () => {
	const { emitted } = runAddon({
		stubs: ['stub_world.lua', 'stub_quests.lua'], addons: ['Polestar'], login: true,
		script: SETUP + `
		-- Polestar's objective lines show; only the drop chance is in question.
		ns.Set("qol.questieTooltips", false)
		local function hover() return { unit = text(sq.hoverUnit(6)), object = text(sq.hoverObject(9, "Crate")) } end
		local on = hover()
		p.enableTooltipDroprates = false
		emit({ on = on, off = hover() })
		`,
	});
	const [r] = emitted;
	assert.ok(!/20%/.test(r.on.unit), r.on.unit);
	assert.match(r.on.object, /30%/);
	assert.match(r.off.unit, /20%/);
	assert.match(r.off.object, /30%/);
});

test('in a group of more than 6, Questie shows no quest lines, so Polestar keeps its own', () => {
	const { emitted } = runAddon({
		stubs: ['stub_world.lua', 'stub_quests.lua'], addons: ['Polestar'], login: true,
		script: SETUP + `
		local small = text(sq.hoverUnit(6))
		GetNumGroupMembers = function() return 7 end
		emit({ small = small, big = text(sq.hoverUnit(6)) })
		`,
	});
	const [r] = emitted;
	assert.ok(!/Kobold Camp Cleanup/.test(r.small));
	assert.match(r.big, /Kobold Camp Cleanup/);
});
