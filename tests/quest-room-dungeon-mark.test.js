'use strict';
// The quest room's rows (UI/QuestRoom.lua) and the dungeon mark
// (Dungeons/Mark.lua): a dungeon's quest, or one needed before one, has a
// dungeon button on its row that opens that dungeon's page, and its tooltip
// says which dungeon. Against the real Core, Theme and UI and the fakes of
// tests/lua/stub_ui.lua; the Dungeons module is faked.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const FILES = ['Core/Core.xml', 'Theme/Theme.xml', 'UI/UI.xml'];

function run(script) {
	return runAddon({
		stubs: ['stub_world.lua', 'stub_ui.lua'],
		addons: [{ name: 'Polestar', files: FILES }],
		script: `uistub.install()
stub.login()
Polestar.Dungeons = {
	QuestMark = function(q) if q == 2 then return { key = "gnomeregan" } end end,
	MarkTooltip = function(q) if q == 2 then return "Part of the Gnomeregan quests" end end,
	Open = function(key) opened = key; return true end,
}
Polestar.RoutePlan = Polestar.RoutePlan or {}
Polestar.RoutePlan.OffRoute = function() return { { quest = 1, title = "Crawler Mucus" }, { quest = 2, title = "Gnogaine" } } end
Polestar.UI.ShowQuestRoom("offroute", "x")
local plain, dungeon = PolestarQuestRoom.rows[1], PolestarQuestRoom.rows[2]
${script}`,
	}).emitted[0];
}

test('a dungeon quest\'s row has a dungeon button that opens its page; another row has none', () => {
	const out = run(`dungeon.Dungeon:GetScript("OnClick")(dungeon.Dungeon)
emit({ plain = plain.Dungeon:IsShown(), shown = dungeon.Dungeon:IsShown(), abandon = dungeon.Abandon:IsShown(),
	opened = opened or false, tip = dungeon.Dungeon.psTip, narrower = dungeon.Title:GetWidth() < plain.Title:GetWidth() })`);
	assert.equal(out.plain, false, 'no button on a quest that is no dungeon\'s');
	assert.equal(out.shown, true);
	assert.equal(out.abandon, true, 'Abandon stays beside it');
	assert.equal(out.opened, 'gnomeregan', 'a click opens the dungeon\'s page');
	assert.equal(out.tip, 'Part of the Gnomeregan quests');
	assert.ok(out.narrower, 'the row\'s text stops short of the button');
});

test('a dungeon quest\'s row tooltip names the dungeon under its other lines', () => {
	const out = run(`dungeon:GetScript("OnEnter")(dungeon)
emit({ lines = GameTooltip.lines })`);
	assert.equal(out.lines.at(-1), 'Part of the Gnomeregan quests', out.lines.join(' / '));
});

test('a row\'s XP sits in its right column: left of the dungeon button, else of Abandon; rows stay two lines', () => {
	const out = run(`Polestar.RoutePlan.Worth = function(q) return "good", "Good XP: worth keeping", q * 1000 end
Polestar.UI.ShowQuestRoom("offroute", "x")
local function at(r) local p, rel = r.XP:GetPoint(1); return p .. ":" .. (rel == r.Dungeon and "dungeon" or rel == r.Abandon and "abandon" or "row") end
emit({ plainAt = at(plain), dungeonAt = at(dungeon), xp = dungeon.XP:GetText(), shown = dungeon.XP:IsShown(),
	h = dungeon:GetHeight(), why = dungeon.Why:GetText(),
	clear = dungeon.Title:GetWidth() + dungeon.XP:GetWidth() + 8 + dungeon.Dungeon:GetWidth() + 6 + dungeon.Abandon:GetWidth() + 8 <= dungeon:GetWidth() + 0.5 })`);
	assert.equal(out.dungeonAt, 'RIGHT:dungeon', 'by the dungeon mark');
	assert.equal(out.plainAt, 'RIGHT:abandon', 'by Abandon without a mark');
	assert.equal(out.xp, '2,000 XP');
	assert.ok(out.shown);
	assert.equal(out.h, 36, 'title and reason only');
	assert.equal(out.why, 'Good XP: worth keeping');
	assert.ok(out.clear, 'title, XP, mark and Abandon never overlap');
});

test('a row whose quest XP is unknown shows none', () => {
	const out = run(`emit({ shown = plain.XP:IsShown() })`);
	assert.equal(out.shown, false);
});

test('a row reused for the finished quests shows no XP column: Guide me takes the right edge, the mark left of it', () => {
	const out = run(`Polestar.RoutePlan.Worth = function(q) return "good", "Good XP: worth keeping", q * 1000 end
Polestar.UI.ShowQuestRoom("offroute", "x")
local had = dungeon.XP:IsShown()
Polestar.RoutePlan.Carried = function() return { { quest = 1, title = "Crawler Mucus", xp = 1000 }, { quest = 2, title = "Gnogaine", xp = 2000 } }, 0 end
Polestar.RoutePlan.Ender = function() return { name = "Nessa Shadowsong", zone = "Teldrassil" } end
Polestar.UI.ShowQuestRoom("carried")
local _, guideRel = dungeon.GuideMe:GetPoint(1)
local _, markRel = dungeon.Dungeon:GetPoint(1)
emit({ had = had, xp = dungeon.XP:IsShown(), guide = dungeon.GuideMe:IsShown(), edge = guideRel == dungeon,
	mark = markRel == dungeon.GuideMe, why = dungeon.Why:GetText(),
	clear = dungeon.Title:GetWidth() + 8 + dungeon.GuideMe:GetWidth() + 6 + dungeon.Dungeon:GetWidth() <= dungeon:GetWidth() + 0.5 })`);
	assert.equal(out.had, true, 'the Not part of your route row had its XP');
	assert.equal(out.xp, false, 'the finished list says its XP on the second line, not in a column');
	assert.equal(out.guide, true);
	assert.equal(out.edge, true, 'Guide me at the right edge');
	assert.equal(out.mark, true, 'the dungeon mark left of Guide me');
	assert.equal(out.why, 'Nessa Shadowsong, Teldrassil  \u00b7  2,000 XP');
	assert.ok(out.clear, 'the text ends before Guide me and the mark');
});
