-- What an item breaks into when it is disenchanted: an uncommon (green) or rare (blue) weapon or armour's tooltip
-- gets a block (qol.disenchantTooltip), "Disenchant (estimate)" with what the results are worth together on its
-- right, then a row per result, best first: its icon, its name in its quality's colour, its count range ("2–5x",
-- "1x") and its chance ("75%"), with that result's share of the worth on the right. The worth
-- is each result's price (Materials.Price: a search made through Polestar, Auctionator, Forever Profiteer or TSM)
-- times its chance and its middle count; a result with no price has nothing on its right, and the header's total
-- shows only when every result has one. With qol.disenchantHideDetails only the header stays. Armour gives mostly dust, weapons mostly essence, rare items a shard.
--
-- Who sees it (qol.disenchantWho): a character with Enchanting always; else "enchanting" never, "boe" (the default)
-- an item that can still go to an enchanter alt (not soulbound: QoL.DisenchantSoulbound), "always" every one.
-- Another quality or class, a shirt or tabard, or an item level no band covers: no block.
--
-- The table is the client's ItemDisenchantLoot (item class, quality and item
-- level band) with each band's loot from the server's templates: data/disenchant.json
-- is its source and a test keeps this copy equal to it.
--
--   QoL.DisenchantLoot(classID, quality, itemLevel) -> { { item, chance, min, max }, ... } | nil   -- best first
--   QoL.DisenchantLines(classID, quality, itemLevel, headerOnly?) -> { { left, right? }, ... } | nil   -- the block,
--       header first, without the check of who sees it; headerOnly: no row per result
--   QoL.DisenchantSoulbound(itemID, data?) -> true when only the character who has it can disenchant it
--   QoL.DisenchantShows(itemID, data?) -> true when this character sees the block (qol.disenchantWho)
--   QoL.DisenchantFor(itemID, link?, data?) -> lines | nil   -- the block for this character and settings
--
-- Client: C_Item.GetItemInfo's quality, item level and bindType (Compat.ItemBinding), C_Item.GetItemInfoInstant's
-- class, C_Item.GetItemIconByID, ITEM_QUALITY_COLORS (Compat.ItemQualityHex), the Enchanting skill line
-- (Compat.GetSkillRank), and the tooltip's data: its ItemBinding line (Enum.TooltipDataLineType.ItemBinding,
-- TooltipInfoSharedDocumentation.lua) reading ITEM_SOULBOUND on an item already bound.

local ADDON, ns = ...
local L = ns.L
local QoL = ns.QoL

local format = string.format

local ENCHANTING = 333
local DASH = "\226\128\147" -- an en dash

-- The English names, for a result the client has not cached yet.
local NAMES = {
	[10938] = "Lesser Magic Essence",
	[10939] = "Greater Magic Essence",
	[10940] = "Strange Dust",
	[10978] = "Small Glimmering Shard",
	[10998] = "Lesser Astral Essence",
	[11082] = "Greater Astral Essence",
	[11083] = "Soul Dust",
	[11084] = "Large Glimmering Shard",
	[11134] = "Lesser Mystic Essence",
	[11135] = "Greater Mystic Essence",
	[11137] = "Vision Dust",
	[11138] = "Small Glowing Shard",
	[11139] = "Large Glowing Shard",
	[11174] = "Lesser Nether Essence",
	[11175] = "Greater Nether Essence",
	[11176] = "Dream Dust",
	[11177] = "Small Radiant Shard",
	[11178] = "Large Radiant Shard",
	[14343] = "Small Brilliant Shard",
	[14344] = "Large Brilliant Shard",
	[16202] = "Lesser Eternal Essence",
	[16203] = "Greater Eternal Essence",
	[16204] = "Illusion Dust",
	[20725] = "Nexus Crystal",
	[22448] = "Small Prismatic Shard",
}

-- Class (2 weapon, 4 armour), quality (2 uncommon, 3 rare), item level from, to; the loot best first:
-- { item, chance in percent, fewest, most }.
local BANDS = {
	{ 2, 2, 5, 15, { {10938, 80, 1, 2}, {10940, 20, 1, 2} } },
	{ 2, 2, 16, 20, { {10939, 75, 1, 2}, {10940, 20, 2, 3}, {10978, 5, 1, 1} } },
	{ 2, 2, 21, 25, { {10998, 75, 1, 2}, {10940, 15, 4, 6}, {10978, 10, 1, 1} } },
	{ 2, 2, 26, 30, { {11082, 75, 1, 2}, {11083, 20, 1, 2}, {11084, 5, 1, 1} } },
	{ 2, 2, 31, 35, { {11134, 75, 1, 2}, {11083, 20, 2, 5}, {11138, 5, 1, 1} } },
	{ 2, 2, 36, 40, { {11135, 75, 1, 2}, {11137, 20, 1, 2}, {11139, 5, 1, 1} } },
	{ 2, 2, 41, 45, { {11174, 75, 1, 2}, {11137, 20, 2, 5}, {11177, 5, 1, 1} } },
	{ 2, 2, 46, 50, { {11175, 75, 1, 2}, {11176, 20, 1, 2}, {11178, 5, 1, 1} } },
	{ 2, 2, 51, 55, { {16202, 75, 1, 2}, {11176, 22, 2, 5}, {14343, 3, 1, 1} } },
	{ 2, 2, 56, 60, { {16203, 75, 1, 2}, {16204, 22, 1, 2}, {14344, 3, 1, 1} } },
	{ 2, 2, 61, 99, { {16203, 75, 2, 3}, {16204, 22, 2, 5}, {14344, 3, 1, 1} } },
	{ 2, 3, 5, 15, { {10978, 100, 1, 1} } },
	{ 2, 3, 16, 20, { {10978, 100, 1, 1} } },
	{ 2, 3, 21, 25, { {10978, 100, 1, 1} } },
	{ 2, 3, 26, 30, { {11084, 100, 1, 1} } },
	{ 2, 3, 31, 35, { {11138, 100, 1, 1} } },
	{ 2, 3, 36, 40, { {11139, 100, 1, 1} } },
	{ 2, 3, 41, 45, { {11177, 100, 1, 1} } },
	{ 2, 3, 46, 50, { {11178, 100, 1, 1} } },
	{ 2, 3, 51, 55, { {14343, 100, 1, 1} } },
	{ 2, 3, 56, 60, { {14344, 99.5, 1, 1}, {20725, 0.5, 1, 1} } },
	{ 2, 3, 61, 99, { {22448, 99.5, 1, 1}, {20725, 0.5, 1, 1} } },
	{ 4, 2, 5, 15, { {10940, 80, 1, 2}, {10938, 20, 1, 2} } },
	{ 4, 2, 16, 20, { {10940, 75, 2, 3}, {10939, 20, 1, 2}, {10978, 5, 1, 1} } },
	{ 4, 2, 21, 25, { {10940, 75, 4, 6}, {10998, 15, 1, 2}, {10978, 10, 1, 1} } },
	{ 4, 2, 26, 30, { {11083, 75, 1, 2}, {11082, 20, 1, 2}, {11084, 5, 1, 1} } },
	{ 4, 2, 31, 35, { {11083, 75, 2, 5}, {11134, 20, 1, 2}, {11138, 5, 1, 1} } },
	{ 4, 2, 36, 40, { {11137, 75, 1, 2}, {11135, 20, 1, 2}, {11139, 5, 1, 1} } },
	{ 4, 2, 41, 45, { {11137, 75, 2, 5}, {11174, 20, 1, 2}, {11177, 5, 1, 1} } },
	{ 4, 2, 46, 50, { {11176, 75, 1, 2}, {11175, 20, 1, 2}, {11178, 5, 1, 1} } },
	{ 4, 2, 51, 55, { {11176, 75, 2, 5}, {16202, 20, 1, 2}, {14343, 5, 1, 1} } },
	{ 4, 2, 56, 60, { {16204, 75, 1, 2}, {16203, 20, 1, 2}, {14344, 5, 1, 1} } },
	{ 4, 2, 61, 99, { {16204, 75, 2, 5}, {16203, 20, 2, 3}, {14344, 5, 1, 1} } },
	{ 4, 3, 5, 15, { {10978, 100, 1, 1} } },
	{ 4, 3, 16, 20, { {10978, 100, 1, 1} } },
	{ 4, 3, 21, 25, { {10978, 100, 1, 1} } },
	{ 4, 3, 26, 30, { {11084, 100, 1, 1} } },
	{ 4, 3, 31, 35, { {11138, 100, 1, 1} } },
	{ 4, 3, 36, 40, { {11139, 100, 1, 1} } },
	{ 4, 3, 41, 45, { {11177, 100, 1, 1} } },
	{ 4, 3, 46, 50, { {11178, 100, 1, 1} } },
	{ 4, 3, 51, 55, { {14343, 100, 1, 1} } },
	{ 4, 3, 56, 60, { {14344, 99.5, 1, 1}, {20725, 0.5, 1, 1} } },
	{ 4, 3, 61, 99, { {22448, 99.5, 1, 1}, {20725, 0.5, 1, 1} } },
}
QoL.DISENCHANT_BANDS, QoL.DISENCHANT_NAMES = BANDS, NAMES

function QoL.DisenchantLoot(classID, quality, itemLevel)
	if not (classID and quality and itemLevel) then return nil end
	for i = 1, #BANDS do
		local b = BANDS[i]
		if b[1] == classID and b[2] == quality and itemLevel >= b[3] and itemLevel <= b[4] then return b[5] end
	end
	return nil
end

-- The client's name for it (its language), else Polestar's name pack's, else the English one; an item the
-- client has not cached is asked for, so the next tooltip has it.
local function itemName(id)
	local C, N = ns.Compat, ns.Names
	local name = C and C.GetItemName(id)
	if not name then
		if C then C.RequestItem(id) end
		name = N and N.Item and N.Item(id)
	end
	return name or NAMES[id] or ("item:" .. id)
end

-- "2–5x", "1x".
local function countText(r)
	return (r[3] == r[4] and format("%d", r[3]) or (r[3] .. DASH .. r[4])) .. "x"
end

-- "75%", "0.5%".
local function chanceText(c)
	if c == math.floor(c) then return format("%d%%", c) end
	return format("%.1f%%", c)
end

-- A result's share of the worth in copper: its price, its chance, its middle count; nil without a price.
local function worth(r)
	local M = ns.Materials
	local each = M and M.Price and M.Price(r[1], 1)
	if type(each) ~= "number" then return nil end
	return math.floor(each * r[2] / 100 * (r[3] + r[4]) / 2 + 0.5)
end

-- "  <icon> <name in its quality's colour> 2–5x 75%".
local function rowText(r)
	local C = ns.Compat
	local icon = C and C.ItemIcon(r[1])
	local hex = C and C.ItemQualityHex(C.GetItemQuality(r[1]))
	local name = itemName(r[1])
	if hex then name = "|c" .. hex .. name .. "|r" end
	local text = "  " .. (icon and ("|T" .. icon .. ":0|t ") or "") .. name .. " " .. countText(r)
	return text .. " " .. chanceText(r[2])
end

function QoL.DisenchantLines(classID, quality, itemLevel, headerOnly)
	local loot = QoL.DisenchantLoot(classID, quality, itemLevel)
	if not loot then return nil end
	local lines, total = { { L["Disenchant (estimate)"] } }, 0
	for i = 1, #loot do
		local v = worth(loot[i])
		total = total and v and total + v or nil
		if not headerOnly then lines[i + 1] = { rowText(loot[i]), v and QoL.Money(v) or nil } end
	end
	if total then lines[1][2] = QoL.Money(total) end
	return lines
end

-- Shirts and tabards are armour (class 4) but cannot be disenchanted.
local NOT_DISENCHANTED = { INVTYPE_BODY = true, INVTYPE_TABARD = true }

-- An item's class (2 weapon, 4 armour) when Disenchant takes it by its kind, else nil; its quality and level are
-- for the caller. DisenchantBag.lua asks this too.
function QoL.DisenchantKind(itemID)
	local C = ns.Compat
	local classID, _, equipLoc = C.ItemKind(itemID)
	if classID ~= 2 and classID ~= 4 then return nil end
	if NOT_DISENCHANTED[equipLoc] then return nil end
	return classID
end

-- Bound to whoever has it: bind on pickup (bindType 1), or the tooltip's binding line reads Soulbound (a bind on
-- equip or use item already bound). data: the tooltip's data (Hooks.ItemLines), nil when the client gave none.
function QoL.DisenchantSoulbound(itemID, data)
	local C = ns.Compat
	if C.ItemBinding(itemID) == 1 then return true end
	local lines, bound = type(data) == "table" and data.lines, ITEM_SOULBOUND
	if type(lines) ~= "table" or type(bound) ~= "string" then return false end
	local T = Enum and Enum.TooltipDataLineType
	local kind = T and T.ItemBinding
	for _, l in ipairs(lines) do
		local text, t = type(l) == "table" and l.leftText, type(l) == "table" and l.type
		if text == bound and not C.IsSecret(text) and (kind == nil or (not C.IsSecret(t) and t == kind)) then return true end
	end
	return false
end

function QoL.DisenchantShows(itemID, data)
	local C = ns.Compat
	if C.GetSkillRank and C.GetSkillRank(ENCHANTING) then return true end
	local who = ns.Get("qol.disenchantWho")
	if who == "always" then return true end
	return who == "boe" and not QoL.DisenchantSoulbound(itemID, data)
end

function QoL.DisenchantFor(itemID, link, data)
	local C = ns.Compat
	if not (itemID and C) then return nil end
	local classID = QoL.DisenchantKind(itemID)
	if not classID then return nil end
	local quality = C.GetItemQuality(itemID)
	if quality ~= 2 and quality ~= 3 then return nil end
	if not QoL.DisenchantShows(itemID, data) then return nil end
	return QoL.DisenchantLines(classID, quality, C.ItemLevel(link or itemID), QoL.On("disenchantHideDetails"))
end

-- A palette colour as it reads on the game's tooltip, a dark ground in every look (Theme.TipColor: a light look's
-- ink lifted toward its paper), as Polestar's other tooltip lines take it.
local function color(name, r, g, b)
	local T = ns.Theme
	local cr, cg, cb
	if T and T.TipColor then cr, cg, cb = T.TipColor(name) end
	if cr then return cr, cg, cb end
	return r, g, b
end

-- Hooks (Core/Hooks.lua) owns the tooltips; a partial load without it has none.
local H = ns.Hooks
if H and H.ItemLines then
	H.ItemLines("disenchant", function(tooltip, link, itemID, data)
		if QoL.On and not QoL.On("disenchantTooltip") then return end
		local lines = QoL.DisenchantFor(itemID, link, data)
		if not lines then return end
		local r, g, b = color("textDim", 0.8, 0.8, 0.8)
		local wr, wg, wb = color("text", 1, 1, 1)
		for _, l in ipairs(lines) do H.AddLine(tooltip, l[1], l[2], r, g, b, wr, wg, wb) end
	end)
end
