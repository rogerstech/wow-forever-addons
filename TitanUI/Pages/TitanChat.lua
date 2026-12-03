-- TitanUI page for TitanChat.
local ADDON, UI = ...
local P = UI.Percent

-- Same order as TitanChat's own font list.
local FONTS = { { 1, "Arial Narrow" }, { 2, "Friz Quadrata" }, { 3, "Game default" } }
local CLOCK = { { "12", "12-hour (9:41 PM)" }, { "24", "24-hour (21:41)" } }

local function Build(p, TC)
	local db = TC.db
	local function Get(k) return function() return db[k] end end
	local function Set(k) return function(v) db[k] = v; TC:RefreshAll() end end

	p:Header("Messages window")
	p:Check("Messages window (DM style)", Get("dm"), Set("dm"),
		"Conversations on the left, message bubbles on the right. /tchat opens it.")
	p:Check("Show the launcher button", Get("dmLauncher"), Set("dmLauncher"),
		"Small button with your unread count. Drag it to move it.")
	p:Check("Open it when someone whispers you", Get("dmAutoOpen"), Set("dmAutoOpen"))
	p:Check("Say, yell and emotes", Get("dmSay"), Set("dmSay"), "Give Say its own conversation.")
	p:Check("Public channels (General, Trade...)", Get("dmChannels"), Set("dmChannels"))
	p:Choice("Timestamps", CLOCK, Get("dmClock"), Set("dmClock"))
	p:Slider("Text size", 10, 18, 1, Get("dmFontSize"), Set("dmFontSize"))
	p:Slider("Window background", 0.3, 1, 0.05, Get("dmAlpha"), Set("dmAlpha"), P)
	p:Buttons({ { "Open Messages", function() TC.Messenger:Open() end } })
	p:Note("Hover a link for its tooltip, click to open it, Shift-click an item to paste it into the message box. "
		.. "Click a name to DM them, right-click it for the player menu. Right-click a DM to close it. "
		.. "In the box: /w Name, /r, /g, /p, /raid, /s, /y work; other slash commands go to Blizzard's chat box.")

	p:Header("Blizzard chat look")
	p:Slider("Background", 0, 1, 0.05, Get("bgAlpha"), Set("bgAlpha"), P)
	p:Slider("Line spacing", 0, 8, 1, Get("spacing"), Set("spacing"))
	p:Choice("Font", FONTS, Get("font"), Set("font"))
	p:Check("Outlined text", Get("outline"), Set("outline"))
	p:Check("Hide the buttons beside chat", Get("hideButtons"), Set("hideButtons"))
	p:Note("Font size, colours and channels stay in Blizzard's chat settings (right-click a chat tab). "
		.. "Turning TitanChat off fully needs the AddOns list + /reload.")
end

UI:Register({
	name = "TitanChat", global = "TitanChat",
	summary = "Messages: DM-style chat window, plus a cleaner look for Blizzard's chat.",
	ready = function(ns) return ns.db ~= nil and ns.ready end,
	pages = { { key = "main", label = "TitanChat", build = Build } },
})
