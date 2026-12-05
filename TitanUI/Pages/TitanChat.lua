-- TitanUI page for TitanChat.
local ADDON, UI = ...
local P = UI.Percent

-- Same order as TitanChat's own font list.
local FONTS = { { 1, "Arial Narrow" }, { 2, "Friz Quadrata" }, { 3, "Game default" } }
local CLOCK = { { "12", "12-hour (9:41 PM)" }, { "24", "24-hour (21:41)" } }
local ROLES = { { "tank", "Tank" }, { "healer", "Healer" }, { "dps", "DPS" } }
local SIZES = { { 0, "Same as chat" }, { 12, "12" }, { 13, "13" }, { 14, "14" }, { 15, "15" }, { 16, "16" }, { 18, "18" } }

local function Build(p, TC)
	local db = TC.db
	local function Get(k) return function() return db[k] end end
	local function Set(k) return function(v) db[k] = v; TC:RefreshAll() end end

	p:Header("Messages window")
	p:Check("Messages window (DM style)", Get("dm"), Set("dm"),
		"Conversations on the left, message bubbles on the right. /tchat shows or hides it.")
	p:Check("Replace Blizzard's chat (needs /reload)", Get("dmReplace"), function(v) db.dmReplace = v; TC:Print("/reload to apply.") end,
		"Hides Blizzard's chat windows and moves its message box into Messages. Your chat tabs show up as feeds.")
	p:Check("Lock the window", Get("dmLocked"), Set("dmLocked"),
		"Stops Messages moving or resizing. Unlocked: drag the top or the left side to move, any edge or corner to resize. Also /tchat lock and /tchat unlock.")
	p:Check("Show the launcher button", Get("dmLauncher"), Set("dmLauncher"),
		"Button with your unread count, shown while Messages is hidden. Drag it to move it.")
	p:Check("Open it when someone whispers you", Get("dmAutoOpen"), Set("dmAutoOpen"))
	p:Check("Dock to the TitanBars panel", Get("dmPanelDock"), Set("dmPanelDock"),
		"When the TitanBars panel is on, the Messages button sits at its left end and the window opens attached to it.")
	p:Check("Preview party and raid chat", Get("dmPreview"), Set("dmPreview"),
		"While Messages is hidden, party, raid and instance chat shows for a few seconds above the panel (or the button), then fades.")
	p:Check("Preview whispers too", Get("dmPreviewWhispers"), Set("dmPreviewWhispers"),
		"Whispers and Battle.net whispers also show in the preview while Messages is hidden.")
	p:Slider("Preview stays for (seconds)", 3, 30, 1, Get("dmPreviewTime"), Set("dmPreviewTime"))
	p:Check("Say, yell and emotes", Get("dmSay"), Set("dmSay"), "Give Say its own conversation.")
	p:Check("Public channels (General, Trade...)", Get("dmChannels"), Set("dmChannels"))
	p:Choice("Timestamps", CLOCK, Get("dmClock"), Set("dmClock"))
	p:Choice("Text size", SIZES, Get("dmFontSize"), Set("dmFontSize"))
	p:Check("Background opacity from the game", Get("dmGameAlpha"), Set("dmGameAlpha"),
		"Uses your chat window's background colour and opacity (Blizzard chat settings).")
	p:Slider("Own background opacity", 0.1, 1, 0.05, Get("dmAlpha"), Set("dmAlpha"), P,
		"Used when 'Background opacity from the game' is off.")
	p:Buttons({ { "Show Messages", function() TC.Messenger:Open() end } })
	p:Note("Colours come from your chat colour settings, the background from your chat window settings. "
		.. "Hover a link for its tooltip, click to open it. Click a name to DM them, right-click it for the player menu. "
		.. "Click a conversation to talk in it; typing /g, /w Name etc. switches conversation too. Right-click a DM to close it.")

	p:Header("Group-finder alerts")
	p:Check("Alert me when someone asks for my role", Get("dmLFG"), Set("dmLFG"),
		"Watches channels (Trade, LookingForGroup...), say, yell and guild for messages like 'LF1M tank' or 'need tank'.")
	p:Choice("My role", ROLES, Get("dmLFGRole"), Set("dmLFGRole"))
	p:Check("Play a sound", Get("dmLFGSound"), Set("dmLFGSound"))
	p:Check("Big centre-screen message", Get("dmLFGFlash"), Set("dmLFGFlash"))
	p:Edit("Extra words that always alert (comma separated)", function() return db.dmLFGWords or "" end,
		Set("dmLFGWords"), "E.g. dungeon names: deadmines, wailing caverns, sfk")
	p:Note("Matches collect in an Alerts conversation at the top of Messages: click a name to whisper them, "
		.. "right-click Alerts to clear it.")

	p:Header("Blizzard chat look (when not replaced)")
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
