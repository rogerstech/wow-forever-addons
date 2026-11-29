-- TitanUnits: your own cast bar. It stands on its own: drag it anywhere and make it any size.
--
--   [icon][ Flash of Light                 1.2 / 2.5 ]   (red block at the end = your latency)
--
-- Unlock it (/tunits unlock, or /tui > TitanUnits > Cast bar) and a green box shows where it is:
--   drag = move, mouse wheel = width, Shift + wheel = height, Ctrl + wheel = scale.
-- Gold = casting, green = channelling (or the cast went off), red = interrupted / failed.
-- Blizzard's own player cast bar is made invisible (not hidden: Blizzard shows it mid-fight,
-- when addons may not touch its frame).
local ADDON, TU = ...

local DEFAULTS = {
	enabled = true,
	hideBlizzard = true,
	width = 260,       -- bar only; the icon sits to its left
	height = 22,
	scale = 1,
	icon = true,
	timeText = true,
	latency = true,
	locked = true,
	-- pos = { x, y }  top-left in screen pixels, once moved
}

local holder, cb, mover

function TU:CastCfg()
	local db = self.db
	db.pcast = type(db.pcast) == "table" and db.pcast or {}
	for k, v in pairs(DEFAULTS) do
		if db.pcast[k] == nil then db.pcast[k] = v end
	end
	return db.pcast
end

local function Clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- While unlocked and nothing is being cast, show a sample so you can see what you're placing.
local function Preview(bar)
	local c = TU:CastCfg()
	if c.locked or not c.enabled then
		bar.isPreview = false
		bar:Hide()
		return
	end
	bar.isPreview = true
	bar:SetMinMaxValues(0, 1)
	bar:SetValue(0.6)
	bar:GetStatusBarTexture():SetVertexColor(1, 0.75, 0.1)
	bar.icon:SetTexture("Interface\\Icons\\Spell_Holy_HolyBolt")
	bar.text:SetText("Your cast bar")
	bar.time:SetText(c.timeText and "1.0 / 2.5" or "")
	bar:Show()
end

---------------------------------------------------------------------------
-- Blizzard's player cast bar: alpha 0 (allowed in combat), put back to 0 whenever Blizzard
-- changes it.
local blizzHooked = false
local function BlizzardHidden()
	local c = TU:CastCfg()
	return c.enabled and c.hideBlizzard
end

function TU:ApplyBlizzardCast()
	local b = _G.PlayerCastingBarFrame
	if not b then return end
	if not blizzHooked then
		blizzHooked = true
		hooksecurefunc(b, "SetAlpha", function(f, a)
			if TU.settingCastAlpha then return end
			if BlizzardHidden() and a ~= 0 then
				TU.settingCastAlpha = true
				f:SetAlpha(0)
				TU.settingCastAlpha = false
			end
		end)
	end
	self.settingCastAlpha = true
	b:SetAlpha(BlizzardHidden() and 0 or 1)
	self.settingCastAlpha = false
end

---------------------------------------------------------------------------
-- Layout (this is a plain frame, not a secure one, so it can change any time, even in combat).
function TU:ApplyCast()
	if not holder then return end
	local c = self:CastCfg()
	local w, h = c.width, c.height
	local iconW = c.icon and (h + 3) or 0
	holder:SetScale(c.scale)
	holder:SetSize(w + iconW, h)
	holder:ClearAllPoints()
	if c.pos then
		local s = holder:GetEffectiveScale()
		holder:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", c.pos.x / s, c.pos.y / s)
	else
		holder:SetPoint("CENTER", UIParent, "BOTTOM", 0, 230)
	end

	cb:ClearAllPoints()
	cb:SetPoint("TOPLEFT", holder, "TOPLEFT", iconW, 0)
	cb:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
	cb.icon:ClearAllPoints()
	cb.icon:SetSize(h, h)
	cb.icon:SetPoint("LEFT", holder, "LEFT", 0, 0)
	cb.icon:SetShown(c.icon)

	local font = h >= 30 and "GameFontHighlightLarge" or (h >= 20 and "GameFontHighlight" or "GameFontHighlightSmall")
	cb.text:SetFontObject(font)
	cb.time:SetFontObject(font)
	cb.text:ClearAllPoints()
	cb.text:SetPoint("LEFT", 6, 0)
	cb.text:SetPoint("RIGHT", c.timeText and -70 or -6, 0)
	cb.time:SetShown(c.timeText)
	cb.showTotal = true
	cb.showLatency = c.latency
	if not c.latency then cb.lag:Hide() end

	mover:SetShown(c.enabled and not c.locked)
	holder:SetShown(c.enabled)
	self:ApplyBlizzardCast()
	if not cb.live then
		TU.CastIdle(cb)
	end
end

local function SavePos()
	local s = holder:GetEffectiveScale()
	TU:CastCfg().pos = { x = holder:GetLeft() * s, y = holder:GetTop() * s }
end

function TU:SetCastLocked(locked)
	self:CastCfg().locked = locked
	self:ApplyCast()
end

function TU:ResetCast()
	local c = self:CastCfg()
	c.pos = nil
	for _, k in ipairs({ "width", "height", "scale" }) do c[k] = DEFAULTS[k] end
	self:ApplyCast()
end

function TU:TestCast()
	local c = self:CastCfg()
	if not c.enabled then return self:Print("the TitanUnits cast bar is turned off (/tui units).") end
	self:FakeCast(cb, "Test cast")
end

---------------------------------------------------------------------------
function TU:SetupCast()
	self:CastCfg()
	holder = CreateFrame("Frame", "TitanUnitsPlayerCast", UIParent)
	holder:SetFrameStrata("HIGH")
	holder:SetMovable(true)
	holder:SetClampedToScreen(true)

	cb = self:NewCastBar(holder)
	cb.playerColors = true
	cb.successFlash = true
	cb.idle = Preview
	self.playerCast = cb

	-- The green box is only there while unlocked; the rest of the time the bar ignores the mouse.
	mover = CreateFrame("Frame", nil, holder, "BackdropTemplate")
	mover:SetPoint("TOPLEFT", -3, 3)
	mover:SetPoint("BOTTOMRIGHT", 3, -3)
	mover:SetFrameLevel(cb:GetFrameLevel() + 10)
	mover:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
	mover:SetBackdropColor(0.2, 0.8, 0.3, 0.15)
	mover:SetBackdropBorderColor(0.2, 0.8, 0.3, 1)
	mover:EnableMouse(true)
	mover:EnableMouseWheel(true)
	mover:RegisterForDrag("LeftButton")
	local label = mover:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	label:SetPoint("BOTTOMLEFT", mover, "TOPLEFT", 2, 3)
	label:SetText("Cast bar  |cffffffff(drag = move, wheel = width, Shift+wheel = height, Ctrl+wheel = scale, right-click = test)|r")
	mover:SetScript("OnDragStart", function() holder:StartMoving() end)
	mover:SetScript("OnDragStop", function()
		holder:StopMovingOrSizing()
		SavePos()
		TU:ApplyCast()
	end)
	mover:SetScript("OnMouseWheel", function(_, d)
		local c = TU:CastCfg()
		if not c.pos then SavePos() end   -- keep the top-left corner where it is while resizing
		if IsShiftKeyDown() then
			c.height = Clamp(c.height + d, 10, 50)
		elseif IsControlKeyDown() then
			c.scale = Clamp(math.floor((c.scale + d * 0.05) * 100 + 0.5) / 100, 0.5, 2)
		else
			c.width = Clamp(c.width + d * 10, 80, 600)
		end
		TU:ApplyCast()
	end)
	mover:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" then TU:TestCast() end
	end)
	mover:SetScript("OnEnter", function(self)
		local c = TU:CastCfg()
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("TitanUnits cast bar")
		GameTooltip:AddLine(("Width %d   Height %d   Scale %d%%"):format(c.width, c.height, c.scale * 100), 1, 1, 1)
		GameTooltip:AddLine("Lock it in /tui > TitanUnits > Cast bar, or /tunits lock.", 0.7, 0.7, 0.7)
		GameTooltip:Show()
	end)
	mover:SetScript("OnLeave", GameTooltip_Hide)

	self:ApplyCast()

	local ev = CreateFrame("Frame")
	for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_DELAYED",
		"UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_SUCCEEDED",
		"UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_CHANNEL_UPDATE" }) do
		pcall(ev.RegisterUnitEvent or ev.RegisterEvent, ev, e, "player")
	end
	ev:RegisterEvent("PLAYER_ENTERING_WORLD")
	ev:SetScript("OnEvent", function(_, event, unit, guid)
		if event ~= "PLAYER_ENTERING_WORLD" and unit ~= "player" then return end
		if not TU:CastCfg().enabled then return end
		if event == "PLAYER_ENTERING_WORLD" then
			TU:ApplyBlizzardCast()
			event, guid = nil, nil
		end
		local ok, err = pcall(TU.DrawCast, TU, cb, "player", event, guid)
		if not ok and not TU.castWarned then
			TU.castWarned = true
			TU:Print("cast bar error (please send this): " .. tostring(err))
		end
	end)
end
