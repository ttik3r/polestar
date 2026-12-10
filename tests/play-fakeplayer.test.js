'use strict';
// The playground's fake player (tools/play/fakeplayer.lua): it plays the loaded guide one visible event (a beat)
// at a time, over the session's fakeBeat and fakeStep actions. Needs data/forever (forge data build); skips
// without it.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { needs } = require('./helpers/data');
const { tmpdir } = require('./helpers/tmp');

const skip = needs('races.json');

async function act(base, action) {
	const r = await fetch(`${base}api/act`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ action, known: 0 }) });
	const body = await r.text();
	assert.equal(r.status, 200, body);
	const f = JSON.parse(body);
	assert.ok(!f.failed && !f.crashed, `${action.type}: ${f.error}`);
	assert.deepEqual(f.errors, [], `${action.type}: Lua errors`);
	return f;
}

// A fresh session on the character's starter guide (its race's, else the faction's first from level 1).
async function withStarter(fn) {
	const { startServer } = require('../tools/play/server');
	const play = await startServer({ port: 0, dataDir: tmpdir('polestar-fake-test-'), artDir: null });
	try {
		let f = await act(play.url, { type: 'render' });
		const me = f.state.player;
		const guides = await (await fetch(`${play.url}api/guides`)).json();
		const starters = guides.filter((x) => x.faction === me.faction && x.cat === 'Leveling' && (x.lo || 1) <= 2);
		const g = starters.find((x) => x.races && x.races.includes(me.race)) || starters[0];
		assert.ok(g, 'a starter guide exists');
		f = await act(play.url, { type: 'loadGuide', guide: g.id });
		assert.equal(f.state.guide.id, g.id);
		await fn(play, f, guides);
	} finally {
		await play.close({ save: false });
	}
}

// Beats until `pred(frame, before)` holds; -> the frame and the state before it.
async function beatUntil(play, f, pred, cap = 600) {
	for (let n = 0; n < cap; n++) {
		const next = await act(play.url, { type: 'fakeBeat' });
		assert.ok(['beat', 'advanced'].includes(next.result.result), `beat ${n}: ${JSON.stringify(next.result)}`);
		if (pred(next, f)) return { f: next, before: f };
		f = next;
	}
	assert.fail(`no matching beat in ${cap}`);
}

const questIds = (f) => f.state.quests.map((q) => q.id);
const dist = (p, w) => Math.hypot(p.x - w.x, p.y - w.y);
const luaList = (ids) => JSON.stringify(ids).replace('[', '{').replace(/]$/, '}');
const world = async (play, expr) => {
	const r = await play.session.call(`return ${expr}`);
	assert.ok(r.ok, r.error);
	return r.value;
};

// The steps of these guides that wait only on a level goal with no map: [{ id, step, goal, level, frac }].
async function levelOnlySteps(play, guides) {
	const r = await play.session.call(`local out = {}
for _, id in ipairs(${luaList(guides.map((x) => x.id))}) do
	local g = Polestar.Guides.Get(id)
	for s, st in ipairs(g and g.steps or {}) do
		local only
		for gi, x in ipairs(st.goals) do
			if not x.optional and x.t ~= "note" then
				if only == nil and x.t == "level" and not x.map then only = gi else only = false end
			end
		end
		if only then out[#out + 1] = { id = id, step = s, goal = only, level = st.goals[only].level, frac = st.goals[only].frac } end
	end
end
return out`);
	assert.ok(r.ok, r.error);
	return Array.isArray(r.value) ? r.value : [];
}

test('a walk beat gets nearer the waypoint', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f) => {
		const { f: after, before } = await beatUntil(play, f, (x) => x.result.kind === 'walk');
		const wp = before.state.waypoint;
		assert.ok(wp, 'the arrow points somewhere');
		assert.equal(after.state.player.map, wp.map);
		assert.equal(before.state.player.map, wp.map);
		assert.ok(dist(after.state.player, wp) < dist(before.state.player, wp), `${JSON.stringify(before.state.player)} -> ${JSON.stringify(after.state.player)} toward ${wp.x},${wp.y}`);
	});
});

test('an accept is the panel, then the quest in the log', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f) => {
		const { f: panel, before } = await beatUntil(play, f, (x) => x.result.kind === 'panel' && x.result.step === x.state.guide.step && x.state.guide.goals[x.result.goal - 1].t === 'accept');
		// Polestar may auto-accept on the panel's QUEST_DETAIL: the quest counts from before the panel.
		const had = questIds(before);
		assert.equal(panel.result.step, before.state.guide.step);
		const next = await act(play.url, { type: 'fakeBeat' });
		assert.equal(next.result.kind, 'accept');
		const added = questIds(next).filter((q) => !had.includes(q));
		assert.equal(added.length, 1, `one quest accepted: ${JSON.stringify(questIds(next))}`);
	});
});

test('a kill objective counts 1..N in order', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f) => {
		const { f: first, before } = await beatUntil(play, f, (x) => x.result.kind === 'progress');
		const was = new Map(before.state.quests.map((q) => [q.id, q.objectives.map((o) => o[0])]));
		let quest, oi;
		for (const q of first.state.quests) {
			q.objectives.forEach((o, i) => {
				if (was.has(q.id) && was.get(q.id)[i] !== o[0]) { quest = q.id; oi = i; }
			});
		}
		assert.ok(quest, 'the progress beat moved an objective');
		const count = (x) => x.state.quests.find((q) => q.id === quest).objectives[oi];
		const [, N] = count(first);
		assert.ok(N <= 12, `N = ${N}`);
		const seen = [count(first)[0]];
		let cur = first;
		while (seen[seen.length - 1] < N) {
			cur = await act(play.url, { type: 'fakeBeat' });
			seen.push(count(cur)[0]);
			assert.ok(seen.length <= N, `counts ${seen}`);
		}
		assert.deepEqual(seen, Array.from({ length: N }, (_, i) => i + 1));
	});
});

test('a turn-in completes the quest and the step moves on', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f) => {
		// The reward panel, then the reward: Polestar may turn it in on the panel's QUEST_COMPLETE already.
		const { f: panel, before } = await beatUntil(play, f, (x) => x.result.kind === 'panel' && x.result.step === x.state.guide.step && x.state.guide.goals[x.result.goal - 1].t === 'turnin');
		const after = await act(play.url, { type: 'fakeBeat' });
		assert.equal(after.result.kind, 'turnin', JSON.stringify(after.result));
		assert.equal(after.result.goal, panel.result.goal);
		const gone = questIds(before).filter((q) => !questIds(after).includes(q));
		assert.equal(gone.length, 1, `one quest turned in: ${questIds(before)} -> ${questIds(after)}`);
		const step = await act(play.url, { type: 'fakeStep' });
		assert.equal(step.result.result, 'advanced', JSON.stringify(step.result));
	});
});

test('fakeStep ends on a new step', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f) => {
		for (let n = 0; n < 3; n++) {
			const at = f.state.guide.step;
			f = await act(play.url, { type: 'fakeStep' });
			assert.equal(f.result.result, 'advanced', JSON.stringify(f.result));
			assert.ok(f.state.guide.step > at, `step ${at} -> ${f.state.guide.step}`);
		}
	});
});

test('a goal with no place is done without walking', { skip, timeout: 120000 }, async (t) => {
	await withStarter(async (play, f, guides) => {
		// A step of this faction's Leveling guides that waits only on a level goal with no map.
		const mine = guides.filter((x) => x.faction === f.state.player.faction && x.cat === 'Leveling');
		const [found] = await levelOnlySteps(play, mine);
		if (!found) { t.skip('no step of only a level goal without a map in this data'); return; }
		const { id, step, goal } = found;
		await act(play.url, { type: 'level', level: mine.find((x) => x.id === id).lo || 1 });
		await act(play.url, { type: 'loadGuide', guide: id });
		f = await act(play.url, { type: 'gotoStep', step });
		assert.equal(f.state.guide.step, step, id);
		const first = await act(play.url, { type: 'fakeBeat' });
		assert.equal(first.result.step, step, JSON.stringify(first.result));
		assert.equal(first.result.goal, goal, JSON.stringify(first.result));
		assert.ok(['xp', 'level'].includes(first.result.kind), `${id} step ${step}: ${JSON.stringify(first.result)}`);
	});
});

test('the guide ending returns complete', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f, guides) => {
		// The shortest Leveling guide for the faction, played at its starting level.
		const mine = guides.filter((x) => x.faction === f.state.player.faction && x.cat === 'Leveling');
		const r = await play.session.call(`local out = {}
for i, id in ipairs(${JSON.stringify(mine.map((x) => x.id)).replace('[', '{').replace(/]$/, '}')}) do
	local g = Polestar.Guides.Get(id)
	out[i] = g and #g.steps or 0
end
return out`);
		assert.ok(r.ok, r.error);
		let g = null;
		mine.forEach((x, i) => { if (r.value[i] > 0 && (!g || r.value[i] < g.count)) g = { ...x, count: r.value[i] }; });
		assert.ok(g, 'a Leveling guide');
		await act(play.url, { type: 'level', level: g.lo || 1 });
		f = await act(play.url, { type: 'loadGuide', guide: g.id });
		let result;
		for (let n = 0; n < 300; n++) {
			f = await act(play.url, { type: 'fakeStep' });
			result = f.result.result;
			if (result !== 'advanced') break;
		}
		assert.equal(result, 'complete', `${g.id} (${g.count} steps): ${JSON.stringify(f.result)}`);
		// A guide that ends on a turn-in ends on its turn-in beat, not on the reward panel before it.
		assert.notEqual(f.result.kind, 'panel', `${g.id}: ${JSON.stringify(f.result)}`);
	});
});

test('XP fills the level bar of the level the player is at, however it was set', { skip, timeout: 120000 }, async (t) => {
	await withStarter(async (play, f, guides) => {
		const mine = guides.filter((x) => x.faction === f.state.player.faction && x.cat === 'Leveling');
		// On the step at the guide's start level (the first such step this character's class can look at); then the
		// level goes up with no XP state of its own, as the session's level action and simulate's level act leave
		// it: the bar (xpMax) stays the level-1 one.
		let found;
		for (const c of (await levelOnlySteps(play, mine)).filter((x) => x.level > 2)) {
			await act(play.url, { type: 'level', level: mine.find((x) => x.id === c.id).lo || 1 });
			await act(play.url, { type: 'loadGuide', guide: c.id });
			f = await act(play.url, { type: 'gotoStep', step: c.step });
			if (f.state.guide.id === c.id && f.state.guide.step === c.step) { found = c; break; }
		}
		if (!found) { t.skip('no step of only a level goal above level 2 without a map for this character'); return; }
		const { level } = found;
		const start = level - 1;
		assert.ok((await play.session.call(`stub.world.level = ${start}`)).ok);
		assert.equal(await world(play, 'stub.world.xpMax'), 400);
		const bar = (l) => world(play, `Polestar.Levels.LEVEL_XP[${l}]`);
		// Up to 8 beats over the last level: the first one is an eighth of its bar.
		let b = await act(play.url, { type: 'fakeBeat' });
		assert.equal(b.result.kind, 'xp', JSON.stringify(b.result));
		assert.equal(b.state.player.level, start, 'no early level-up');
		assert.ok(await world(play, 'stub.world.xp') < await bar(start));
		for (let n = 0; n < 8 && b.result.kind !== 'level'; n++) b = await act(play.url, { type: 'fakeBeat' });
		assert.equal(b.result.kind, 'level', JSON.stringify(b.result));
		assert.equal(b.state.player.level, level);
		const want = found.frac ? Math.ceil(found.frac * await bar(level)) : 0;
		// The cap has no bar of its own: the XP state keeps the last one's, with nothing in it.
		assert.deepEqual(await world(play, '{ stub.world.xp, stub.world.xpMax }'), [want, (await bar(level)) || (await bar(start))]);
	});
});

test('a step with nothing left to do that does not move on is stuck', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play) => {
		// Every goal reads done in the step's view while the engine keeps the step.
		const r = await play.session.call(`local E = Polestar.Engine
play.__realView = E.GetStepView
E.GetStepView = function(i)
	local v = play.__realView(i)
	if not v then return v end
	local goals = {}
	for gi, g in ipairs(v.goals) do
		local c = {}
		for k, x in pairs(g) do c[k] = x end
		c.status = "done"
		goals[gi] = c
	end
	local out = {}
	for k, x in pairs(v) do out[k] = x end
	out.goals = goals
	return out
end`);
		assert.ok(r.ok, r.error);
		try {
			const b = await act(play.url, { type: 'fakeBeat' });
			assert.equal(b.result.result, 'stuck', JSON.stringify(b.result));
		} finally {
			await play.session.call('Polestar.Engine.GetStepView = play.__realView; play.__realView = nil');
		}
	});
});

test('loading a guide closes the quest panel the fake player left open', { skip, timeout: 120000 }, async () => {
	await withStarter(async (play, f, guides) => {
		// Without auto-accept the detail panel stays open until the accept beat.
		await act(play.url, { type: 'set', path: 'behavior.autoAccept', value: false });
		await beatUntil(play, f, (x) => x.result.kind === 'panel' && x.result.step === x.state.guide.step && x.state.guide.goals[x.result.goal - 1].t === 'accept');
		assert.equal(await world(play, 'stub.world.frame and stub.world.frame.kind'), 'detail');
		const other = guides.find((x) => x.faction === f.state.player.faction && x.cat === 'Leveling' && x.id !== f.state.guide.id);
		await act(play.url, { type: 'loadGuide', guide: other.id });
		assert.equal(await world(play, 'stub.world.frame == nil'), true);
	});
});

test('a goal skipped before its quest is taken is played once the quest is in the log', { skip, timeout: 120000 }, async (t) => {
	await withStarter(async (play, f, guides) => {
		// Loch Modan's step 14 has its arrow on a collect goal before the goal that accepts its quest.
		const g = guides.find((x) => x.faction === f.state.player.faction && x.cat === 'Leveling' && /loch-modan/.test(x.id));
		if (!g) { t.skip('no Loch Modan guide in this data'); return; }
		await act(play.url, { type: 'level', level: g.lo || 1 });
		await act(play.url, { type: 'loadGuide', guide: g.id });
		// Played from the guide's start: a skip beat, then a beat on that goal, then the step moves on.
		let skippedAt = null;
		let replayed = false;
		for (let n = 0; n < 1500; n++) {
			const b = await act(play.url, { type: 'fakeBeat' });
			const r = b.result;
			assert.notEqual(r.result, 'stuck', JSON.stringify(r));
			assert.ok(['beat', 'advanced'].includes(r.result), JSON.stringify(r));
			if (r.kind === 'skip' && r.goal && !skippedAt) skippedAt = { step: r.step, goal: r.goal };
			else if (skippedAt && r.step === skippedAt.step && r.goal === skippedAt.goal && r.kind !== 'skip') replayed = true;
			if (replayed && b.state.guide.step !== skippedAt.step) return;
			if (skippedAt && !replayed && b.state.guide.step !== skippedAt.step) skippedAt = null; // that skip stood
		}
		assert.fail(`no skipped goal was played later in ${g.id}: ${JSON.stringify(skippedAt)}`);
	});
});
