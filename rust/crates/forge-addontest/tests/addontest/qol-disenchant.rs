//! An uncommon or rare weapon or armour's tooltip shows what disenchanting it gives (QoL/Disenchant.lua,
//! docs/ARCHITECTURE.md "Disenchanting result on the tooltip"): "Disenchant (estimate)", then each result with its
//! count range and chance. A character with Enchanting always sees it; with qol.disenchantWho "enchanting" nobody
//! else does. Nothing for a grey, white or epic item, for a trade good, or for an item level the table has no band
//! for. The Lua table is the same as data/disenchant.json.

use forge_addontest::run::addons_dir;
use forge_addontest::{emitted, Addon, RunAddon};
use serde_json::{json, Value};

// The items: id -> class, quality, item level. The dusts and essences the lines name carry the client's own
// names (a German one for Strange Dust); the others are not cached, so the English fallback shows.
const ITEMS: &str = r#"
local w = stub.world
local function item(id, name, class, quality, ilvl, equipLoc) w.itemInfo[id] = { name = name, classID = class, quality = quality, ilvl = ilvl, subclassID = 0, equipLoc = equipLoc } end
item(9001, "Test Green Vest", 4, 2, 12)
item(9002, "Test Green Sword", 2, 2, 12)
item(9003, "Test Blue Helm", 4, 3, 27)
item(9004, "Test Grey Cap", 4, 0, 12)
item(9005, "Test White Shirt", 4, 1, 12)
item(9006, "Test Epic Blade", 2, 4, 45)
item(9007, "Test Green Gem", 3, 2, 12)
item(9008, "Test Green Cloak", 4, 2, 90)
item(9009, "Test Green Wand", 2, 2, 3)
item(9010, "Test Green Greaves", 4, 2, 23)
item(9011, "Test Green Hammer", 2, 2, 53)
item(9012, "Test Blue Dagger", 2, 3, 14)
item(9013, "Test Green Shirt", 4, 2, 20, "INVTYPE_BODY")
item(9014, "Test Blue Tabard", 4, 3, 30, "INVTYPE_TABARD")
item(10940, "Seltsamer Staub", 7, 1, 1)
"#;

const SCRIPT: &str = r#"
local P, QoL = Polestar, Polestar.QoL
-- The block: its header and every line after it.
local function lines(id)
	GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	GameTooltip:ClearLines()
	P.Hooks.OnItemTooltip(GameTooltip, { id = id })
	local out, on = {}, false
	for _, l in ipairs(GameTooltip.lines) do
		if l:find("Disenchant (estimate)", 1, true) then on = true end
		if on then out[#out + 1] = l end
	end
	return table.concat(out, "\n")
end
local ids = { 9001, 9002, 9003, 9004, 9005, 9006, 9007, 9008, 9009, 9010, 9011, 9012, 9013, 9014 }
local function all()
	local out = {}
	for _, id in ipairs(ids) do out[tostring(id)] = lines(id) end
	return out
end
P.Set("qol.disenchantWho", "enchanting")
local seen = { without = all() }
stub.world.learnSkill(333, "Enchanting", 1, 75)
seen.with = all()
-- The Lua copy of the table, for the file's check.
seen.bands, seen.names = QoL.DISENCHANT_BANDS, QoL.DISENCHANT_NAMES
emit(seen)
"#;

// A whole chance reads as an integer, as Lua emits it.
fn num(f: f64) -> Value {
	if f.fract() == 0.0 {
		json!(f as i64)
	} else {
		json!(f)
	}
}

fn run() -> Value {
	emitted(&RunAddon { stubs: vec!["stub_world.lua"], before: ITEMS.into(), addons: vec![Addon::name("Polestar")], login: true, script: SCRIPT.into(), ..Default::default() }).remove(0)
}

#[test]
fn an_enchanter_sees_what_a_green_or_blue_weapon_or_armour_disenchants_into_and_nobody_else_does() {
	let out = run();
	// Without Enchanting, on "Only with Enchanting": nothing, whatever the item.
	for (id, l) in out["without"].as_object().unwrap() {
		assert_eq!(l, "", "item {id}: no block without Enchanting");
	}
	let with = &out["with"];
	// Green armour: mostly dust (Strange Dust under the client's own name, with its icon), the essence as the other
	// result.
	assert_eq!(with["9001"], "Disenchant (estimate)\n  |T134400:0|t Seltsamer Staub 1\u{2013}2x 80%\n  Lesser Magic Essence 1\u{2013}2x 20%");
	// A green weapon: mostly essence.
	assert_eq!(with["9002"], "Disenchant (estimate)\n  Lesser Magic Essence 1\u{2013}2x 80%\n  |T134400:0|t Seltsamer Staub 1\u{2013}2x 20%");
	// A blue: a shard.
	assert_eq!(with["9003"], "Disenchant (estimate)\n  Large Glimmering Shard 1x 100%");
	// A blue below the rare bands the server has: the inferred shard.
	assert_eq!(with["9012"], "Disenchant (estimate)\n  Small Glimmering Shard 1x 100%");
	// Bands of three results, the shard the least likely.
	assert_eq!(with["9010"], "Disenchant (estimate)\n  |T134400:0|t Seltsamer Staub 4\u{2013}6x 75%\n  Lesser Astral Essence 1\u{2013}2x 15%\n  Small Glimmering Shard 1x 10%");
	assert_eq!(with["9011"], "Disenchant (estimate)\n  Lesser Eternal Essence 1\u{2013}2x 75%\n  Dream Dust 2\u{2013}5x 22%\n  Small Brilliant Shard 1x 3%");
	// Nothing: grey, white and epic items, a gem, an item level past the bands (3 is below the first band), and a
	// green shirt and a blue tabard, armour that Disenchant does not take (#5935).
	for id in ["9004", "9005", "9006", "9007", "9009", "9013", "9014"] {
		assert_eq!(with[id], "", "item {id}: nothing to say");
	}
	assert_eq!(with["9008"], "Disenchant (estimate)\n  Illusion Dust 2\u{2013}5x 75%\n  Greater Eternal Essence 2\u{2013}3x 20%\n  Large Brilliant Shard 1x 5%", "the top band");
}

// The Lua table in QoL/Disenchant.lua is the table in data/disenchant.json, band for band.
#[test]
fn the_addon_s_disenchant_table_is_the_json_file_s() {
	let out = run();
	let file: Value = serde_json::from_slice(&std::fs::read(addons_dir().parent().unwrap().join("data/disenchant.json")).unwrap()).unwrap();
	let rows: Vec<Value> = file["bands"]
		.as_array()
		.unwrap()
		.iter()
		.map(|b| {
			let loot: Vec<Value> = b["loot"].as_array().unwrap().iter().map(|l| json!([l["item"], num(l["chance"].as_f64().unwrap()), l["min"], l["max"]])).collect();
			json!([b["class"], b["quality"], b["ilvl"][0], b["ilvl"][1], loot])
		})
		.collect();
	assert_eq!(out["bands"], json!(rows), "the bands");
	assert_eq!(out["names"], file["names"], "the English names");
	// Every band's loot is best first, and every item in it has a name.
	for b in file["bands"].as_array().unwrap() {
		let chances: Vec<f64> = b["loot"].as_array().unwrap().iter().map(|l| l["chance"].as_f64().unwrap()).collect();
		assert!(chances.windows(2).all(|w| w[0] >= w[1]), "best first: {b}");
		for l in b["loot"].as_array().unwrap() {
			assert!(file["names"].get(l["item"].to_string()).is_some(), "a name for item {}", l["item"]);
		}
	}
}

// The line is on the game's tooltip, a dark ground in every look: it takes Theme.TipColor("textDim") (Vellum's dim
// ink lifted until it reads there), as Polestar's other tooltip lines do, not the look's own textDim.
#[test]
fn the_disenchant_line_reads_on_the_game_s_tooltip_in_a_light_look() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		before: ITEMS.into(),
		addons: vec![Addon::name("Polestar"), Addon::files("Polestar_Skins", &["Skins/Vellum/Vellum.lua"])],
		login: true,
		script: r#"
local P, T = Polestar, Polestar.Theme
stub.world.learnSkill(333, "Enchanting", 1, 75)
P.Set("ui.skin", "vellum")
stub.advance(0.3)
local seen, add = {}, GameTooltip.AddLine
GameTooltip.AddLine = function(self, text, r, g, b, ...)
	if tostring(text):find("Disenchant (estimate)", 1, true) then seen[#seen + 1] = { r, g, b } end
	return add(self, text, r, g, b, ...)
end
GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
GameTooltip:ClearLines()
P.Hooks.OnItemTooltip(GameTooltip, { id = 9001 })
local tr, tg, tb = T.TipColor("textDim")
local cr, cg, cb = T.Color("textDim")
emit({ seen = seen, tip = { tr, tg, tb }, own = { cr, cg, cb } })
"#
		.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out["seen"].as_array().map(Vec::len), Some(1), "one disenchant header: {out}");
	assert_eq!(out["seen"][0], out["tip"], "the tooltip's lifted ink: {out}");
	assert_ne!(out["tip"], out["own"], "Vellum's own dim ink, which would not read there: {out}");
}

#[test]
fn turning_off_disenchant_tooltip_hides_the_block() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		before: ITEMS.into(),
		addons: vec![Addon::name("Polestar")],
		login: true,
		script: r#"
local P = Polestar
stub.world.learnSkill(333, "Enchanting", 1, 75)
local function line()
	GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
	GameTooltip:ClearLines()
	P.Hooks.OnItemTooltip(GameTooltip, { id = 9001 })
	for _, l in ipairs(GameTooltip.lines) do
		if l:find("Disenchant (estimate)", 1, true) then return l end
	end
	return ""
end
local on = line()
P.Set("qol.disenchantTooltip", false)
local off = line()
P.Set("qol.disenchantTooltip", true)
local back = line()
emit({ default = P.GetDefault("qol.disenchantTooltip"), on = on, off = off, back = back })
"#
		.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out["default"], true);
	assert_eq!(out["on"], "Disenchant (estimate)");
	assert_eq!(out["off"], "", "hidden when qol.disenchantTooltip is off");
	assert_eq!(out["back"], out["on"], "restored when turned back on");
}
