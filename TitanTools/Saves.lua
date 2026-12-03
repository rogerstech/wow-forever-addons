-- TitanTools: healer save buttons (paladin).
--
-- Three buttons (each with a key you can bind) that cast Divine Intervention, Blessing of
-- Protection and Lay on Hands on your healer without targeting them. The healer is found
-- by group role, then by class (priest, druid, shaman, paladin), or you name them with
-- /ttools healer Name (or target them and type /ttools healer).
--
-- Blizzard rule: who a secure button casts on can only change out of combat, so the healer
-- is picked between fights. If the group changes mid-fight the buttons catch up as soon
-- as combat ends.
local ADDON, TT = ...

-- Each save: every rank's spell ID (lowest first; the button casts the highest you know).
TT.SAVES = {
	{ key = "di",  label = "Divine Intervention",    ids = { 19752 } },
	{ key = "bop", label = "Blessing of Protection", ids = { 1022, 5599, 10278 } },
	{ key = "loh", label = "Lay on Hands",           ids = { 633, 2800, 10310 } },
}

local HEALER_CLASSES = { "PRIEST", "DRUID", "SHAMAN", "PALADIN" }

local holder
local buttons = {}
local healerUnit

local function Secret(v) return issecretvalue and issecretvalue(v) or false end

local function Known(id)
	if C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(id) then return true end
	return IsPlayerSpell and IsPlayerSpell(id) or false
end

-- Highest rank of a save you know, or nil.
local function Best(save)
	for i = #save.ids, 1, -1 do
		if Known(save.ids[i]) then return save.ids[i] end
	end
end

local function Units()
	local list = {}
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do table.insert(list, "raid" .. i) end
	else
		for i = 1, GetNumSubgroupMembers() do table.insert(list, "party" .. i) end
	end
	return list
end

local function IsMe(u)
	local ok, r = pcall(UnitIsUnit, u, "player")
	return ok and not Secret(r) and r or false
end

local function UnitNameSafe(u)
	local ok, name = pcall(UnitName, u)
	if ok and not Secret(name) then return name end
end

-- Find the healer's unit: your pick by name, then group role, then class.
function TT:FindHealer()
	local want = self.db.save.healer
	local units = Units()
	if want and want ~= "" then
		for _, u in ipairs(units) do
			local n = UnitNameSafe(u)
			if n and n:lower() == want:lower() then return u end
		end
	end
	if UnitGroupRolesAssigned then
		for _, u in ipairs(units) do
			local ok, role = pcall(UnitGroupRolesAssigned, u)
			if ok and not Secret(role) and role == "HEALER" and not IsMe(u) then return u end
		end
	end
	for _, cls in ipairs(HEALER_CLASSES) do
		for _, u in ipairs(units) do
			local _, c = UnitClass(u)
			if not Secret(c) and c == cls and not IsMe(u) then return u end
		end
	end
end

function TT:UpdateSaveTarget()
	if not holder then return end
	self:RunOutOfCombat("saveTarget", function()
		healerUnit = TT:FindHealer()
		for _, b in ipairs(buttons) do
			local id = Best(b.save)
			b:SetAttribute("type", (id and healerUnit) and "spell" or nil)
			b:SetAttribute("spell", id and TT.SpellName(id) or nil)
			b:SetAttribute("unit", healerUnit)
			b.id = id
		end
		TT:UpdateSaveLook()
	end)
end

-- Name, colours, range and cooldowns: visual only, so this runs any time.
function TT:UpdateSaveLook()
	if not holder then return end
	local name = healerUnit and UnitNameSafe(healerUnit)
	if TT.unlocked then
		holder.name:SetText("Healer save")
	elseif name then
		local _, cls = UnitClass(healerUnit)
		local c = not Secret(cls) and cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
		local dead = UnitIsDeadOrGhost(healerUnit)
		holder.name:SetText((c and ("|cff%02x%02x%02x"):format(c.r * 255, c.g * 255, c.b * 255) or "|cffffffff")
			.. name .. "|r" .. ((not Secret(dead) and dead) and " |cffff4040(dead)|r" or ""))
	else
		holder.name:SetText(InCombatLockdown() and "|cff808080No healer|r" or "|cff808080No healer in group|r")
	end
	local inRange = true
	if healerUnit then
		local ok, r, checked = pcall(UnitInRange, healerUnit)
		if ok and not Secret(r) and not Secret(checked) and checked then inRange = r end
	end
	for _, b in ipairs(buttons) do
		local id = b.id or b.save.ids[1]
		b.icon:SetTexture(C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id) or nil)
		local usable = b.id and healerUnit
		b.icon:SetDesaturated(not usable)
		if usable and not inRange then b.icon:SetVertexColor(1, 0.35, 0.35) else b.icon:SetVertexColor(1, 1, 1) end
		if b.id and C_Spell and C_Spell.GetSpellCooldown then
			local ok, cd = pcall(C_Spell.GetSpellCooldown, b.id)
			if ok and cd then pcall(b.cd.SetCooldown, b.cd, cd.startTime, cd.duration) end
		else
			b.cd:Clear()
		end
	end
end

function TT:UpdateSaveEnabled()
	if not holder then return end
	self:RunOutOfCombat("saveEnabled", function()
		local cfg = TT.db.save
		if TT.unlocked then
			UnregisterStateDriver(holder, "visibility")
			holder:Show()
		elseif cfg.enabled then
			RegisterStateDriver(holder, "visibility", "[group] show; hide")
		else
			UnregisterStateDriver(holder, "visibility")
			holder:Hide()
		end
		TT:UpdateSaveTarget()
	end)
end

-- /ttools healer [Name|auto]: pick the healer (no name = your target).
function TT:SetHealer(arg)
	arg = strtrim(arg or "")
	if arg == "auto" or arg == "clear" then
		self.db.save.healer = nil
		self:Print("Healer save: picking the healer automatically.")
	else
		local name = arg ~= "" and arg or UnitNameSafe("target")
		if not name then return self:Print("Target your healer and type /ttools healer, or /ttools healer Name.") end
		self.db.save.healer = name
		self:Print("Healer save: your healer is " .. name .. ". /ttools healer auto to go back to automatic.")
	end
	self:UpdateSaveTarget()
end

function TT:SetupSaves()
	local _, class = UnitClass("player")
	if class ~= "PALADIN" then return end
	local SIZE = 36
	holder = CreateFrame("Frame", "TitanToolsSave", UIParent)
	holder:SetSize(SIZE * 3 + 8, SIZE + 18)
	holder.name = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	holder.name:SetPoint("TOP", holder, "TOP", 0, -1)

	for i, save in ipairs(TT.SAVES) do
		local b = CreateFrame("Button", "TitanToolsSave" .. save.key:upper(), holder, "SecureActionButtonTemplate")
		b:SetSize(SIZE, SIZE)
		b:SetPoint("BOTTOMLEFT", (i - 1) * (SIZE + 4), 0)
		b:RegisterForClicks("AnyUp", "AnyDown")
		b:SetAttribute("useOnKeyDown", false)
		b.save = save
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetAllPoints()
		b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
		b.border = b:CreateTexture(nil, "OVERLAY")
		b.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
		b.border:SetPoint("TOPLEFT", -SIZE * 0.3, SIZE * 0.3)
		b.border:SetPoint("BOTTOMRIGHT", SIZE * 0.3, -SIZE * 0.3)
		b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
		b:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
		b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
		b.cd:SetAllPoints()
		b:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			if self.id then GameTooltip:SetSpellByID(self.id) else GameTooltip:SetText(save.label .. " (not learned)") end
			local n = healerUnit and UnitNameSafe(healerUnit)
			GameTooltip:AddLine(n and ("Casts on your healer: " .. n) or "No healer found in your group.", 0.4, 1, 0.4, true)
			GameTooltip:AddLine("Pick one: target them and type /ttools healer. Keys: Keybindings > AddOns > TitanTools.",
				0.6, 0.6, 0.6, true)
			GameTooltip:Show()
		end)
		b:HookScript("OnLeave", GameTooltip_Hide)
		buttons[i] = b
	end

	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED",
		"PLAYER_ENTERING_WORLD" }) do
		ev:RegisterEvent(e)
	end
	ev:SetScript("OnEvent", function() TT:UpdateSaveTarget() end)
	local look = CreateFrame("Frame")
	for _, e in ipairs({ "SPELL_UPDATE_COOLDOWN", "UNIT_FLAGS", "UNIT_HEALTH", "PLAYER_REGEN_DISABLED" }) do
		look:RegisterEvent(e)
	end
	look:SetScript("OnEvent", function() TT:UpdateSaveLook() end)
	C_Timer.NewTicker(0.5, function()
		if holder:IsVisible() then TT:UpdateSaveLook() end
	end)

	self:RegisterMovable(holder, "save", "Healer save", { "CENTER", UIParent, "CENTER", 0, -230 })
	self:UpdateSaveEnabled()
end
