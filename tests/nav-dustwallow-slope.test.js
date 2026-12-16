'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { ADDONS, runAddon, tocFiles } = require('./helpers/lua');
const { runRoutes } = require('../tools/lib/nav/eval/run');
const { metrics } = require('../tools/lib/nav/eval/metrics');

// The two #4851 walks in pathing.json, in world yards so this also runs without the map frames.
test('the walk between Dustwallow and the Barrens stays within 50 degrees uphill both ways (#4851)', () => {
	const barrens = [-2617.588, -2737.617, null];
	const marsh = [-2834.833, -3017.25, null];
	const routes = [
		{ id: 'barrens-dustwallow-4851', map: 1, from: barrens, to: marsh },
		{ id: 'dustwallow-barrens-4851', map: 1, from: marsh, to: barrens },
	];
	const walks = runRoutes({ navDir: path.join(ADDONS, 'Polestar_Nav'), routes });
	for (const [i, route] of routes.entries()) {
		const walk = walks[i];
		assert.ok(walk.ok, route.id);
		assert.deepEqual(walk.pts.at(-1).slice(0, 2), route.to.slice(0, 2));
		const { maxClimbDeg } = metrics(walk);
		assert.ok(maxClimbDeg <= 50, `${route.id} climbs ${maxClimbDeg} degrees`);
	}
});

test('the arrow can follow both steps on the hillside but cannot cut their corner (#4851)', () => {
	const part = 'Polestar_Nav_Kalimdor';
	const { emitted: [clear] } = runAddon({
		stubs: ['stub_encoding.lua', 'stub_packs.lua'],
		before: `stub.packs.${part} = {${tocFiles(part).map(f => JSON.stringify(f)).join(',')}}`,
		addons: ['Polestar_Nav'],
		script: `
			local p, frames = Polestar_NavEngine, {}
			p.after = function(f) frames[#frames+1] = f end
			local x, y, X, Y = -3422.916667, -2472.916667, -3418.75, -2468.75
			p.Prefetch(1, x, y)
			while #frames > 0 do table.remove(frames, 1)() end
			emit({p.Sight(1,x,y,148,x,Y,152), p.Sight(1,x,Y,152,X,Y,156), p.Sight(1,x,y,148,X,Y,156)})`,
	});
	assert.deepEqual(clear, [true, true, false]);
});
