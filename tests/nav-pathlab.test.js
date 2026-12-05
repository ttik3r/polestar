'use strict';
// "Walk PathLab's paths" (nav.pathlabWalk, Nav/PathLab.lua): with PathLab's
// PathlabAPI.FindWorldPath there, the arrow's walk is PathLab's path
// (Walk.SetSource) in place of Polestar's engine search; a walk PathLab finds
// no way for, errors on or does not answer in 10 s is the engine's. Runs the
// real Core/Init.lua + Nav/Nav.xml against tests/lua/stub_nav.lua with a fake
// walking engine (tests/nav-bake.test.js: map 9000, the world origin at map
// (50, 50), 20 yd per map percent) and PathlabAPI stubbed from its Way.lua.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const ENGINE = `
fake = { calls = {} }
Polestar_NavEngine = {
	Find = function(map, from, to, callback, o)
		local job = { map = map, from = from, to = to, callback = callback }
		fake.calls[#fake.calls + 1] = job
		return job
	end,
	Cancel = function(job) job.cancelled = true end,
	Busy = function() return false end,
	Available = function() return true end,
}`;

// PathLab's answer: `pl.mode` "now" (the path at once), "later" (kept in
// pl.pending), "none" (no way), "error" (throws), "busy" (returns false).
const PATHLAB = `
pl = { asked = {}, mode = "now" }
function stubPathlab()
	PathlabAPI = { version = 2, FindWorldPath = function(map, sx, sy, gx, gy, callback)
		pl.asked[#pl.asked + 1] = { map, sx, sy, gx, gy }
		if pl.mode == "error" then error("boom") end
		if pl.mode == "busy" then return false, "queue full" end
		local path = { map = map, kind = "walk", points = { { x = sx, y = sy }, { x = 100, y = -100 }, { x = gx, y = gy } } }
		if pl.mode == "now" then callback(path)
		elseif pl.mode == "none" then callback(nil, "no way on foot")
		else pl.pending = function() callback(path) end end
		return true
	end }
end`;

function run(script) {
	return runAddon({
		stubs: ['stub_nav.lua'],
		before: ENGINE,
		addons: [{ name: 'Polestar', files: ['Core/Init.lua', 'Nav/Nav.xml'] }],
		login: true,
		script: `
local N, nav = Polestar.Nav, stub.nav
local floor = math.floor
${PATHLAB}
function target(wx, wy)
	local m, x, y = nav.mapPoint(wx, wy)
	N.SetTarget(m, x, y, "Target")
end
function aim()
	local state, dist = N.Sample()
	return { state = state, dist = dist and floor(dist + 0.5) or false, engine = #fake.calls, asked = #pl.asked,
		pathlab = N.walk.FromSource() }
end
function geometry()
	local g = N.GetRouteGeometry()
	local leg = g and g.legs[1]
	local out = {}
	for i, p in ipairs(leg and leg.pts or {}) do out[i] = { floor(p[2] + 0.5), floor(p[3] + 0.5) } end
	return out
end
nav.place(50, -40)
${script}`,
	}).emitted[0];
}

// From (50, -40) to (0, -600): straight 562 yd; PathLab's path by (100, -100) 588 yd.
test('Off by default: the engine walks, PathLab is not asked', () => {
	const out = run(`stubPathlab()
target(0, -600)
emit({ default = Polestar.Get("nav.pathlabWalk"), a = aim() })`);
	assert.equal(out.default, false);
	assert.equal(out.a.asked, 0);
	assert.equal(out.a.engine, 1);
	assert.equal(out.a.pathlab, false);
});

test('On: the arrow walks PathLab\'s path, its yards and the route line follow it, the engine is not asked', () => {
	const out = run(`stubPathlab()
Polestar.Set("nav.pathlabWalk", true)
target(0, -600)
emit({ a = aim(), q = pl.asked[1], g = geometry(), report = N.pathlab.Walking() })`);
	assert.equal(out.a.engine, 0);
	assert.equal(out.a.asked, 1);
	assert.deepEqual(out.q, [0, 50, -40, 0, -600], 'continent and world yards, the player to the goal');
	assert.equal(out.a.pathlab, true);
	assert.ok(Math.abs(out.a.dist - 588) <= 3, `yards along PathLab's path: ${out.a.dist}`);
	assert.deepEqual(out.g.slice(0, 2), [[50, -40], [100, -100]], 'the route line draws PathLab\'s path');
	assert.equal(out.report, true);
});

test('An answer that comes later is taken; one that comes after the 10 s wait is dropped for the engine\'s', () => {
	const out = run(`stubPathlab()
pl.mode = "later"
Polestar.Set("nav.pathlabWalk", true)
target(0, -600)
local r = { waiting = aim() }
pl.pending()
r.answered = aim()
target(0, -300)
aim()
stub.advance(10.5)
r.timedOut = aim()
pl.pending()
r.late = aim()
emit(r)`);
	assert.equal(out.waiting.engine, 0);
	assert.equal(out.waiting.pathlab, false);
	assert.equal(out.answered.pathlab, true);
	assert.equal(out.answered.engine, 0);
	assert.equal(out.timedOut.engine, 1, 'no answer in 10 s: the engine searches that goal');
	assert.equal(out.late.pathlab, false, 'a late answer is dropped');
});

for (const [mode, why] of [['none', 'PathLab finding no way'], ['error', 'PathLab\'s API erroring'], ['busy', 'PathLab\'s queue full']]) {
	test(`${why}: the engine walks that goal, and PathLab is asked again for the next one`, () => {
		const out = run(`stubPathlab()
pl.mode = "${mode}"
Polestar.Set("nav.pathlabWalk", true)
target(0, -600)
local r = { first = aim() }
pl.mode = "now"
target(0, -300)
r.next = aim()
emit(r)`);
		assert.equal(out.first.asked, 1);
		assert.equal(out.first.engine, 1);
		assert.equal(out.first.pathlab, false);
		assert.equal(out.next.asked, 2);
		assert.equal(out.next.pathlab, true);
	});
}

test('PathLab missing: the option on changes nothing; turning it off hands the walk back to the engine', () => {
	const missing = run(`Polestar.Set("nav.pathlabWalk", true)
target(0, -600)
emit({ a = aim(), walking = N.pathlab.Walking() })`);
	assert.equal(missing.walking, false);
	assert.equal(missing.a.engine, 1);
	const off = run(`stubPathlab()
Polestar.Set("nav.pathlabWalk", true)
target(0, -600)
local r = { on = aim() }
Polestar.Set("nav.pathlabWalk", false)
r.off = aim()
emit(r)`);
	assert.equal(off.on.pathlab, true);
	assert.equal(off.off.pathlab, false);
	assert.equal(off.off.engine, 1, 'off: the engine searches the arrow\'s walk again');
});
