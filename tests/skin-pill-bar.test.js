'use strict';
// Super compact's Pill bar (ui.minimalPill, UI/GuideFramePill.lua) in every skin: the goal is a pill on its own
// ground, rim and accent. A skin's live-goal dress (the band and edge bar its guideRow hook draws for the current
// goal, Celestial's gold pillar among them) would square it off, so the pill is never "current" to the skin
// (GF.PaintRow's info.pill). The skin list is read from the registry at run time, so a new skin is covered. The
// non-pill bar keeps the skin's dress.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

const SCRIPT = `
local w = stub.world
w.addMap(1429, { name = "Elwynn Forest", c = 0, left = 1500, right = -1500, top = 500, bottom = -1500 })
w.setLevel(5)
w.setZone("Elwynn Forest", "")
w.moveTo(1429, 47.6, 70.0)
w.onQuest(33, { 8 }, "Wolves Across the Border")
Polestar.RegisterPack({ addon = "Polestar_Test", id = "test", format = 1, title = "Test", author = "Test", version = "1", license = "MIT" })
Polestar.RegisterGuide({ id = "test/here", pack = "test", title = "Here", minLevel = 1, maxLevel = 10, steps = {
	{ title = "Wolves", goals = { { t = "kill", target = "Young Wolf", npc = 299, count = 8, quest = 33, oi = 1, map = 1429, x = 60, y = 60 } } },
} })
Polestar.CharState().welcomeSeen = 1
stub.login()
Polestar.Engine.SetGuide("test/here")
stub.fire("QUEST_LOG_UPDATE")
stub.advance(0.6)
Polestar.Set("ui.shown", true)
local Theme, GF = Polestar.Theme, Polestar.UI.GuideFrame
Theme._testShowHidden = true
Theme.LoadInstalledSkins()
local function own(f)
	local keep = {}
	for k, v in pairs(f) do if type(v) == "table" and v.GetObjectType then keep[v] = true end end
	local p = rawget(f, "psPill")
	if p then for _, s in pairs({ p.rim, p.ground }) do
		for _, t in pairs(s.c) do keep[t] = true end
		for _, k in ipairs({ "top", "bottom", "mid" }) do keep[s[k]] = true end
	end end
	return keep
end
-- Shown textures on f that Polestar did not put there itself.
local function chrome(f)
	local keep, out = own(f), {}
	for _, t in ipairs({ f:GetRegions() }) do
		if t.GetObjectType and t:GetObjectType() == "Texture" and t:IsShown() and not keep[t] then
			out[#out + 1] = (t:GetTexture() or "?") .. "@" .. tostring(t:GetDrawLayer())
		end
	end
	return out
end
local function look(id, style, pill)
	Polestar.Set("ui.minimal", false)
	Polestar.Set("ui.minimalPill", false)
	Polestar.Set("ui.style", "standard")
	Polestar.Set("ui.skin", id)
	stub.advance(0.5)
	Polestar.Set("ui.style", style)
	Polestar.Set("ui.minimal", true)
	Polestar.Set("ui.minimalPill", pill)
	GF.Layout(); stub.advance(1)
	local r = GF.rows[1]
	local p = rawget(r, "psPill")
	return { id = id, style = style, shown = r:IsShown(), ground = p and p.ground.top:IsShown() or false, rim = p and p.rim.top:IsShown() or false,
		round = p and p.ground.c.TOPLEFT:GetTexture() ~= p.ground.top:GetTexture() or false, chrome = chrome(r) }
end
local res = { skins = {}, cases = {} }
for _, id in ipairs(Theme.SKIN_ORDER) do
	res.skins[#res.skins + 1] = id
	for _, style in ipairs({ "standard", "transparent" }) do res.cases[#res.cases + 1] = look(id, style, true) end
end
res.slim = look("celestial", "standard", false)
emit(res)
`;

// (An empty Lua table comes through as an object.)
const list = (x) => (Array.isArray(x) ? x : []);

test('the Pill bar keeps its pill shape and its own ground in every skin, with no skin chrome on the goal', () => {
	const out = runAddon({ stubs: ['stub_world.lua'], addons: ['Polestar', 'Polestar_Skins'], script: SCRIPT }).emitted.at(-1);
	assert.ok(out.skins.length >= 20, `the registry lists the skins (${out.skins.length})`);
	const base = { standard: out.cases.find((c) => c.id === 'polestar' && c.style === 'standard'), transparent: out.cases.find((c) => c.id === 'polestar' && c.style === 'transparent') };
	const broken = [];
	for (const c of out.cases) {
		const own = list(base[c.style].chrome).length;
		// Standard: the pill's ground and rim, rounded. Transparent draws no ground in any look (the goal is outlined text).
		const shape = c.style === 'standard' ? c.shown && c.ground && c.rim && c.round : c.shown && !c.ground && !c.rim;
		const dress = list(c.chrome).length - own;
		if (!shape || dress !== 0) broken.push(`${c.id}/${c.style}: ${shape ? '' : 'pill shape lost; '}${dress !== 0 ? `${dress} skin textures on the goal (${list(c.chrome).slice(own).join(', ')})` : ''}`);
	}
	assert.deepEqual(broken, [], 'every skin, both styles');
	assert.ok(list(out.slim.chrome).length > list(base.standard.chrome).length, "off the Pill bar the skin's own live-goal dress stays (Celestial)");
});
