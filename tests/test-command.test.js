'use strict';
// `/polestar test <name>` (Core/Test.lua): a test runs in a profile of its
// own, made again on each run, and `/polestar test off` goes back to the
// profile the first test left. The player's profile, and the account's and
// class's choice, are never written.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const PREFIX = '|cff4fd1c5Polestar|r: ';

function run(script, char = 'PolestarCharDB = { schema = 1 }') {
	return runAddon({
		stubs: ['stub_world.lua'],
		addons: [{ name: 'Polestar', files: ['Core/Core.xml'] }],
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

test('the registry takes a test with a valid name and a run, and lists them by name', () => {
	const [, out] = run(`
local T = Polestar.Test
emit({
	bad = { T.Register("Bad Name", { run = function() end }) },
	off = { T.Register("off", { run = function() end }) },
	norun = { T.Register("norun", {}) },
	mode = { T.Register("mode", { profile = "other", run = function() end }) },
	ok = T.Register("atlas_card", { help = "Atlas", profile = "copy", run = function() end }),
	list = T.List(),
})`);
	assert.equal(out.bad[0], false);
	assert.equal(out.off[0], false);
	assert.equal(out.norun[0], false);
	assert.equal(out.mode[0], false);
	assert.equal(out.ok, true);
	assert.deepEqual(out.list.map((t) => t.name), ['atlas_card', 'setup_window']);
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
emit(state())`, 'PolestarCharDB = { schema = 1, profile = "Raid" }');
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
