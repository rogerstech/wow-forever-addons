-- TitanTools: defensive cooldown bar for tanks.
--
-- A row of your defensive (and taunt) spells with a cooldown sweep. Ready spells are in
-- full colour and flash once when they come back; spells on cooldown are greyed out; a
-- gold border means its effect is on you right now.
--
-- The buttons are real secure spell buttons: left-click (or a key from Keybindings >
-- AddOns > TitanTools) casts the spell, on your target for taunts. Customise them like an
-- action bar, out of combat: drag a spell from your spellbook onto the bar to add it (drop
-- it on a button to put it there), Shift-drag a button to move it or drag it off to remove
-- it. TitanUI's TitanTools page has a tick box per spell and a reset. The layout is saved
-- per class, and only spells you know are shown, so the same list works at any level.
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
local MAX_BUTTONS = 12

local function Secret(v) return issecretvalue and issecretvalue(v) or false end

for i = 1, MAX_BUTTONS do
	_G["BINDING_NAME_CLICK TitanToolsCD" .. i .. ":LeftButton"] = "Defensive cooldown bar: button " .. i
end

-- The built-in entry for a spell name, for its fallback IDs.
local function Entry(name)
	local _, class = UnitClass("player")
	for _, e in ipairs(TT.DEFENSIVES[class] or {}) do
		if e[1] == name then return e end
	end
end

-- name -> (spellID you know or nil, list of IDs for the aura check)
local function Best(name)
	local e = Entry(name)
	local ids = e and { unpack(e, 2) } or {}
	local id = TT.KnownSpell(name, ids)
	if id then table.insert(ids, id) end
	return id, ids
end

-- The ordered list of spell names on the bar for your class (saved per class; the
-- built-in list until you change it).
function TT:CooldownList()
	local _, class = UnitClass("player")
	local cfg = self.db.cds
	cfg.layout = cfg.layout or {}
	if not cfg.layout[class] then
		local list = {}
		for _, e in ipairs(TT.DEFENSIVES[class] or {}) do table.insert(list, e[1]) end
		cfg.layout[class] = list
	end
	return cfg.layout[class]
end

function TT:CooldownHas(name)
	for _, n in ipairs(self:CooldownList()) do if n == name then return true end end
	return false
end

-- Add (at position pos, default the end), or move an existing one there.
function TT:CooldownAdd(name, pos)
	local list = self:CooldownList()
	for i = #list, 1, -1 do
		if list[i] == name then
			table.remove(list, i)
			if pos and i < pos then pos = pos - 1 end
		end
	end
	pos = math.max(1, math.min(pos or #list + 1, #list + 1))
	table.insert(list, pos, name)
	self:UpdateCooldownsEnabled()
end

function TT:CooldownRemove(name)
	local list = self:CooldownList()
	for i = #list, 1, -1 do if list[i] == name then table.remove(list, i) end end
	self:UpdateCooldownsEnabled()
end

function TT:CooldownReset()
	local _, class = UnitClass("player")
	if self.db.cds.layout then self.db.cds.layout[class] = nil end
	self:UpdateCooldownsEnabled()
end

-- Every spell the settings page offers a tick box for: the built-in list plus anything
-- you've added yourself.
function TT:CooldownChoices()
	local _, class = UnitClass("player")
	local out, seen = {}, {}
	for _, e in ipairs(TT.DEFENSIVES[class] or {}) do
		if not seen[e[1]] then seen[e[1]] = true; table.insert(out, e[1]) end
	end
	for _, n in ipairs(self:CooldownList()) do
		if not seen[n] then seen[n] = true; table.insert(out, n) end
	end
	return out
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

local function SpellNameOf(id)
	if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
	return GetSpellInfo and (GetSpellInfo(id)) or nil
end

-- The spell on the cursor (from the spellbook, an action bar or this bar), or nil.
local function CursorSpell()
	local kind, a, b, c = GetCursorInfo()
	local id
	if kind == "spell" then
		id = c or (type(b) == "number" and b) or nil
		if not id and a and C_SpellBook and C_SpellBook.GetSpellBookItemInfo and Enum and Enum.SpellBookSpellBank then
			local item = C_SpellBook.GetSpellBookItemInfo(a, Enum.SpellBookSpellBank.Player)
			id = item and item.spellID
		end
	elseif kind == "action" and GetActionInfo then
		local t, aid = GetActionInfo(a)
		if t == "spell" then id = aid end
	end
	return id and SpellNameOf(id)
end

local function PickUp(id)
	if C_Spell and C_Spell.PickupSpell then pcall(C_Spell.PickupSpell, id)
	elseif PickupSpell then pcall(PickupSpell, id) end
end

-- A spell dropped on the bar (pos = the button it landed on, nil = the end).
local function Drop(pos)
	local name = CursorSpell()
	if not name then return end
	if InCombatLockdown() then return TT:Print("Can't change the cooldown bar in combat.") end
	ClearCursor()
	TT:CooldownAdd(name, pos)
end

local function NewIcon(i)
	local f = CreateFrame("Button", "TitanToolsCD" .. i, bar, "SecureActionButtonTemplate")
	f:SetSize(SIZE, SIZE)
	f:RegisterForClicks("AnyUp", "AnyDown")
	f:SetAttribute("useOnKeyDown", false)
	f:RegisterForDrag("LeftButton")
	f.index = i
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetAllPoints()
	f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	f.border = f:CreateTexture(nil, "OVERLAY")
	f.border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	f.border:SetPoint("TOPLEFT", -SIZE * 0.3, SIZE * 0.3)
	f.border:SetPoint("BOTTOMRIGHT", SIZE * 0.3, -SIZE * 0.3)
	f:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	f:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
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

	-- Shift-drag picks the spell up (off the bar); drop it on another button to move it
	-- there, anywhere else to remove it. Plain drags do nothing, so a click can't lose it.
	f:SetScript("OnDragStart", function(self)
		if InCombatLockdown() or not self.name or not IsShiftKeyDown() then return end
		local id, name = self.id, self.name
		TT:CooldownRemove(name)
		PickUp(id)
	end)
	f:SetScript("OnReceiveDrag", function(self) Drop(self.index) end)
	-- Releasing a carried spell over a button arrives as a click, not a drag.
	-- The cast is switched off for that click so dropping a spell never casts one.
	f:HookScript("PreClick", function(self)
		if GetCursorInfo() and CursorSpell() and not InCombatLockdown() then
			self.dropping = true
			self:SetAttribute("type", nil)
		end
	end)
	f:HookScript("PostClick", function(self)
		if self.dropping then self.dropping = nil; Drop(self.index) end
	end)

	f:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		if self.id then GameTooltip:SetSpellByID(self.id) else GameTooltip:SetText(self.name or "") end
		GameTooltip:AddLine("Click to cast. Keys: Keybindings > AddOns > TitanTools.", 0.4, 1, 0.4, true)
		GameTooltip:AddLine("Drag spells from your spellbook onto the bar to add them; Shift-drag a button to move or remove it.",
			0.6, 0.6, 0.6, true)
		GameTooltip:Show()
	end)
	f:HookScript("OnLeave", GameTooltip_Hide)
	icons[i] = f
	return f
end

-- Builds the buttons from your layout. Secure buttons can only change out of combat, so
-- callers go through UpdateCooldownsEnabled (which waits for combat to end).
function TT:LayoutCooldowns()
	if not bar or InCombatLockdown() then return end
	local n = 0
	local seen = {}
	for _, name in ipairs(self:CooldownList()) do
		local id, ids = Best(name)
		if id and not seen[id] and n < MAX_BUTTONS then   -- "Blessing of Protection" / "Hand of Protection" can be the same spell
			seen[id] = true
			n = n + 1
			local f = icons[n] or NewIcon(n)
			f.id, f.ids, f.name = id, ids, name
			f:SetAttribute("type", "spell")
			f:SetAttribute("spell", TT.SpellName(id) or name)
			f.icon:SetTexture(C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id) or nil)
			f:ClearAllPoints()
			f:SetPoint("LEFT", (n - 1) * (SIZE + 4), 0)
			f:Show()
		end
	end
	for i = n + 1, #icons do
		local f = icons[i]
		f:Hide()
		f:SetAttribute("type", nil)
		f:SetAttribute("spell", nil)
		f.id, f.name = nil, nil
	end
	bar.count = n
	bar:SetSize(math.max(1, n) * (SIZE + 4) - 4, SIZE)
	if n == 0 then bar:SetWidth(260) end
	-- Never an invisible bar: if no spell was found, say so (it explains itself with /ttools cds).
	bar.empty:SetShown(n == 0)
	self:UpdateCooldowns()
end

-- Every place the game might report this button's cooldown, as { label, start, duration }.
-- On Forever the spellbook's spell ID isn't always the one the cooldown is kept on, so the
-- spell is also asked for by name, by every known rank, and through any action bar slot
-- holding it (the action bars show cooldowns correctly).
local function Sources(f)
	local out = {}
	local function Add(label, start, dur)
		if start ~= nil and dur ~= nil then table.insert(out, { label, start, dur }) end
	end
	local function Spell(label, key)
		if C_Spell and C_Spell.GetSpellCooldown then
			local ok, cd = pcall(C_Spell.GetSpellCooldown, key)
			if ok and type(cd) == "table" then Add(label, cd.startTime, cd.duration) end
		end
	end
	Spell("id " .. f.id, f.id)
	if f.name then Spell("name", f.name) end
	for _, id in ipairs(f.ids or {}) do if id ~= f.id then Spell("id " .. id, id) end end
	if GetSpellCooldown and f.name then
		local ok, st, du = pcall(GetSpellCooldown, f.name)
		if ok then Add("old name", st, du) end
	end
	local slots
	if C_ActionBar and C_ActionBar.FindSpellActionButtons then
		local ok, r = pcall(C_ActionBar.FindSpellActionButtons, f.id)
		if ok and type(r) == "table" then slots = r end
	end
	for _, slot in ipairs(slots or {}) do
		if C_ActionBar and C_ActionBar.GetActionCooldown then
			local ok, cd = pcall(C_ActionBar.GetActionCooldown, slot)
			if ok and type(cd) == "table" then Add("action " .. slot, cd.startTime, cd.duration) end
		elseif GetActionCooldown then
			local ok, st, du = pcall(GetActionCooldown, slot)
			if ok then Add("action " .. slot, st, du) end
		end
	end
	return out
end

-- Cooldown lengths seen out of combat (talents and gear included), by spell name.
local knownDur = {}
-- Our own timers, started when you cast a spell: name -> { start, duration }. In combat the
-- game hides cooldown numbers from addons, so the bar can't read them until combat ends.
local localCD = {}

local function BaseCooldown(f)
	if knownDur[f.name] then return knownDur[f.name] end
	local ms
	if GetSpellBaseCooldown then
		local ok, v = pcall(GetSpellBaseCooldown, f.id)
		if ok and not Secret(v) then ms = v end
	end
	if ms and ms > 1600 then return ms / 1000 end
end

function TT:UpdateCooldowns()
	if not bar or not bar:IsShown() then return end
	local now = GetTime()
	for _, f in ipairs(icons) do
		if f:IsShown() and f.id then
			local onCD, best, secret, readable
			for _, src in ipairs(Sources(f)) do
				local st, du = src[2], src[3]
				if Secret(st) or Secret(du) then
					secret = secret or src
				else
					readable = true
					if du > 1.6 and st + du > now then
						-- A real cooldown (the global cooldown is left out, so it doesn't flash every press).
						if not best or st + du > best[2] + best[3] then best = src end
					end
				end
			end
			local own = localCD[f.name]
			if own and own[1] + own[2] <= now then localCD[f.name] = nil; own = nil end
			if best then
				-- The game's own numbers win whenever we can read them.
				f.cd:SetCooldown(best[2], best[3])
				knownDur[f.name] = best[3]
				localCD[f.name] = nil
				onCD = true
			elseif own then
				if f.shown ~= own then f.cd:SetCooldown(own[1], own[2]); f.shown = own end
				onCD = true
			elseif secret and not readable then
				-- Last resort: hand the hidden numbers to the cooldown widget as they are.
				local done
				if C_Spell and C_Spell.GetSpellCooldownDuration and f.cd.SetCooldownFromDurationObject then
					local ok, d = pcall(C_Spell.GetSpellCooldownDuration, f.id)
					if ok and d then done = pcall(f.cd.SetCooldownFromDurationObject, f.cd, d) end
				end
				if not done then pcall(f.cd.SetCooldown, f.cd, secret[2], secret[3]) end
			elseif f.cdReal then
				f.cd:Clear()
			end
			if not own then f.shown = nil end
			f.cdReal = onCD
			f.icon:SetDesaturated(onCD and true or false)
			f.icon:SetAlpha(onCD and 0.75 or 1)
			f.active:SetShown(Active(f.ids) == true)
		end
	end
end

-- You cast something: if it's on the bar, start its timer ourselves.
local function OnCast(spellID)
	if not spellID or Secret(spellID) then return end
	local name = SpellNameOf(spellID)
	if not name or Secret(name) then return end
	for _, f in ipairs(icons) do
		if f:IsShown() and f.name == name then
			local dur = BaseCooldown(f)
			if dur then localCD[name] = { GetTime(), dur } end
		end
	end
	TT:UpdateCooldowns()
end

-- /ttools cds: what each source says about each button's cooldown right now.
function TT:CooldownsDebug()
	for _, f in ipairs(icons) do
		if f:IsShown() and f.id then
			local parts = {}
			for _, src in ipairs(Sources(f)) do
				local st, du = src[2], src[3]
				if Secret(st) or Secret(du) then
					table.insert(parts, src[1] .. "=secret")
				else
					table.insert(parts, ("%s=%.1f/%.1f"):format(src[1], math.max(0, st + du - GetTime()), du))
				end
			end
			self:Print(("  [%d] %s: %s"):format(f.index, f.name or "?", #parts > 0 and table.concat(parts, ", ") or "no source answered"))
		end
	end
end

-- Show/hide and rebuild. The bar holds secure buttons, so this waits until combat ends.
function TT:UpdateCooldownsEnabled()
	if not bar then return end
	self:RunOutOfCombat("cdsEnabled", function()
		local cfg = TT.db.cds
		local show = TT.unlocked or (cfg.enabled and (cfg.solo or IsInGroup()))
		bar:SetShown(show and true or false)
		TT:LayoutCooldowns()
		if TT.RefreshConfig then TT:RefreshConfig() end
	end)
end

function TT:SetupCooldowns()
	local _, class = UnitClass("player")
	if not TT.DEFENSIVES[class] then return end
	bar = CreateFrame("Frame", "TitanToolsCooldowns", UIParent)
	bar:SetSize(SIZE, SIZE)
	bar:EnableMouse(true)
	bar:SetScript("OnReceiveDrag", function() Drop(nil) end)
	bar:SetScript("OnMouseUp", function() Drop(nil) end)
	bar.empty = bar:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	bar.empty:SetPoint("LEFT")
	bar.empty:SetText("Defensive cooldowns: drag spells here (/ttools cds)")
	for i = 1, MAX_BUTTONS do NewIcon(i):Hide() end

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
	pcall(cd.RegisterUnitEvent, cd, "UNIT_SPELLCAST_SUCCEEDED", "player")
	cd:SetScript("OnEvent", function(_, event, _, _, spellID)
		if event == "UNIT_SPELLCAST_SUCCEEDED" then return OnCast(spellID) end
		TT:UpdateCooldowns()
	end)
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
	for _, name in ipairs(self:CooldownList()) do
		local id = Best(name)
		self:Print(("  %s: %s"):format(name, id and ("found (spell " .. id .. ")") or "not known"))
	end
	if bar and bar:IsShown() then
		local x, y = bar:GetCenter()
		self:Print("Buttons (source=seconds left/duration; use a spell, then run /ttools cds again):")
		self:CooldownsDebug()
		self:Print(("  Bar centre at %d, %d. /ttools unlock shows it as a green box you can drag."):format(x or 0, y or 0))
	end
end
