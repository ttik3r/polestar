'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { ADDONS } = require('./helpers/lua');
const { runRoutes } = require('../tools/lib/nav/eval/run');

// Two points on the approach from Evenshade's Overlook to the northern way out.
// The old first leg went south past the camp, east around the entire ridge, then north.
const gate = [-1979.9, 1348.9, null];
const rim = [-2382, 1282, null];
const overlook = [-2479, 1281, null];
const routes = [
	{ id: 'rim-down', map: 1, from: rim, to: gate },
	{ id: 'overlook-down', map: 1, from: overlook, to: gate },
	{ id: 'gate-up', map: 1, from: gate, to: rim },
];

test('the Valley of Bones has a short descent and a separate walk back up', () => {
	const walks = runRoutes({ navDir: path.join(ADDONS, 'Polestar_Nav'), routes, profile: 'Alliance' });
	for (const [i, route] of routes.entries()) {
		const { ok, pts, reached } = walks[i];
		assert.ok(ok && !reached, route.id);
		assert.deepEqual(pts.at(-1).slice(0, 2), route.to.slice(0, 2));
		const south = Math.min(...pts.map(p => p[0]));
		if (route.id === 'gate-up') {
			assert.ok(south < -2500, 'the climb follows the path around the hillside');
			continue;
		}
		const flat = Math.hypot(route.to[0] - route.from[0], route.to[1] - route.from[1]);
		const yards = pts.slice(1).reduce((d, p, j) => d + Math.hypot(p[0] - pts[j][0], p[1] - pts[j][1]), 0);
		assert.ok(south > route.from[0] - 10, 'the first leg heads down instead of back to camp');
		assert.ok(yards < flat * 1.5, `${route.id} took ${yards} yd for a ${flat} yd approach`);
		for (let j = 2; j < pts.length; j++) {
			const [x, y] = pts[j - 2];
			assert.ok(Math.hypot(pts[j][0] - x, pts[j][1] - y) > 0.1, 'no turn back to the same spot on a different floor');
		}
	}
});

test('a Badlands descent does not send the player in a circle to reach the same ledge twice', () => {
	// West towards Searing Gorge. Two layers of the lip share the same height
	// and position. A shortcut from only one of them produced a 4-step loop.
	const trip = { id: 'badlands-west', map: 0, level: 47, profile: 'Horde',
		from: [-6606.0475, -2120.735125, 292], to: [-6606.0475, -1870.735125, 244.5] };
	const [walk] = runRoutes({ navDir: path.join(ADDONS, 'Polestar_Nav'), routes: [trip] });
	assert.ok(walk.ok && !walk.reached);
	const visited = new Set();
	for (const point of walk.pts) {
		const key = point.slice(0, 3).join(',');
		assert.ok(!visited.has(key), `repeated ledge at ${key}`);
		visited.add(key);
	}
});
