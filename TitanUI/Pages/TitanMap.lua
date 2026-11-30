-- TitanUI page for TitanMap.
local ADDON, UI = ...
local P = UI.Percent

local function Build(p, TM)
	local db = TM.db
	local function Vis() TM:UpdateVisibility() end
	local function Quests() TM:RefreshQuests() end
	local function Layout() TM:ApplyLayout() end
	local function Get(k) return function() return db[k] end end
	local function Set(k, after) return function(v) db[k] = v; after() end end

	p:Header("Map")
	p:Check("Show the map overlay", Get("shown"), Set("shown", Vis))
	p:Check("Hide it during combat", Get("hideInCombat"), Set("hideInCombat", Vis))
	p:Check("Hide it in dungeons and raids", Get("hideInInstance"), Set("hideInInstance", Vis))

	p:Header("Quests")
	p:Check("Only tracked quests", Get("trackedOnly"), Set("trackedOnly", Quests))
	p:Check("Quest names next to markers", Get("names"), Set("names", Quests))
	p:Check("Shade quest objective areas", Get("areas"), Set("areas", Quests))

	local g = db.gather
	local G = TM.Gather
	local function Nodes() G:Draw() end
	local function GGet(k) return function() return g[k] end end
	local function GSet(k) return function(v) g[k] = v; Nodes() end end
	p:Header("Gathering")
	p:Check("Herb and ore nodes on the map", GGet("enabled"), GSet("enabled"),
		"Also records every herb and ore node you gather, at the spot you gathered it.")
	p:Check("Herbs", GGet("herbs"), GSet("herbs"))
	p:Check("Ore", GGet("ore"), GSet("ore"))
	p:Check("Known spawn points (small dots)", GGet("showKnown"), GSet("showKnown"),
		"Spawn points from the Classic world database that ships with TitanMap.")
	p:Check("Your finds (item icons)", GGet("showFound"), GSet("showFound"))
	p:Check("Only nodes my skill can gather", GGet("onlyMine"), GSet("onlyMine"))
	p:Check("Only the active plan's materials", GGet("planFilter"), GSet("planFilter"))
	p:Check("Plan progress and next stop on the map", GGet("showProgress"), GSet("showProgress"))
	p:Check("Routes use known spawns too", GGet("routeKnown"), GSet("routeKnown"),
		"Off: routes are built only from nodes you have gathered yourself.")
	p:Slider("Node icon size", 6, 24, 1, GGet("pinSize"), GSet("pinSize"))
	p:Slider("Known spawn opacity", 0.1, 1, 0.05, GGet("knownAlpha"), GSet("knownAlpha"), P)
	p:Slider("Route: merge nodes closer than (yards)", 10, 120, 5, GGet("mergeYards"), GSet("mergeYards"))
	p:Buttons({
		{ "Gathering planner", function() TM:ToggleGatherUI() end, "Plans, progress and routes (/tmap gather)." },
		{ "Build route here", function() SlashCmdList.TITANMAP("route") end },
		{ "Stop route", function() G:StopRoute() end },
	})

	p:Header("Look")
	p:Slider("Width", 200, 1600, 10, Get("width"), Set("width", Layout))
	p:Slider("Map opacity", 0.05, 1, 0.05, Get("mapAlpha"), Set("mapAlpha", Layout), P)
	p:Slider("Arrow + marker opacity", 0.2, 1, 0.05, Get("pinAlpha"), Set("pinAlpha", Layout), P)

	p:Buttons({
		{ function() return TM.unlocked and "Lock" or "Unlock to move" end, function() TM:SetUnlocked(not TM.unlocked) end },
		{ "Reset position", function() SlashCmdList.TITANMAP("reset") end },
	})
	p:Note("You can also bind a key to show/hide the map: Esc > Options > Keybindings > AddOns > TitanMap.")
end

UI:Register({
	name = "TitanMap", global = "TitanMap",
	summary = "See-through map of your zone: your arrow, quest markers, herb and ore nodes, farming plans and routes.",
	ready = function(ns) return ns.db ~= nil end,
	pages = { { key = "main", label = "TitanMap", build = Build } },
})
