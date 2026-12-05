'use strict';
// "Let PathLab plan the route" (nav.pathlabRoute, Nav/PathLab.lua): with
// PathLab's PathlabAPI there, Polestar's target goes to it as a goal and
// Polestar's own route steps aside (Nav.RouteHandedOff), the arrow staying;
// the goal is cleared when the target clears or the option turns off. With
// PathLab missing, or its API erroring or finding no way, Polestar routes.
// Runs the real Core/Init.lua + Nav/Nav.xml against tests/lua/stub_nav.lua,
// with PathlabAPI stubbed from its CurseForge page ("For addon authors").

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

// `api`: Lua that sets PathlabAPI before login ("" for none). The stub records
// every call in `calls` and answers HasRoute with `pl.route`.
function run(api, script) {
	return runAddon({
		stubs: ['stub_nav.lua'],
		addons: [{ name: 'Polestar', files: ['Core/Init.lua', 'Nav/Nav.xml'] }],
		script: `local N, nav = Polestar.Nav, stub.nav
calls, pl = {}, { route = true }
function stubPathlab()
	PathlabAPI = {
		SetGoal = function(map, x, y, title) calls[#calls + 1] = { "set", map, x, y, title } end,
		ClearGoal = function() calls[#calls + 1] = { "clear" } end,
		HasRoute = function() if pl.route then return true, 300 end return false end,
	}
end
${api}
nav.useTravelWorld()
-- The player at Testshire Docks; Farland (map 9001) lies over the sea: Polestar's route takes the boat.
nav.place(-850, 0)
FARLAND = { map = 9001, x = 50, y = 20, label = "Farland camp", stepIndex = 1, goalIndex = 1, kind = "goto", r = 8 }
CAMP = { map = 9001, x = 60, y = 30, label = "Farland tower", stepIndex = 2, goalIndex = 1, kind = "goto", r = 8 }
nav.setWaypoint(FARLAND)
stub.login()
stub.advance(0.3)
function state()
	stub.advance(0.3)
	local legs = N.GetRoute()
	return { planning = N.pathlab.Planning(), handed = N.RouteHandedOff(), legs = legs and #legs or 0,
		calls = #calls, last = calls[#calls] }
end
${script}`,
	}).emitted[0];
}

test('Off by default: no goal goes to PathLab and Polestar plans its own route', () => {
	const out = run('stubPathlab()', 'emit({ default = Polestar.Get("nav.pathlabRoute"), s = state() })');
	assert.equal(out.default, false);
	assert.equal(out.s.calls, 0);
	assert.equal(out.s.planning, false);
	assert.equal(out.s.handed, false);
	assert.ok(out.s.legs > 0, 'Polestar plans the boat');
});

test('On: the target goes to PathLab as a 0-1 goal with its label, and Polestar\'s route steps aside', () => {
	const out = run('stubPathlab()', `
		Polestar.Set("nav.pathlabRoute", true)
		local r = { on = state() }
		nav.setWaypoint(FARLAND) -- the same target announced again: not sent twice
		r.again = state()
		nav.changeStep(2, CAMP)
		r.moved = state()
		emit(r)`);
	assert.deepEqual(out.on.last, ['set', 9001, 0.5, 0.2, 'Farland camp']);
	assert.equal(out.on.calls, 1);
	assert.equal(out.on.planning, true);
	assert.equal(out.on.handed, true);
	assert.equal(out.on.legs, 0, 'no route of Polestar\'s while PathLab plans');
	assert.equal(out.again.calls, 1);
	assert.deepEqual(out.moved.last, ['set', 9001, 0.6, 0.3, 'Farland tower']);
	assert.equal(out.moved.calls, 2);
});

test('Cleared: the target clearing, or the option turning off, clears PathLab\'s goal and Polestar routes again', () => {
	const out = run('stubPathlab()', `
		Polestar.Set("nav.pathlabRoute", true)
		local r = { on = state() }
		nav.setWaypoint(nil)
		r.none = state()
		nav.setWaypoint(FARLAND)
		r.back = state()
		Polestar.Set("nav.pathlabRoute", false)
		r.off = state()
		emit(r)`);
	assert.equal(out.on.planning, true);
	assert.deepEqual(out.none.last, ['clear']);
	assert.equal(out.none.planning, false);
	assert.deepEqual(out.back.last, ['set', 9001, 0.5, 0.2, 'Farland camp']);
	assert.deepEqual(out.off.last, ['clear']);
	assert.equal(out.off.calls, 4);
	assert.equal(out.off.handed, false);
	assert.ok(out.off.legs > 0, 'Polestar plans the boat again');
});

test('PathLab missing: the option on changes nothing, and PathLab loading later takes the next target', () => {
	const out = run('', `
		Polestar.Set("nav.pathlabRoute", true)
		local r = { missing = state(), available = N.pathlab.Available() }
		stubPathlab()
		nav.changeStep(2, CAMP)
		r.loaded = state()
		emit(r)`);
	assert.equal(out.available, false);
	assert.equal(out.missing.planning, false);
	assert.equal(out.missing.handed, false);
	assert.ok(out.missing.legs > 0, 'Polestar plans the boat');
	assert.equal(out.loaded.planning, true);
	assert.deepEqual(out.loaded.last, ['set', 9001, 0.6, 0.3, 'Farland tower']);
});

test('PathLab\'s API erroring: Polestar routes the target itself, and offers the next one again', () => {
	const out = run(`stubPathlab()
		local set = PathlabAPI.SetGoal
		PathlabAPI.SetGoal = function(...) if pl.broken then error("PathLab broke") end return set(...) end
		pl.broken = true`, `
		Polestar.Set("nav.pathlabRoute", true)
		local r = { broken = state() }
		pl.broken = false
		nav.setWaypoint(FARLAND) -- the refused target again: still Polestar's
		r.same = state()
		PathlabAPI.HasRoute = function() error("PathLab broke") end
		nav.changeStep(2, CAMP)
		r.sentNext = calls[#calls]
		stub.advance(1.5)
		r.afterTick = state()
		emit(r)`);
	assert.equal(out.broken.planning, false);
	assert.equal(out.broken.handed, false);
	assert.ok(out.broken.legs > 0, 'Polestar plans the boat');
	assert.equal(out.same.planning, false);
	assert.equal(out.same.calls, 0);
	assert.deepEqual(out.sentNext, ['set', 9001, 0.6, 0.3, 'Farland tower']);
	assert.equal(out.afterTick.planning, false, 'HasRoute erroring hands the target back');
	assert.deepEqual(out.afterTick.last, ['clear']);
	assert.ok(out.afterTick.legs > 0);
});

test('No way found: no route 15 s out of combat hands the target back; combat restarts the wait', () => {
	const out = run('stubPathlab()', `
		pl.route = false
		Polestar.Set("nav.pathlabRoute", true)
		local r = { sent = state() }
		stub.advance(8)
		stub.inCombat = true
		stub.advance(20)
		r.combat = state()
		stub.inCombat = false
		stub.advance(8)
		r.waiting = state()
		stub.advance(9)
		r.gaveUp = state()
		emit(r)`);
	assert.equal(out.sent.planning, true);
	assert.equal(out.combat.planning, true, 'PathLab plans nothing in combat: no verdict there');
	assert.equal(out.waiting.planning, true);
	assert.equal(out.gaveUp.planning, false);
	assert.deepEqual(out.gaveUp.last, ['clear']);
	assert.ok(out.gaveUp.legs > 0, 'Polestar plans the boat');
});

test('A route found keeps the goal PathLab\'s, even when it later has none (arrived)', () => {
	const out = run('stubPathlab()', `
		Polestar.Set("nav.pathlabRoute", true)
		stub.advance(2)
		pl.route = false
		stub.advance(30)
		emit(state())`);
	assert.equal(out.planning, true);
	assert.equal(out.calls, 1);
});
