'use strict';
// The disenchant block on gear tooltips (QoL/Disenchant.lua): "Disenchant (estimate)" with the worth of the results
// on its right, a row per result with its icon, its name in its quality's colour, its count and its chance
// (hidden by qol.disenchantHideDetails), and who sees it (qol.disenchantWho): a character with Enchanting always; without it never,
// items not soulbound yet, or every item. qol.disenchantTooltip turns it all off.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

// Greens of item level 12 (the 5-15 armour band: 80% 1-2 Strange Dust, 20% 1-2 Lesser Magic Essence), a blue of 57
// (99.5% Large Brilliant Shard, 0.5% Nexus Crystal), the dust and the essence cached with their quality, the client's
// quality colours and its "Soulbound".
const BEFORE = `
ITEM_SOULBOUND = "Soulbound"
ITEM_QUALITY_COLORS = { [1] = { r = 1, g = 1, b = 1 }, [2] = { r = 0, g = 1, b = 0 }, [3] = { r = 0, g = 0, b = 1 } }
local w = stub.world
local function item(id, name, class, quality, ilvl, bind, icon)
	w.itemInfo[id] = { name = name, classID = class, quality = quality, ilvl = ilvl, subclassID = 0, bind = bind, icon = icon }
end
item(9001, "Test Green Vest", 4, 2, 12, 2)
item(9002, "Test Green Belt", 4, 2, 12, 1)
item(9003, "Test Blue Helm", 4, 3, 57, 2)
item(10940, "Strange Dust", 7, 1, 1, 0, 132857)
item(10938, "Lesser Magic Essence", 7, 2, 1, 0, 134294)
`;

const SCRIPT = `
local P, QoL, w = Polestar, Polestar.QoL, stub.world
Enum.TooltipDataLineType.ItemBinding = 20
local BOUND = { lines = { { type = 20, leftText = "Soulbound" } } }
local function block(id, data)
	GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	GameTooltip:ClearLines()
	local d = { id = id }
	for k, v in pairs(data or {}) do d[k] = v end
	P.Hooks.OnItemTooltip(GameTooltip, d)
	local out, on = {}, false
	for _, l in ipairs(GameTooltip.lines) do
		if l:find("Disenchant (estimate)", 1, true) then on = true end
		if on then out[#out + 1] = l end
	end
	return out
end
local function enchanter(yes)
	if yes then w.learnSkill(333, "Enchanting", 1, 75) else w.skills[333] = nil end
end
`;

function run(body) {
	return runAddon({ stubs: ['stub_world.lua'], before: BEFORE, addons: [{ name: 'Polestar' }], login: true,
		script: SCRIPT + body }).emitted;
}

const DUST = '  |T132857:0|t |cffffffffStrange Dust|r 1\u20132x';
const ESSENCE = '  |T134294:0|t |cff00ff00Lesser Magic Essence|r 1\u20132x';

test('an enchanter sees the block: a header, then each result with its count and chance; off, nothing', () => {
	const [on, hidden, off, defaults] = run(`
enchanter(true)
emit(block(9001))
P.Set("qol.disenchantHideDetails", true)
emit(block(9001))
P.Set("qol.disenchantHideDetails", false)
P.Set("qol.disenchantTooltip", false)
emit(#block(9001))
P.Set("qol.disenchantTooltip", true)
emit({ tooltip = P.GetDefault("qol.disenchantTooltip"), hide = P.GetDefault("qol.disenchantHideDetails"), who = P.GetDefault("qol.disenchantWho") })
`);
	assert.deepEqual(on, ['Disenchant (estimate)', `${DUST} 80%`, `${ESSENCE} 20%`]);
	assert.deepEqual(hidden, ['Disenchant (estimate)'], 'Hide details: the header alone, no result rows');
	assert.equal(off, 0, 'qol.disenchantTooltip off: no block');
	assert.deepEqual(defaults, { tooltip: true, hide: false, who: 'boe' });
});

test('a chance under one percent keeps its decimal; a result the client has no icon or quality for reads plain', () => {
	const [blue] = run(`
enchanter(true)
emit(block(9003))
`);
	assert.deepEqual(blue, ['Disenchant (estimate)', '  Large Brilliant Shard 1x 99.5%', '  Nexus Crystal 1x 0.5%']);
});

test('without Enchanting, the choice says which items show: never, not soulbound yet, or every one', () => {
	const [out] = run(`
enchanter(false)
local out = {}
for _, who in ipairs({ "enchanting", "boe", "always" }) do
	P.Set("qol.disenchantWho", who)
	out[who] = { boe = #block(9001) > 0, bound = #block(9001, BOUND) > 0, bop = #block(9002) > 0 }
end
enchanter(true)
for _, who in ipairs({ "enchanting", "boe", "always" }) do
	P.Set("qol.disenchantWho", who)
	out[who .. "+enchanting"] = { boe = #block(9001) > 0, bound = #block(9001, BOUND) > 0, bop = #block(9002) > 0 }
end
emit(out)
`);
	assert.deepEqual(out.enchanting, { boe: false, bound: false, bop: false }, 'only with Enchanting');
	assert.deepEqual(out.boe, { boe: true, bound: false, bop: false }, 'an unbound BoE item only: a bound one or a BoP one stays with this character');
	assert.deepEqual(out.always, { boe: true, bound: true, bop: true }, 'always');
	for (const who of ['enchanting', 'boe', 'always']) {
		assert.deepEqual(out[`${who}+enchanting`], { boe: true, bound: true, bop: true }, `${who}: an enchanter sees every one`);
	}
});

test('with a price source, each row shows its share and the header the total; a result without a price leaves the total out', () => {
	const [all, part] = run(`
enchanter(true)
local prices = { [10940] = 100, [10938] = 1000 }
P.Materials.Price = function(item, count) return prices[item] and prices[item] * (count or 1) or nil end
local function money(lines)
	local out = {}
	for i, l in ipairs(lines) do out[i] = l:match(" | (.*)$") or false end
	return out
end
emit({ got = money(block(9001)), want = { QoL.Money(420), QoL.Money(120), QoL.Money(300) } })
prices[10938] = nil
emit({ got = money(block(9001)), want = { false, QoL.Money(120), false } })
`);
	// 80% x 1.5 dust x 100c = 120c; 20% x 1.5 essences x 1000c = 300c; together 420c.
	assert.deepEqual(all.got, all.want);
	assert.deepEqual(part.got, part.want);
});

test('Hide details keeps the total on the header and drops every row', () => {
	const [out] = run(`
enchanter(true)
P.Materials.Price = function(item, count) return ({ [10940] = 100, [10938] = 1000 })[item] * (count or 1) end
P.Set("qol.disenchantHideDetails", true)
emit({ got = block(9001), want = "Disenchant (estimate) | " .. QoL.Money(420) })
`);
	assert.equal(out.got.length, 1);
	assert.equal(out.got[0].replace(/ \| /, ' | '), out.want);
});
