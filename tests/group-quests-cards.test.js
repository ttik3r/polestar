'use strict';
// Discovery > Group quests: the quests in cards by the zone their work is in (each titled with its quests' levels)
// or by ten levels, as Group by says (Polestar_Options/Dungeons/Options.lua, Engine.GroupQuests' map and level).

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const ALL = [
	'Core/Core.xml', 'Theme/Theme.xml', 'Nav/Nav.xml', 'Quests/Quests.xml',
	'Gear/Gear.xml', 'Maps/Maps.xml', 'QoL/QoL.xml', 'Lookup/Lookup.xml',
	'Dungeons/Dungeons.xml', 'UI/UI.xml', 'Rares/Rares.xml', 'Talents/Talents.xml',
	'Alts/Alts.xml',
];

const MAPS = `
local w = stub.world
w.addMap(1429, { name = "Elwynn Forest", c = 0, left = 1500, right = -1500, top = 500, bottom = -1500 })
w.addMap(1436, { name = "Westfall", c = 0, left = -3000, right = -6000, top = -6000, bottom = -9000 })
`;

// Two guides: Elwynn's group quest (accept at quest level 4), then one with a Westfall group quest (its accept in
// the step before, level 12), an Elwynn one with no accept in any guide (the guide's lowest level, 10), and a
// Westfall escort (level 18).
const GUIDES = `
Polestar.RegisterPack({ addon = "Polestar_Test", id = "test", format = 1, title = "Test", author = "Test", version = "1", license = "MIT" })
Polestar.RegisterGuide({ id = "test/a", pack = "test", title = "A", faction = "Alliance", minLevel = 1, maxLevel = 10, steps = {
	{ when = { { k = "group", q = 7 } }, goals = { { t = "accept", quest = 7, title = "Kobold Camp Cleanup", qlvl = 4, map = 1429, x = 48.9, y = 41.6 } } },
} })
Polestar.RegisterGuide({ id = "test/b", pack = "test", title = "B", faction = "Alliance", minLevel = 10, maxLevel = 20, steps = {
	{ goals = { { t = "accept", quest = 8, title = "The Defias Brotherhood", qlvl = 12, map = 1436, x = 56, y = 47 } } },
	{ when = { { k = "group", q = 8 } }, goals = { { t = "note", text = "Goldtooth" }, { t = "kill", quest = 8, title = "The Defias Brotherhood", target = "Goldtooth", map = 1436, x = 40, y = 70 } } },
	{ when = { { k = "group", q = 9 } }, goals = { { t = "kill", quest = 9, title = "Princess Must Die!", target = "Princess", map = 1429, x = 70, y = 80 } } },
	{ goals = { { t = "accept", quest = 10, title = "The Escort", escort = true, qlvl = 18, map = 1436, x = 30, y = 30 } } },
} })
`;

// The settings window on the addon with tests/lua/stub_ui.lua's Engine, whose group quests the test gives
// (uistub.groupQuests, as Engine.GroupQuests lists them).
function runUI(script) {
	return runAddon({
		stubs: ['stub_world.lua', 'stub_ui.lua'],
		addons: [{ name: 'Polestar', files: ALL }],
		script: `uistub.install()
			${MAPS}
			uistub.groupQuests = {
				{ quest = 7, title = "Kobold Camp Cleanup", map = 1429, level = 4 },
				{ quest = 8, title = "The Defias Brotherhood", map = 1436, level = 12 },
				{ quest = 9, title = "Princess Must Die!", map = 1429, level = 10 },
				{ quest = 10, title = "The Escort", escort = true, map = 1436, level = 18 },
				{ quest = 11, title = "Nowhere" },
			}
			stub.login()
			${script}`,
	}).emitted;
}

// The cards on screen, each with its rows' labels, from the registry (shown() as the window reads it), and the
// cards whose rows the open tab shows.
const READ = `
local O
local function labelOf(c) if type(c.label) == "function" then return c.label() end return c.label end
local function cards()
	local out = {}
	for _, spec in ipairs(Polestar.Widgets.OptionsRegistry) do
		if spec.page == "Discovery" and spec.tab == "Group quests" and (not spec.shown or spec.shown()) then
			local rows = {}
			for _, c in ipairs(spec.controls) do rows[#rows + 1] = c.kind == "toggle" and labelOf(c) or c.key end
			out[#out + 1] = { card = spec.section, rows = rows }
		end
	end
	return out
end
local function onScreen()
	local seen, out = {}, {}
	for c, w in pairs(O.view and O.view.cache or {}) do
		if c.kind == "toggle" and w:IsVisible() and not seen[c.section] then seen[c.section] = true out[#out + 1] = c.section end
	end
	table.sort(out)
	return out
end
`;

test('group quests come with the zone of their work and their level', () => {
	const [list] = runAddon({
		stubs: ['stub_world.lua'],
		addons: [{ name: 'Polestar', files: ['Core/Core.xml', 'Theme/Theme.xml', 'Dungeons/Dungeons.xml'] }],
		script: `${MAPS}
			${GUIDES}
			stub.login()
			emit(Polestar.Engine.GroupQuests())`,
	}).emitted;
	assert.deepEqual(list, [
		{ quest: 7, title: 'Kobold Camp Cleanup', map: 1429, level: 4 },
		{ quest: 8, title: 'The Defias Brotherhood', map: 1436, level: 12 },
		{ quest: 9, title: 'Princess Must Die!', map: 1429, level: 10 },
		{ quest: 10, title: 'The Escort', escort: true, map: 1436, level: 18 },
	]);
});

test('Group quests shows a card per zone, or per ten levels, as Group by says, and its rows still answer', () => {
	const [zone, zoneShown, level, levelShown, answers] = runUI(`${READ}
		Polestar.UI.ShowOptions("discovery")
		O = Polestar.UI.Options
		O.Select("discovery", "Group quests")
		stub.advance(0.3)
		emit(cards())
		emit(onScreen())
		Polestar.Set("ui.groupQuestsBy", "level")
		stub.advance(0.3)
		emit(cards())
		emit(onScreen())
		-- A row of the level cards answers for its quest; the zone cards' row reads the same answer.
		local E, byLevel, byZone = Polestar.Engine
		for _, spec in ipairs(Polestar.Widgets.OptionsRegistry) do
			if spec.tab == "Group quests" and spec.section == "Levels 10–18" then byLevel = spec.controls[2] end
			if spec.tab == "Group quests" and spec.section == "Westfall (12–18)" then byZone = spec.controls[1] end
		end
		byLevel.set(false)
		emit({ answer = E.GroupAnswer(8), zoneRow = byZone.get() })`);
	assert.deepEqual(zone, [
		{ card: 'Group quests in leveling guides', rows: ['ui.groupQuestsBy'] },
		{ card: 'Elwynn Forest (4–10)', rows: ['Kobold Camp Cleanup', 'Princess Must Die!'] },
		{ card: 'Westfall (12–18)', rows: ['The Defias Brotherhood', 'The Escort'] },
		{ card: 'Unknown zone', rows: ['Nowhere'] },
	]);
	assert.deepEqual(zoneShown, ['Elwynn Forest (4–10)', 'Unknown zone', 'Westfall (12–18)']);
	assert.deepEqual(level, [
		{ card: 'Group quests in leveling guides', rows: ['ui.groupQuestsBy'] },
		{ card: 'Levels 1–9', rows: ['Kobold Camp Cleanup'] },
		{ card: 'Levels 10–18', rows: ['Princess Must Die!', 'The Defias Brotherhood', 'The Escort'] },
		{ card: 'Level unknown', rows: ['Nowhere'] },
	]);
	assert.deepEqual(levelShown, ['Level unknown', 'Levels 10–18', 'Levels 1–9']);
	assert.deepEqual(answers, { answer: 'skip', zoneRow: false });
});
