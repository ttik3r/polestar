'use strict';
// One switch for every Polestar sound (ui.sounds, Setup > General > Sounds):
// ns.PlaySound and ns.PlaySoundFile (addon/Polestar/Core/Init.lua), which
// every sound goes through, stay silent while it is off and play while it is
// on; each sound's own row is greyed out under it, saying where it is
// (ns.SoundOption); the settings' previews still play. Against the real
// addon's modules and the fakes of tests/lua/stub_ui.lua.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const ALL = ['Core/Core.xml', 'Theme/Theme.xml', 'Nav/Nav.xml', 'Quests/Quests.xml', 'Gear/Gear.xml', 'Maps/Maps.xml',
	'QoL/QoL.xml', 'Lookup/Lookup.xml', 'Dungeons/Dungeons.xml', 'UI/UI.xml', 'Rares/Rares.xml', 'Alts/Alts.xml'];

const ROWS = ['nav.arrivalSound', 'nav.alertSound', 'behavior.whileHereSound', 'rares.sound', 'ui.classCardSound'];

function run(script) {
	return runAddon({
		stubs: ['stub_world.lua', 'stub_ui.lua'],
		addons: [{ name: 'Polestar', files: ALL }],
		script: `Polestar.UI.LoadOptions()
			uistub.install()
			stub.login()
			local P = Polestar
			-- How many sounds fn plays.
			local function heard(fn)
				local n = #stub.sounds
				fn()
				return #stub.sounds - n
			end
			local function all()
				return heard(function()
					P.PlaySound(878, "SFX")
					P.PlaySoundFile("Interface\\\\AddOns\\\\Polestar\\\\Media\\\\while-here.ogg", "SFX")
					P.PlaySound(3175, "SFX", true) -- the arrival chime's (an arrow sound)
				end)
			end
			${script}`,
	}).emitted;
}

test('every Polestar sound plays while Sounds is on and none while it is off', () => {
	const [out] = run(`
		local on = all()
		P.Set("ui.sounds", false)
		local off = all()
		local said = P.PlaySound(878, "SFX")
		P.Set("ui.sounds", nil)
		emit({ default = P.GetDefault("ui.sounds"), on = on, off = off, said = said, back = all() })`);
	assert.equal(out.default, true, 'on by default');
	assert.equal(out.on, 3);
	assert.equal(out.off, 0, 'silent while off, the arrow\'s chime too');
	assert.equal(out.said, false, 'ns.PlaySound says it played nothing');
	assert.equal(out.back, 3, 'back on, they play again');
});

test('a sound\'s own switch still counts while Sounds is on', () => {
	const [out] = run(`
		local R = P.Rares
		local on = heard(function() R.PlaySound() end)
		P.Set("rares.sound", false)
		emit({ on = on, own = heard(function() R.PlaySound() end) })`);
	assert.equal(out.on, 1);
	assert.equal(out.own, 0);
});

test('the settings\' previews still play with Sounds off; the rare alert itself does not', () => {
	const [out] = run(`
		local R = P.Rares
		P.Set("ui.sounds", false)
		emit({
			alert = heard(function() R.PlaySound() end),
			preview = heard(function() R.PlaySound(true) end),
			choice = heard(function() R.PlaySoundOf(R.SOUNDS[1].value, true) end),
		})`);
	assert.equal(out.alert, 0);
	assert.equal(out.preview, 1, 'the toast preview\'s Play');
	assert.equal(out.choice, 1, 'a sound list\'s speaker');
});

test('Sounds lives on Setup > General, search finds it, and each sound\'s row greys out under it, saying where', () => {
	const [out] = run(`
		local O, K = P.UI.Options, P.UI.Options.Kit
		local home = O.HomeControl("ui.sounds")
		local function state()
			local t = {}
			for _, key in ipairs(${JSON.stringify(ROWS).replace(/\[/g, '{').replace(/\]/g, '}')}) do
				local c = O.HomeControl(key)
				t[key] = { off = K.disabledOf(c)(), why = K.whyOff(c) or false }
			end
			return t
		end
		local found = {}
		for _, q in ipairs({ "mute", "sounds", "silence" }) do
			for _, g in ipairs(O.Search(q)) do
				for _, c in ipairs(g.controls) do if rawget(c, "key") == "ui.sounds" then found[q] = true end end
			end
		end
		P.Set("rares.enabled", true); P.Set("rares.alerts", true)
		local on = state()
		P.Set("ui.sounds", false)
		local off = state()
		emit({ page = home and home.page.key, section = home and home.section, found = found, on = on, off = off })`);
	assert.equal(out.page, 'language', 'Setup > General');
	assert.equal(out.section, 'Sound');
	assert.deepEqual(out.found, { mute: true, sounds: true, silence: true });
	for (const key of ROWS) {
		assert.equal(out.off[key].off, true, `${key} greyed out while Sounds is off`);
		assert.equal(out.off[key].why, 'Turn on General \u203a Sounds first.', `${key} says where Sounds is`);
		assert.notEqual(out.on[key].why, 'Turn on General \u203a Sounds first.', `${key} says nothing of Sounds while it is on`);
	}
	assert.equal(out.on['nav.arrivalSound'].off, false, 'on, the arrival sound is free to change');
});
