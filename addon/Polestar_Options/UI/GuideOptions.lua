-- The guide window's modules' rows (docs/ARCHITECTURE.md, "Options
-- registry"): the Gamepad page (UI/GamepadGuide.lua: button names, window
-- navigation, hints, and a binding row per action), the journey's steps
-- (UI/JourneyPanel.lua) and the Questie section: what Polestar leaves to Questie
-- (Quests/QuestieYield.lua) and Questie's planned turn-ins (UI/QuestieTurnIns.lua).
-- Part of the settings' addon: none of it is in memory before the settings
-- open.

local ns = Polestar
local L = ns.L

if not ns.RegisterOptions then return end

local function register(spec)
	local ok, err = ns.RegisterOptions(spec)
	if not ok and geterrorhandler then geterrorhandler()(err) end
end

-- The Gamepad page; its binding rows are drawn by G.BindingRow.
local G = ns.Gamepad
if G and G.BindingRow then
	local PAGE, NAV, KEYS = L["Gamepad"], L["Navigation"], L["Key bindings"]
	local ORDER = 75
	register({
		page = PAGE, key = "gamepad", icon = "gamepad", order = ORDER,
		subtitle = L["Play Polestar with a gamepad: its windows, its buttons and your bindings. The bindings take keys too."],
		tab = NAV, section = L["Your gamepad"],
		controls = {
			{ kind = "dropdown", key = "gamepad.glyphs", label = L["Button names"],
				help = L["The names and shapes Polestar shows for your gamepad's buttons. Automatic reads them off the gamepad."],
				choices = {
					{ value = "auto", label = L["Automatic"] },
					{ value = "xbox", label = L["Xbox (A, B, X, Y)"] },
					{ value = "playstation", label = L["PlayStation (shapes)"] },
				} },
			{ kind = "toggle", key = "gamepad.navigate", label = L["Navigate Polestar's windows"], search = "controller, gamepad, steam deck, console, joystick",
				help = L["While a Polestar window is open, the D-pad moves through it, A selects, B closes, LB and RB change tabs, Y restores a default. Out of combat; the game gets every button back when the window closes."] },
			{ kind = "toggle", key = "gamepad.hints", label = L["Button hints"],
				help = L["A bar under the window says what each button does, and B sits on the close button."] },
			{ kind = "toggle", key = "gamepad.withMouse", label = L["Use with the keyboard and mouse"],
				help = L["Off, Polestar uses the gamepad only with the game's gamepad interface (Options, Gamepad, Enable Gamepad UI). On, also with the keyboard and mouse interface, while the gamepad is turned on in the game's options and plugged in."] },
			-- Slash commands are off with the gamepad interface (Core/Init.lua): this box runs them (UI/CommandBox.lua).
			{ kind = "button", icon = "chevron-right", button = L["Open"], label = L["Run a command"],
				search = "command, commands, slash, slash commands, chat, chat box, type, typing, keyboard, /polestar, /ps, /way, controller, console",
				help = L["With the game's gamepad interface on, slash commands are off: the game blocks gamepad actions after any addon command typed in chat. This box runs the same commands, such as next, options or way 52 40, without the chat. It also opens from the minimap button's menu."],
				onClick = function() ns.Fire("SHOW_COMMAND_BOX") end },
		},
	})

	local SECTIONS = { guide = L["The guide"], windows = L["Windows"], buttons = L["Quest buttons"] }
	local HELP = {
		POLESTAR_FOCUS = L["The guide window holds the gamepad until B: the D-pad picks a line, A points the arrow there or uses the item, X shows its details, LB and RB change steps, Y minimizes the window. A window that opened by itself, such as a route choice, waits for this button before it takes the gamepad."],
		["CLICK PolestarStepButton:LeftButton"] = L["Step action: NPC, quest item, mob or Hearthstone"],
		["CLICK PolestarTravelButton:LeftButton"] = L["Use the route's Hearthstone or teleport"],
	}
	for _, a in ipairs(G.ACTIONS) do
		register({
			page = PAGE, key = "gamepad", icon = "gamepad", order = ORDER, tab = KEYS, section = SECTIONS[a.section],
			controls = { { kind = "binding", action = a.action, label = a.label, help = HELP[a.action] } },
		})
	end
end

-- The journey's steps in the guide window (Guide > Arrow & routes > Routes),
-- with Polestar's own Nav loaded (its Nav.HandoffOption; a stand-in Nav
-- table has no rows to offer).
local Nav, UI = ns.Nav, ns.UI
if Nav and Nav.HandoffOption and UI and UI.JourneyPanel then
	register({
		page = L["Guide"], tab = L["Arrow & routes"], section = L["Routes"],
		controls = {
			Nav.HandoffOption({ kind = "toggle", key = "nav.journeySteps", label = L["Show the journey"],
				search = "journey, route steps, travel, legs, flights, boats",
				help = L["The route's steps in the guide window with a time for each, counting down: walks, lifts, boats and flights. Click the current step to skip it."] }),
		},
	})
end

-- Integrations > Questie, there only while Questie is installed. Where both
-- addons would show the same thing, Polestar leaves it to Questie while
-- Questie's own switch for it is on (Quests/QuestieYield.lua); Questie's
-- settings are read, never written.
do
	local function questie() return ns.Compat.AddOnPresent("Questie") end
	local controls = {
		{ kind = "toggle", key = "qol.questieTooltips", label = L["Leave quest tooltips to Questie"],
			help = L["While Questie's tooltips are on, Polestar adds no quest lines of its own to mobs, items and objects. Turn Questie's off and Polestar's come back."],
			search = "questie, tooltip, duplicate, twice", needs = questie },
		{ kind = "toggle", key = "qol.questieDropChance", label = L["Leave drop chances to Questie"],
			help = L["While Questie shows drop rates on its tooltips, Polestar's quest lines leave out their drop chance."],
			search = "questie, drop chance, drop rate, duplicate", needs = questie },
		{ kind = "toggle", key = "qol.questieNpcTooltips", label = L["Leave NPC quests to Questie"],
			help = L["While Questie lists an NPC's quests on its tooltip, Polestar leaves out the quests an NPC gives and takes."],
			search = "questie, npc, quest giver, turn in, duplicate", needs = questie },
		{ kind = "toggle", key = "qol.questieMarkers", label = L["Leave map markers to Questie"],
			help = L["Polestar draws no objective, turn-in or available quest markers of a kind Questie already draws on that map or the minimap. Each follows Questie's own switch."],
			search = "questie, map, minimap, markers, icons, objectives, duplicate", needs = questie },
		{ kind = "toggle", key = "qol.questiePartyChat", label = L["Leave party chat to Questie"],
			help = L["While Questie announces objectives or looted quest items to your party, Polestar does not say them again. Polestar still says when a quest is ready to turn in."],
			search = "questie, party, chat, announce, duplicate", needs = questie },
		{ kind = "toggle", key = "qol.nameplateIcons", ref = true, label = L["Polestar's nameplate icons"],
			help = L["Polestar marks the mobs your quests need on their nameplates. Questie can draw its own: turn off Questie's nameplate icons in its options so each mob shows one."],
			needs = questie },
		-- Questing > Quests > Quest tooltips links here (that tab holds 22 settings at most).
		{ kind = "toggle", key = "qol.questTooltipsQuestie", label = L["Replace Questie's quest lines"],
			disabled = function() return not ns.Get("qol.questDB") or not ns.Get("qol.questTooltips") end,
			search = "questie, duplicate, twice, double, hide questie",
			needs = questie,
			help = L["On mobs, items and objects, leave out Questie's lines for the quests these tooltips name, so each quest shows once. Questie's other lines stay, and in a group all of them do: they show your party's progress. Plater's nameplate quest lines come from Questie and leave out the same quests."] },
	}
	if ns.QuestieTurnIns then
		controls[#controls + 1] = { kind = "toggle", key = "routePlan.questie", label = L["Show planned turn-ins in Questie"],
			help = L["Completed quests in Questie's tracker show their Polestar turn-in step. Earlier, skipped and unplanned hand-ins are flagged."],
			needs = questie }
	end
	register({ page = L["Integrations"], section = "Questie", controls = controls })
end
