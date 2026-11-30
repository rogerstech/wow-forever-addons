-- TitanMap gathering: herb and ore nodes on the overlay, the nodes you find yourself,
-- farming plans with progress, and farming routes built from your finds.
--
-- Two kinds of node:
--   known      spawn points shipped in Data/Nodes.lua (CMaNGOS Classic DB). Stored in world
--              coordinates and turned into map positions here, per zone, when needed.
--   discovered nodes you actually gathered, saved in TitanMapDB.gather.found[mapID]
--              at your position when the loot window opened.
local ADDON, TM = ...

local G = {}
TM.Gather = G

local KIND_SKILL_LINE = { h = 182, m = 186 } -- Herbalism, Mining
local KIND_PROF_NAME = { h = "Herbalism", m = "Mining" }
local KIND_COLOR = { h = { 0.35, 1, 0.35 }, m = { 1, 0.65, 0.25 } }
local KIND_LABEL = { h = "Herb", m = "Ore" }
G.KIND_LABEL = KIND_LABEL

G.byName, G.byObject, G.byItem = {}, {}, {}
G.materials = {} -- one per item, for plan goals: { item, name, kind, skill, nodes = { names } }

---------------------------------------------------------------------------
-- Static data index
---------------------------------------------------------------------------
function G:BuildIndex()
	local mats = {}
	for _, d in ipairs(TM.NodeData or {}) do
		self.byName[d.name] = d
		for _, id in ipairs(d.objects) do self.byObject[id] = d end
		local m = mats[d.item]
		if not m then
			m = { item = d.item, kind = d.kind, skill = d.skill, nodes = {} }
			mats[d.item] = m
			table.insert(self.materials, m)
		end
		m.skill = math.min(m.skill, d.skill)
		table.insert(m.nodes, d.name)
		self.byItem[d.item] = m
	end
	table.sort(self.materials, function(a, b)
		if a.kind ~= b.kind then return a.kind == "h" end
		return a.skill < b.skill
	end)
end

function G:ItemName(item)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
	if not name and GetItemInfo then name = GetItemInfo(item) end
	if name then return name end
	-- Not cached yet: fall back to the node name it comes from.
	local m = self.byItem[item]
	return m and m.nodes[1] or ("item " .. item)
end

function G:ItemIcon(item)
	local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item)
	if not icon and GetItemIcon then icon = GetItemIcon(item) end
	return icon
end

function G:Count(item)
	if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(item, true) or 0 end
	return GetItemCount and GetItemCount(item, true) or 0
end

---------------------------------------------------------------------------
-- Your gathering skill
---------------------------------------------------------------------------
G.skill = {} -- kind -> skill level, nil if you don't have the profession

function G:ReadSkills()
	wipe(self.skill)
	local names = {}
	self.profText = "none"
	if not GetProfessions then self.profText = "no GetProfessions" return end
	local list = { GetProfessions() }
	for i = 1, 6 do
		local idx = list[i]
		if idx then
			local ok, name, _, level, _, _, _, line = pcall(GetProfessionInfo, idx)
			if ok then
				names[#names + 1] = ("%s %s (line %s)"):format(tostring(name), tostring(level), tostring(line))
				for kind, want in pairs(KIND_SKILL_LINE) do
					if line == want or name == KIND_PROF_NAME[kind] then self.skill[kind] = level end
				end
			end
		end
	end
	if #names > 0 then self.profText = table.concat(names, "; ") end
end

-- Should this node type be drawn, given the filters?
function G:WantNode(d)
	local db = TM.db.gather
	if d.kind == "h" and not db.herbs then return false end
	if d.kind == "m" and not db.ore then return false end
	if db.onlyMine then
		local s = self.skill[d.kind]
		-- No profession data at all (API missing) shows everything rather than nothing.
		if next(self.skill) and not s then return false end
		if s and d.skill > s then return false end
	end
	local plan = db.planFilter and self:ActivePlan()
	if plan and #plan.goals > 0 then
		local wanted = false
		for _, g in ipairs(plan.goals) do
			if g.item == d.item then wanted = true end
		end
		if not wanted then return false end
	end
	return true
end

---------------------------------------------------------------------------
-- World <-> map. Uses the map's corners in world coordinates, so it works for any zone
-- the game knows the bounds of.
---------------------------------------------------------------------------
local mapInfo, mapFail = {}, {}
local CONTINENT_BY_NAME = { ["Eastern Kingdoms"] = 0, ["Kalimdor"] = 1 }
G.lastMapProbe = {}

-- The data uses continent 0 (Eastern Kingdoms) and 1 (Kalimdor). If the game reports a
-- different id, find the continent this map sits in by name.
local function DataContinent(mapID, cont)
	if cont == 0 or cont == 1 then return cont end
	local info, seen = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID), 0
	while info and seen < 8 do
		if CONTINENT_BY_NAME[info.name] then return CONTINENT_BY_NAME[info.name] end
		if not info.parentMapID or info.parentMapID == 0 then break end
		info = C_Map.GetMapInfo(info.parentMapID)
		seen = seen + 1
	end
	return cont
end

function G:MapInfo(mapID)
	if not mapID then return nil end
	if mapInfo[mapID] then return mapInfo[mapID] end
	-- Don't remember a failure for long: right after login the map data may not be ready.
	if mapFail[mapID] and GetTime() - mapFail[mapID] < 5 then return nil end
	local probe = { api = C_Map.GetWorldPosFromMapPos and true or false }
	self.lastMapProbe = probe
	local info
	if C_Map.GetWorldPosFromMapPos and CreateVector2D then
		local ok, cont, a = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(0, 0))
		local ok2, _, c = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(1, 0))
		local ok3, _, b = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(1, 1))
		probe.ok, probe.rawCont = ok and ok2 and ok3, cont
		if not ok then probe.err = tostring(cont) end
		if ok and ok2 and ok3 and a and b and c then
			local ax, ay = a:GetXY()
			local cx, cy = c:GetXY()
			local bx, by = b:GetXY()
			probe.corners = ("(0,0)=%.0f,%.0f (1,0)=%.0f,%.0f (1,1)=%.0f,%.0f"):format(ax, ay, cx, cy, bx, by)
			info = { cont = DataContinent(mapID, cont), rawCont = cont }
			-- Map x runs along whichever world axis changes from corner (0,0) to (1,0).
			if math.abs(cx - ax) >= math.abs(cy - ay) then
				info.xAxis, info.x0, info.dx = 1, ax, cx - ax
				info.yAxis, info.y0, info.dy = 2, cy, by - cy
			else
				info.xAxis, info.x0, info.dx = 2, ay, cy - ay
				info.yAxis, info.y0, info.dy = 1, cx, bx - cx
			end
			info.wYards, info.hYards = math.abs(info.dx), math.abs(info.dy)
			if info.wYards < 1 or info.hYards < 1 then info = nil end
		end
	end
	if info then
		mapInfo[mapID] = info
	else
		mapFail[mapID] = GetTime()
	end
	return info
end

-- Distance in yards between two points on the same map.
function G:Yards(mapID, x1, y1, x2, y2)
	local info = self:MapInfo(mapID)
	local w, h = info and info.wYards or 1000, info and info.hYards or 667
	local dx, dy = (x2 - x1) * w, (y2 - y1) * h
	return math.sqrt(dx * dx + dy * dy)
end

-- Is `id` this map, or a map somewhere inside it (a city in the zone)?
local function Within(id, mapID)
	local info, seen = C_Map.GetMapInfo and C_Map.GetMapInfo(id), 0
	while info and seen < 8 do
		if id == mapID then return true end
		id = info.parentMapID
		if not id or id == 0 then return false end
		info = C_Map.GetMapInfo(id)
		seen = seen + 1
	end
	return id == mapID
end

-- The map rectangle overlaps its neighbours (Elwynn's corner is Burning Steppes), so ask
-- the game which map a spawn really belongs to. Only a clear "it's another zone" rejects it:
-- no answer, or a bigger map (continent) containing this one, keeps it.
local function InZone(mapID, rawCont, w)
	if not (C_Map.GetMapPosFromWorldPos and CreateVector2D) then return true end
	local ok, best = pcall(C_Map.GetMapPosFromWorldPos, rawCont, CreateVector2D(w[1], w[2]))
	if not ok or not best or best == mapID then return true end
	if Within(best, mapID) then return true end -- a city inside this zone
	if Within(mapID, best) then return true end -- only resolved to the continent
	return false
end

-- Known spawns on this map: { {d, x, y}, ... }, cached per map.
local knownCache = {}
G.knownStats = {}
function G:KnownOnMap(mapID)
	if not mapID then return {} end
	local list = knownCache[mapID]
	if list then return list end
	local info = self:MapInfo(mapID)
	if not info then return {} end -- not cached: try again later
	local rect, zoned = {}, {}
	local onCont = 0
	for _, d in ipairs(TM.NodeData or {}) do
		local s = d.spawns
		for i = 1, #s, 3 do
			if s[i] == info.cont then
				onCont = onCont + 1
				local w = { s[i + 1], s[i + 2] }
				local x = (w[info.xAxis] - info.x0) / info.dx
				local y = (w[info.yAxis] - info.y0) / info.dy
				if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
					local p = { d = d, x = x, y = y }
					rect[#rect + 1] = p
					if InZone(mapID, info.rawCont, w) then zoned[#zoned + 1] = p end
				end
			end
		end
	end
	-- If the zone check threw out everything, it isn't working here: use the rectangle.
	list = (#zoned > 0 or #rect == 0) and zoned or rect
	self.knownStats[mapID] = { onCont = onCont, rect = #rect, zoned = #zoned, used = #list }
	knownCache[mapID] = list
	return list
end

-- /tmap nodes: everything that decides whether known nodes show, in a copyable box.
function G:Report()
	local mapID = TM.mapID or C_Map.GetBestMapForUnit("player")
	local out = {}
	local function L(...) out[#out + 1] = table.concat({ ... }) end
	local mi = mapID and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	L("TitanMap ", C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?",
		"  build ", tostring((select(4, GetBuildInfo()))))
	L("map ", tostring(mapID), " ", mi and mi.name or "?", " type ", tostring(mi and mi.mapType), " parent ", tostring(mi and mi.parentMapID))
	local chain, info, seen = {}, mi, 0
	while info and info.parentMapID and info.parentMapID ~= 0 and seen < 8 do
		info = C_Map.GetMapInfo(info.parentMapID)
		if info then chain[#chain + 1] = info.mapID .. " " .. info.name .. " (type " .. tostring(info.mapType) .. ")" end
		seen = seen + 1
	end
	L("parents: ", table.concat(chain, " > "))
	L("node data: ", tostring(TM.NodeData and #TM.NodeData), " types")
	mapFail[mapID or 0] = nil
	local m = self:MapInfo(mapID)
	local pr = self.lastMapProbe or {}
	if m then
		L("bounds OK: game continent ", tostring(m.rawCont), " -> data continent ", tostring(m.cont),
			", ", ("%.0f x %.0f yd"):format(m.wYards, m.hYards), " axis ", m.xAxis)
	else
		L("bounds MISSING: api=", tostring(pr.api), " ok=", tostring(pr.ok), " cont=", tostring(pr.rawCont), " err=", tostring(pr.err))
	end
	if pr.corners then L("corners ", pr.corners) end
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if pos and C_Map.GetWorldPosFromMapPos then
		local px, py = pos:GetXY()
		local ok, cont, w = pcall(C_Map.GetWorldPosFromMapPos, mapID, pos)
		L(("you: map %.3f, %.3f"):format(px, py), ok and w and (" world %.0f, %.0f cont %s"):format(w.x or 0, w.y or 0, tostring(cont)) or "")
		if ok and w and C_Map.GetMapPosFromWorldPos then
			local ok2, best = pcall(C_Map.GetMapPosFromWorldPos, cont, w)
			L("game says your spot is map ", tostring(ok2 and best))
		end
	end
	knownCache[mapID or 0] = nil
	local known = self:KnownOnMap(mapID)
	local st = self.knownStats[mapID or 0] or {}
	L("spawns: on continent ", tostring(st.onCont), ", in map rectangle ", tostring(st.rect),
		", in zone ", tostring(st.zoned), ", used ", tostring(st.used))
	local per, shown = {}, 0
	for _, k in ipairs(known) do
		per[k.d.name] = (per[k.d.name] or 0) + 1
		if self:WantNode(k.d) then shown = shown + 1 end
	end
	local names = {}
	for n, c in pairs(per) do names[#names + 1] = n .. " " .. c end
	table.sort(names)
	L("types here: ", table.concat(names, ", "))
	local db = TM.db.gather
	L("skills: herb ", tostring(self.skill.h), ", mining ", tostring(self.skill.m), "  profs: ", self.profText or "?")
	L("filters: enabled ", tostring(db.enabled), " herbs ", tostring(db.herbs), " ore ", tostring(db.ore),
		" known ", tostring(db.showKnown), " onlyMine ", tostring(db.onlyMine), " planFilter ", tostring(db.planFilter))
	L("known shown after filters: ", shown, "  your finds here: ", #self:Found(mapID or 0),
		"  overlay shown: ", tostring(TM.frame and TM.frame:IsShown()), "  lines: ", tostring(self.layer and self.layer.CreateLine ~= nil))
	self:Draw()
	return table.concat(out, "\n")
end

---------------------------------------------------------------------------
-- Recording what you gather
---------------------------------------------------------------------------
local MERGE_YARDS = 15

function G:Found(mapID)
	local f = TM.db.gather.found
	f[mapID] = f[mapID] or {}
	return f[mapID]
end

function G:Record(d, items)
	local mapID = C_Map.GetBestMapForUnit("player")
	local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return end
	local x, y = pos:GetXY()
	local list = self:Found(mapID)
	local hit
	for _, n in ipairs(list) do
		if n.n == d.name and self:Yards(mapID, n.x, n.y, x, y) < MERGE_YARDS then hit = n end
	end
	local now = time()
	if hit then
		-- Same node again: keep its spot, nudge it toward this visit.
		hit.x = (hit.x * hit.c + x) / (hit.c + 1)
		hit.y = (hit.y * hit.c + y) / (hit.c + 1)
		hit.c, hit.t = hit.c + 1, now
	else
		hit = { n = d.name, x = x, y = y, c = 1, t = now }
		table.insert(list, hit)
		TM.db.gather.stats.nodes = (TM.db.gather.stats.nodes or 0) + 1
	end
	local log, session = TM.db.gather.log, self.session
	for item, qty in pairs(items) do
		log[item] = (log[item] or 0) + qty
		session[item] = (session[item] or 0) + qty
	end
	self:Draw()
	if TM.RefreshGatherUI then TM:RefreshGatherUI() end
end

G.session = {}
local lastGatherCast = 0
local GATHER_SPELLS = { ["Herb Gathering"] = "h", ["Mining"] = "m", ["Herbalism"] = "h" }

local function SpellName(id)
	if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
	return GetSpellInfo and (GetSpellInfo(id))
end

function G:OnSpellcast(unit, spellID)
	if unit ~= "player" then return end
	local ok, name = pcall(SpellName, spellID)
	if ok and name and GATHER_SPELLS[name] then lastGatherCast = GetTime() end
end

function G:OnLootOpened()
	if IsFishingLoot and IsFishingLoot() then return end
	local items, node = {}, nil
	for slot = 1, (GetNumLootItems and GetNumLootItems() or 0) do
		local link = GetLootSlotLink(slot)
		local item = link and tonumber(link:match("item:(%d+)"))
		local _, _, qty = GetLootSlotInfo(slot)
		if item then items[item] = (items[item] or 0) + (qty or 1) end
		-- The loot source tells us which game object it came from.
		if not node and GetLootSourceInfo then
			local ok, guid = pcall(GetLootSourceInfo, slot)
			if ok and type(guid) == "string" and guid:find("^GameObject") then
				local obj = tonumber((select(6, strsplit("-", guid))))
				node = obj and self.byObject[obj]
			end
		end
	end
	-- No usable source: if you just cast Herb Gathering / Mining, go by the main item.
	if not node and GetTime() - lastGatherCast < 3 then
		for item in pairs(items) do
			local m = self.byItem[item]
			if m and not node then node = self.byName[m.nodes[1]] end
		end
	end
	if node then self:Record(node, items) end
end

---------------------------------------------------------------------------
-- Plans
---------------------------------------------------------------------------
function G:ActivePlan()
	local db = TM.db.gather
	return db.plans[db.activePlan]
end

function G:NewPlan(name)
	local db = TM.db.gather
	table.insert(db.plans, { name = name or ("Plan " .. (#db.plans + 1)), goals = {} })
	db.activePlan = #db.plans
	return db.plans[#db.plans]
end

function G:DeletePlan(index)
	local db = TM.db.gather
	table.remove(db.plans, index)
	if db.activePlan > #db.plans then db.activePlan = #db.plans end
	if db.activePlan < 1 then db.activePlan = 1 end
end

function G:AddGoal(item, need)
	local plan = self:ActivePlan() or self:NewPlan()
	for _, g in ipairs(plan.goals) do
		if g.item == item then
			g.need = need
			return
		end
	end
	table.insert(plan.goals, { item = item, need = need })
end

function G:PlanDone(plan)
	if not plan or #plan.goals == 0 then return false end
	for _, g in ipairs(plan.goals) do
		if self:Count(g.item) < g.need then return false end
	end
	return true
end

-- Node names a plan gathers (all goals), or nil for "everything shown".
function G:PlanNodes(plan)
	if not plan or #plan.goals == 0 then return nil end
	local set = {}
	for _, g in ipairs(plan.goals) do
		local m = self.byItem[g.item]
		if m then
			for _, n in ipairs(m.nodes) do set[n] = true end
		end
	end
	return set
end

---------------------------------------------------------------------------
-- Routes: cluster the nodes, chain them nearest-first, then untangle with 2-opt.
---------------------------------------------------------------------------
local function TourLength(pts, dist)
	local total = 0
	for i = 1, #pts do total = total + dist(pts[i], pts[i % #pts + 1]) end
	return total
end

function G:BuildRoute(mapID, opts)
	opts = opts or {}
	local db = TM.db.gather
	local plan = self:ActivePlan()
	local want = self:PlanNodes(plan)
	local function Use(name)
		local d = self.byName[name]
		if not d then return false end
		if want then return want[name] end
		return self:WantNode(d)
	end

	local raw = {}
	for _, n in ipairs(self:Found(mapID)) do
		if Use(n.n) then raw[#raw + 1] = { x = n.x, y = n.y, w = n.c, n = n.n } end
	end
	if opts.known then
		for _, k in ipairs(self:KnownOnMap(mapID)) do
			if Use(k.d.name) then raw[#raw + 1] = { x = k.x, y = k.y, w = 1, n = k.d.name } end
		end
	end
	if #raw < 2 then return nil, "Not enough nodes on this map for that plan (" .. #raw .. "). Gather some first, or tick \"Use known spawns\"." end

	local info = self:MapInfo(mapID)
	local wy, hy = info and info.wYards or 1000, info and info.hYards or 667
	local sqrt = math.sqrt
	local function dist(a, b)
		local dx, dy = (b.x - a.x) * wy, (b.y - a.y) * hy
		return sqrt(dx * dx + dy * dy)
	end

	-- Cluster: nodes within mergeYards become one stop (weighted centre).
	local merge = db.mergeYards or 40
	local stops = {}
	for _, p in ipairs(raw) do
		local best
		for _, s in ipairs(stops) do
			if dist(s, p) < merge then best = s break end
		end
		if best then
			local w = best.w + p.w
			best.x = (best.x * best.w + p.x * p.w) / w
			best.y = (best.y * best.w + p.y * p.w) / w
			best.w, best.k = w, best.k + 1
		else
			stops[#stops + 1] = { x = p.x, y = p.y, w = p.w, k = 1 }
		end
	end
	if #stops < 2 then return nil, "All those nodes are in one spot - no route needed." end

	-- Nearest neighbour from the stop closest to you.
	local start = 1
	local pos = C_Map.GetPlayerMapPosition(mapID, "player")
	if pos then
		local px, py = pos:GetXY()
		local bestD = math.huge
		for i, s in ipairs(stops) do
			local dd = dist(s, { x = px, y = py })
			if dd < bestD then start, bestD = i, dd end
		end
	end
	local left, tour = {}, {}
	for i, s in ipairs(stops) do if i ~= start then left[#left + 1] = s end end
	tour[1] = stops[start]
	while #left > 0 do
		local cur, bi, bd = tour[#tour], 1, math.huge
		for i, s in ipairs(left) do
			local dd = dist(cur, s)
			if dd < bd then bi, bd = i, dd end
		end
		tour[#tour + 1] = table.remove(left, bi)
	end

	-- 2-opt: reverse any stretch that shortens the loop, until nothing improves.
	-- Time-boxed so a huge route can't freeze the game; what's done by then is kept.
	local clock = debugprofilestop or function() return os.clock() * 1000 end
	local deadline = clock() + 200
	local n = #tour
	local improved, passes = true, 0
	while improved and passes < 30 and n > 3 and clock() < deadline do
		improved, passes = false, passes + 1
		for i = 1, n - 2 do
			if clock() > deadline then break end
			for j = i + 2, (i == 1) and (n - 1) or n do
				local a, b = tour[i], tour[i + 1]
				local c, d = tour[j], tour[j % n + 1]
				if dist(a, c) + dist(b, d) < dist(a, b) + dist(c, d) - 0.01 then
					local lo, hi = i + 1, j
					while lo < hi do
						tour[lo], tour[hi] = tour[hi], tour[lo]
						lo, hi = lo + 1, hi - 1
					end
					improved = true
				end
			end
		end
	end

	local pts = {}
	for i, s in ipairs(tour) do pts[i] = { x = s.x, y = s.y, k = s.k } end
	local route = {
		map = mapID,
		name = (plan and plan.name or "All nodes"),
		plan = plan and plan.name,
		pts = pts,
		length = TourLength(tour, dist),
		nodes = #raw,
		known = opts.known and true or false,
		made = time(),
	}
	db.routes[mapID] = db.routes[mapID] or {}
	-- One route per plan per map: rebuilding replaces it.
	local list = db.routes[mapID]
	for i = #list, 1, -1 do
		if list[i].name == route.name then table.remove(list, i) end
	end
	table.insert(list, route)
	db.activeRoute = { map = mapID, name = route.name }
	self.nextStop = nil
	self:Draw()
	return route
end

function G:ActiveRoute(mapID)
	local a = TM.db.gather.activeRoute
	if not a or a.map ~= mapID then return nil end
	for _, r in ipairs(TM.db.gather.routes[mapID] or {}) do
		if r.name == a.name then return r end
	end
end

function G:StopRoute()
	TM.db.gather.activeRoute = nil
	self.nextStop = nil
	self:Draw()
end

function G:StartRoute(mapID, name)
	TM.db.gather.activeRoute = { map = mapID, name = name }
	self.nextStop = nil
	self:Draw()
end

function G:DeleteRoute(mapID, name)
	local list = TM.db.gather.routes[mapID] or {}
	for i = #list, 1, -1 do
		if list[i].name == name then table.remove(list, i) end
	end
	local a = TM.db.gather.activeRoute
	if a and a.map == mapID and a.name == name then self:StopRoute() else self:Draw() end
end

---------------------------------------------------------------------------
-- Drawing on the overlay
---------------------------------------------------------------------------
local nodePins, lines = {}, {}
local layer, nextRing, guideLine, status
local DOT = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"

local function AcquirePin(i)
	local p = nodePins[i]
	if not p then
		p = layer:CreateTexture(nil, "ARTWORK", nil, 3)
		nodePins[i] = p
	end
	p:Show()
	return p
end

local function AcquireLine(i)
	local l = lines[i]
	if not l then
		l = layer:CreateLine(nil, "ARTWORK", nil, 1)
		l:SetThickness(2)
		lines[i] = l
	end
	l:Show()
	return l
end

function G:Setup(pins)
	self:BuildIndex()
	layer = CreateFrame("Frame", nil, pins)
	layer:SetAllPoints()
	layer:EnableMouse(false)
	layer:SetFrameLevel(pins:GetFrameLevel() - 1) -- under quest markers and your arrow

	nextRing = layer:CreateTexture(nil, "OVERLAY", nil, 6)
	nextRing:SetTexture("Interface\\Minimap\\Ping\\ping5")
	nextRing:SetBlendMode("ADD")
	nextRing:SetSize(28, 28)
	nextRing:Hide()
	if layer.CreateLine then
		guideLine = layer:CreateLine(nil, "OVERLAY", nil, 5)
		guideLine:SetThickness(2)
		guideLine:SetColorTexture(1, 1, 1, 0.6)
		guideLine:Hide()
	end

	status = layer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	status:SetPoint("BOTTOMLEFT", 6, 6)
	status:SetJustifyH("LEFT")
	status:SetShadowOffset(1, -1)
	self.layer = layer
end

-- Called after zone changes, filter changes, new finds and route changes.
function G:Draw()
	if not layer then return end
	local db = TM.db.gather
	local mapID, W, H = TM.mapID, TM:Size()
	local n = 0
	if mapID and db.enabled then
		local size = db.pinSize or 12
		-- Known spawns first (dim, small), your finds on top (bright, item icon).
		if db.showKnown then
			-- Map data not ready yet (just logged in): try again in a few seconds.
			if not knownCache[mapID] then self.retryAt = GetTime() + 5 end
			for _, k in ipairs(self:KnownOnMap(mapID)) do
				if self:WantNode(k.d) then
					n = n + 1
					local p = AcquirePin(n)
					local c = KIND_COLOR[k.d.kind]
					p:SetTexture(DOT)
					p:SetTexCoord(0, 1, 0, 1)
					p:SetVertexColor(c[1], c[2], c[3], db.knownAlpha or 0.55)
					p:SetSize(size * 0.5, size * 0.5)
					p:ClearAllPoints()
					p:SetPoint("CENTER", layer, "TOPLEFT", k.x * W, -k.y * H)
				end
			end
		end
		if db.showFound then
			for _, f in ipairs(self:Found(mapID)) do
				local d = self.byName[f.n]
				if d and self:WantNode(d) then
					n = n + 1
					local p = AcquirePin(n)
					local icon = self:ItemIcon(d.item)
					if icon then
						p:SetTexture(icon)
						p:SetTexCoord(0.08, 0.92, 0.08, 0.92)
						p:SetVertexColor(1, 1, 1, 1)
					else
						local c = KIND_COLOR[d.kind]
						p:SetTexture(DOT)
						p:SetTexCoord(0, 1, 0, 1)
						p:SetVertexColor(c[1], c[2], c[3], 1)
					end
					p:SetSize(size, size)
					p:ClearAllPoints()
					p:SetPoint("CENTER", layer, "TOPLEFT", f.x * W, -f.y * H)
				end
			end
		end
	end
	for i = n + 1, #nodePins do nodePins[i]:Hide() end

	-- Route
	local nl = 0
	local route = mapID and db.enabled and self:ActiveRoute(mapID)
	if route and layer.CreateLine then
		local pts = route.pts
		for i = 1, #pts do
			local a, b = pts[i], pts[i % #pts + 1]
			nl = nl + 1
			local l = AcquireLine(nl)
			l:SetColorTexture(0.3, 0.8, 1, 0.85)
			l:SetStartPoint("TOPLEFT", layer, a.x * W, -a.y * H)
			l:SetEndPoint("TOPLEFT", layer, b.x * W, -b.y * H)
		end
	end
	for i = nl + 1, #lines do lines[i]:Hide() end
	self:UpdateStatus()
end

local ARRIVE_YARDS = 25

-- Runs with the arrow update: advances the route when you reach the next stop.
function G:Tick(mapID, px, py)
	if self.retryAt and GetTime() > self.retryAt then
		self.retryAt = nil
		self:Draw()
	end
	local route = mapID and TM.db.gather.enabled and self:ActiveRoute(mapID)
	if not route or not px then
		nextRing:Hide()
		if guideLine then guideLine:Hide() end
		return
	end
	local pts = route.pts
	if not self.nextStop or self.nextStop > #pts then
		-- Join the loop at the closest stop.
		local best, bd = 1, math.huge
		for i, p in ipairs(pts) do
			local dd = self:Yards(mapID, p.x, p.y, px, py)
			if dd < bd then best, bd = i, dd end
		end
		self.nextStop = best
	end
	local p = pts[self.nextStop]
	local d = self:Yards(mapID, p.x, p.y, px, py)
	if d < ARRIVE_YARDS then
		self.nextStop = self.nextStop % #pts + 1
		p = pts[self.nextStop]
		d = self:Yards(mapID, p.x, p.y, px, py)
	end
	self.nextDist = d
	local W, H = TM:Size()
	nextRing:ClearAllPoints()
	nextRing:SetPoint("CENTER", layer, "TOPLEFT", p.x * W, -p.y * H)
	nextRing:Show()
	if guideLine then
		guideLine:SetStartPoint("TOPLEFT", layer, px * W, -py * H)
		guideLine:SetEndPoint("TOPLEFT", layer, p.x * W, -p.y * H)
		guideLine:Show()
	end
	self.statusTimer = (self.statusTimer or 0) + 1
	if self.statusTimer >= 10 then
		self.statusTimer = 0
		self:UpdateStatus()
	end
end

function G:UpdateStatus()
	if not status then return end
	local db = TM.db.gather
	local lines = {}
	if db.enabled and db.showProgress then
		local plan = self:ActivePlan()
		if plan and #plan.goals > 0 then
			lines[#lines + 1] = "|cff33ccff" .. plan.name .. "|r" .. (self:PlanDone(plan) and "  |cff55ff55done|r" or "")
			for i, g in ipairs(plan.goals) do
				if i > 4 then
					lines[#lines + 1] = ("  +%d more"):format(#plan.goals - 4)
					break
				end
				local have = self:Count(g.item)
				local col = have >= g.need and "|cff55ff55" or "|cffffffff"
				lines[#lines + 1] = ("  %s%s %d/%d|r"):format(col, self:ItemName(g.item), math.min(have, g.need), g.need)
			end
		end
	end
	local route = TM.mapID and db.enabled and self:ActiveRoute(TM.mapID)
	if route and self.nextStop then
		lines[#lines + 1] = ("|cff4dccffRoute|r stop %d/%d  %d yd"):format(self.nextStop, #route.pts, self.nextDist or 0)
	end
	status:SetText(table.concat(lines, "\n"))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("SKILL_LINES_CHANGED")
ev:RegisterEvent("LOOT_OPENED")
ev:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:SetScript("OnEvent", function(_, event, a1, _, a3)
	if not TM.db then return end
	if event == "PLAYER_LOGIN" or event == "SKILL_LINES_CHANGED" then
		G:ReadSkills()
		G:Draw()
	elseif event == "LOOT_OPENED" then
		local ok, err = pcall(G.OnLootOpened, G)
		if not ok then TM:Print("gather record error: " .. tostring(err)) end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		G:OnSpellcast(a1, a3)
	elseif event == "BAG_UPDATE_DELAYED" then
		G:UpdateStatus()
		if TM.RefreshGatherUI then TM:RefreshGatherUI() end
	end
end)
