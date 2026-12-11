'use strict';
// Install's targeting choice, Helpers tiles and a later character's showing
// (addon/Polestar/UI/Welcome.lua), against the real addon (with QoL) and
// the fakes of tests/lua.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const run = (script, saved) => runAddon({
	stubs: ['stub_world.lua'],
	addons: ['Polestar'],
	saved: saved && { Polestar: saved },
	login: true,
	script,
}).emitted[0];

test('the Targeting page offers a list, one button or just a key; a card writes its settings at once and a right-click puts both back', () => {
	const out = run(`local Wel = Polestar.UI.Welcome
Wel.Show("targeting")
stub.advance(0.5)
local F = Wel.frame
local g
for _, x in ipairs(F.Groups) do if x.spec.title == "How should targeting work?" then g = x end end
local function card(v) for _, c in ipairs(g.cards) do if c.psValue == v then return c end end end
local r = { next = F.Next:IsShown(), names = {} }
for _, c in ipairs(g.cards) do if c:IsShown() then r.names[#r.names + 1] = c.Name:GetText() end end
r.startsOn = card("list").psSelected
card("key"):Click()
r.keyButton, r.keyOn, r.at = Polestar.Get("qol.targetButton"), card("key").psSelected, Wel.Page()
card("simple"):Click()
r.simpleButton, r.simple = Polestar.Get("qol.targetButton"), Polestar.Get("qol.targetSimple")
card("list"):Click()
r.listButton, r.list = Polestar.Get("qol.targetButton"), Polestar.Get("qol.targetSimple")
card("key"):Click()
card("key"):Click("RightButton")
r.storedButton, r.storedSimple = Polestar.GetStored("qol.targetButton"), Polestar.GetStored("qol.targetSimple")
emit(r)`);
	assert.deepEqual(out.names, ['A list of names', 'One button', 'Just a key']);
	assert.equal(out.next, true, 'a choice page keeps Next');
	assert.equal(out.startsOn, true, 'the defaults are the list');
	assert.equal(out.keyButton, false, 'Just a key turns the button off');
	assert.equal(out.keyOn, true);
	assert.equal(out.at, 'targeting', 'a choice leaves the page where it is');
	assert.equal(out.simpleButton, true);
	assert.equal(out.simple, true);
	assert.equal(out.listButton, true);
	assert.equal(out.list, false);
	assert.equal(out.storedButton, undefined, 'a right-click stores nothing');
	assert.equal(out.storedSimple, undefined);
});

test('a Helpers tile switches every setting it stands for, and the last page counts what is on', () => {
	const out = run(`local Wel = Polestar.UI.Welcome
Wel.Show("helpers")
stub.advance(0.5)
local F = Wel.frame
local tile
for _, t in ipairs(F.Tiles) do if t.psHelper.keys[1] == "qol.skipGossip" then tile = t end end
local r = { on = tile.psOn }
local function count() local on = 0 for _, t in ipairs(F.Tiles) do if t:IsShown() and t.psOn then on = on + 1 end end return on end
r.before = count()
tile:Click()
r.skip, r.step, r.off, r.after = Polestar.Get("qol.skipGossip"), Polestar.Get("qol.stepGossip"), tile.psOn, count()
Wel.Show("finish")
stub.advance(0.5)
for _, row in ipairs(F.pages.finish.Body.Rows) do
	if row:IsShown() then r[row.Label:GetText()] = row.Value:GetText() end
end
emit(r)`);
	assert.equal(out.on, true);
	assert.equal(out.skip, false);
	assert.equal(out.step, false, 'both chat settings go off together');
	assert.equal(out.off, false);
	assert.equal(out.after, out.before - 1);
	assert.match(out.Helpers, new RegExp(`^${out.after} of \\d+ on$`));
	assert.equal(out.Targeting, 'A list of names');
	assert.equal(out['How you play'], 'Your own mix', 'one chore off matches no play style');
});

test('a later character opens on the welcome and its own pages; Change on the last page opens that page with every page', () => {
	const out = run(`stub.advance(10)
local Wel = Polestar.UI.Welcome
local F = Wel.frame
local key, at, n = Wel.Page()
local body = F.pages.finish.Body
local r = { shown = F:IsShown(), key = key, step = at .. " of " .. n, rows = {} }
for _, row in ipairs(body.Rows) do
	if row:IsShown() then r.rows[#r.rows + 1] = row.Label:GetText() end
end
for _, row in ipairs(body.Rows) do
	if row.Label:GetText() == "Helpers" then row.Change:Click() end
end
stub.advance(0.5)
key, at, n = Wel.Page()
r.changed, r.count = key, n
emit(r)`, 'PolestarDB = { schema = 1, settings = {}, welcomeSeen = 1 }\nPolestarCharDB = { schema = 1, welcomeSeen = 0 }');
	assert.equal(out.shown, true);
	assert.equal(out.key, 'welcome');
	assert.equal(out.step, '1 of 3', 'the welcome, its stat weights and the last page');
	assert.deepEqual(out.rows, ['How you play', 'Targeting', 'Helpers']);
	assert.equal(out.changed, 'helpers');
	assert.equal(out.count, 9, 'Change brings every page back');
});
