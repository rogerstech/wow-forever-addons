-- TitanChat Messages: a DM-style chat window that replaces Blizzard's chat.
--
-- Conversations down the left (your Blizzard chat tabs as feeds, then Guild, Party, Raid,
-- Say, public channels, and one entry per person you whisper), message bubbles on the right
-- with a timestamp on every message. Links work like they do in chat: hover an item, spell
-- or quest for its tooltip, click it to open it. Player names open a DM (right-click for
-- the usual player menu) and web addresses pop up ready to copy.
--
-- Look: everything comes from the game. Background colour and opacity are your chat window
-- settings, message colours are your chat colour settings (ChatTypeInfo), and the frames,
-- bubbles, buttons and fonts are Blizzard's own textures and font objects.
--
-- Replacing chat: Blizzard's chat windows and tabs are tucked into a hidden frame (they keep
-- running, so every message still arrives and addons can still print), and Blizzard's own
-- message box is moved into this window. Typing therefore works exactly as before: Enter,
-- /cast, /r, tab-complete, channel switching. Clicking a conversation points that box at it.
--
-- Forever can hand addons "secret" chat text in combat. The window can still show it but
-- can't read it, so those messages get a fixed-size bubble, aren't saved, and whispers from
-- a secret sender land in "Locked in combat".
local ADDON, TC = ...
local M = {}
TC.Messenger = M

BINDING_HEADER_TITANCHAT = "TitanChat"
BINDING_NAME_TITANCHAT_TOGGLE = "Show / hide Messages"
BINDING_NAME_TITANCHAT_REPLY = "Reply to the last whisper in Messages"

local MAX_MSGS = 300     -- kept per conversation
local MAX_FEED = 500     -- lines kept per chat-tab feed (not saved)
local SIDEBAR_W = 170
local ITEM_H = 22
local HEAD_H = 20
local PAD = 12
local BX, BY = 8, 6      -- text inset inside a bubble
local BOX_H = 30         -- room for the message box

local TOOLTIP_BG = "Interface\\Tooltips\\UI-Tooltip-Background"
local TOOLTIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"
local CHAT_BG = "Interface\\ChatFrame\\ChatFrameBackground"
local LIST_HL = "Interface\\QuestFrame\\UI-QuestTitleHighlight"
local BUBBLE = { bgFile = TOOLTIP_BG, edgeFile = TOOLTIP_EDGE, tile = true, tileSize = 16, edgeSize = 12,
	insets = { left = 3, right = 3, top = 3, bottom = 3 } }
local PANEL = { edgeFile = TOOLTIP_EDGE, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } }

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
	guild = { label = "Guild", chatType = "GUILD", slash = "/g", order = 1, avail = function() return IsInGuild() end },
	officer = { label = "Officer", chatType = "OFFICER", slash = "/o", order = 2, avail = function() return false end },
	party = { label = "Party", chatType = "PARTY", slash = "/p", order = 3, avail = function() return IsInGroup() and not IsInRaid() end },
	raid = { label = "Raid", chatType = "RAID", slash = "/raid", order = 4, avail = function() return IsInRaid() end },
	instance = { label = "Instance", chatType = "INSTANCE_CHAT", slash = "/i", order = 5,
		avail = function() return LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) or false end },
	say = { label = "Say", chatType = "SAY", slash = "/s", order = 6, avail = function() return true end },
}
-- Blizzard message box chat type -> conversation.
local TYPE_KEY = { SAY = "say", YELL = "say", EMOTE = "say", GUILD = "guild", OFFICER = "officer", PARTY = "party",
	RAID = "raid", RAID_WARNING = "raid", INSTANCE_CHAT = "instance" }

local convos              -- key -> conversation (saved per character, minus feeds and secrets)
local win, sidebar, list, area, input, placeholder, jump, empty, titleName, titleSub, launcher, urlBox, boxSlot
local rows, bubbles, items, heads = {}, {}, {}, {}
local docked, hooked = {}, {}

---------------------------------------------------------------------------
-- Game look: colours, opacity and font from the player's chat settings
---------------------------------------------------------------------------
local function GameChat()
	local r, g, b, a, size = 0, 0, 0, DEFAULT_CHATFRAME_ALPHA or 0.25, nil
	if FCF_GetChatWindowInfo then
		local ok, _, fs, cr, cg, cb, ca = pcall(FCF_GetChatWindowInfo, 1)
		if ok then
			size = fs
			if type(cr) == "number" then r, g, b = cr, cg, cb end
			if type(ca) == "number" then a = ca end
		end
	end
	return r, g, b, a, size
end

local function BgAlpha()
	if TC.db.dmGameAlpha then
		local _, _, _, a = GameChat()
		return a
	end
	return TC.db.dmAlpha
end

local function Font()
	local face, size = ChatFontNormal:GetFont()
	local _, _, _, _, chatSize = GameChat()
	size = (TC.db.dmFontSize and TC.db.dmFontSize > 0) and TC.db.dmFontSize or chatSize or size or 14
	return face or STANDARD_TEXT_FONT, size
end

local function TypeColor(ct)
	local info = ct and ChatTypeInfo and ChatTypeInfo[ct]
	if info and info.r then return info.r, info.g, info.b end
	return 1, 1, 1
end

local function ConvoType(c)
	if c.kind == "group" then return GROUPS[c.key] and GROUPS[c.key].chatType end
	if c.kind == "channel" then return c.chanNum and ("CHANNEL" .. c.chanNum) or "CHANNEL" end
	if c.kind == "whisper" then return "WHISPER" end
	if c.kind == "bn" then return "BN_WHISPER" end
	return "SYSTEM"
end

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
	if c.kind == "channel" or c.kind == "feed" then return c.name end
	if c.kind == "alerts" then return M.RoleLabel() .. " wanted" end
	if c.kind == "whisper" then return Short(c.target) end
	if c.kind == "bn" then return BNName(c.target) end
	return "Locked in combat"
end

local function Subtitle(c)
	if c.kind == "feed" then return "Everything your " .. c.name .. " chat tab shows" end
	if c.kind == "alerts" then return "Messages asking for a " .. M.RoleLabel():lower() .. ". Click a name to whisper them." end
	if c.kind == "whisper" then return "Direct message" end
	if c.kind == "bn" then return "Battle.net direct message" end
	if c.kind == "channel" then return c.chanNum and ("Channel " .. c.chanNum) or "Channel" end
	if c.kind == "locked" then return "Whispers that arrived while chat was locked in combat" end
	if c.key == "say" then return "Say, yell and emotes near you" end
	return Label(c) .. " chat"
end

-- "9:41 PM" today, "Mon 9:41 PM" this week, "Nov 28 9:41 PM" before that.
local function Stamp(t)
	local clock = TC.db.dmClock == "24" and "%H:%M" or "%I:%M %p"
	local s = date(clock, t):gsub("^0", "")
	if date("%Y%m%d", t) == date("%Y%m%d") then return s end
	if time() - t < 6 * 86400 then return date("%a ", t) .. s end
	return date("%b %d ", t):gsub(" 0", " ") .. s
end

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
	-- Say, public channels and chat-tab feeds are too busy to count toward the launcher badge.
	return c.kind == "whisper" or c.kind == "bn" or c.kind == "locked" or c.kind == "alerts"
		or (c.kind == "group" and c.key ~= "say")
end

local function OpenChat(text)
	local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
	if open then open(text) end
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

	local ct = event:match("^CHAT_MSG_(.+)$")
	if ct == "CHANNEL" and c.chanNum then ct = "CHANNEL" .. c.chanNum end
	local m = { t = time(), me = me or nil, style = spec.style, leader = spec.leader, ct = ct }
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
	if not me and (c.key == "party" or c.key == "raid" or c.key == "instance"
		or ((c.kind == "whisper" or c.kind == "bn" or c.kind == "locked") and db.dmPreviewWhispers ~= false)) then
		pcall(M.Preview, M, m, event, c)
	end
	self:Arrived(c, me)
	if (c.kind == "whisper" or c.kind == "bn") and not me and db.dmAutoOpen and not (win and win:IsShown()) then
		self:Open(c.key)
	end
end

function M:Arrived(c, me)
	local viewing = win and win:IsShown() and self.active == c.key
	if viewing and self.scroll > 0 then self.scroll = self.scroll + 1 end  -- keep your place while scrolled up
	if not me and not viewing then
		c.unread = c.unread + 1
		if Counts(c) and launcher and launcher:IsShown() then launcher.pulse:Play() end
	end
	Changed()
end

-- Every line a Blizzard chat tab shows (system, loot, addon prints...) goes to its feed.
local function FeedLine(cf, text, r, g, b)
	if not convos or not cf or not text then return end
	local id = cf.GetID and cf:GetID()
	if not id or id == 0 or (IsCombatLog and IsCombatLog(cf)) then return end
	local c = Convo("tab:" .. id, { kind = "feed" })
	local ok, name = pcall(FCF_GetChatWindowInfo, id)
	c.name = (ok and type(name) == "string" and name ~= "") and name or ("Chat " .. id)
	c.order = id
	local m = { t = time(), r = r, g = g, b = b, line = true }
	if S(text) then m.secret, m.text = true, text else m.text = Linkify(text) end
	table.insert(c.msgs, m)
	while #c.msgs > MAX_FEED do table.remove(c.msgs, 1) end
	c.last = m.t
	-- Feeds don't collect unread counts: they hold everything, including what you said.
	if win and win:IsShown() and M.active == c.key and M.scroll > 0 then M.scroll = M.scroll + 1 end
	Changed()
end

---------------------------------------------------------------------------
-- "Tank wanted" alerts: messages in channels, say/yell and guild asking for your role
---------------------------------------------------------------------------
local LFG_EVENTS = { CHAT_MSG_CHANNEL = true, CHAT_MSG_SAY = true, CHAT_MSG_YELL = true, CHAT_MSG_GUILD = true }
local ROLES = {
	tank = { label = "Tank", words = { "tank", "tanks", "tnk" } },
	healer = { label = "Healer", words = { "heal", "heals", "healer", "healers", "healz" } },
	dps = { label = "DPS", words = { "dps", "dd" } },
}
local ASKS = { "%f[%w]lf%d*m?%f[%W]", "%f[%w]need%f[%W]", "%f[%w]needs%f[%W]", "looking for", "%f[%w]want%f[%W]",
	"%f[%w]wtb%f[%W]", "%f[%w]pst%f[%W]" }
local recentAlert = {}

function M.RoleLabel()
	local r = ROLES[TC.db.dmLFGRole] or ROLES.tank
	return r.label
end

-- Plain lowercase text: colour codes gone, links reduced to their [name].
local function Plain(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""))
end

local function HasWord(text, w)
	return text:find("%f[%w]" .. w:gsub("%p", "%%%0") .. "%f[%W]") ~= nil
end

function M:ScanLFG(event, text, sender, _, _, _, _, _, chanNum, chanBase, _, _, guid)
	local db = TC.db
	if not db or not db.dm or not db.dmLFG or not convos then return end
	if S(text) or S(sender) or not text or not sender then return end
	if Short(sender) == UnitName("player") then return end
	local plain = Plain(text)
	local low = plain:lower()
	local hit
	local role = ROLES[db.dmLFGRole] or ROLES.tank
	for _, w in ipairs(role.words) do
		if HasWord(low, w) then
			for _, a in ipairs(ASKS) do
				if low:find(a) then hit = true; break end
			end
		end
		if hit then break end
	end
	if not hit and db.dmLFGWords and db.dmLFGWords ~= "" then
		for w in db.dmLFGWords:gmatch("[^,]+") do
			w = strtrim(w):lower()
			if w ~= "" and low:find(w, 1, true) then hit = true; break end
		end
	end
	if not hit then return end
	local key = sender .. low
	local now = GetTime()
	if recentAlert[key] and now - recentAlert[key] < 60 then return end
	recentAlert[key] = now

	local where = "Say"
	if event == "CHAT_MSG_CHANNEL" and not S(chanBase) and chanBase then where = chanBase:match("^(.-)%s+%-%s") or chanBase
	elseif event == "CHAT_MSG_GUILD" then where = "Guild"
	elseif event == "CHAT_MSG_YELL" then where = "Yell" end
	local c = Convo("lfg", { kind = "alerts" })
	local cls
	if not S(guid) and type(guid) == "string" and guid ~= "" then
		local ok, _, englishClass = pcall(GetPlayerInfoByGUID, guid)
		if ok and type(englishClass) == "string" then cls = englishClass end
	end
	local ct = event:match("^CHAT_MSG_(.+)$")
	if ct == "CHANNEL" and not S(chanNum) and type(chanNum) == "number" then ct = "CHANNEL" .. chanNum end
	table.insert(c.msgs, { t = time(), from = sender, cls = cls, ct = ct,
		text = "|cff808080[" .. where .. "]|r " .. Prep(text) })
	while #c.msgs > 100 do table.remove(c.msgs, 1) end
	c.last = time()
	self:Arrived(c, false)

	if db.dmLFGSound then PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master") end
	if db.dmLFGFlash and RaidNotice_AddMessage and RaidWarningFrame then
		local short = #plain > 90 and (plain:sub(1, 87) .. "...") or plain
		pcall(RaidNotice_AddMessage, RaidWarningFrame, ("%s wanted - %s: %s"):format(role.label, Short(sender), short),
			ChatTypeInfo and ChatTypeInfo.RAID_WARNING or { r = 1, g = 0.5, b = 0 })
	end
end

---------------------------------------------------------------------------
-- Sending (own message box, used only when Blizzard chat isn't replaced)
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
		return OpenChat(msg)
	end
	if not ok then Fail(err) end
end

local SLASH_GROUP = { g = "guild", guild = "guild", o = "officer", officer = "officer", p = "party", party = "party",
	ra = "raid", raid = "raid", i = "instance", instance = "instance", s = "say", say = "say" }

function M:Submit(text)
	text = strtrim(text or "")
	if text == "" then return end
	local cmd, rest = text:match("^/(%S+)%s*(.*)$")
	if not cmd then return SendTo(convos[self.active], text) end
	cmd = cmd:lower()
	if cmd == "w" or cmd == "whisper" or cmd == "t" or cmd == "tell" or cmd == "send" then
		local name, msg = rest:match("^(%S+)%s+(.+)$")
		if name then return SendTo(self:OpenWhisper(name), msg) end
	elseif cmd == "r" or cmd == "reply" then
		local c = self.lastTell and convos[self.lastTell]
		if c and rest ~= "" then self:Select(c.key); return SendTo(c, rest) end
	elseif SLASH_GROUP[cmd] and rest ~= "" then
		local c = Convo(SLASH_GROUP[cmd], { kind = "group" })
		self:Select(c.key)
		return SendTo(c, rest)
	end
	-- Other slash commands (/cast, /invite, /dance...) only work from Blizzard's chat box.
	OpenChat(text)
	TC:Print("press Enter to run that from the chat box.")
end

---------------------------------------------------------------------------
-- Blizzard's message box, moved into this window
---------------------------------------------------------------------------
local placing = false
local function PlaceBox(eb)
	if placing or not boxSlot then return end
	placing = true
	eb:ClearAllPoints()
	eb:SetPoint("LEFT", boxSlot, "LEFT", -4, 0)
	eb:SetPoint("RIGHT", boxSlot, "RIGHT", 4, 0)
	placing = false
end

-- Clicking a conversation points Blizzard's box at it, the same way typing "/g " would.
function M:Retarget(key)
	local c = convos[key]
	if not c then return end
	if c.kind == "group" then
		local g = GROUPS[c.key]
		OpenChat((_G["SLASH_" .. g.chatType .. "1"] or g.slash) .. " ")
	elseif c.kind == "whisper" then
		OpenChat((_G.SLASH_WHISPER1 or "/w") .. " " .. c.target .. " ")
	elseif c.kind == "channel" then
		local num = c.chanNum or GetChannelName(c.name)
		if num and num > 0 then OpenChat("/" .. num .. " ") end
	elseif c.kind == "bn" then
		local tell = ChatFrame_SendBNetTell or (ChatFrameUtil and ChatFrameUtil.SendBNetTell)
		if tell then pcall(tell, BNName(c.target)) end
	end
end

-- The box changed channel (you typed /g, /w Name...): show that conversation.
local lastSeen
local function BoxChanged(eb)
	if not M.replacing or not win or not win:IsShown() or not eb:IsShown() then return end
	local ct = eb:GetAttribute("chatType")
	if S(ct) or not ct then return end
	local key
	if ct == "WHISPER" then
		local t = eb:GetAttribute("tellTarget")
		if t and not S(t) and t ~= "" then
			key = NameKey(t)
			local c = Convo(key, { kind = "whisper" })
			c.target = c.target or t
		end
	elseif ct == "CHANNEL" then
		local n = tonumber(eb:GetAttribute("channelTarget"))
		if n then
			for k, c in pairs(convos) do
				if c.kind == "channel" and c.chanNum == n then key = k end
			end
		end
	else
		key = TYPE_KEY[ct]
	end
	if key and key ~= lastSeen then
		lastSeen = key
		if key ~= M.active then M:Select(key) end
	end
end

local function DockBox(eb)
	if not eb or docked[eb] then return end
	docked[eb] = true
	eb:SetParent(win)
	eb:SetFrameLevel(win:GetFrameLevel() + 20)
	hooksecurefunc(eb, "SetPoint", PlaceBox)
	eb:HookScript("OnShow", function(self)
		PlaceBox(self)
		if placeholder then placeholder:Hide() end
		BoxChanged(self)
	end)
	eb:HookScript("OnHide", function() if placeholder then placeholder:Show() end end)
	eb:HookScript("OnTextChanged", BoxChanged)
	PlaceBox(eb)
end

---------------------------------------------------------------------------
-- Links
---------------------------------------------------------------------------
local function ShowURL(url)
	if not urlBox then
		urlBox = CreateFrame("Frame", "TitanChatURL", UIParent, "BackdropTemplate")
		urlBox:SetSize(420, 84)
		urlBox:SetPoint("CENTER", 0, 120)
		urlBox:SetFrameStrata("DIALOG")
		urlBox:SetBackdrop(BUBBLE)
		urlBox:SetBackdropColor(0, 0, 0, 0.9)
		urlBox:EnableMouse(true)
		tinsert(UISpecialFrames, "TitanChatURL")
		local t = urlBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		t:SetPoint("TOP", 0, -12)
		t:SetText("Ctrl+C to copy the link, then paste it in your browser")
		local e = CreateFrame("EditBox", nil, urlBox, "InputBoxTemplate")
		e:SetPoint("BOTTOMLEFT", 20, 16)
		e:SetPoint("BOTTOMRIGHT", -16, 16)
		e:SetHeight(22)
		e:SetAutoFocus(false)
		e:SetScript("OnEscapePressed", function() urlBox:Hide() end)
		e:SetScript("OnEnterPressed", function() urlBox:Hide() end)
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

-- Shift-click pastes into our own box when that's the one in use.
local lastLink, lastLinkAt
local function InsertHook(link)
	if not (input and input:HasFocus() and type(link) == "string") then return end
	local now = GetTime()
	if lastLink == link and lastLinkAt == now then return end
	lastLink, lastLinkAt = link, now
	input:Insert(link)
end

---------------------------------------------------------------------------
-- Message rows
---------------------------------------------------------------------------
-- A row holds the text (and takes the mouse for links); its bubble is a separate frame
-- one level below, anchored to the text, so the text is never covered.
local function NewRow()
	local r = CreateFrame("Frame", nil, area)
	r:SetFrameLevel(area:GetFrameLevel() + 4)
	r:EnableMouse(true)
	r:SetHyperlinksEnabled(true)
	r:SetScript("OnHyperlinkClick", LinkClick)
	r:SetScript("OnHyperlinkEnter", LinkEnter)
	r:SetScript("OnHyperlinkLeave", LinkLeave)
	r:EnableMouseWheel(true)
	r:SetScript("OnMouseWheel", function(_, d) M:Scroll(d) end)
	r.name = r:CreateFontString(nil, "OVERLAY")
	r.time = r:CreateFontString(nil, "OVERLAY")
	r.text = r:CreateFontString(nil, "OVERLAY")
	r.text:SetJustifyV("TOP")
	r.text:SetWordWrap(true)
	if r.text.SetNonSpaceWrap then r.text:SetNonSpaceWrap(true) end
	r.time:SetTextColor(GRAY_FONT_COLOR and GRAY_FONT_COLOR.r or 0.5, GRAY_FONT_COLOR and GRAY_FONT_COLOR.g or 0.5,
		GRAY_FONT_COLOR and GRAY_FONT_COLOR.b or 0.5)
	r.bub = CreateFrame("Frame", nil, area, "BackdropTemplate")
	r.bub:SetFrameLevel(area:GetFrameLevel() + 2)
	r.bub:SetBackdrop(BUBBLE)
	return r
end

local function SameSender(m, prev)
	if not prev or m.secret or prev.secret or m.line or prev.line then return false end
	return prev.from == m.from and (not prev.me) == (not m.me) and m.t - prev.t < 300
		and prev.style ~= "emote" and prev.style ~= "textemote"
end

local function NameText(m)
	local link = ("|c%s|Hplayer:%s|h%s|h|r"):format(ClassHex(m.cls), m.from, Short(m.from))
	if m.leader then link = link .. " |cff808080leader|r" end
	if m.style == "warn" then link = link .. " |cffff8000raid warning|r" end
	return link
end

local function SetText(fs, value)
	if not pcall(fs.SetText, fs, value) then
		fs:SetText("|cff808080(hidden in combat)|r")
	end
end

-- Text measurements can come back "secret" in combat even for an ordinary message (the
-- game taints the whole string). Plain Lua can't do maths on them, so fall back to a guess.
local function Measure(v, fallback)
	if v == nil or S(v) then return fallback end
	return v
end

-- Lays out one message; returns its height.
local function SetRow(r, m, head, width)
	local face, size = Font()
	r.name:SetFont(face, size, "")
	r.text:SetFont(face, size, "")
	r.time:SetFont(face, math.max(9, size - 3), "")
	r.name:SetShadowOffset(1, -1); r.text:SetShadowOffset(1, -1); r.time:SetShadowOffset(1, -1)
	r.name:ClearAllPoints(); r.time:ClearAllPoints(); r.text:ClearAllPoints(); r.bub:ClearAllPoints()
	r.text:SetMaxLines(0)
	r.time:SetText(Stamp(m.t))
	r.time:Show()

	-- Chat-tab feeds: plain lines in the colour Blizzard gave them, time on the left.
	if m.line then
		r.name:Hide(); r.bub:Hide()
		local showTime = GetCVar and GetCVar("showTimestamps") == "none"
		r.time:SetShown(showTime)
		r.time:SetPoint("TOPLEFT", r, "TOPLEFT", PAD, -1)
		r.text:SetJustifyH("LEFT")
		r.text:SetTextColor(m.r or 1, m.g or 1, m.b or 1)
		r.text:SetPoint("TOPLEFT", r, "TOPLEFT", PAD + (showTime and 62 or 0), 0)
		r.text:SetWidth(width - PAD * 2 - (showTime and 62 or 0))
		if m.secret then
			r.text:SetMaxLines(2)
			SetText(r.text, m.text)
			return math.floor(size * 1.2 * 2 + 0.5)
		end
		r.text:SetText(m.text)
		return Measure(r.text:GetStringHeight(), math.floor(size * 1.2 * 2 + 0.5))
	end

	local cr, cg, cb = TypeColor(m.ct)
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

	if action then
		-- Emotes: a centred line in the emote colour, no bubble.
		r.bub:Hide()
		r.text:SetJustifyH("CENTER")
		r.text:SetWidth(width - PAD * 2 - 70)
		r.text:SetPoint("TOP", r, "TOP", -20, -2)
		r.text:SetTextColor(cr, cg, cb)
		if m.secret then
			SetText(r.text, m.text)
		elseif m.style == "emote" and m.from then
			r.text:SetText(Short(m.from) .. " " .. m.text)
		else
			r.text:SetText(m.text)
		end
		r.time:SetPoint("LEFT", r.text, "RIGHT", 6, 0)
		return (m.secret and size * 2.5 or Measure(r.text:GetStringHeight(), size * 2.5)) + 6
	end

	local maxW = math.floor(width * 0.74) - BX * 2
	r.text:SetJustifyH("LEFT")
	r.text:SetTextColor(cr, cg, cb)
	r.text:SetWidth(maxW)
	local h
	if m.secret then
		r.text:SetMaxLines(3)
		SetText(r.text, m.text)
		h = math.floor(size * 1.2 * 3 + 0.5)
	else
		r.text:SetText(m.text)
		local w = Measure(r.text:GetUnboundedStringWidth(), maxW)
		if w + 2 < maxW then r.text:SetWidth(math.ceil(w) + 2) end
		h = Measure(r.text:GetStringHeight(), math.floor(size * 1.2 * 3 + 0.5))
	end

	local top = -(headH + BY)
	if m.me then
		r.text:SetPoint("TOPRIGHT", r, "TOPRIGHT", -(PAD + BX), top)
	else
		r.text:SetPoint("TOPLEFT", r, "TOPLEFT", PAD + BX, top)
	end
	r.bub:SetPoint("TOPLEFT", r.text, "TOPLEFT", -BX, BY)
	r.bub:SetPoint("BOTTOMRIGHT", r.text, "BOTTOMRIGHT", BX, -BY)
	-- Tooltip-dark bubble with a border in the chat colour; yours slightly lit.
	local bgA = math.min(1, BgAlpha() + 0.45)
	if m.me then
		r.bub:SetBackdropColor(cr * 0.22, cg * 0.22, cb * 0.22, bgA)
		r.bub:SetBackdropBorderColor(cr, cg, cb, 0.9)
		r.time:SetPoint("BOTTOMRIGHT", r.bub, "BOTTOMLEFT", -4, 4)
	else
		r.bub:SetBackdropColor(0, 0, 0, bgA)
		r.bub:SetBackdropBorderColor(cr * 0.7, cg * 0.7, cb * 0.7, 0.75)
		r.time:SetPoint("BOTTOMLEFT", r.bub, "BOTTOMRIGHT", 4, 4)
	end
	r.bub:Show()
	return headH + h + BY * 2
end

function M:RenderMessages()
	if not win or not win:IsShown() then return end
	for _, r in ipairs(rows) do r:Hide(); r.bub:Hide() end
	local c = self.active and convos[self.active]
	if not c then
		titleName:SetText("Messages")
		titleSub:SetText("")
		empty:SetText("Pick a conversation on the left.")
		empty:Show()
		jump:Hide()
		return
	end
	c.unread = 0
	if c.kind == "whisper" then
		titleName:SetText(("|c%s%s|r"):format(ClassHex(c.cls), Label(c)))
	else
		titleName:SetText(Label(c))
	end
	titleSub:SetText(Subtitle(c))
	local width, height = area:GetWidth(), area:GetHeight()
	if width < 60 then return end

	local n = #c.msgs
	self.scroll = math.max(0, math.min(self.scroll, n - 1))
	local y, used, i = 6, 0, n - self.scroll
	local grouped = c.kind == "group" or c.kind == "channel" or c.kind == "locked" or c.kind == "alerts"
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
		if m.line then y = y + h + 2
		else y = y + h + ((head or not SameSender(m, prev)) and 8 or 3) end
		i = i - 1
	end
	empty:SetText(c.kind == "feed" and "Nothing yet." or "No messages yet.")
	empty:SetShown(n == 0)
	jump:SetShown(self.scroll > 0)
	if placeholder then
		placeholder:SetText(c.kind == "feed" and "Press Enter to chat"
			or c.kind == "locked" and "Press Enter to chat (can't reply to a locked sender here)"
			or ("Message " .. ((c.kind == "group" or c.kind == "channel") and "#" or "") .. Label(c)))
	end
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
		if not c or c.kind == "group" or c.kind == "feed" then return end
		if c.kind == "alerts" then wipe(c.msgs); c.unread = 0; M:RenderSidebar(); M:RenderMessages(); return end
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
	if M.replacing then M:Retarget(key) end
end

local function NewItem()
	local b = CreateFrame("Button", nil, list)
	b:SetHeight(ITEM_H)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:SetScript("OnClick", ItemClick)
	b:SetHighlightTexture(LIST_HL, "ADD")
	b.sel = b:CreateTexture(nil, "BACKGROUND")
	b.sel:SetAllPoints()
	b.sel:SetTexture(LIST_HL)
	b.sel:SetBlendMode("ADD")
	b.dot = b:CreateTexture(nil, "OVERLAY")
	b.dot:SetSize(8, 8)
	b.dot:SetPoint("LEFT", 10, 0)
	b.dot:SetTexture(CHAT_BG)
	b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	b.label:SetPoint("LEFT", b.dot, "RIGHT", 7, 0)
	b.label:SetPoint("RIGHT", -30, 0)
	b.label:SetJustifyH("LEFT")
	b.label:SetWordWrap(false)
	b.count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.count:SetPoint("RIGHT", -9, 0)
	b.badge = CreateFrame("Frame", nil, b, "BackdropTemplate")
	b.badge:SetBackdrop(BUBBLE)
	b.badge:SetPoint("TOPLEFT", b.count, "TOPLEFT", -6, 5)
	b.badge:SetPoint("BOTTOMRIGHT", b.count, "BOTTOMRIGHT", 6, -5)
	b.badge:SetBackdropColor(0.6, 0.05, 0.05, 1)
	b.badge:SetBackdropBorderColor(1, 0.3, 0.3, 0.9)
	b.badge:SetFrameLevel(b:GetFrameLevel())
	return b
end

local function NewHead()
	local t = list:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	t:SetJustifyH("LEFT")
	return t
end

function M:Entries()
	local out, feeds, groups, chans, dms, alerts = {}, {}, {}, {}, {}, nil
	for key, g in pairs(GROUPS) do
		local c = convos[key]
		if g.avail() or (c and #c.msgs > 0) then table.insert(groups, key) end
	end
	table.sort(groups, function(a, b) return GROUPS[a].order < GROUPS[b].order end)
	for key, c in pairs(convos) do
		if c.kind == "alerts" then alerts = #c.msgs > 0 and key or nil
		elseif c.kind == "feed" then table.insert(feeds, key)
		elseif c.kind == "channel" and #c.msgs > 0 then table.insert(chans, key)
		elseif c.kind == "whisper" or c.kind == "bn" or (c.kind == "locked" and #c.msgs > 0) then table.insert(dms, key) end
	end
	table.sort(feeds, function(a, b) return convos[a].order < convos[b].order end)
	table.sort(chans, function(a, b) return convos[a].name < convos[b].name end)
	table.sort(dms, function(a, b) return (convos[a].last or 0) > (convos[b].last or 0) end)
	if alerts then
		table.insert(out, { head = "Alerts" })
		table.insert(out, { key = alerts })
	end
	if #feeds > 0 then
		table.insert(out, { head = "Chat tabs" })
		for _, k in ipairs(feeds) do table.insert(out, { key = k }) end
	end
	table.insert(out, { head = "Channels" })
	for _, k in ipairs(groups) do table.insert(out, { key = k }) end
	for _, k in ipairs(chans) do table.insert(out, { key = k }) end
	table.insert(out, { head = "Direct messages" })
	for _, k in ipairs(dms) do table.insert(out, { key = k }) end
	if #dms == 0 then table.insert(out, { head = "none yet", dim = true }) end
	return out
end

function M:RenderSidebar()
	if not win or not win:IsShown() then return end
	for _, b in ipairs(items) do b:Hide() end
	for _, h in ipairs(heads) do h:Hide() end
	local y, ni, nh = -2, 0, 0
	for _, e in ipairs(self:Entries()) do
		if e.head then
			nh = nh + 1
			local h = heads[nh] or NewHead()
			heads[nh] = h
			h:SetText(e.head)
			h:SetFontObject(e.dim and "GameFontDisableSmall" or "GameFontNormalSmall")
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", list, "TOPLEFT", e.dim and 28 or 10, y - 7)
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
			b.label:SetText(Label(c))
			-- Dot in the chat colour (class colour for a DM).
			local cc = c.kind == "whisper" and c.cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.cls]
			if cc then b.dot:SetVertexColor(cc.r, cc.g, cc.b)
			elseif c.kind == "feed" then b.dot:SetVertexColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
			else b.dot:SetVertexColor(TypeColor(ConvoType(c))) end
			local active = key == self.active
			b.sel:SetShown(active)
			local unread = (not active and c.kind ~= "feed") and c.unread or 0
			-- White when open, gold (Blizzard's "new") with unread, grey otherwise.
			if unread > 0 then
				b.count:SetText(unread > 99 and "99+" or unread)
				b.count:Show(); b.badge:Show()
				b.label:SetFontObject("GameFontNormal")
			else
				b.count:Hide(); b.badge:Hide()
				b.label:SetFontObject("GameFontHighlight")
				if not active then b.label:SetTextColor(0.75, 0.75, 0.75) end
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
	-- Docked to the TitanBars panel: the panel decides where it sits, so snap back instead.
	if (frame == win or frame == launcher) and M:DockPanel() then
		M.dockSig = nil
		M:Dock()
		return
	end
	local p, _, rp, x, y = frame:GetPoint(1)
	TC.db[key] = { p, rp, x, y }
end

local function Button(parent, text, w, h)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, h)
	b:SetText(text)
	return b
end

local function StartMove()
	if not TC.db.dmLocked and not M:DockPanel() then win:StartMoving() end
end

local function Build()
	local db = TC.db
	win = CreateFrame("Frame", "TitanChatMessenger", UIParent, "BackdropTemplate")
	win:SetSize(db.dmW, db.dmH)
	if db.dmPoint then
		win:SetPoint(db.dmPoint[1], UIParent, db.dmPoint[2], db.dmPoint[3], db.dmPoint[4])
	elseif M.replacing and ChatFrame1 and ChatFrame1:GetLeft() then
		-- First run as the chat window: sit where Blizzard's chat was.
		win:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", ChatFrame1:GetLeft() - 4, ChatFrame1:GetBottom() - BOX_H - 8)
	else
		win:SetPoint("CENTER", 0, 60)
	end
	win:SetFrameStrata("LOW")
	win:SetClampedToScreen(true)
	win:SetMovable(true)
	win:SetResizable(true)
	if win.SetResizeBounds then win:SetResizeBounds(440, 220, 1600, 1100) end
	win:EnableMouse(true)
	win:SetBackdrop(PANEL)
	win:Hide()
	if not M.replacing then tinsert(UISpecialFrames, "TitanChatMessenger") end

	-- Chat window background: Blizzard's chat background texture in your chat colour/opacity.
	win.bg = win:CreateTexture(nil, "BACKGROUND")
	win.bg:SetTexture(CHAT_BG)
	win.bg:SetPoint("TOPLEFT", 3, -3)
	win.bg:SetPoint("BOTTOMRIGHT", -3, 3)

	-- Sidebar
	sidebar = CreateFrame("Frame", nil, win)
	sidebar:SetPoint("TOPLEFT", 3, -3)
	sidebar:SetPoint("BOTTOMLEFT", 3, 3)
	sidebar:SetWidth(SIDEBAR_W)
	sidebar.bg = sidebar:CreateTexture(nil, "BACKGROUND", nil, 1)
	sidebar.bg:SetAllPoints()
	sidebar.bg:SetTexture(CHAT_BG)
	sidebar:EnableMouse(true)
	sidebar:RegisterForDrag("LeftButton")
	sidebar:SetScript("OnDragStart", StartMove)
	sidebar:SetScript("OnDragStop", function() win:StopMovingOrSizing(); SavePos(win, "dmPoint") end)

	local title = sidebar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 10, -10)
	title:SetText("Messages")

	local new = Button(sidebar, "New message", SIDEBAR_W - 16, 22)
	new:SetPoint("TOPLEFT", 8, -30)
	local newBox = CreateFrame("EditBox", nil, sidebar, "InputBoxTemplate")
	newBox:SetPoint("TOPLEFT", new, "TOPLEFT", 6, 0)
	newBox:SetPoint("BOTTOMRIGHT", new, "BOTTOMRIGHT", -2, 0)
	newBox:SetAutoFocus(false)
	newBox:Hide()
	local newHint = newBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	newHint:SetPoint("LEFT", 2, 0)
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
	scroll:SetPoint("TOPLEFT", 0, -58)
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
	line:SetTexture(CHAT_BG)
	line:SetVertexColor(0.5, 0.5, 0.5, 0.6)
	line:SetPoint("TOPLEFT", sidebar, "TOPRIGHT")
	line:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT")
	line:SetWidth(1)

	-- Conversation header (also a drag handle)
	local head = CreateFrame("Frame", nil, win)
	head:SetPoint("TOPLEFT", sidebar, "TOPRIGHT", 1, 0)
	head:SetPoint("TOPRIGHT", -3, -3)
	head:SetHeight(40)
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnDragStart", StartMove)
	head:SetScript("OnDragStop", function() win:StopMovingOrSizing(); SavePos(win, "dmPoint") end)
	local hb = head:CreateTexture(nil, "BORDER")
	hb:SetTexture(CHAT_BG)
	hb:SetVertexColor(0.5, 0.5, 0.5, 0.6)
	hb:SetPoint("BOTTOMLEFT"); hb:SetPoint("BOTTOMRIGHT")
	hb:SetHeight(1)
	titleName = head:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	titleName:SetPoint("TOPLEFT", 12, -6)
	titleSub = head:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	titleSub:SetPoint("TOPLEFT", titleName, "BOTTOMLEFT", 0, -2)

	local close = CreateFrame("Button", nil, head, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)
	close:SetScript("OnClick", function() M.peek = nil; TC.db.dmOpen = false; win:Hide() end)
	local gear = Button(head, "Settings", 76, 22)
	gear:SetPoint("RIGHT", close, "LEFT", -2, 0)
	win.lock = Button(head, "Lock", 66, 22)
	win.lock:SetPoint("RIGHT", gear, "LEFT", -4, 0)
	win.lock:SetScript("OnClick", function() M:SetLocked(not TC.db.dmLocked) end)
	win.lock:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(TC.db.dmLocked and "Unlock: move and resize the window again" or "Lock: stop the window moving or resizing")
		GameTooltip:Show()
	end)
	win.lock:SetScript("OnLeave", function() GameTooltip:Hide() end)
	gear:SetScript("OnClick", function()
		if TitanUI and TitanUI.Open then TitanUI:Open("TitanChat") else TC:ToggleWindow() end
	end)

	-- Where the message box sits.
	boxSlot = CreateFrame("Frame", nil, win)
	boxSlot:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT", 10, 4)
	boxSlot:SetPoint("BOTTOMRIGHT", -10, 4)
	boxSlot:SetHeight(BOX_H)

	placeholder = boxSlot:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	placeholder:SetPoint("LEFT", 6, 0)
	if M.replacing then
		-- Blizzard's box is hidden between messages: click here (or press Enter) to type.
		local hint = CreateFrame("Button", nil, boxSlot)
		hint:SetAllPoints()
		hint:SetScript("OnClick", function()
			if M.active and convos[M.active] and convos[M.active].kind ~= "feed" then M:Retarget(M.active) else OpenChat("") end
		end)
	else
		input = CreateFrame("EditBox", "TitanChatMessengerInput", boxSlot, "InputBoxTemplate")
		input:SetPoint("LEFT", 6, 0)
		input:SetPoint("RIGHT", -2, 0)
		input:SetHeight(24)
		input:SetAutoFocus(false)
		input:SetMaxLetters(255)
		input:SetAltArrowKeyMode(false)
		input:SetHistoryLines(32)
		input:SetFontObject(ChatFontNormal)
		placeholder:ClearAllPoints()
		placeholder:SetPoint("LEFT", input, "LEFT", 2, 0)
		input:HookScript("OnTextChanged", function(self) placeholder:SetShown(self:GetText() == "") end)
		input:SetScript("OnEnterPressed", function(self)
			local text = self:GetText()
			if text ~= "" then self:AddHistoryLine(text) end
			self:SetText("")
			self:ClearFocus()
			M:Submit(text)
		end)
		input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	end

	-- Messages
	area = CreateFrame("Frame", nil, win)
	area:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	area:SetPoint("BOTTOMRIGHT", boxSlot, "TOPRIGHT", 10, 4)
	area:SetClipsChildren(true)
	area:EnableMouseWheel(true)
	area:SetScript("OnMouseWheel", function(_, d) M:Scroll(d) end)
	empty = area:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	empty:SetPoint("CENTER")
	jump = Button(win, "Jump to latest", 120, 22)
	jump:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", -12, 6)
	jump:SetFrameLevel(area:GetFrameLevel() + 30)
	jump:SetScript("OnClick", function() M.scroll = 0; M:RenderMessages() end)
	jump:Hide()

	-- Resize from any edge or corner (hidden while locked).
	local function SizeDone()
		win:StopMovingOrSizing()
		TC.db.dmW, TC.db.dmH = math.floor(win:GetWidth()), math.floor(win:GetHeight())
		SavePos(win, "dmPoint")
	end
	win.grips = {}
	local E = 6
	local GRIPS = {
		{ "TOPLEFT", E * 2, E * 2 }, { "TOPRIGHT", E * 2, E * 2 }, { "BOTTOMLEFT", E * 2, E * 2 }, { "BOTTOMRIGHT", 16, 16 },
		{ "TOP" }, { "BOTTOM" }, { "LEFT" }, { "RIGHT" },
	}
	for _, g in ipairs(GRIPS) do
		local point = g[1]
		local f = CreateFrame("Button", nil, win)
		f:SetFrameLevel(win:GetFrameLevel() + 30)
		if g[2] then
			f:SetSize(g[2], g[3])
			f:SetPoint(point)
		elseif point == "TOP" or point == "BOTTOM" then
			f:SetHeight(E)
			f:SetPoint(point .. "LEFT", E * 2, 0)
			f:SetPoint(point .. "RIGHT", -E * 2, 0)
		else
			f:SetWidth(E)
			f:SetPoint("TOP" .. point, 0, -E * 2)
			f:SetPoint("BOTTOM" .. point, 0, E * 2)
		end
		if point == "BOTTOMRIGHT" then
			f:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
			f:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
			f:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
		else
			local hl = f:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetTexture(CHAT_BG)
			hl:SetVertexColor(1, 0.82, 0, 0.35)
		end
		f:SetScript("OnMouseDown", function() if not TC.db.dmLocked then win:StartSizing(point) end end)
		f:SetScript("OnMouseUp", SizeDone)
		table.insert(win.grips, f)
	end

	win:SetScript("OnSizeChanged", function() Changed() end)
	win:SetScript("OnShow", function()
		M:Refresh()
		Changed()
	end)
	win:HookScript("OnHide", function() M:UpdateLauncher() end)
	win:SetScript("OnHide", function()
		if input then input:ClearFocus() end
		M:UpdateLauncher()
	end)
end

function M:Select(key)
	if not convos[key] then
		if GROUPS[key] then Convo(key, { kind = "group" }) else return end
	end
	self.active = key
	self.scroll = 0
	convos[key].unread = 0
	TC.db.dmActive = key
	lastSeen = key
	self:RenderSidebar()
	self:RenderMessages()
end

function M:Open(key)
	if not TC.db.dm then return TC:Print("Messages is turned off (/tchat config).") end
	if not win then Build() end
	self.dockSig = nil
	self:Dock()
	win:Show()
	local target = key or self.active or TC.db.dmActive
	if not (target and (convos[target] or GROUPS[target])) then
		target = convos["tab:1"] and "tab:1" or (IsInGuild() and "guild" or "say")
	end
	self:Select(target)
end

function M:Toggle()
	self.peek = nil
	if win and win:IsShown() then
		win:Hide()
		TC.db.dmOpen = false
	else
		self:Open()
		TC.db.dmOpen = true
	end
end

function M:OpenWhisper(name, focus)
	name = strtrim(name or "")
	if name == "" then return end
	name = name:gsub("^%l", string.upper)
	local c = Convo(NameKey(name), { kind = "whisper" })
	c.target = c.target or name
	if c.last == 0 then c.last = time() end
	self:Open(c.key)
	if focus then
		if self.replacing then self:Retarget(c.key) elseif input then input:SetFocus() end
	end
	return c
end

function M:Reply()
	local c = self.lastTell and convos[self.lastTell]
	if not c then return self:Open() end
	self:Open(c.key)
	if self.replacing then self:Retarget(c.key) elseif input then input:SetFocus() end
end

---------------------------------------------------------------------------
-- Replacing Blizzard chat
---------------------------------------------------------------------------
-- Tuck every Blizzard chat window and tab away, dock their message boxes here and
-- mirror what each tab shows into a feed. Safe to call again for new windows.
function M:HideBlizzard()
	if not self.replacing or not win then return end
	for _, name in ipairs(CHAT_FRAMES or {}) do
		local cf = _G[name]
		if cf then
			-- A feed for every chat tab you use (not the combat log).
			local id = cf.GetID and cf:GetID()
			local ok, tabName, _, _, _, _, _, shown, _, isDocked = pcall(FCF_GetChatWindowInfo, id or 0)
			if ok and id and id > 0 and (shown or isDocked) and not (IsCombatLog and IsCombatLog(cf)) then
				local c = Convo("tab:" .. id, { kind = "feed" })
				c.name = (type(tabName) == "string" and tabName ~= "") and tabName or ("Chat " .. id)
				c.order = id
			end
			DockBox(cf.editBox or _G[name .. "EditBox"])
			TC.SetHidden(cf, true)
			TC.SetHidden(_G[name .. "Tab"], true)
			if not hooked[cf] and cf.AddMessage then
				hooked[cf] = true
				hooksecurefunc(cf, "AddMessage", function(frame, text, r, g, b)
					local ok, err = pcall(FeedLine, frame, text, r, g, b)
					if not ok and not M.warned then M.warned = true; TC:Print("feed error (shown once): " .. tostring(err)) end
				end)
			end
		end
	end
	for _, n in ipairs({ "GeneralDockManager", "ChatFrameMenuButton", "ChatFrameChannelButton", "QuickJoinToastButton",
		"TextToSpeechButtonFrame", "ChatFrameToggleVoiceDeafenButton", "ChatFrameToggleVoiceMuteButton" }) do
		TC.SetHidden(_G[n], true)
	end
end

---------------------------------------------------------------------------
-- Launcher button (unread count)
---------------------------------------------------------------------------
local function BuildLauncher()
	launcher = CreateFrame("Button", "TitanChatLauncher", UIParent, "BackdropTemplate")
	launcher:SetSize(32, 32)
	launcher:SetFrameStrata("MEDIUM")
	launcher:SetClampedToScreen(true)
	launcher:SetMovable(true)
	launcher:RegisterForDrag("LeftButton")
	launcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	launcher:SetBackdrop(BUBBLE)
	launcher:SetBackdropColor(0, 0, 0, 0.8)
	local db = TC.db
	if db.dmLaunchPoint then
		launcher:SetPoint(db.dmLaunchPoint[1], UIParent, db.dmLaunchPoint[2], db.dmLaunchPoint[3], db.dmLaunchPoint[4])
	else
		launcher:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 20, 230)
	end
	local icon = launcher:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT", 4, -4)
	icon:SetPoint("BOTTOMRIGHT", -4, 4)
	icon:SetTexture("Interface\\Icons\\INV_Letter_15")
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	launcher:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	local glow = launcher:CreateTexture(nil, "OVERLAY")
	glow:SetAllPoints(icon)
	glow:SetTexture("Interface\\Buttons\\CheckButtonHilight")
	glow:SetBlendMode("ADD")
	glow:SetAlpha(0)
	local ag = glow:CreateAnimationGroup()
	local a1 = ag:CreateAnimation("Alpha")
	a1:SetFromAlpha(0); a1:SetToAlpha(1); a1:SetDuration(0.35); a1:SetOrder(1)
	local a2 = ag:CreateAnimation("Alpha")
	a2:SetFromAlpha(1); a2:SetToAlpha(0); a2:SetDuration(0.6); a2:SetOrder(2)
	launcher.pulse = ag
	launcher.count = launcher:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	launcher.count:SetPoint("CENTER", launcher, "TOPRIGHT", -2, -2)
	launcher.badge = CreateFrame("Frame", nil, launcher, "BackdropTemplate")
	launcher.badge:SetBackdrop(BUBBLE)
	launcher.badge:SetBackdropColor(0.6, 0.05, 0.05, 1)
	launcher.badge:SetBackdropBorderColor(1, 0.3, 0.3, 0.9)
	launcher.badge:SetPoint("TOPLEFT", launcher.count, "TOPLEFT", -6, 5)
	launcher.badge:SetPoint("BOTTOMRIGHT", launcher.count, "BOTTOMRIGHT", 6, -5)
	launcher.badge:SetFrameLevel(launcher:GetFrameLevel() + 1)
	launcher.count:SetParent(launcher.badge)
	launcher:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if TitanUI and TitanUI.Open then TitanUI:Open("TitanChat") else TC:ToggleWindow() end
		else
			M:Toggle()
		end
	end)
	launcher:SetScript("OnDragStart", function(self) if not M:DockPanel() then self:StartMoving() end end)
	launcher:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); SavePos(self, "dmLaunchPoint") end)
	launcher:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Messages")
		GameTooltip:AddLine(("%d unread"):format(M:Unread()), 1, 1, 1)
		GameTooltip:AddLine(M:DockPanel() and "Click: show / hide  -  Right-click: settings"
			or "Click: show / hide  -  Drag: move  -  Right-click: settings", 0.6, 0.6, 0.6)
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
	-- As the chat window it's always there, so the button only shows while it's hidden.
	local want = TC.db.dm and TC.db.dmLauncher and not (self.replacing and win and win:IsShown())
	if TC.db.dm and self:DockPanel() then want = true end -- on the panel it's the show/hide button, always there
	self:UpdatePreview()
	if not want then
		if launcher then launcher:Hide() end
		self:Dock()
		return
	end
	if not launcher then BuildLauncher() end
	launcher:Show()
	self:Dock()
	local n = self:Unread()
	if n > 0 then
		launcher.count:SetText(n > 99 and "99+" or n)
		launcher.badge:Show()
	else
		launcher.badge:Hide()
	end
end

function M:SetLocked(v)
	TC.db.dmLocked = v and true or false
	TC:Print(v and "Messages locked." or "Messages unlocked: drag the top or the left side to move, any edge to resize.")
	self:Refresh()
end


---------------------------------------------------------------------------
-- Docking to the TitanBars panel, and the fading group-chat preview
---------------------------------------------------------------------------
-- The TitanBars panel, if it's on and docking is wanted; plus whether it's at the top.
function M:DockPanel()
	local p = _G.TitanBarsPanel
	if not (TC.db and TC.db.dmPanelDock and p and p:IsShown()) then return nil end
	local TB = _G.TitanBars
	local top = TB and TB.PanelCfg and TB:PanelCfg().position == "top"
	return p, top
end

local preview

-- Place the launcher, the window and the preview. Only does work when something changed,
-- so it's cheap to call on every message.
function M:Dock()
	local p, top = self:DockPanel()
	local lShown = launcher and launcher:IsShown()
	local sig = (p and ((top and "t" or "b") .. math.floor(p:GetHeight() + 0.5)) or "free")
		.. (lShown and "L" or "") .. (win and "W" or "") .. (preview and "P" or "")
	if sig == self.dockSig then return end
	local wasDocked = self.dockSig and self.dockSig:sub(1, 4) ~= "free"
	self.dockSig = sig

	if launcher then
		launcher:ClearAllPoints()
		if p then
			local h = math.max(18, math.floor(p:GetHeight() - 4))
			launcher:SetParent(p)
			launcher:SetFrameStrata("MEDIUM")
			launcher:SetSize(h, h)
			launcher:SetPoint("LEFT", p, "LEFT", 6, 0)
		else
			local db = TC.db
			launcher:SetParent(UIParent)
			launcher:SetFrameStrata("MEDIUM")
			launcher:SetSize(32, 32)
			if db.dmLaunchPoint then
				launcher:SetPoint(db.dmLaunchPoint[1], UIParent, db.dmLaunchPoint[2], db.dmLaunchPoint[3], db.dmLaunchPoint[4])
			else
				launcher:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 20, 230)
			end
		end
	end

	-- Keep the panel's info text clear of the button.
	local panel = _G.TitanBarsPanel
	if panel and panel.info then
		local inset = (p and lShown) and (launcher:GetWidth() + 8) or 0
		panel.info:SetPoint("LEFT", panel, "LEFT", 12 + inset, 0)
	end

	if win then
		if p then
			win:ClearAllPoints()
			if top then
				win:SetPoint("TOPLEFT", p, "BOTTOMLEFT", 2, -2)
			else
				win:SetPoint("BOTTOMLEFT", p, "TOPLEFT", 2, 2)
			end
		elseif wasDocked then
			local db = TC.db
			win:ClearAllPoints()
			if db.dmPoint then
				win:SetPoint(db.dmPoint[1], UIParent, db.dmPoint[2], db.dmPoint[3], db.dmPoint[4])
			else
				win:SetPoint("CENTER", 0, 60)
			end
		end
	end

	if preview then
		preview:ClearAllPoints()
		if p and top then
			preview:SetPoint("TOPLEFT", p, "BOTTOMLEFT", 8, -6)
		elseif p then
			preview:SetPoint("BOTTOMLEFT", p, "TOPLEFT", 8, 6)
		elseif lShown then
			preview:SetPoint("BOTTOMLEFT", launcher, "TOPLEFT", 0, 6)
		else
			preview:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 20, 270)
		end
	end
end

local function BuildPreview()
	preview = CreateFrame("ScrollingMessageFrame", "TitanChatPreview", UIParent)
	preview:SetSize(460, 120)
	preview:SetFrameStrata("LOW")
	preview:SetFontObject(ChatFontNormal)
	preview:SetJustifyH("LEFT")
	preview:SetMaxLines(6)
	preview:SetFading(true)
	preview:SetFadeDuration(2)
	preview:SetTimeVisible(TC.db.dmPreviewTime or 10)
	pcall(preview.SetInsertMode, preview, SCROLLING_MESSAGE_FRAME_INSERT_MODE_BOTTOM or "BOTTOM")
	preview:SetShadowOffset(1, -1)
	preview:EnableMouse(false)   -- click-through: never in the way of the game
	preview:EnableMouseWheel(false)
	M.dockSig = nil
	M:Dock()
end

-- Show/hide the preview: only while Messages is hidden (it shows everything itself).
function M:UpdatePreview()
	local db = TC.db
	local want = db.dm and db.dmPreview and not (win and win:IsShown())
	if not want then
		if preview then preview:Hide(); preview:Clear() end
		return
	end
	if not preview then BuildPreview() end
	preview:SetTimeVisible(db.dmPreviewTime or 10)
	preview:Show()
end

local PREVIEW_TAG = {
	CHAT_MSG_PARTY = "Party", CHAT_MSG_PARTY_LEADER = "Party Leader", CHAT_MSG_RAID = "Raid",
	CHAT_MSG_RAID_LEADER = "Raid Leader", CHAT_MSG_RAID_WARNING = "Raid Warning",
	CHAT_MSG_INSTANCE_CHAT = "Instance", CHAT_MSG_INSTANCE_CHAT_LEADER = "Instance Leader",
	CHAT_MSG_WHISPER = "Whisper", CHAT_MSG_BN_WHISPER = "Whisper",
}

-- One party/raid/instance/whisper line into the preview, in that chat's colour.
function M:Preview(m, event, c)
	if not (TC.db.dm and TC.db.dmPreview) or (win and win:IsShown()) then return end
	if not preview then BuildPreview() end
	if not preview:IsShown() then self:UpdatePreview() end
	local info = ChatTypeInfo and ChatTypeInfo[(event:gsub("^CHAT_MSG_", ""))]
	local r, g, b = info and info.r or 0.67, info and info.g or 0.67, info and info.b or 1
	local tag = "[" .. (PREVIEW_TAG[event] or "Group") .. "] "
	if m.secret then
		-- Hidden in combat: the frame can show it, plain Lua can't build a line from it.
		local ok = pcall(function() preview:AddMessage(tag .. m.from .. ": " .. m.text, r, g, b) end)
		if not ok then pcall(preview.AddMessage, preview, m.text, r, g, b) end
		return
	end
	local name = m.from and Short(m.from) or (c and c.kind == "bn" and BNName(c.target)) or "?"
	if m.cls then name = ("|c%s%s|r"):format(ClassHex(m.cls), name) end
	preview:AddMessage(tag .. name .. ": " .. (m.text or ""), r, g, b)
end

-- Settings changed (or the game's chat colour/opacity): re-apply the look.
function M:Refresh()
	if not TC.db then return end
	if not TC.db.dm and win then win:Hide() end
	self:UpdateLauncher()
	if not win then return end
	local r, g, b = GameChat()
	local a = BgAlpha()
	win.bg:SetVertexColor(r, g, b, a)
	sidebar.bg:SetVertexColor(r, g, b, math.min(1, a * 0.6))
	win:SetBackdropBorderColor(0.6, 0.6, 0.6, math.min(1, a + 0.5))
	for _, g in ipairs(win.grips) do g:SetShown(not TC.db.dmLocked) end
	win.lock:SetText(TC.db.dmLocked and "Unlock" or "Lock")
	local face, size = Font()
	placeholder:SetFont(face, size, "")
	if input then input:SetFont(face, size, "") end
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
ev:RegisterEvent("UPDATE_CHAT_WINDOWS")
ev:RegisterEvent("UPDATE_CHAT_COLOR")
ev:RegisterEvent("UPDATE_FLOATING_CHAT_WINDOWS")
for event in pairs(EVENTS) do ev:RegisterEvent(event) end
ev:SetScript("OnEvent", function(_, event, ...)
	if EVENTS[event] then
		if LFG_EVENTS[event] then pcall(M.ScanLFG, M, event, ...) end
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
		M.replacing = TC:Replacing()
		if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", InsertHook) end
		if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", InsertHook) end
		if M.replacing then
			Build()
			M:HideBlizzard()
			-- Pressing Enter while the window is hidden brings it back.
			-- Blizzard also calls ActivateChat on its own (SETTINGS_LOADED: activate then deactivate
			-- at once), so wait a frame and only open if a chat box is really active.
			-- A window opened this way is a "peek": it closes again after you send / press Escape.
			local function Activated()
				if not win or win:IsShown() then return end
				C_Timer.After(0, function()
					local get = ChatFrameUtil and ChatFrameUtil.GetActiveWindow
					local active = (get and get()) or _G.ACTIVE_CHAT_EDIT_BOX
					if active and win and not win:IsShown() then
						M:Open()
						M.peek = true
					end
				end)
			end
			local function Deactivated()
				if not M.peek then return end
				C_Timer.After(0, function()
					local get = ChatFrameUtil and ChatFrameUtil.GetActiveWindow
					local active = (get and get()) or _G.ACTIVE_CHAT_EDIT_BOX
					if M.peek and not active and win and win:IsShown() then
						M.peek = nil
						win:Hide()
					end
				end)
			end
			if ChatEdit_DeactivateChat then hooksecurefunc("ChatEdit_DeactivateChat", Deactivated) end
			if ChatFrameUtil and ChatFrameUtil.DeactivateChat then hooksecurefunc(ChatFrameUtil, "DeactivateChat", Deactivated) end
			if ChatEdit_ActivateChat then hooksecurefunc("ChatEdit_ActivateChat", Activated) end
			if ChatFrameUtil and ChatFrameUtil.ActivateChat then hooksecurefunc(ChatFrameUtil, "ActivateChat", Activated) end
			if FCF_OpenTemporaryWindow then hooksecurefunc("FCF_OpenTemporaryWindow", function() M:HideBlizzard() end) end
			if FCF_OpenNewWindow then hooksecurefunc("FCF_OpenNewWindow", function() M:HideBlizzard() end) end
			if TC.db.dmOpen then M:Open() end  -- else stays hidden: launcher + preview
		end
		-- Re-dock whenever the TitanBars panel is turned on/off, moved or resized.
		local TB = _G.TitanBars
		if TB and TB.ApplyPanel then
			hooksecurefunc(TB, "ApplyPanel", function() M.dockSig = nil; M:UpdateLauncher() end)
		end
		M:UpdateLauncher()
		C_Timer.After(2, function() M.dockSig = nil; M:UpdateLauncher() end)
	elseif event == "PLAYER_LOGOUT" then
		-- Feeds and secret values aren't saved.
		if not convos then return end
		convos.locked = nil
		for key, c in pairs(convos) do
			if c.kind == "feed" then
				convos[key] = nil
			else
				for i = #c.msgs, 1, -1 do
					if c.msgs[i].secret then table.remove(c.msgs, i) end
				end
			end
		end
	elseif event == "UPDATE_CHAT_WINDOWS" or event == "UPDATE_FLOATING_CHAT_WINDOWS" then
		if M.replacing then C_Timer.After(0, function() M:HideBlizzard() end) end
		M:Refresh()
	elseif event == "UPDATE_CHAT_COLOR" then
		M:Refresh()
	else
		Changed()
	end
end)
