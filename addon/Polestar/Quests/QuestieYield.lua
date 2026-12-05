-- Polestar.QuestieYield: where Polestar and Questie would show the same thing,
-- Polestar leaves it to Questie, but only while Questie's own switch for it is
-- on. A player who turned Questie's off gets Polestar's back. Each overlap has
-- its own setting (Integrations > Questie), on by default.
--
-- Questie's settings are only read (Questie.db.profile, its AceDB profile),
-- never written, and none of its frames are touched. Without Questie, or
-- before its profile exists, nothing yields.
--
-- Nameplate icons are not an overlap Polestar gives way on: the player picks
-- one addon's icons and turns the other's off.

local ADDON, ns = ...

local Y = {}
ns.QuestieYield = Y

local type = type

ns.RegisterDefaults("qol", {
	questieTooltips = true, -- no quest lines on mobs, items and objects while Questie's tooltips are on
	questieDropChance = true, -- no drop chance while Questie shows its drop rates
	questieNpcTooltips = true, -- no NPC quest lines while Questie shows the quests an NPC has
	questieMarkers = true, -- no map or minimap markers of a kind Questie draws there
	questiePartyChat = true, -- no party lines Questie already announces to the party
})

-- Overlap -> the Polestar setting, and the Questie profile fields that must all
-- be on (a function: its own test of the profile).
local function partyChannel(p)
	return not p.questieShutUp and (p.questAnnounceChannel == "party" or p.questAnnounceChannel == "both")
end

-- Questie adds no quest lines to tooltips while the group has more than 6
-- members (its own rule), so there is nothing for Polestar to leave to it.
local function smallGroup()
	return not (GetNumGroupMembers and GetNumGroupMembers() > 6)
end

local OVERLAPS = {
	tooltips = { "qol.questieTooltips", { "enableTooltips", smallGroup } },
	dropChance = { "qol.questieDropChance", { "enableTooltips", "enableTooltipDroprates", smallGroup } },
	npcTooltips = { "qol.questieNpcTooltips", { "enableTooltips", "showQuestsInNpcTooltip", smallGroup } },
	mapObjectives = { "qol.questieMarkers", { "enabled", "enableMapIcons", "enableObjectives" } },
	minimapObjectives = { "qol.questieMarkers", { "enabled", "enableMiniMapIcons", "enableObjectives" } },
	mapTurnIns = { "qol.questieMarkers", { "enabled", "enableMapIcons", "enableTurnins" } },
	minimapTurnIns = { "qol.questieMarkers", { "enabled", "enableMiniMapIcons", "enableTurnins" } },
	mapAvailable = { "qol.questieMarkers", { "enabled", "enableMapIcons", "enableAvailable", "showAvailableQuests" } },
	minimapAvailable = { "qol.questieMarkers", { "enabled", "enableMiniMapIcons", "enableAvailable", "showAvailableQuests" } },
	partyObjectives = { "qol.questiePartyChat", { "questAnnounceObjectives", partyChannel } },
	partyLoot = { "qol.questiePartyChat", { "questAnnounceItems", partyChannel } },
}
Y.OVERLAPS = OVERLAPS

-- Questie's profile table, or nil while Questie is not loaded (or not ready).
function Y.Profile()
	local q = _G.Questie
	local db = type(q) == "table" and q.db
	local p = type(db) == "table" and db.profile
	return type(p) == "table" and p or nil
end

-- Whether Questie's switches for overlap `what` are all on.
function Y.QuestieShows(what)
	local o = OVERLAPS[what]
	local p = o and Y.Profile()
	if not p then return false end
	local need = o[2]
	for i = 1, #need do
		local f = need[i]
		if type(f) == "function" then
			if not f(p) then return false end
		elseif not p[f] then
			return false
		end
	end
	return true
end

-- Whether Polestar leaves overlap `what` to Questie now: its setting is on and
-- Questie shows it.
function Y.Yields(what)
	local o = OVERLAPS[what]
	if not o or not ns.Get(o[1]) then return false end
	return Y.QuestieShows(what)
end

-- Whether Questie draws quest icons on nameplates too (the hint beside
-- Polestar's own nameplate icons).
function Y.QuestieNameplates()
	local p = Y.Profile()
	return p and p.enabled and p.nameplateEnabled and true or false
end
