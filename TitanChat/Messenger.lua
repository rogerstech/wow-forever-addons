-- TitanChat Messenger: a Discord / iMessage-style window for your conversations.
--
-- Conversations down the left (Guild, Party, Raid, Say, public channels, and one entry per
-- person you whisper), message bubbles on the right with a timestamp on every message, and
-- a message box at the bottom. Links work like they do in chat: hover an item, spell or
-- quest for its tooltip, click it to open it, Shift-click to paste it into the box.
-- Player names open a DM (right-click for the usual player menu), and web addresses pop up
-- ready to copy.
--
-- Blizzard's chat keeps running underneath. Forever can hand addons "secret" chat text in
-- combat: the window can still show it, but can't read it, so those messages get a fixed
-- size bubble, aren't saved, and whispers from a secret sender land in "Locked in combat".
local ADDON, TC = ...
local M = {}
TC.Messenger = M

BINDING_HEADER_TITANCHAT = "TitanChat"
BINDING_NAME_TITANCHAT_TOGGLE = "Open / close Messages"
BINDING_NAME_TITANCHAT_REPLY = "Reply to the last whisper in Messages"

local WHITE = "Interface\\Buttons\\WHITE8X8"
local MAX_MSGS = 300     -- kept per conversation
local SIDEBAR_W = 170
local ITEM_H = 24
local HEAD_H = 18        -- sidebar section header
local PAD = 12           -- message area side margin
local BX, BY = 9, 5      -- bubble padding

local function S(v) return issecretvalue and issecretvalue(v) or false end

-- Which chat events land where.
local EVENTS = {
	CHAT_MSG_WHISPER = { kind = "whisper" },
	CHAT_MSG_WHISPER_INFORM = { kind = "whisper", me = true },
	CHAT_MSG_BN_WHISPER = { kind = "bn" },
	CHAT_MSG_BN_WHISPER_INFORM = { kind = "bn", me = true },
	CHAT_MSG_GUILD = { kind = "group", key = "guild" },
	CHAT_MSG_OFFICER = { kind = "group", key = "officer" },
	CHAT_MSG_PARTY = { kind = "group", key = "party" },
	CHAT_MSG_PARTY_LEADER = { kind = "group", key = "party", leader = true },
	CHAT_MSG_RAID = { kind = "group", key = "raid" },
	CHAT_MSG_RAID_LEADER = { kind = "group", key = "raid", leader = true },
	CHAT_MSG_RAID_WARNING = { kind = "group", key = "raid", style = "warn" },
	CHAT_MSG_INSTANCE_CHAT = { kind = "group", key = "instance" },
	CHAT_MSG_INSTANCE_CHAT_LEADER = { kind = "group", key = "instance", leader = true },
	CHAT_MSG_SAY = { kind = "group", key = "say", opt = "dmSay" },
	CHAT_MSG_YELL = { kind = "group", key = "say", style = "yell", opt = "dmSay" },
	CHAT_MSG_EMOTE = { kind = "group", key = "say", style = "emote", opt = "dmSay" },
	CHAT_MSG_TEXT_EMOTE = { kind = "group", key = "say", style = "textemote", opt = "dmSay" },
	CHAT_MSG_CHANNEL = { kind = "channel", opt = "dmChannels" },
}

local GROUPS = {
	guild = { label = "Guild", chatType = "GUILD", order = 1, avail = function() return IsInGuild() end },
	officer = { label = "Officer", chatType = "OFFICER", order = 2, avail = function() return false end },
	party = { label = "Party", chatType = "PARTY", order = 3, avail = function() return IsInGroup() and not IsInRaid() end },
	raid = { label = "Raid", chatType = "RAID", order = 4, avail = function() return IsInRaid() end },
	instance = { label = "Instance", chatType = "INSTANCE_CHAT", order = 5,
		avail = function() return LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) or false end },
	say = { label = "Say", chatType = "SAY", order = 6, avail = function() return true end },
}

local convos            -- key -> conversation (saved per character)
local win, sidebar, list, area, input, placeholder, jump, empty, titleName, titleSub, launcher, urlBox
local rows, items, heads = {}, {}, {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Hex(r, g, b)
	return ("ff%02x%02x%02x"):format(r * 255, g * 255, b * 255)
end

local function ClassHex(cls)
	local c = cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
	if c then return Hex(c.r, c.g, c.b) end
	return "ffd8d8de"
end

local function NameKey(name)
	if Ambiguate then name = Ambiguate(name, "none") end
	return "w:" .. name:lower()
end

local function Short(name)
	return Ambiguate and Ambiguate(name, "short") or name:match("^[^-]+") or name
end

local function BNName(id)
	if C_BattleNet and C_BattleNet.GetAccountInfoByID then
		local ok, info = pcall(C_BattleNet.GetAccountInfoByID, id)
		if ok and type(info) == "table" then return info.accountName or info.battleTag or "Battle.net friend" end
	end
	return "Battle.net friend"
end

local function Label(c)
	if c.kind == "group" then return GROUPS[c.key] and GROUPS[c.key].label or c.key end
	if c.kind == "channel" then return c.name end
	if c.kind == "whisper" then return Short(c.target) end
	if c.kind == "bn" then return BNName(c.target) end
	return "Locked in combat"
end

local function Subtitle(c)
	if c.kind == "whisper" then return "Direct message" end
	if c.kind == "bn" then return "Battle.net direct message" end
	if c.kind == "channel" then return c.chanNum and ("Channel " .. c.chanNum) or "Channel" end
	if c.kind == "locked" then return "Whispers that arrived while chat was locked in combat" end
	if c.key == "say" then return "Say, yell and emotes near you" end
	return (Label(c)) .. " chat"
end

-- "9:41 PM" today, "Mon 9:41 PM" this week, "Nov 28 9:41 PM" before that.
local function Stamp(t)
	local clock = TC.db.dmClock == "24" and "%H:%M" or "%I:%M %p"
	local s = date(clock, t):gsub("^0", "")
	local today = date("%Y%m%d")
	if date("%Y%m%d", t) == today then return s end
	if time() - t < 6 * 86400 then return date("%a ", t) .. s end
	return date("%b %d ", t):gsub(" 0", " ") .. s
end

-- Web addresses become clickable links that open a copy box.
local function WrapURL(w)
	return "|cff4fb4ff|Htitanurl:" .. w .. "|h" .. w .. "|h|r"
end

local function Linkify(text)
	return (text:gsub("(%S+)", function(w)
		if w:find("|", 1, true) then return nil end
		if w:match("^https?://") or w:match("^www%.[%w%-]+%.%a") or w:match("^[%w%-]+%.%a%a+/%S") then
			return WrapURL(w)
		end
	end))
end

local function Prep(text)
	if C_ChatInfo and C_ChatInfo.ReplaceIconAndGroupExpressions then
		local ok, r = pcall(C_ChatInfo.ReplaceIconAndGroupExpressions, text)
		if ok and type(r) == "string" and not S(r) then text = r end
	end
	return Linkify(text)
end

local function Convo(key, init)
	local c = convos[key]
	if not c then
		c = init or {}
		c.key, c.msgs, c.unread, c.last = key, {}, 0, 0
		convos[key] = c
	end
	return c
end

local function Counts(c)
	-- Say and public channels are too busy to count toward the launcher badge.
	return c.kind == "whisper" or c.kind == "bn" or c.kind == "locked"
		or (c.kind == "group" and c.key ~= "say")
end

---------------------------------------------------------------------------
-- Incoming messages
---------------------------------------------------------------------------
local dirty = false
local function Changed()
	if dirty then return end
	dirty = true
	C_Timer.After(0, function()
		dirty = false
		M:UpdateLauncher()
		if win and win:IsShown() then M:RenderSidebar(); M:RenderMessages() end
	end)
end

function M:OnChat(event, text, sender, _, _, _, _, _, chanNum, chanBase, _, _, guid, bnID)
	local spec = EVENTS[event]
	local db = TC.db
	if not spec or not convos or not db or not db.dm then return end
	if spec.opt and not db[spec.opt] then return end

	local c
	if spec.kind == "whisper" then
		if S(sender) or not sender or sender == "" then
			c = Convo("locked", { kind = "locked" })
		else
			c = Convo(NameKey(sender), { kind = "whisper" })
			c.target = sender
		end
	elseif spec.kind == "bn" then
		if S(bnID) or not bnID or bnID == 0 then
			c = Convo("locked", { kind = "locked" })
		else
			c = Convo("bn:" .. bnID, { kind = "bn", target = bnID })
		end
	elseif spec.kind == "group" then
		c = Convo(spec.key, { kind = "group" })
	else
		if S(chanBase) or not chanBase or chanBase == "" then return end
		local short = chanBase:match("^(.-)%s+%-%s") or chanBase
		c = Convo("ch:" .. short:lower(), { kind = "channel", name = short })
		if not S(chanNum) and type(chanNum) == "number" and chanNum > 0 then c.chanNum = chanNum end
	end

	local me = spec.me
	if not me and spec.kind ~= "bn" and not S(sender) and sender then
		me = Short(sender) == UnitName("player")
	end
	local cls
	if not S(guid) and type(guid) == "string" and guid ~= "" then
		local ok, _, englishClass = pcall(GetPlayerInfoByGUID, guid)
		if ok and type(englishClass) == "string" then cls = englishClass end
	end
	if c.kind == "whisper" and cls then c.cls = cls end  -- inform events carry the other person's GUID

	local m = { t = time(), me = me or nil, style = spec.style, leader = spec.leader }
	if S(text) or S(sender) then
		m.secret, m.text, m.from = true, text, sender
	else
		m.text = Prep(text or "")
		if spec.kind ~= "bn" then m.from = sender end
		if me then m.cls = select(2, UnitClass("player")) else m.cls = cls end
	end
	table.insert(c.msgs, m)
	while #c.msgs > MAX_MSGS do table.remove(c.msgs, 1) end
	c.last = m.t

	if (c.kind == "whisper" or c.kind == "bn") and not me then M.lastTell = c.key end
	local viewing = win and win:IsShown() and M.active == c.key
	if viewing and M.scroll > 0 then M.scroll = M.scroll + 1 end  -- keep your place while scrolled up
	if not me and not viewing then
		c.unread = c.unread + 1
		if Counts(c) and launcher then launcher.pulse:Play() end
		if (c.kind == "whisper" or c.kind == "bn") and db.dmAutoOpen and not (win and win:IsShown()) then
			M:Open(c.key)
		end
	end
	Changed()
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
local function Fail(err)
	TC:Print("couldn't send that: " .. tostring(err))
end

local function SendTo(c, msg)
	if not c or msg == "" then return end
	local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	local ok, err = true, nil
	if c.kind == "whisper" then
		ok, err = pcall(send, msg, "WHISPER", nil, c.target)
	elseif c.kind == "bn" then
		local bn = BNSendWhisper or (C_BattleNet and C_BattleNet.SendWhisper)
		if bn then ok, err = pcall(bn, c.target, msg) end
	elseif c.kind == "channel" then
		local num = c.chanNum
		if not num then num = GetChannelName(c.name) end
		if not num or num == 0 then return TC:Print("you're not in " .. c.name .. " right now.") end
		ok, err = pcall(send, msg, "CHANNEL", nil, num)
	elseif c.kind == "group" then
		ok, err = pcall(send, msg, GROUPS[c.key].chatType)
	else
		return TC:Print("can't reply from here: use Blizzard chat, or open the person's DM.")
	end
	if not ok then Fail(err) end
end

local SLASH_GROUP = { g = "guild", guild = "guild", o = "officer", officer = "officer", p = "party", party = "party",
	ra = "raid", raid = "raid", i = "instance", instance = "instance", s = "say", say = "say" }

-- Typed text: a few chat commands work here; anything else goes to Blizzard's chat box.
function M:Submit(text)
	text = strtrim(text or "")
	if text == "" then return end
	local cmd, rest = text:match("^/(%S+)%s*(.*)$")
	if not cmd then return SendTo(convos[self.active], text) end
	cmd = cmd:lower()
	if cmd == "w" or cmd == "whisper" or cmd == "t" or cmd == "tell" or cmd == "send" then
		local name, msg = rest:match("^(%S+)%s+(.+)$")
		if name then
			local c = self:OpenWhisper(name)
			return SendTo(c, msg)
		end
	elseif cmd == "r" or cmd == "reply" then
		local c = self.lastTell and convos[self.lastTell]
		if c and rest ~= "" then self:Select(c.key); return SendTo(c, rest) end
	elseif SLASH_GROUP[cmd] and rest ~= "" then
		local c = Convo(SLASH_GROUP[cmd], { kind = "group" })
		self:Select(c.key)
		return SendTo(c, rest)
	elseif (cmd == "y" or cmd == "yell") and rest ~= "" then
		local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
		local ok, err = pcall(send, rest, "YELL")
		if not ok then Fail(err) end
		return
	end
	-- Other slash commands (/cast, /invite, /dance...) only work from Blizzard's chat box.
	local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
	if open then
		open(text)
		TC:Print("press Enter to run that from the chat box.")
	end
end

---------------------------------------------------------------------------
-- Links
---------------------------------------------------------------------------
local function ShowURL(url)
	if not urlBox then
		urlBox = CreateFrame("Frame", "TitanChatURL", UIParent, "BackdropTemplate")
		urlBox:SetSize(420, 78)
		urlBox:SetPoint("CENTER", 0, 120)
		urlBox:SetFrameStrata("DIALOG")
		urlBox:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
		urlBox:SetBackdropColor(0.05, 0.05, 0.07, 0.96)
		urlBox:SetBackdropBorderColor(0, 0, 0, 1)
		urlBox:EnableMouse(true)
		tinsert(UISpecialFrames, "TitanChatURL")
		local t = urlBox:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		t:SetPoint("TOP", 0, -10)
		t:SetText("Ctrl+C to copy the link, then paste it in your browser")
		local e = CreateFrame("EditBox", nil, urlBox, "BackdropTemplate")
		e:SetPoint("BOTTOMLEFT", 12, 12)
		e:SetPoint("BOTTOMRIGHT", -12, 12)
		e:SetHeight(26)
		e:SetAutoFocus(false)
		e:SetFontObject(ChatFontNormal)
		e:SetTextInsets(6, 6, 0, 0)
		e:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
		e:SetBackdropColor(0, 0, 0, 0.7)
		e:SetBackdropBorderColor(0.3, 0.3, 0.35, 1)
		e:SetScript("OnEscapePressed", function() urlBox:Hide() end)
		e:SetScript("OnEnterPressed", function() urlBox:Hide() end)
		-- Read-only: put the address back if a key changes it.
		e:SetScript("OnTextChanged", function(self, user)
			if user then self:SetText(urlBox.url); self:HighlightText() end
		end)
		urlBox.edit = e
	end
	urlBox.url = url
	urlBox.edit:SetText(url)
	urlBox:Show()
	urlBox.edit:SetFocus()
	urlBox.edit:HighlightText()
end

local function LinkClick(self, link, text, button)
	local kind, rest = link:match("^([^:]+):(.*)$")
	if kind == "titanurl" then return ShowURL(rest) end
	if kind == "player" and button == "LeftButton" and not IsModifiedClick() then
		local name = rest:match("^([^:]+)")
		if name then return M:OpenWhisper(name, true) end
	end
	if SetItemRef then SetItemRef(link, text, button, DEFAULT_CHAT_FRAME) end
end

local TIP_KINDS = { item = true, spell = true, enchant = true, quest = true, achievement = true, talent = true,
	currency = true, unit = true, instancelock = true, battlepet = true, mount = true, glyph = true, keystone = true }

local function LinkEnter(self, link)
	local kind = link:match("^([^:]+)")
	if not TIP_KINDS[kind] then return end
	GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
	if pcall(GameTooltip.SetHyperlink, GameTooltip, link) then GameTooltip:Show() else GameTooltip:Hide() end
end

local function LinkLeave() GameTooltip:Hide() end

-- Shift-clicking an item while the message box is focused pastes the link there.
local lastLink, lastLinkAt
local function InsertHook(link)
	if not (input and input:HasFocus() and type(link) == "string") then return end
	local now = GetTime()
	if lastLink == link and lastLinkAt == now then return end  -- both hooks fired for one click
	lastLink, lastLinkAt = link, now
	input:Insert(link)
end

---------------------------------------------------------------------------
-- Message rows
---------------------------------------------------------------------------
local function NewRow()
	local r = CreateFrame("Frame", nil, area)
	r:EnableMouse(true)
	r:SetHyperlinksEnabled(true)
	r:SetScript("OnHyperlinkClick", LinkClick)
	r:SetScript("OnHyperlinkEnter", LinkEnter)
	r:SetScript("OnHyperlinkLeave", LinkLeave)
	r:EnableMouseWheel(true)
	r:SetScript("OnMouseWheel", function(_, d) M:Scroll(d) end)
	r.bub = r:CreateTexture(nil, "BACKGROUND")
	r.name = r:CreateFontString(nil, "OVERLAY")
	r.time = r:CreateFontString(nil, "OVERLAY")
	r.text = r:CreateFontString(nil, "OVERLAY")
	r.text:SetJustifyV("TOP")
	r.text:SetWordWrap(true)
	if r.text.SetNonSpaceWrap then r.text:SetNonSpaceWrap(true) end
	r.time:SetTextColor(0.5, 0.5, 0.56)
	return r
end

local function SameSender(m, prev)
	if not prev or m.secret or prev.secret then return false end
	return prev.from == m.from and (not prev.me) == (not m.me) and m.t - prev.t < 300
		and prev.style ~= "emote" and prev.style ~= "textemote"
end

local function NameText(m)
	local short = Short(m.from)
	local link = ("|c%s|Hplayer:%s|h%s|h|r"):format(ClassHex(m.cls), m.from, short)
	if m.leader then link = link .. " |cff8a8a96leader|r" end
	if m.style == "warn" then link = link .. " |cffff9a30raid warning|r" end
	return link
end

local function SetText(fs, value)
	if not pcall(fs.SetText, fs, value) then
		fs:SetText("|cff8a8a96(hidden in combat: see Blizzard chat)|r")
	end
end

-- Lays out one message; returns its height.
local function SetRow(r, m, head, width)
	local face, size = TC:FontFace(), TC.db.dmFontSize
	r.name:SetFont(face, size, "")
	r.text:SetFont(face, size, "")
	r.time:SetFont(face, math.max(9, size - 3), "")
	r.name:ClearAllPoints(); r.time:ClearAllPoints(); r.text:ClearAllPoints(); r.bub:ClearAllPoints()

	local action = m.style == "emote" or m.style == "textemote"
	local headH = 0
	if head and not action and m.from then
		headH = size + 6
		r.name:SetPoint("TOPLEFT", PAD + 2, 0)
		if m.secret then SetText(r.name, m.from) else r.name:SetText(NameText(m)) end
		r.name:Show()
	else
		r.name:Hide()
	end

	r.time:SetText(Stamp(m.t))
	r.time:Show()
	r.text:SetMaxLines(0)

	if action then
		-- Emotes: a centred line, no bubble.
		r.bub:Hide()
		r.text:SetJustifyH("CENTER")
		r.text:SetWidth(width - PAD * 2 - 70)
		r.text:SetPoint("TOP", r, "TOP", -20, -2)
		r.text:SetTextColor(1, 0.55, 0.3)
		if m.secret then
			SetText(r.text, m.text)
		elseif m.style == "emote" and m.from then
			r.text:SetText(Short(m.from) .. " " .. m.text)
		else
			r.text:SetText(m.text)
		end
		r.time:SetPoint("LEFT", r.text, "RIGHT", 6, 0)
		return (m.secret and size * 2.5 or r.text:GetStringHeight()) + 6
	end

	local maxW = math.floor(width * 0.74) - BX * 2
	r.text:SetJustifyH("LEFT")
	r.text:SetTextColor(0.94, 0.94, 0.96)
	r.text:SetWidth(maxW)
	local h
	if m.secret then
		r.text:SetMaxLines(3)
		SetText(r.text, m.text)
		h = math.floor(size * 1.2 * 3 + 0.5)
	else
		r.text:SetText(m.text)
		local w = r.text:GetUnboundedStringWidth()
		if w + 2 < maxW then r.text:SetWidth(math.ceil(w) + 2) end
		h = r.text:GetStringHeight()
	end

	local top = -(headH + BY)
	if m.me then
		r.text:SetPoint("TOPRIGHT", r, "TOPRIGHT", -(PAD + BX), top)
	else
		r.text:SetPoint("TOPLEFT", r, "TOPLEFT", PAD + BX, top)
	end
	r.bub:SetPoint("TOPLEFT", r.text, "TOPLEFT", -BX, BY)
	r.bub:SetPoint("BOTTOMRIGHT", r.text, "BOTTOMRIGHT", BX, -BY)
	if m.me then
		local ar, ag, ab = TC.Accent()
		r.bub:SetColorTexture(ar * 0.45, ag * 0.45, ab * 0.45, 0.95)
		r.time:SetPoint("BOTTOMRIGHT", r.bub, "BOTTOMLEFT", -6, 1)
	else
		if m.style == "yell" then r.bub:SetColorTexture(0.38, 0.09, 0.09, 0.95)
		elseif m.style == "warn" then r.bub:SetColorTexture(0.42, 0.25, 0.05, 0.95)
		else r.bub:SetColorTexture(0.17, 0.17, 0.2, 0.95) end
		r.time:SetPoint("BOTTOMLEFT", r.bub, "BOTTOMRIGHT", 6, 1)
	end
	r.bub:Show()
	return headH + h + BY * 2
end

function M:RenderMessages()
	if not win or not win:IsShown() then return end
	for _, r in ipairs(rows) do r:Hide() end
	local c = self.active and convos[self.active]
	if not c then
		titleName:SetText("Messages")
		titleSub:SetText("")
		empty:SetText("Pick a conversation on the left, or start a new message.")
		empty:Show()
		jump:Hide()
		return
	end
	c.unread = 0
	local nameColor = c.kind == "whisper" and ClassHex(c.cls) or "ffffffff"
	titleName:SetText(("|c%s%s|r"):format(nameColor, Label(c)))
	titleSub:SetText(Subtitle(c))
	local width, height = area:GetWidth(), area:GetHeight()
	if width < 60 then return end

	local n = #c.msgs
	self.scroll = math.max(0, math.min(self.scroll, n - 1))
	local y, used, i = 8, 0, n - self.scroll
	local grouped = c.kind == "group" or c.kind == "channel" or c.kind == "locked"
	while i >= 1 and y < height do
		local m, prev = c.msgs[i], c.msgs[i - 1]
		local head = grouped and not m.me and not SameSender(m, prev)
		used = used + 1
		local r = rows[used] or NewRow()
		rows[used] = r
		local h = SetRow(r, m, head, width)
		r:ClearAllPoints()
		r:SetPoint("BOTTOMLEFT", area, "BOTTOMLEFT", 0, y)
		r:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", 0, y)
		r:SetHeight(h)
		r:Show()
		y = y + h + ((head or not SameSender(m, prev)) and 8 or 3)
		i = i - 1
	end
	empty:SetText(c.kind == "locked" and "Nothing here." or "No messages yet. Say hi!")
	empty:SetShown(n == 0)
	jump:SetShown(self.scroll > 0)
	placeholder:SetText(c.kind == "locked" and "Can't reply here: use Blizzard chat"
		or ("Message " .. ((c.kind == "group" or c.kind == "channel") and "#" or "") .. Label(c)))
	self:UpdateLauncher()
end

function M:Scroll(delta)
	local c = self.active and convos[self.active]
	if not c then return end
	local step = IsShiftKeyDown() and 10 or 2
	self.scroll = math.max(0, math.min(self.scroll + delta * step, #c.msgs - 1))
	self:RenderMessages()
end

---------------------------------------------------------------------------
-- Sidebar
---------------------------------------------------------------------------
local function ItemClick(self, button)
	local key = self.key
	if button == "RightButton" then
		local c = convos[key]
		if not c or c.kind == "group" then return end
		local function Close()
			convos[key] = nil
			if M.active == key then M.active = nil end
			M:RenderSidebar(); M:RenderMessages()
		end
		if MenuUtil and MenuUtil.CreateContextMenu then
			MenuUtil.CreateContextMenu(self, function(_, root)
				root:CreateTitle(Label(c))
				root:CreateButton("Close conversation", Close)
			end)
		else
			Close()
		end
		return
	end
	M:Select(key)
end

local function NewItem()
	local b = CreateFrame("Button", nil, list)
	b:SetHeight(ITEM_H)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:SetScript("OnClick", ItemClick)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.06)
	b.sel = b:CreateTexture(nil, "BACKGROUND")
	b.sel:SetAllPoints()
	b.bar = b:CreateTexture(nil, "ARTWORK")
	b.bar:SetPoint("TOPLEFT"); b.bar:SetPoint("BOTTOMLEFT")
	b.bar:SetWidth(2)
	b.icon = b:CreateFontString(nil, "OVERLAY")
	b.icon:SetPoint("LEFT", 10, 0)
	b.icon:SetWidth(12)
	b.dot = b:CreateTexture(nil, "OVERLAY")
	b.dot:SetSize(8, 8)
	b.dot:SetPoint("CENTER", b.icon, "CENTER")
	b.label = b:CreateFontString(nil, "OVERLAY")
	b.label:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
	b.label:SetPoint("RIGHT", -34, 0)
	b.label:SetJustifyH("LEFT")
	b.label:SetWordWrap(false)
	b.badge = b:CreateTexture(nil, "OVERLAY")
	b.badge:SetColorTexture(0.85, 0.2, 0.22, 1)
	b.badge:SetPoint("RIGHT", -8, 0)
	b.badge:SetHeight(14)
	b.count = b:CreateFontString(nil, "OVERLAY")
	b.count:SetPoint("CENTER", b.badge, "CENTER", 0, 0)
	return b
end

local function NewHead()
	local t = list:CreateFontString(nil, "OVERLAY")
	t:SetJustifyH("LEFT")
	t:SetTextColor(0.55, 0.55, 0.62)
	return t
end

function M:Entries()
	local out, groups, chans, dms = {}, {}, {}, {}
	for key, g in pairs(GROUPS) do
		local c = convos[key]
		if g.avail() or (c and #c.msgs > 0) then table.insert(groups, key) end
	end
	table.sort(groups, function(a, b) return GROUPS[a].order < GROUPS[b].order end)
	for key, c in pairs(convos) do
		if c.kind == "channel" and #c.msgs > 0 then table.insert(chans, key)
		elseif c.kind == "whisper" or c.kind == "bn" or (c.kind == "locked" and #c.msgs > 0) then table.insert(dms, key) end
	end
	table.sort(chans, function(a, b) return convos[a].name < convos[b].name end)
	table.sort(dms, function(a, b) return (convos[a].last or 0) > (convos[b].last or 0) end)
	table.insert(out, { head = "CHANNELS" })
	for _, k in ipairs(groups) do table.insert(out, { key = k }) end
	for _, k in ipairs(chans) do table.insert(out, { key = k }) end
	table.insert(out, { head = "DIRECT MESSAGES" })
	for _, k in ipairs(dms) do table.insert(out, { key = k }) end
	if #dms == 0 then table.insert(out, { head = "  none yet", dim = true }) end
	return out
end

function M:RenderSidebar()
	if not win or not win:IsShown() then return end
	for _, b in ipairs(items) do b:Hide() end
	for _, h in ipairs(heads) do h:Hide() end
	local face = TC:FontFace()
	local ar, ag, ab = TC.Accent()
	local y, ni, nh = -4, 0, 0
	for _, e in ipairs(self:Entries()) do
		if e.head then
			nh = nh + 1
			local h = heads[nh] or NewHead()
			heads[nh] = h
			h:SetFont(face, 10, "")
			h:SetText(e.head)
			h:SetAlpha(e.dim and 0.7 or 1)
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", list, "TOPLEFT", 12, y - 6)
			h:Show()
			y = y - HEAD_H
		else
			ni = ni + 1
			local b = items[ni] or NewItem()
			items[ni] = b
			local key = e.key
			local c = convos[key] or Convo(key, { kind = "group" })
			b.key = key
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", list, "TOPLEFT", 4, y)
			b:SetPoint("TOPRIGHT", list, "TOPRIGHT", -4, y)
			b.label:SetFont(face, 12, "")
			b.icon:SetFont(face, 13, "")
			b.count:SetFont(face, 10, "")
			b.label:SetText(Label(c))
			if c.kind == "group" or c.kind == "channel" then
				b.icon:SetText("|cff8a8a96#|r"); b.dot:Hide()
			elseif c.kind == "locked" then
				b.icon:SetText("|cff8a8a96!|r"); b.dot:Hide()
			else
				b.icon:SetText("")
				local cc = c.kind == "whisper" and c.cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.cls]
				if cc then b.dot:SetColorTexture(cc.r, cc.g, cc.b, 1)
				elseif c.kind == "bn" then b.dot:SetColorTexture(0.0, 0.7, 1, 1)
				else b.dot:SetColorTexture(0.6, 0.6, 0.65, 1) end
				b.dot:Show()
			end
			local active = key == self.active
			b.sel:SetColorTexture(ar, ag, ab, active and 0.18 or 0)
			b.bar:SetColorTexture(ar, ag, ab, active and 1 or 0)
			local unread = (not active) and c.unread or 0
			if unread > 0 then
				b.count:SetText(unread > 99 and "99+" or unread)
				b.badge:SetWidth(math.max(16, b.count:GetStringWidth() + 8))
				b.badge:Show(); b.count:Show()
				b.label:SetTextColor(1, 1, 1)
			else
				b.badge:Hide(); b.count:Hide()
				b.label:SetTextColor(active and 1 or 0.78, active and 1 or 0.78, active and 1 or 0.82)
			end
			b:Show()
			y = y - ITEM_H
		end
	end
	list:SetHeight(-y + 6)
	list:SetWidth(SIDEBAR_W)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function SavePos(frame, key)
	local p, _, rp, x, y = frame:GetPoint(1)
	TC.db[key] = { p, rp, x, y }
end

local function FlatButton(parent, text, w, h)
	local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
	b:SetSize(w, h)
	b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	b:SetBackdropColor(0.14, 0.14, 0.17, 1)
	b:SetBackdropBorderColor(0, 0, 0, 1)
	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.text:SetPoint("CENTER")
	b.text:SetText(text)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	return b
end

local function Build()
	local db = TC.db
	win = CreateFrame("Frame", "TitanChatMessenger", UIParent, "BackdropTemplate")
	win:SetSize(db.dmW, db.dmH)
	if db.dmPoint then
		win:SetPoint(db.dmPoint[1], UIParent, db.dmPoint[2], db.dmPoint[3], db.dmPoint[4])
	else
		win:SetPoint("CENTER", 0, 60)
	end
	win:SetFrameStrata("MEDIUM")
	win:SetToplevel(true)
	win:SetClampedToScreen(true)
	win:SetMovable(true)
	win:SetResizable(true)
	if win.SetResizeBounds then win:SetResizeBounds(440, 260, 1400, 1000) end
	win:EnableMouse(true)
	win:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	win:SetBackdropBorderColor(0, 0, 0, 1)
	win:Hide()
	tinsert(UISpecialFrames, "TitanChatMessenger")

	-- Sidebar
	sidebar = CreateFrame("Frame", nil, win)
	sidebar:SetPoint("TOPLEFT", 1, -1)
	sidebar:SetPoint("BOTTOMLEFT", 1, 1)
	sidebar:SetWidth(SIDEBAR_W)
	sidebar.bg = sidebar:CreateTexture(nil, "BACKGROUND")
	sidebar.bg:SetAllPoints()
	sidebar.bg:SetColorTexture(0, 0, 0, 0.35)
	sidebar:EnableMouse(true)
	sidebar:RegisterForDrag("LeftButton")
	sidebar:SetScript("OnDragStart", function() win:StartMoving() end)
	sidebar:SetScript("OnDragStop", function() win:StopMovingOrSizing(); SavePos(win, "dmPoint") end)

	local title = sidebar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 12, -12)
	title:SetText("Messages")
	title:SetTextColor(1, 1, 1)

	local new = FlatButton(sidebar, "+ New message", SIDEBAR_W - 16, 22)
	new:SetPoint("TOPLEFT", 8, -34)
	local newBox = CreateFrame("EditBox", nil, sidebar, "BackdropTemplate")
	newBox:SetAllPoints(new)
	newBox:SetAutoFocus(false)
	newBox:SetFontObject(ChatFontNormal)
	newBox:SetTextInsets(6, 6, 0, 0)
	newBox:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	newBox:SetBackdropColor(0, 0, 0, 0.8)
	newBox:SetBackdropBorderColor(TC.Accent())
	newBox:Hide()
	local newHint = newBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	newHint:SetPoint("LEFT", 7, 0)
	newHint:SetText("Name, then Enter")
	newBox:SetScript("OnTextChanged", function(self) newHint:SetShown(self:GetText() == "") end)
	newBox:SetScript("OnEnterPressed", function(self)
		local name = strtrim(self:GetText())
		self:ClearFocus()
		if name ~= "" then M:OpenWhisper(name, true) end
	end)
	newBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	newBox:SetScript("OnEditFocusLost", function(self) self:SetText(""); self:Hide(); new:Show() end)
	new:SetScript("OnClick", function() new:Hide(); newBox:Show(); newBox:SetFocus() end)

	local scroll = CreateFrame("ScrollFrame", nil, sidebar)
	scroll:SetPoint("TOPLEFT", 0, -62)
	scroll:SetPoint("BOTTOMRIGHT", 0, 4)
	list = CreateFrame("Frame", nil, scroll)
	list:SetSize(SIDEBAR_W, 10)
	scroll:SetScrollChild(list)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, d)
		local maxV = math.max(0, list:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScroll() - d * ITEM_H * 2, maxV)))
	end)

	local line = win:CreateTexture(nil, "BORDER")
	line:SetColorTexture(0, 0, 0, 0.9)
	line:SetPoint("TOPLEFT", sidebar, "TOPRIGHT")
	line:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT")
	line:SetWidth(1)

	-- Conversation header (also the drag handle)
	local head = CreateFrame("Frame", nil, win)
	head:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 1, 0)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(44)
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnDragStart", function() win:StartMoving() end)
	head:SetScript("OnDragStop", function() win:StopMovingOrSizing(); SavePos(win, "dmPoint") end)
	local hb = head:CreateTexture(nil, "BACKGROUND")
	hb:SetPoint("BOTTOMLEFT"); hb:SetPoint("BOTTOMRIGHT")
	hb:SetHeight(1)
	hb:SetColorTexture(0, 0, 0, 0.8)
	titleName = head:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	titleName:SetPoint("TOPLEFT", 14, -8)
	titleSub = head:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	titleSub:SetPoint("TOPLEFT", titleName, "BOTTOMLEFT", 0, -2)

	local close = FlatButton(head, "x", 22, 22)
	close:SetPoint("TOPRIGHT", -8, -10)
	close:SetScript("OnClick", function() win:Hide() end)
	local gear = FlatButton(head, "Settings", 64, 22)
	gear:SetPoint("RIGHT", close, "LEFT", -6, 0)
	gear:SetScript("OnClick", function()
		if TitanUI and TitanUI.Open then TitanUI:Open("TitanChat") else TC:ToggleWindow() end
	end)

	-- Message box
	input = CreateFrame("EditBox", "TitanChatMessengerInput", win, "BackdropTemplate")
	input:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT", 11, 10)
	input:SetPoint("BOTTOMRIGHT", -10, 10)
	input:SetHeight(30)
	input:SetAutoFocus(false)
	input:SetMaxLetters(255)
	input:SetAltArrowKeyMode(false)
	input:SetHistoryLines(32)
	input:SetTextInsets(10, 10, 0, 0)
	input:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	input:SetBackdropColor(0, 0, 0, 0.55)
	input:SetBackdropBorderColor(0.22, 0.22, 0.26, 1)
	placeholder = input:CreateFontString(nil, "OVERLAY")
	placeholder:SetPoint("LEFT", 11, 0)
	placeholder:SetTextColor(0.5, 0.5, 0.56)
	input:SetScript("OnTextChanged", function(self) placeholder:SetShown(self:GetText() == "") end)
	input:SetScript("OnEnterPressed", function(self)
		local text = self:GetText()
		if text ~= "" then self:AddHistoryLine(text) end
		self:SetText("")
		self:ClearFocus()
		M:Submit(text)
	end)
	input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	input:SetScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(TC.Accent()) end)
	input:SetScript("OnEditFocusLost", function(self) self:SetBackdropBorderColor(0.22, 0.22, 0.26, 1) end)

	-- Messages
	area = CreateFrame("Frame", nil, win)
	area:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	area:SetPoint("BOTTOMRIGHT", input, "TOPRIGHT", 10, 6)
	area:SetClipsChildren(true)
	area:EnableMouseWheel(true)
	area:SetScript("OnMouseWheel", function(_, d) M:Scroll(d) end)
	empty = area:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	empty:SetPoint("CENTER")
	jump = FlatButton(win, "Jump to latest", 110, 20)
	jump:SetPoint("BOTTOMRIGHT", input, "TOPRIGHT", 0, 8)
	jump:SetFrameLevel(area:GetFrameLevel() + 20)
	jump:SetScript("OnClick", function() M.scroll = 0; M:RenderMessages() end)
	jump:Hide()

	-- Resize grip
	local grip = CreateFrame("Button", nil, win)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -1, 1)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetFrameLevel(input:GetFrameLevel() + 5)
	grip:SetScript("OnMouseDown", function() win:StartSizing("BOTTOMRIGHT") end)
	grip:SetScript("OnMouseUp", function()
		win:StopMovingOrSizing()
		TC.db.dmW, TC.db.dmH = math.floor(win:GetWidth()), math.floor(win:GetHeight())
		SavePos(win, "dmPoint")
	end)

	win:SetScript("OnSizeChanged", function() Changed() end)
	win:SetScript("OnShow", function()
		M:Refresh()
		Changed()
	end)
	win:SetScript("OnHide", function() if input then input:ClearFocus() end; M:UpdateLauncher() end)
end

function M:Select(key)
	if not convos[key] then
		if GROUPS[key] then Convo(key, { kind = "group" }) else return end
	end
	self.active = key
	self.scroll = 0
	convos[key].unread = 0
	TC.db.dmActive = key
	self:RenderSidebar()
	self:RenderMessages()
end

function M:Open(key)
	if not TC.db.dm then return TC:Print("Messages is turned off (/tchat config).") end
	if not win then Build() end
	win:Show()
	local target = key or self.active or TC.db.dmActive
	if not (target and (convos[target] or GROUPS[target])) then
		target = IsInGuild() and "guild" or "say"
	end
	self:Select(target)
end

function M:Toggle()
	if win and win:IsShown() then win:Hide() else self:Open() end
end

function M:OpenWhisper(name, focus)
	name = strtrim(name or "")
	if name == "" then return end
	name = name:gsub("^%l", string.upper)
	local c = Convo(NameKey(name), { kind = "whisper" })
	c.target = c.target or name
	if c.last == 0 then c.last = time() end
	self:Open(c.key)
	if focus and input then input:SetFocus() end
	return c
end

function M:Reply()
	local c = self.lastTell and convos[self.lastTell]
	if not c then return self:Open() end
	self:Open(c.key)
	if input then input:SetFocus() end
end

---------------------------------------------------------------------------
-- Launcher button (unread count)
---------------------------------------------------------------------------
local function BuildLauncher()
	launcher = CreateFrame("Button", "TitanChatLauncher", UIParent, "BackdropTemplate")
	launcher:SetSize(30, 30)
	launcher:SetFrameStrata("MEDIUM")
	launcher:SetClampedToScreen(true)
	launcher:SetMovable(true)
	launcher:RegisterForDrag("LeftButton")
	launcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	launcher:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	launcher:SetBackdropColor(0.05, 0.05, 0.07, 0.9)
	launcher:SetBackdropBorderColor(0, 0, 0, 1)
	local db = TC.db
	if db.dmLaunchPoint then
		launcher:SetPoint(db.dmLaunchPoint[1], UIParent, db.dmLaunchPoint[2], db.dmLaunchPoint[3], db.dmLaunchPoint[4])
	elseif ChatFrame1 then
		launcher:SetPoint("BOTTOMLEFT", ChatFrame1, "TOPRIGHT", 10, 4)
	else
		launcher:SetPoint("BOTTOMLEFT", 380, 220)
	end
	local icon = launcher:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", 3, -3)
	icon:SetPoint("BOTTOMRIGHT", -3, 3)
	icon:SetTexture("Interface\\Icons\\INV_Letter_15")
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local glow = launcher:CreateTexture(nil, "OVERLAY")
	glow:SetAllPoints()
	glow:SetColorTexture(TC.Accent())
	glow:SetAlpha(0)
	local ag = glow:CreateAnimationGroup()
	local a1 = ag:CreateAnimation("Alpha")
	a1:SetFromAlpha(0); a1:SetToAlpha(0.45); a1:SetDuration(0.35); a1:SetOrder(1)
	local a2 = ag:CreateAnimation("Alpha")
	a2:SetFromAlpha(0.45); a2:SetToAlpha(0); a2:SetDuration(0.5); a2:SetOrder(2)
	ag:SetLoopType("NONE")
	launcher.pulse = ag
	launcher.badge = launcher:CreateTexture(nil, "OVERLAY", nil, 2)
	launcher.badge:SetColorTexture(0.85, 0.2, 0.22, 1)
	launcher.badge:SetPoint("TOPRIGHT", 6, 6)
	launcher.badge:SetHeight(14)
	launcher.count = launcher:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	launcher.count:SetDrawLayer("OVERLAY", 3)
	launcher.count:SetPoint("CENTER", launcher.badge, "CENTER")
	launcher:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if TitanUI and TitanUI.Open then TitanUI:Open("TitanChat") else TC:ToggleWindow() end
		else
			M:Toggle()
		end
	end)
	launcher:SetScript("OnDragStart", function(self) self:StartMoving() end)
	launcher:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePos(self, "dmLaunchPoint") end)
	launcher:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Messages")
		GameTooltip:AddLine(("%d unread"):format(M:Unread()), 1, 1, 1)
		GameTooltip:AddLine("Click: open  -  Drag: move  -  Right-click: settings", 0.6, 0.6, 0.65)
		GameTooltip:Show()
	end)
	launcher:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function M:Unread()
	local n = 0
	for _, c in pairs(convos or {}) do
		if Counts(c) and not (win and win:IsShown() and self.active == c.key) then n = n + (c.unread or 0) end
	end
	return n
end

function M:UpdateLauncher()
	if not TC.db then return end
	local want = TC.db.dm and TC.db.dmLauncher
	if not want then
		if launcher then launcher:Hide() end
		return
	end
	if not launcher then BuildLauncher() end
	launcher:Show()
	local n = self:Unread()
	if n > 0 then
		launcher.count:SetText(n > 99 and "99+" or n)
		launcher.badge:SetWidth(math.max(14, launcher.count:GetStringWidth() + 6))
		launcher.badge:Show(); launcher.count:Show()
	else
		launcher.badge:Hide(); launcher.count:Hide()
	end
end

-- Settings changed: re-apply colours and fonts.
function M:Refresh()
	if not TC.db then return end
	if not TC.db.dm and win then win:Hide() end
	self:UpdateLauncher()
	if not win then return end
	win:SetBackdropColor(0.07, 0.07, 0.09, TC.db.dmAlpha)
	placeholder:SetFont(TC:FontFace(), TC.db.dmFontSize, "")
	input:SetFont(TC:FontFace(), TC.db.dmFontSize, "")
	if win:IsShown() then Changed() end
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:RegisterEvent("PLAYER_GUILD_UPDATE")
for event in pairs(EVENTS) do ev:RegisterEvent(event) end
ev:SetScript("OnEvent", function(_, event, ...)
	if EVENTS[event] then
		local ok, err = pcall(M.OnChat, M, event, ...)
		if not ok and not M.warned then
			M.warned = true
			TC:Print("Messages hit an error (shown once): " .. tostring(err))
		end
	elseif event == "PLAYER_LOGIN" then
		TitanChatHistory = TitanChatHistory or {}
		TitanChatHistory.convos = TitanChatHistory.convos or {}
		convos = TitanChatHistory.convos
		convos.locked = nil
		M.scroll = 0
		if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", InsertHook) end
		if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", InsertHook) end
		M:UpdateLauncher()
	elseif event == "PLAYER_LOGOUT" then
		-- Secret values can't be saved: drop them before the game writes the file.
		if not convos then return end
		convos.locked = nil
		for _, c in pairs(convos) do
			for i = #c.msgs, 1, -1 do
				if c.msgs[i].secret then table.remove(c.msgs, i) end
			end
		end
	else
		Changed()
	end
end)
