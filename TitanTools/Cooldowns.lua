-- TitanTools: defensive cooldown bar for tanks.
--
-- A row of your defensive (and taunt) spells with a cooldown sweep. Ready spells are in
-- full colour and flash once when they come back; spells on cooldown are greyed out; a
-- gold border means its effect is on you right now. Display only (your action bars still
-- do the casting), so it never touches anything combat-protected. Only spells you know
-- are shown, so the same list works at any level.
local ADDON, TT = ...

-- Per class: the spell's name (looked up in your spellbook) and every rank's Classic spell ID
-- as a fallback, lowest first.
TT.DEFENSIVES = {
	PALADIN = {
		{ "Divine Protection", 498, 5573 },
		{ "Divine Shield", 642, 1020 },
		{ "Lay on Hands", 633, 2800, 10310 },
		{ "Blessing of Protection", 1022, 5599, 10278 },
		{ "Hand of Protection", 1022 },
		{ "Divine Intervention", 19752 },
		{ "Blessing of Freedom", 1044 },
		{ "Hand of Freedom", 1044 },
		{ "Hammer of Justice", 853, 5588, 5589, 10308 },
		{ "Righteous Defense", 31789 },
		{ "Hand of Reckoning", 62124 },
	},
	WARRIOR = {
		{ "Shield Wall", 871 },
		{ "Last Stand", 12975 },
		{ "Shield Block", 2565 },
		{ "Taunt", 355 },
		{ "Mocking Blow", 694, 7400, 7402, 20559, 20560 },
		{ "Challenging Shout", 1161 },
		{ "Berserker Rage", 18499 },
	},
	DRUID = {
		{ "Frenzied Regeneration", 22842, 22895, 22896 },
		{ "Barkskin", 22812 },
		{ "Growl", 6795 },
		{ "Challenging Roar", 5209 },
		{ "Enrage", 5229 },
	},
}

local bar
local icons = {}
local SIZE = 34

local function Secret(v) return issecretvalue and issecretvalue(v) or false end

-- entry = { name, id1, id2, ... } -> (spellID you know or nil, list of IDs for the aura check)
local function Best(entry)
	local ids = { unpack(entry, 2) }
	local id = TT.KnownSpell(entry[1], ids)
	if id then table.insert(ids, id) end
	return id, ids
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
	local seen = {}
	for _, entry in ipairs(list) do
		local id, ids = Best(entry)
		if id and not seen[id] then   -- "Blessing of Protection" / "Hand of Protection" can be the same spell
			seen[id] = true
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
	-- Never an invisible bar: if no spell was found, say so (it explains itself with /ttools cds).
	bar.empty:SetShown(n == 0)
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
	bar.empty:SetText("Defensive cooldowns: no spells found (/ttools cds)")

	-- Forever has no LEARNED_SPELL_IN_TAB (registering it threw and stopped the bar from ever
	-- being set up). Events are registered through pcall so one unknown name can't do that again.
	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD" }) do
		pcall(ev.RegisterEvent, ev, e)
	end
	ev:SetScript("OnEvent", function() TT:UpdateCooldownsEnabled() end)
	local cd = CreateFrame("Frame")
	cd:RegisterEvent("SPELL_UPDATE_COOLDOWN")
	cd:RegisterUnitEvent("UNIT_AURA", "player")
	cd:SetScript("OnEvent", function() TT:UpdateCooldowns() end)
	C_Timer.NewTicker(0.5, function() TT:UpdateCooldowns() end)

	self:RegisterMovable(bar, "cds", "Defensive cooldowns", { "CENTER", UIParent, "CENTER", 0, -140 })
	self:UpdateCooldownsEnabled()
end

-- /ttools cds: what the bar found, so a missing bar can be explained.
function TT:CooldownsReport()
	local _, class = UnitClass("player")
	local list = TT.DEFENSIVES[class]
	if not list then self:Print("The defensive cooldown bar has no spell list for your class."); return end
	local cfg = self.db.cds
	self:Print(("Defensive cooldowns: %s, solo %s, bar %s, %d spell(s) on it."):format(
		cfg.enabled and "on" or "OFF", cfg.solo and "yes" or "no",
		bar and (bar:IsShown() and "shown" or "hidden") or "not created", bar and bar.count or 0))
	for _, entry in ipairs(list) do
		local id = Best(entry)
		self:Print(("  %s: %s"):format(entry[1], id and ("found (spell " .. id .. ")") or "not known"))
	end
	if bar and bar:IsShown() then
		local x, y = bar:GetCenter()
		self:Print(("  Bar centre at %d, %d. /ttools unlock shows it as a green box you can drag."):format(x or 0, y or 0))
	end
end
