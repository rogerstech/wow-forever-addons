-- TitanTools: defensive cooldown bar for tanks.
--
-- A row of your defensive (and taunt) spells with a cooldown sweep. Ready spells are in
-- full colour and flash once when they come back; spells on cooldown are greyed out; a
-- gold border means its effect is on you right now. Display only (your action bars still
-- do the casting), so it never touches anything combat-protected. Only spells you know
-- are shown, so the same list works at any level.
local ADDON, TT = ...

-- Per class: each entry lists every rank's spell ID, lowest first.
TT.DEFENSIVES = {
	PALADIN = {
		{ 498, 5573 },            -- Divine Protection
		{ 642, 1020 },            -- Divine Shield
		{ 633, 2800, 10310 },     -- Lay on Hands
		{ 1022, 5599, 10278 },    -- Blessing of Protection
		{ 19752 },                -- Divine Intervention
		{ 1044 },                 -- Blessing of Freedom
		{ 853, 5588, 5589, 10308 }, -- Hammer of Justice
		{ 31789 }, { 62124 },     -- Righteous Defense / Hand of Reckoning, if Forever has them
	},
	WARRIOR = {
		{ 871 },                  -- Shield Wall
		{ 12975 },                -- Last Stand
		{ 2565 },                 -- Shield Block
		{ 355 },                  -- Taunt
		{ 694, 7400, 7402, 20559, 20560 }, -- Mocking Blow
		{ 1161 },                 -- Challenging Shout
		{ 18499 },                -- Berserker Rage
	},
	DRUID = {
		{ 22842, 22895, 22896 },  -- Frenzied Regeneration
		{ 22812 },                -- Barkskin
		{ 6795 },                 -- Growl
		{ 5209 },                 -- Challenging Roar
		{ 5229 },                 -- Enrage
	},
}

local bar
local icons = {}
local SIZE = 34

local function Secret(v) return issecretvalue and issecretvalue(v) or false end

local function Known(id)
	if C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(id) then return true end
	return IsPlayerSpell and IsPlayerSpell(id) or false
end

local function Best(ids)
	for i = #ids, 1, -1 do
		if Known(ids[i]) then return ids[i] end
	end
end

-- Is the spell's effect on you (any rank)? nil = can't tell.
local function Active(ids)
	if not (C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID) then return nil end
	for _, id in ipairs(ids) do
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
		if not ok or Secret(aura) then return nil end
		if aura then return true end
	end
	return false
end

local function NewIcon(i)
	local f = CreateFrame("Frame", nil, bar)
	f:SetSize(SIZE, SIZE)
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetAllPoints()
	f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	f.border = f:CreateTexture(nil, "OVERLAY")
	f.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	f.border:SetPoint("TOPLEFT", -SIZE * 0.3, SIZE * 0.3)
	f.border:SetPoint("BOTTOMRIGHT", SIZE * 0.3, -SIZE * 0.3)
	f.active = f:CreateTexture(nil, "OVERLAY", nil, 2)
	f.active:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	f.active:SetBlendMode("ADD")
	f.active:SetVertexColor(1, 0.82, 0)
	f.active:SetAllPoints()
	f.active:Hide()
	f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
	f.cd:SetAllPoints()
	f.cd:SetDrawEdge(false)
	-- "Ready" flash when a cooldown ends.
	f.flash = f:CreateTexture(nil, "OVERLAY", nil, 3)
	f.flash:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
	f.flash:SetBlendMode("ADD")
	f.flash:SetAllPoints()
	f.flash:SetAlpha(0)
	local ag = f.flash:CreateAnimationGroup()
	local a1 = ag:CreateAnimation("Alpha")
	a1:SetFromAlpha(0); a1:SetToAlpha(1); a1:SetDuration(0.2); a1:SetOrder(1)
	local a2 = ag:CreateAnimation("Alpha")
	a2:SetFromAlpha(1); a2:SetToAlpha(0); a2:SetDuration(0.6); a2:SetOrder(2)
	f.pulse = ag
	f.cd:SetScript("OnCooldownDone", function() if TT.db.cds.flash then ag:Play() end end)
	f:EnableMouse(true)
	f:SetScript("OnEnter", function(self)
		if not self.id then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetSpellByID(self.id)
		GameTooltip:Show()
	end)
	f:SetScript("OnLeave", GameTooltip_Hide)
	icons[i] = f
	return f
end

function TT:LayoutCooldowns()
	if not bar then return end
	local _, class = UnitClass("player")
	local list = TT.DEFENSIVES[class] or {}
	local n = 0
	for _, ids in ipairs(list) do
		local id = Best(ids)
		if id then
			n = n + 1
			local f = icons[n] or NewIcon(n)
			f.id, f.ids = id, ids
			f.icon:SetTexture(C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id) or nil)
			f:ClearAllPoints()
			f:SetPoint("LEFT", (n - 1) * (SIZE + 4), 0)
			f:Show()
		end
	end
	for i = n + 1, #icons do icons[i]:Hide(); icons[i].id = nil end
	bar.count = n
	bar:SetSize(math.max(1, n) * (SIZE + 4) - 4, SIZE)
	bar.empty:SetShown(n == 0 and TT.unlocked)
	self:UpdateCooldowns()
end

function TT:UpdateCooldowns()
	if not bar or not bar:IsShown() then return end
	for _, f in ipairs(icons) do
		if f:IsShown() and f.id then
			local onCD
			if C_Spell and C_Spell.GetSpellCooldown then
				local ok, cd = pcall(C_Spell.GetSpellCooldown, f.id)
				if ok and cd then
					if Secret(cd.duration) or Secret(cd.startTime) then
						pcall(f.cd.SetCooldown, f.cd, cd.startTime, cd.duration)
					elseif cd.duration and cd.duration > 1.6 then
						-- A real cooldown (the global cooldown is left out, so it doesn't flash every press).
						f.cd:SetCooldown(cd.startTime, cd.duration)
						onCD = (cd.startTime + cd.duration - GetTime()) > 0
					elseif f.cd:IsShown() and not f.cdReal then
						f.cd:Clear()
					end
					f.cdReal = onCD
				end
			end
			f.icon:SetDesaturated(onCD and true or false)
			f.icon:SetAlpha(onCD and 0.75 or 1)
			f.active:SetShown(Active(f.ids) == true)
		end
	end
end

function TT:UpdateCooldownsEnabled()
	if not bar then return end
	local cfg = self.db.cds
	local show = TT.unlocked or (cfg.enabled and (cfg.solo or IsInGroup()))
	bar:SetShown(show and true or false)
	self:LayoutCooldowns()
end

function TT:SetupCooldowns()
	local _, class = UnitClass("player")
	if not TT.DEFENSIVES[class] then return end
	bar = CreateFrame("Frame", "TitanToolsCooldowns", UIParent)
	bar:SetSize(SIZE, SIZE)
	bar.empty = bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	bar.empty:SetPoint("LEFT")
	bar.empty:SetText("Defensive cooldowns")

	local ev = CreateFrame("Frame")
	ev:RegisterEvent("SPELLS_CHANGED")
	ev:RegisterEvent("LEARNED_SPELL_IN_TAB")
	ev:RegisterEvent("GROUP_ROSTER_UPDATE")
	ev:RegisterEvent("PLAYER_ENTERING_WORLD")
	ev:SetScript("OnEvent", function() TT:UpdateCooldownsEnabled() end)
	local cd = CreateFrame("Frame")
	cd:RegisterEvent("SPELL_UPDATE_COOLDOWN")
	cd:RegisterUnitEvent("UNIT_AURA", "player")
	cd:SetScript("OnEvent", function() TT:UpdateCooldowns() end)
	C_Timer.NewTicker(0.5, function() TT:UpdateCooldowns() end)

	self:RegisterMovable(bar, "cds", "Defensive cooldowns", { "CENTER", UIParent, "CENTER", 0, -140 })
	self:UpdateCooldownsEnabled()
end
