-- TitanMap: saved settings, events and slash commands.
local ADDON, TM = ...
_G.TitanMap = TM

BINDING_HEADER_TITANMAP = "TitanMap"
BINDING_NAME_TITANMAP_TOGGLE = "Show / hide map overlay"
BINDING_NAME_TITANMAP_GATHER = "Open gathering planner"

local DEFAULTS = {
	shown = true,
	width = 520,
	mapAlpha = 0.35, -- the map picture
	pinAlpha = 1, -- your arrow and the quest markers
	areas = true, -- shaded quest objective areas
	names = true, -- quest name next to each marker
	trackedOnly = true,
	hideInCombat = false,
	hideInInstance = false,
	gather = {
		enabled = true,
		herbs = true,
		ore = true,
		showKnown = true, -- spawn points from the shipped database
		showFound = true, -- nodes you gathered yourself
		onlyMine = true, -- only node types your skill can gather
		planFilter = false, -- only the active plan's materials
		showProgress = true, -- plan progress + next stop text on the map
		routeKnown = false, -- build routes from known spawns too, not just your finds
		pinSize = 12,
		knownAlpha = 0.55,
		mergeYards = 40,
		found = {}, -- [mapID] = { { n = node name, x, y, c = times gathered, t = last time } }
		plans = {}, -- { { name, goals = { { item, need } } } }
		activePlan = 1,
		routes = {}, -- [mapID] = { { name, plan, pts = { { x, y, k } }, length, nodes, known, made } }
		log = {}, -- [itemID] = total gathered
		stats = {},
	},
	-- pos = { x, y } centre in UIParent units once moved
}

local function Merge(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" then
			dst[k] = type(dst[k]) == "table" and dst[k] or {}
			Merge(dst[k], v)
		elseif dst[k] == nil then
			dst[k] = v
		end
	end
end

function TM:Print(msg)
	print("|cff33ccffTitanMap|r: " .. msg)
end

-- A box with selected text you can Ctrl+C (chat can't be copied).
function TM:CopyBox(text)
	local f = self.copyBox
	if not f then
		f = CreateFrame("Frame", "TitanMapCopyBox", UIParent, "BackdropTemplate")
		f:SetSize(620, 300)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:SetMovable(true)
		f:EnableMouse(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
		f:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
		f:SetBackdropBorderColor(0.2, 0.6, 1, 1)
		local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", 8, -6)
		title:SetText("TitanMap nodes report - press Ctrl+C to copy, then Esc")
		local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -2, -2)
		local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", 8, -28)
		scroll:SetPoint("BOTTOMRIGHT", -28, 8)
		local eb = CreateFrame("EditBox", nil, scroll)
		eb:SetMultiLine(true)
		eb:SetAutoFocus(false)
		eb:SetFontObject(ChatFontNormal)
		eb:SetWidth(580)
		eb:SetScript("OnEscapePressed", function() f:Hide() end)
		eb:SetScript("OnTextChanged", function(box, user)
			if user then box:SetText(f.text or ""); box:HighlightText() end
		end)
		scroll:SetScrollChild(eb)
		f.eb = eb
		self.copyBox = f
	end
	f.text = text
	self.db.lastReport = text
	f:Show()
	f.eb:SetText(text)
	f.eb:SetFocus()
	f.eb:HighlightText()
end

function TM:Toggle()
	self.db.shown = not self.db.shown
	self:UpdateVisibility()
	self:RefreshConfig()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterEvent("ZONE_CHANGED")
events:RegisterEvent("ZONE_CHANGED_INDOORS")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("QUEST_WATCH_LIST_CHANGED")
events:RegisterEvent("QUEST_POI_UPDATE")
events:RegisterEvent("SUPER_TRACKING_CHANGED")
events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" and arg1 == ADDON then
		TitanMapDB = TitanMapDB or {}
		Merge(TitanMapDB, DEFAULTS)
		TM.db = TitanMapDB
	elseif event == "PLAYER_LOGIN" then
		TM:SetupMap()
		TM:AddTitanQuestsButton()
	elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then
		TM.inCombat = event == "PLAYER_REGEN_DISABLED"
		TM:UpdateVisibility()
	elseif event == "PLAYER_ENTERING_WORLD" or event:find("^ZONE_CHANGED") then
		TM:UpdateVisibility()
		TM:CheckMap()
	else
		-- Quest events come in bursts; redraw the markers once.
		if not TM.queued then
			TM.queued = true
			C_Timer.After(0.2, function()
				TM.queued = nil
				TM:RefreshQuests()
			end)
		end
	end
end)

SLASH_TITANMAP1 = "/tmap"
SLASH_TITANMAP2 = "/titanmap"
SlashCmdList.TITANMAP = function(msg)
	local cmd = strtrim(msg or ""):lower()
	if cmd == "" or cmd == "toggle" then
		TM:Toggle()
	elseif cmd == "config" or cmd == "options" then
		TM:ToggleConfig()
	elseif cmd == "unlock" then
		TM:SetUnlocked(true)
	elseif cmd == "lock" then
		TM:SetUnlocked(false)
	elseif cmd == "gather" or cmd == "plan" or cmd == "farm" then
		TM:ToggleGatherUI()
	elseif cmd == "route" then
		local r, err = TM.Gather:BuildRoute(TM.mapID, { known = TM.db.gather.routeKnown })
		TM:Print(r and ("Route built: %d stops, %d yards a lap."):format(#r.pts, r.length) or err)
	elseif cmd == "stop" then
		TM.Gather:StopRoute()
	elseif cmd == "nodes" then
		local ok, text = pcall(TM.Gather.Report, TM.Gather)
		TM:CopyBox(ok and text or ("report error: " .. tostring(text)))
	elseif cmd == "reset" then
		TM.db.pos, TM.db.width = nil, DEFAULTS.width
		TM:ApplyLayout()
		TM:RefreshConfig()
	else
		TM:Print("/tmap  - show or hide the map (also a keybind under AddOns)")
		TM:Print("/tmap config  - settings")
		TM:Print("/tmap unlock  - drag to move, mouse wheel to resize; /tmap lock when done")
		TM:Print("/tmap reset  - back to the middle of the screen")
		TM:Print("/tmap gather  - gathering planner: plans, progress, routes")
		TM:Print("/tmap route  - build a route here for the active plan; /tmap stop  - stop following it")
		TM:Print("/tmap nodes  - report on node data for this map (copyable; send it if no nodes show)")
	end
end
