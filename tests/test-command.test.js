'use strict';
// `/polestar test <name>` (Core/Test.lua): a test runs in a profile of its
// own, made again on each run, and `/polestar test off` goes back to the
// profile the first test left. The player's profile, and the account's and
// class's choice, are never written.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const PREFIX = '|cff4fd1c5Polestar|r: ';

// full: the whole addon (its layouts, settings and windows) and the Atlas layout, else Core alone.
const ATLAS = { name: 'Polestar_Skins', files: ['Skins/Atlas/Atlas.lua', 'Layouts/Atlas/Atlas.lua'] };
function run(script, { char = 'PolestarCharDB = { schema = 1 }', full = false } = {}) {
	return runAddon({
		stubs: ['stub_world.lua'],
		addons: full ? ['Polestar', ATLAS] : [{ name: 'Polestar', files: ['Core/Core.xml'] }],
		saved: {
			Polestar: `PolestarDB = { schema = 1, welcomeSeen = 1, settings = { testx = { scale = 1.25 } },
				profiles = { Raid = { testx = { scale = 0.8 } } } }
				${char}`,
		},
		login: true,
		script: `
Polestar.RegisterDefaults("testx", { scale = 1, mode = "a" })
local P = Polestar.Profiles
welcomes = 0
Polestar.On("SHOW_WELCOME", function() welcomes = welcomes + 1 end)
function cmd(s) stub.messages = {}; Polestar.RunCommand(s); return stub.messages end
function state()
	local profiles = {}
	for _, n in ipairs(P.List()) do profiles[#profiles + 1] = n end
	return { active = P.Active(), scale = Polestar.Get("testx.scale"), mode = Polestar.Get("testx.mode"),
		own = PolestarCharDB.profile or false, account = PolestarDB.profile or false, from = PolestarCharDB.testFrom or false,
		default = PolestarDB.profiles.Default or PolestarDB.settings,
		profiles = profiles, welcomes = welcomes }
end
emit(state())
${script}`,
	}).emitted;
}

const BUILT_IN = ['atlas', 'free_mode', 'questie', 'setup_window', 'small_screen', 'tabs_right'];

test('the registry takes a test with a valid name and a run, and lists them by name', () => {
	const [, out] = run(`
local T = Polestar.Test
emit({
	bad = { T.Register("Bad Name", { run = function() end }) },
	off = { T.Register("off", { run = function() end }) },
	clean = { T.Register("clean", { run = function() end }) },
	norun = { T.Register("norun", {}) },
	mode = { T.Register("mode", { profile = "other", run = function() end }) },
	ready = { T.Register("ready", { ready = true, run = function() end }) },
	ok = T.Register("atlas_card", { help = "Atlas", profile = "copy", run = function() end }),
	list = T.List(),
})`);
	for (const k of ['bad', 'off', 'clean', 'norun', 'mode', 'ready']) assert.equal(out[k][0], false, k);
	assert.equal(out.ok, true);
	assert.deepEqual(out.list.map((t) => t.name), [...BUILT_IN, 'atlas_card'].sort());
});

test('a test this build cannot run says why and changes nothing; a run may add a line', () => {
	const [, refused, s, noted] = run(`
Polestar.Test.Register("needs", { ready = function() return nil, "Needs the feature." end, run = function() error("ran") end })
Polestar.Test.Register("noted", { run = function() return "A note." end })
emit(cmd("test needs"))
emit(state())
emit(cmd("test noted"))`);
	assert.deepEqual(refused, [`${PREFIX}Needs the feature.`]);
	assert.equal(s.active, 'Default');
	assert.equal(s.from, false);
	assert.ok(!s.profiles.includes('Test: needs'), 'no profile made');
	assert.deepEqual(noted, [`${PREFIX}Test noted in profile Test: noted. /polestar test off goes back to Default.`, `${PREFIX}A note.`]);
});

test('test clean goes back and deletes every test profile, and only those', () => {
	const [, cleaned, s, again] = run(`
Polestar.Test.Register("other", { run = function() end })
cmd("test setup_window")
cmd("test other")
emit(cmd("test clean"))
emit(state())
emit(cmd("test clean"))`);
	assert.deepEqual(cleaned, [
		`${PREFIX}Back on profile Default.`,
		`${PREFIX}Deleted 2 test profiles: Test: other, Test: setup_window.`,
	]);
	assert.equal(s.active, 'Default');
	assert.equal(s.from, false);
	assert.deepEqual(s.profiles, ['Default', 'Raid']);
	assert.deepEqual(again, [`${PREFIX}No test profiles to delete.`]);
});

test('built-in tests: small_screen scales the windows to a 768-tall screen; atlas takes the layout', () => {
	const [, small, atlas] = run(`
local said = cmd("test small_screen")
emit({ said = said, picker = Polestar.Get("ui.pickerScale"), menu = Polestar.Get("ui.menuScale"), window = Polestar.Get("ui.scale"),
	shown = PolestarPicker ~= nil and PolestarPicker:IsShown() })
said = cmd("test atlas")
emit({ said = said, layout = Polestar.Get("ui.layout"), picker = Polestar.Get("ui.pickerScale") })`, { full: true });
	// The fake screen is 1080 tall: 1080 / 768 = 1.41, at the sliders' 0.05 steps.
	assert.equal(small.picker, 1.4);
	assert.equal(small.menu, 1.4);
	assert.equal(small.window, 1.4);
	assert.equal(small.shown, true, 'the guide menu opens');
	assert.equal(small.said[1], `${PREFIX}Guide menu and Settings at 140%, as a screen 768 tall shows them.`);
	assert.equal(atlas.layout, 'atlas');
	assert.equal(atlas.picker, 1, 'a fresh profile: the last test left nothing behind');
});

// The branches these tests need, made present or absent here, whichever the build has.
const FEATURES = {
	present: `
local GF = Polestar.UI.GuideFrame
GF.TabStyleReach = function(s) if s == "stripRight" then return 0, 0, 40 end return 0, 0 end
Polestar.QuestieYield = Polestar.QuestieYield or {}
Polestar.RegisterDefaults("qol", { questieTooltips = true })
applied = nil
Polestar.Automation.ApplyStyle = function(v) applied = v end`,
	absent: `
Polestar.UI.GuideFrame.TabStyleReach = function() return 0, 0 end
Polestar.QuestieYield = nil
Polestar.Automation.ApplyStyle = nil`,
};

test('tabs_right, questie and free_mode set up their feature where the build has it', () => {
	const [, out] = run(`${FEATURES.present}
opened = {}
Polestar.On("SHOW_OPTIONS", function(page) opened[#opened + 1] = page end)
Polestar.Set("qol.questieTooltips", false)
local out = {}
out.tabs = { said = cmd("test tabs_right"), style = Polestar.Get("guideWindow.tabStyle") }
out.questie = { said = cmd("test questie"), tooltips = Polestar.Get("qol.questieTooltips"), active = Polestar.Profiles.Active() }
out.free = { said = cmd("test free_mode"), applied = applied, active = Polestar.Profiles.Active() }
cmd("test off")
out.back = { active = Polestar.Profiles.Active(), tooltips = Polestar.Get("qol.questieTooltips") }
out.opened = opened
emit(out)`, { full: true });
	assert.equal(out.tabs.said[0], `${PREFIX}Test tabs_right in profile Test: tabs_right. /polestar test off goes back to Default.`);
	assert.equal(out.tabs.style, 'stripRight');
	assert.equal(out.questie.active, 'Test: questie');
	assert.equal(out.questie.tooltips, true, 'the Questie switch back at its default in the copy');
	assert.equal(out.questie.said[1], `${PREFIX}Questie is not loaded: its switches change nothing until it is.`);
	assert.equal(out.free.active, 'Test: free_mode');
	assert.equal(out.free.applied, 'free');
	assert.deepEqual(out.opened, ['integrations', 'quests']);
	assert.deepEqual(out.back, { active: 'Default', tooltips: false }, 'your own switch as you had it');
});

test('tabs_right, questie and free_mode refuse where the build lacks their feature, and change nothing', () => {
	const [, out] = run(`${FEATURES.absent}
emit({ tabs = cmd("test tabs_right"), questie = cmd("test questie"), free = cmd("test free_mode"),
	active = Polestar.Profiles.Active(), from = PolestarCharDB.testFrom or false })`, { full: true });
	assert.deepEqual(out, {
		tabs: [`${PREFIX}This build has no tabs down the right side.`],
		questie: [`${PREFIX}This build has no Questie switches.`],
		free: [`${PREFIX}This build has no play styles.`],
		active: 'Default',
		from: false,
	});
});

test('setup_window: a fresh test profile, Install opens, and test off goes back with the real profile untouched', () => {
	const [start, listed, ran, during, again, back, after] = run(`
emit(cmd("test"))
local said = cmd("test setup_window")
local s = state(); s.said = said; emit(s)
Polestar.Set("testx.scale", 2)
Polestar.Set("testx.mode", "b")
emit(state())
cmd("test setup_window")
emit(state())
emit(cmd("test off"))
emit(state())`);
	assert.ok(listed.some((l) => l.includes('/polestar test setup_window')), 'the scenario is listed');
	assert.ok(listed.some((l) => l.includes('Profile in use: Default.')), 'the profile in use is named');

	assert.equal(ran.active, 'Test: setup_window');
	assert.equal(ran.scale, 1, 'every setting at its default');
	assert.equal(ran.welcomes, 1, 'Install opened');
	assert.equal(ran.own, 'Test: setup_window', "the switch is this character's own");
	assert.equal(ran.account, 'Default', "the account's profile is not changed");
	assert.deepEqual(ran.from, { profile: 'Default' });
	assert.deepEqual(ran.said, [`${PREFIX}Test setup_window in profile Test: setup_window. /polestar test off goes back to Default.`]);

	assert.equal(during.scale, 2);
	assert.deepEqual(during.default, start.default, 'a change in the test lands in the test profile only');

	assert.equal(again.scale, 1, 'a second run makes the profile again');
	assert.equal(again.mode, 'a');
	assert.equal(again.welcomes, 2);
	assert.deepEqual(again.from, { profile: 'Default' }, 'the profile the first test left is kept');

	assert.deepEqual(back, [`${PREFIX}Back on profile Default. The test profiles stay in Settings > Profiles.`]);
	assert.equal(after.active, 'Default');
	assert.equal(after.scale, 1.25);
	assert.equal(after.own, false, 'the character follows the account again');
	assert.equal(after.account, 'Default');
	assert.deepEqual(after.default, start.default, 'the real profile is as it was');
	assert.equal(after.from, false, 'forgotten once back');
	assert.ok(after.profiles.includes('Test: setup_window'), 'the test profile stays');
});

test('a second test keeps the first one\'s way back; a copy test starts from the real profile', () => {
	const [start, copy, after] = run(`
Polestar.Test.Register("copied", { profile = "copy", run = function(ctx) Polestar.Set("testx.mode", "c") end })
cmd("test setup_window")
cmd("test copied")
emit(state())
cmd("test back")
emit(state())`);
	assert.equal(copy.active, 'Test: copied');
	assert.equal(copy.scale, 1.25, "a copy of the profile the player came from, not of the test's");
	assert.equal(copy.mode, 'c', 'run sets up the scenario in the test profile');
	assert.deepEqual(copy.from, { profile: 'Default' });
	assert.deepEqual(copy.default, start.default, 'the real profile is not written');
	assert.equal(after.active, 'Default');
	assert.equal(after.mode, 'a');
});

test("a character with its own profile goes back to it, and the account's stays", () => {
	const [, during, after] = run(`
cmd("test setup_window")
emit(state())
cmd("test off")
emit(state())`, { char: 'PolestarCharDB = { schema = 1, profile = "Raid" }' });
	assert.equal(during.active, 'Test: setup_window');
	assert.deepEqual(during.from, { profile: 'Raid', own: 'Raid' });
	assert.equal(after.active, 'Raid');
	assert.equal(after.own, 'Raid');
	assert.equal(after.scale, 0.8);
	assert.equal(after.account, 'Default');
});

test('test off with no test running, and an unknown test, say so and change nothing', () => {
	const [, off, unknown, s] = run(`
emit(cmd("test off"))
emit(cmd("test nope"))
emit(state())`);
	assert.deepEqual(off, [`${PREFIX}No test is running. Profile in use: Default.`]);
	assert.deepEqual(unknown, [`${PREFIX}There is no test called nope.`]);
	assert.equal(s.active, 'Default');
	assert.equal(s.from, false);
});
