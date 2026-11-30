-- TitanMap gathering planner (/tmap gather): plans with goals and progress, routes for the
-- zone you're in, and what you've gathered this session.
local ADDON, TM = ...
local G = TM.Gather

local frame
local goalRows, routeRows = {}, {}
local MAX_GOALS, MAX_ROUTES = 8, 4
local RUN, MOUNT = 7, 11.2 -- yards per second on foot / on a 60% mount

local function Button(parent, text, w, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, 22)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	return b
end

local function Check(parent, label, get, set)
	local c = CreateFrame("CheckButton", nil, parent)
	c:SetSize(22, 22)
	c:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
	c:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
	c:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
	c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
	c.text = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	c.text:SetPoint("LEFT", c, "RIGHT", 2, 0)
	c.text:SetText(label)
	c:SetScript("OnClick", function(self)
		set(self:GetChecked() and true or false)
		G:Draw()
		TM:RefreshGatherUI()
	end)
	c.Refresh = function() c:SetChecked(get()) end
	return c
end

local function Text(parent, font, w)
	local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	t:SetJustifyH("LEFT")
	if w then t:SetWidth(w) end
	return t
end

local function Edit(parent, w, numeric)
	local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
	e:SetSize(w, 20)
	e:SetAutoFocus(false)
	if numeric then e:SetNumeric(true) end
	e:SetScript("OnEscapePressed", e.ClearFocus)
	return e
end

-- A context menu (MenuUtil on modern clients); without it, buttons just cycle.
local function Menu(owner, build)
	if MenuUtil and MenuUtil.CreateContextMenu then
		MenuUtil.CreateContextMenu(owner, function(_, root) build(root) end)
		return true
	end
end

local function Mins(yards, speed)
	return ("%.1f"):format(yards / speed / 60)
end

---------------------------------------------------------------------------
local function Build()
	frame = CreateFrame("Frame", "TitanMapGather", UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(400, 600)
	frame:SetPoint("CENTER", 260, 0)
	frame:SetFrameStrata("HIGH")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetScript("OnShow", function() TM:RefreshGatherUI() end)
	tinsert(UISpecialFrames, "TitanMapGather")
	frame:Hide() -- new frames start shown; ToggleGatherUI shows it
	local title = Text(frame, "GameFontHighlight")
	title:SetPoint("TOP", 0, -5)
	title:SetText("TitanMap - Gathering")

	local y = -32
	local function Head(text)
		local h = Text(frame, "GameFontNormal")
		h:SetPoint("TOPLEFT", 14, y)
		h:SetText(text)
		y = y - 20
		return h
	end

	-- Plan picker -----------------------------------------------------------
	Head("Farming plan")
	frame.planBtn = Button(frame, "", 170, function(btn)
		local db = TM.db.gather
		local shown = Menu(btn, function(root)
			for i, p in ipairs(db.plans) do
				root:CreateRadio(p.name, function() return db.activePlan == i end, function()
					db.activePlan = i
					G:Draw()
					TM:RefreshGatherUI()
				end)
			end
			root:CreateButton("+ New plan", function()
				G:NewPlan()
				G:Draw()
				TM:RefreshGatherUI()
			end)
		end)
		if not shown then
			if #db.plans == 0 then G:NewPlan() else db.activePlan = db.activePlan % #db.plans + 1 end
			TM:RefreshGatherUI()
		end
	end)
	frame.planBtn:SetPoint("TOPLEFT", 14, y)
	frame.rename = Edit(frame, 110)
	frame.rename:SetPoint("LEFT", frame.planBtn, "RIGHT", 10, 0)
	frame.rename:SetScript("OnEnterPressed", function(e)
		e:ClearFocus()
		local plan = G:ActivePlan()
		local name = strtrim(e:GetText() or "")
		if plan and name ~= "" then plan.name = name end
		TM:RefreshGatherUI()
	end)
	frame.del = Button(frame, "Delete", 64, function()
		local db = TM.db.gather
		if db.plans[db.activePlan] then G:DeletePlan(db.activePlan) end
		G:Draw()
		TM:RefreshGatherUI()
	end)
	frame.del:SetPoint("LEFT", frame.rename, "RIGHT", 6, 0)
	y = y - 28

	-- Goals -----------------------------------------------------------------
	for i = 1, MAX_GOALS do
		local r = CreateFrame("Frame", nil, frame)
		r:SetSize(370, 20)
		r:SetPoint("TOPLEFT", 14, y)
		r.icon = r:CreateTexture(nil, "ARTWORK")
		r.icon:SetSize(18, 18)
		r.icon:SetPoint("LEFT")
		r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		r.bar = CreateFrame("StatusBar", nil, r)
		r.bar:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
		r.bar:SetSize(300, 16)
		r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
		r.bar.bg = r.bar:CreateTexture(nil, "BACKGROUND")
		r.bar.bg:SetAllPoints()
		r.bar.bg:SetColorTexture(0, 0, 0, 0.5)
		r.label = Text(r.bar)
		r.label:SetPoint("LEFT", 4, 0)
		r.count = Text(r.bar)
		r.count:SetPoint("RIGHT", -4, 0)
		r.x = Button(r, "x", 22, function()
			local plan = G:ActivePlan()
			if plan then table.remove(plan.goals, r.index) end
			G:Draw()
			TM:RefreshGatherUI()
		end)
		r.x:SetPoint("LEFT", r.bar, "RIGHT", 4, 0)
		goalRows[i] = r
		y = y - 22
	end
	frame.noGoals = Text(frame, "GameFontDisableSmall", 360)
	frame.noGoals:SetPoint("TOPLEFT", goalRows[1], "TOPLEFT", 0, -2)
	frame.noGoals:SetText("No goals yet. Pick a material below, type how many you want, and press Add. Your bags and bank count toward it.")

	-- Add goal
	frame.mat = Button(frame, "Pick material", 190, function(btn)
		local shown = Menu(btn, function(root)
			for _, kind in ipairs({ "h", "m" }) do
				local sub = root:CreateButton(kind == "h" and "Herbs" or "Ore")
				for _, m in ipairs(G.materials) do
					if m.kind == kind then
						local mine = G.skill[kind]
						local label = ("%s  |cff8a8a96(%d)|r"):format(G:ItemName(m.item), m.skill)
						if mine and m.skill > mine then label = "|cff999999" .. label .. "|r" end
						sub:CreateButton(label, function()
							frame.pick = m.item
							TM:RefreshGatherUI()
						end)
					end
				end
			end
		end)
		if not shown then
			local i = 1
			for k, m in ipairs(G.materials) do if m.item == frame.pick then i = k % #G.materials + 1 end end
			frame.pick = G.materials[i].item
			TM:RefreshGatherUI()
		end
	end)
	frame.mat:SetPoint("TOPLEFT", 14, y)
	frame.need = Edit(frame, 50, true)
	frame.need:SetPoint("LEFT", frame.mat, "RIGHT", 10, 0)
	frame.need:SetText("20")
	local function AddGoal()
		frame.need:ClearFocus()
		local n = tonumber(frame.need:GetText())
		if not frame.pick then return TM:Print("Pick a material first.") end
		if not n or n < 1 then return TM:Print("Type how many you want.") end
		G:AddGoal(frame.pick, n)
		G:Draw()
		TM:RefreshGatherUI()
	end
	frame.need:SetScript("OnEnterPressed", AddGoal)
	frame.add = Button(frame, "Add", 60, AddGoal)
	frame.add:SetPoint("LEFT", frame.need, "RIGHT", 6, 0)
	y = y - 34

	-- Route -----------------------------------------------------------------
	frame.routeHead = Head("Route")
	frame.zone = Text(frame, nil, 370)
	frame.zone:SetPoint("TOPLEFT", 14, y)
	y = y - 30
	frame.useKnown = Check(frame, "Use known spawns too (not only your finds)",
		function() return TM.db.gather.routeKnown end, function(v) TM.db.gather.routeKnown = v end)
	frame.useKnown:SetPoint("TOPLEFT", 12, y)
	y = y - 26
	frame.build = Button(frame, "Build route here", 130, function()
		local r, err = G:BuildRoute(TM.mapID, { known = TM.db.gather.routeKnown })
		if r then
			TM:Print(("Route built: %d stops from %d nodes, %d yards a lap."):format(#r.pts, r.nodes, r.length))
		else
			TM:Print(err)
		end
		TM:RefreshGatherUI()
	end)
	frame.build:SetPoint("TOPLEFT", 14, y)
	frame.stop = Button(frame, "Stop following", 120, function()
		G:StopRoute()
		TM:RefreshGatherUI()
	end)
	frame.stop:SetPoint("LEFT", frame.build, "RIGHT", 6, 0)
	y = y - 28
	for i = 1, MAX_ROUTES do
		local r = CreateFrame("Frame", nil, frame)
		r:SetSize(370, 22)
		r:SetPoint("TOPLEFT", 14, y)
		r.label = Text(r, nil, 240)
		r.label:SetPoint("LEFT", 2, 0)
		r.go = Button(r, "Follow", 60, function()
			G:StartRoute(TM.mapID, r.name)
			TM:RefreshGatherUI()
		end)
		r.go:SetPoint("RIGHT", -28, 0)
		r.x = Button(r, "x", 22, function()
			G:DeleteRoute(TM.mapID, r.name)
			TM:RefreshGatherUI()
		end)
		r.x:SetPoint("RIGHT")
		routeRows[i] = r
		y = y - 24
	end
	y = y - 6

	-- Show on map -----------------------------------------------------------
	Head("Show on the map")
	local db = function() return TM.db.gather end
	local checks = {
		{ "Herbs", "herbs" }, { "Ore", "ore" },
		{ "Known spawns", "showKnown" }, { "Your finds", "showFound" },
		{ "Only what I can gather", "onlyMine" }, { "Only this plan", "planFilter" },
	}
	frame.checks = {}
	for i, c in ipairs(checks) do
		local key = c[2]
		local cb = Check(frame, c[1], function() return db()[key] end, function(v) db()[key] = v end)
		cb:SetPoint("TOPLEFT", (i % 2 == 1) and 12 or 196, y)
		frame.checks[#frame.checks + 1] = cb
		if i % 2 == 0 then y = y - 22 end
	end
	frame.checks[#frame.checks + 1] = frame.useKnown
	y = y - 8

	-- Session log -------------------------------------------------------------
	Head("This session")
	frame.log = Text(frame, nil, 370)
	frame.log:SetPoint("TOPLEFT", 14, y)
	frame.resetLog = Button(frame, "Reset", 60, function()
		wipe(G.session)
		TM:RefreshGatherUI()
	end)
	frame.resetLog:SetPoint("BOTTOMRIGHT", -12, 10)
end

---------------------------------------------------------------------------
function TM:RefreshGatherUI()
	if not frame or not frame:IsShown() then return end
	local db = self.db.gather
	local plan = G:ActivePlan()

	frame.planBtn:SetText((plan and plan.name or "No plan - click to add") .. "  |cff8a8a96v|r")
	if not frame.rename:HasFocus() then frame.rename:SetText(plan and plan.name or "") end
	frame.rename:SetShown(plan ~= nil)
	frame.del:SetShown(plan ~= nil)

	local goals = plan and plan.goals or {}
	for i, r in ipairs(goalRows) do
		local g = goals[i]
		if g then
			local have = G:Count(g.item)
			r.index = i
			r.icon:SetTexture(G:ItemIcon(g.item) or 134400)
			r.bar:SetMinMaxValues(0, g.need)
			r.bar:SetValue(math.min(have, g.need))
			if have >= g.need then
				r.bar:SetStatusBarColor(0.2, 0.75, 0.3)
			else
				r.bar:SetStatusBarColor(0.2, 0.5, 0.9)
			end
			r.label:SetText(G:ItemName(g.item))
			r.count:SetText(("%d / %d"):format(have, g.need))
			r:Show()
		else
			r:Hide()
		end
	end
	frame.noGoals:SetShown(#goals == 0)
	frame.mat:SetText(frame.pick and G:ItemName(frame.pick) or "Pick material")

	-- Route section for the zone you're in.
	local mapID = self.mapID
	local mapName = mapID and C_Map.GetMapInfo(mapID)
	mapName = mapName and mapName.name or "?"
	local want = G:PlanNodes(plan)
	local finds, forPlan = 0, 0
	for _, n in ipairs(mapID and G:Found(mapID) or {}) do
		finds = finds + 1
		if not want or want[n.n] then forPlan = forPlan + 1 end
	end
	local known = mapID and #G:KnownOnMap(mapID) or 0
	frame.zone:SetText(("%s: %d of your finds (%d for this plan), %d known spawns.%s")
		:format(mapName, finds, forPlan, known,
			(mapID and not G:MapInfo(mapID)) and "\n|cffff6666No world bounds for this map, so known spawns can't be placed.|r" or ""))

	local routes = mapID and db.routes[mapID] or {}
	local active = mapID and G:ActiveRoute(mapID)
	for i, r in ipairs(routeRows) do
		local route = routes[i]
		if route then
			r.name = route.name
			local on = active == route
			r.label:SetText(("%s%s|r  %d stops, %d yd, ~%s min on foot / %s mounted%s")
				:format(on and "|cff4dccff" or "|cffffffff", route.name, #route.pts, route.length,
					Mins(route.length, RUN), Mins(route.length, MOUNT), route.known and " (incl. known)" or ""))
			r.go:SetText(on and "On" or "Follow")
			r.go:SetEnabled(not on)
			r:Show()
		else
			r:Hide()
		end
	end
	frame.stop:SetEnabled(active ~= nil)

	for _, c in ipairs(frame.checks) do c.Refresh() end

	local parts = {}
	for item, qty in pairs(G.session) do parts[#parts + 1] = ("%s x%d"):format(G:ItemName(item), qty) end
	table.sort(parts)
	frame.log:SetText(#parts > 0 and table.concat(parts, ",  ") or "Nothing gathered yet. Herbs and ore you loot are recorded on the map automatically.")
end

function TM:ToggleGatherUI()
	if not frame then Build() end
	frame:SetShown(not frame:IsShown())
end
