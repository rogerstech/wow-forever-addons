-- TitanUI: error catcher.
--
-- Records Lua errors (and blocked actions) that come from a Titan addon, with how many
-- times each happened, and builds a report you can copy in one go: client build, your
-- character and zone, every Titan addon's version, then each error with its stack.
-- Errors from other addons pass straight through untouched. Blizzard's own error
-- handling still runs afterwards, so nothing else changes.
local ADDON, UI = ...

local MAX = 40
local early = {}        -- caught before SavedVariables loaded
local lastNotice = {}
local reportWin

local TITANS = { "TitanBars", "TitanFrames", "TitanTools", "TitanQuests", "TitanMap", "TitanMeter", "TitanChat",
	"TitanBags", "TitanCraft", "TitanUnits", "TitanGear", "TitanFish", "TitanTips", "TitanUI" }

local function Str(v)
	local ok, s = pcall(tostring, v)
	if not ok or (issecretvalue and issecretvalue(s)) then return "(hidden value)" end
	return s
end

-- Which Titan addon an error came from (by file path), or nil if it isn't ours.
local function Owner(...)
	for i = 1, select("#", ...) do
		local s = select(i, ...)
		if type(s) == "string" then
			local name = s:match("AddOns[/\\](Titan%a+)[/\\]")
			if name then return name end
		end
	end
end

local function Store()
	return UI.db and UI.db.errors or early
end

local function Notice(owner, key)
	if UI.db and UI.db.errorNotice == false then return end
	local now = GetTime and GetTime() or 0
	if lastNotice[key] and now - lastNotice[key] < 30 then return end
	lastNotice[key] = now
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage(("|cff33ccffTitanUI|r: caught an error in %s. Type |cffffd200/tui errors|r to copy it.")
			:format(owner))
	end
end

local function Record(kind, msg, stack)
	local owner = Owner(msg, stack)
	if not owner then return end
	local list = Store()
	for _, e in ipairs(list) do
		if e.msg == msg then
			e.count = e.count + 1
			e.last = time()
			Notice(owner, msg)
			return
		end
	end
	table.insert(list, 1, {
		kind = kind, owner = owner, msg = msg, stack = stack, count = 1, first = time(), last = time(),
		version = UI.Version and UI:Version(owner) or "?",
		combat = InCombatLockdown and InCombatLockdown() or false,
		zone = GetRealZoneText and Str(GetRealZoneText()) or "?",
	})
	while #list > MAX do table.remove(list) end
	Notice(owner, msg)
end

-- Wrap the current error handler: note ours, then hand on to whatever was there.
local previous = geterrorhandler and geterrorhandler()
if seterrorhandler then
	seterrorhandler(function(msg, ...)
		local stack = debugstack and debugstack(2) or ""
		pcall(Record, "error", Str(msg), stack)
		if previous then return previous(msg, ...) end
	end)
end

-- Taint: Blizzard blocked something a Titan addon tried to do.
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_ACTION_BLOCKED")
ev:RegisterEvent("ADDON_ACTION_FORBIDDEN")
ev:RegisterEvent("ADDON_LOADED")
ev:SetScript("OnEvent", function(_, event, addon, func)
	if event == "ADDON_LOADED" then
		if addon ~= ADDON then return end
		TitanUIDB = TitanUIDB or {}
		TitanUIDB.errors = TitanUIDB.errors or {}
		UI.db = TitanUIDB
		for i = #early, 1, -1 do table.insert(TitanUIDB.errors, 1, early[i]) end
		wipe(early)
		return
	end
	if type(addon) ~= "string" or not addon:match("^Titan") then return end
	local what = event == "ADDON_ACTION_FORBIDDEN" and "forbidden" or "blocked"
	local msg = ("%s tried to call %s() and the game %s it (taint)"):format(addon, Str(func), what)
	pcall(Record, "blocked", msg, ("Interface/AddOns/%s/ (blocked action)\n%s"):format(addon, debugstack and debugstack(2) or ""))
end)

---------------------------------------------------------------------------
-- Report
---------------------------------------------------------------------------
local function Trim(stack)
	local out, n = {}, 0
	for line in (stack or ""):gmatch("[^\n]+") do
		n = n + 1
		if n > 14 then table.insert(out, "  ..."); break end
		table.insert(out, "  " .. line)
	end
	return table.concat(out, "\n")
end

function UI:ErrorCount()
	return #(Store())
end

function UI:ErrorReport()
	local lines = {}
	local function Add(s) table.insert(lines, s) end
	local version, build, _, toc = "?", "?", nil, "?"
	if GetBuildInfo then version, build, _, toc = GetBuildInfo() end
	local _, class = UnitClass("player")
	Add("TitanUI error report  " .. date("%Y-%m-%d %H:%M"))
	Add(("Client %s (%s) interface %s"):format(Str(version), Str(build), Str(toc)))
	Add(("Character: level %s %s, zone %s"):format(Str(UnitLevel("player")), Str(class),
		GetRealZoneText and Str(GetRealZoneText()) or "?"))
	local vers = {}
	for _, name in ipairs(TITANS) do
		local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name)
		if loaded then table.insert(vers, name .. " " .. self:Version(name)) end
	end
	Add("Loaded: " .. table.concat(vers, ", "))
	Add("")
	local list = Store()
	if #list == 0 then Add("No errors caught.") end
	for i, e in ipairs(list) do
		Add(("#%d  %s %s  x%d  (%s, first %s, last %s%s)"):format(i, e.owner, e.version or "?", e.count, e.kind,
			date("%m-%d %H:%M:%S", e.first), date("%H:%M:%S", e.last), e.combat and ", in combat" or ""))
		Add("  " .. e.msg)
		Add(Trim(e.stack))
		Add("")
	end
	return table.concat(lines, "\n")
end

function UI:ClearErrors()
	wipe(Store())
	self:Print("error log cleared.")
	if reportWin and reportWin:IsShown() then self:ShowErrors() end
end

function UI:ShowErrors()
	if not reportWin then
		reportWin = CreateFrame("Frame", "TitanUIErrors", UIParent, "BasicFrameTemplateWithInset")
		reportWin:SetSize(620, 440)
		reportWin:SetPoint("CENTER")
		reportWin:SetFrameStrata("DIALOG")
		reportWin:SetMovable(true)
		reportWin:SetClampedToScreen(true)
		reportWin:EnableMouse(true)
		reportWin:RegisterForDrag("LeftButton")
		reportWin:SetScript("OnDragStart", reportWin.StartMoving)
		reportWin:SetScript("OnDragStop", reportWin.StopMovingOrSizing)
		tinsert(UISpecialFrames, "TitanUIErrors")
		local title = reportWin:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOP", 0, -5)
		title:SetText("TitanUI error report")
		local hint = reportWin:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		hint:SetPoint("TOPLEFT", 14, -32)
		hint:SetText("Click Select all, press Ctrl+C, then paste it to Claude.")

		local sf = CreateFrame("ScrollFrame", nil, reportWin, "UIPanelScrollFrameTemplate")
		sf:SetPoint("TOPLEFT", 12, -52)
		sf:SetPoint("BOTTOMRIGHT", -32, 44)
		local eb = CreateFrame("EditBox", nil, sf)
		eb:SetMultiLine(true)
		eb:SetAutoFocus(false)
		eb:SetFontObject(ChatFontNormal)
		eb:SetWidth(570)
		eb:SetScript("OnEscapePressed", function() reportWin:Hide() end)
		-- Read-only: put the report back if a key changes it.
		eb:SetScript("OnTextChanged", function(self, user)
			if user then self:SetText(reportWin.text); self:HighlightText() end
		end)
		sf:SetScrollChild(eb)
		reportWin.edit = eb

		local sel = CreateFrame("Button", nil, reportWin, "UIPanelButtonTemplate")
		sel:SetSize(110, 24)
		sel:SetPoint("BOTTOMLEFT", 12, 12)
		sel:SetText("Select all")
		sel:SetScript("OnClick", function() eb:SetFocus(); eb:HighlightText() end)
		local clear = CreateFrame("Button", nil, reportWin, "UIPanelButtonTemplate")
		clear:SetSize(110, 24)
		clear:SetPoint("LEFT", sel, "RIGHT", 8, 0)
		clear:SetText("Clear log")
		clear:SetScript("OnClick", function() UI:ClearErrors() end)
	end
	reportWin.text = self:ErrorReport()
	reportWin.edit:SetText(reportWin.text)
	reportWin:Show()
	reportWin.edit:SetFocus()
	reportWin.edit:HighlightText()
end

-- TitanUI page.
local function Build(p)
	p:Note("TitanUI records errors from Titan addons as they happen, so you can copy them all at once instead "
		.. "of taking screenshots. Errors from other addons are ignored. Also: /tui errors.")
	p:Buttons({
		{ function() return ("Show report (%d)"):format(UI:ErrorCount()) end, function() UI:ShowErrors() end },
		{ "Clear log", function() UI:ClearErrors() end },
	})
	p:Check("Tell me in chat when an error is caught", function() return UI.db.errorNotice ~= false end,
		function(v) UI.db.errorNotice = v end)
end

UI:Register({
	name = "TitanUI", global = "TitanUI",
	summary = "Settings for every Titan addon, plus an error log you can copy.",
	ready = function(ns) return ns.db ~= nil end,
	pages = { { key = "errors", label = "Error log", build = Build } },
})
