-- Quest Scout: quest chain logic over the generated QuestieDB data (Data.lua).
-- Pure Lua apart from a few game lookups that are passed in through ns.Game, so it can be tested.
local _, ns = ...

local NAME, LEVEL, REQ, RACES, CLASSES, PRE, PREALL, NEXT, BREAD, INST, REWARDS, EXCL, FLAGS =
	1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13

local Chain = {}
ns.Chain = Chain

local follow, preds, breadFrom   -- built on first use
local backMemo, fwdMemo = {}, {}
local allowCache = {}

-- Bit test that works for masks above 32 bits (Forever race masks use bits 33+).
local function hasBit(mask, bitIndex)
	return math.floor(mask / 2 ^ bitIndex) % 2 == 1
end
Chain.hasBit = hasBit

local function add(map, key, value)
	local list = map[key]
	if not list then list = {}; map[key] = list end
	for i = 1, #list do if list[i] == value then return end end
	list[#list + 1] = value
end

local function build()
	if follow then return end
	follow, preds, breadFrom = {}, {}, {}
	-- A breadcrumb quest only points you to another quest; it is optional, so it is never a chain step.
	local function isBreadcrumbLink(from, to)
		local r = ns.QUESTS[from]
		return r and r[BREAD] == to
	end
	for id, row in pairs(ns.QUESTS) do
		for _, list in ipairs({ row[PRE] or {}, row[PREALL] or {} }) do
			for _, p in ipairs(list) do
				if ns.QUESTS[p] and not isBreadcrumbLink(p, id) then
					add(follow, p, id)
					add(preds, id, p)
				end
			end
		end
		local nxt = row[NEXT]
		if nxt and nxt > 0 and ns.QUESTS[nxt] and nxt ~= id and not isBreadcrumbLink(id, nxt) then
			add(follow, id, nxt)
			add(preds, nxt, id)
		end
		local b = row[BREAD]
		if b and b > 0 then add(breadFrom, b, id) end
	end
end

-- Can this character get the quest at all (race and class masks)?
function Chain.Allowed(id)
	local cached = allowCache[id]
	if cached ~= nil then return cached end
	local row = ns.QUESTS[id]
	local ok = false
	if row then
		local g = ns.Game
		local races, classes = row[RACES] or 0, row[CLASSES] or 0
		ok = (races == 0 or not g.raceID or hasBit(races, g.raceID - 1))
			and (classes == 0 or not g.classID or hasBit(classes, g.classID - 1))
	end
	allowCache[id] = ok
	return ok
end

function Chain.Reset()
	backMemo, fwdMemo, allowCache = {}, {}, {}
end

local function list(map, id)
	local out = {}
	for _, q in ipairs(map[id] or {}) do
		if Chain.Allowed(q) then out[#out + 1] = q end
	end
	table.sort(out)
	return out
end

local function isRepeatable(id)
	local row = ns.QUESTS[id]
	return row and row[FLAGS] == 1
end

-- Longest path length (in steps) behind / ahead of a quest. Cycles in the data count as ends.
local function depth(id, map, memo, seen)
	local v = memo[id]
	if v then return v end
	if seen[id] then return 0 end
	seen[id] = true
	local best = 0
	for _, q in ipairs(list(map, id)) do
		if not isRepeatable(q) then
			local d = depth(q, map, memo, seen) + 1
			if d > best then best = d end
		end
	end
	seen[id] = nil
	memo[id] = best
	return best
end

local function back(id) build(); return depth(id, preds, backMemo, {}) end
local function fwd(id) build(); return depth(id, follow, fwdMemo, {}) end

-- The chain through this quest: walk back along the longest way in, forward along the longest way out.
local function mainPath(id)
	local path, seen = { id }, { [id] = true }
	local cur = id
	while true do
		local best, bestD
		for _, p in ipairs(list(preds, cur)) do
			if not seen[p] and not isRepeatable(p) then
				local d = back(p)
				if not bestD or d > bestD then best, bestD = p, d end
			end
		end
		if not best then break end
		table.insert(path, 1, best); seen[best] = true; cur = best
	end
	local index = #path
	cur = id
	while true do
		local best, bestD
		for _, f in ipairs(list(follow, cur)) do
			if not seen[f] and not isRepeatable(f) then
				local d = fwd(f)
				if not bestD or d > bestD then best, bestD = f, d end
			end
		end
		if not best then break end
		path[#path + 1] = best; seen[best] = true; cur = best
	end
	return path, index
end

-- Nearest instance quest at or after this one (follow-ups and breadcrumb targets count).
local function nearestInstance(id)
	local queue, seen, head = { { id, 0 } }, { [id] = true }, 1
	while queue[head] do
		local q, dist = queue[head][1], queue[head][2]
		head = head + 1
		local row = ns.QUESTS[q]
		if row and row[INST] and row[INST] > 0 and ns.INSTANCES[row[INST]] then
			return row[INST], q, dist
		end
		local nexts = list(follow, q)
		local b = row and row[BREAD]
		if b and b > 0 and Chain.Allowed(b) then nexts[#nexts + 1] = b end
		for _, n in ipairs(nexts) do
			if not seen[n] then
				seen[n] = true
				queue[#queue + 1] = { n, dist + 1 }
			end
		end
	end
end

function Chain.Row(id) return ns.QUESTS[id] end
function Chain.Name(id) local r = ns.QUESTS[id]; return r and r[NAME] end
function Chain.Level(id) local r = ns.QUESTS[id]; return r and r[LEVEL] ~= 0 and r[LEVEL] or nil end
function Chain.RequiredLevel(id) local r = ns.QUESTS[id]; return r and r[REQ] ~= 0 and r[REQ] or nil end
-- Reward items. The quest row keeps the six best; bag-type rewards are always added.
local rewardMemo = {}
function Chain.Rewards(id)
	if rewardMemo[id] ~= nil then return rewardMemo[id] or nil end
	local r = ns.QUESTS[id]
	local items = r and r[REWARDS]
	local bags = ns.BAG_QUESTS and ns.BAG_QUESTS[id]
	if bags then
		local out, have = {}, {}
		for _, i in ipairs(items or {}) do out[#out + 1] = i; have[i] = true end
		for _, i in ipairs(bags) do if not have[i] then out[#out + 1] = i end end
		items = out
	end
	rewardMemo[id] = items or false
	return items
end

-- Bag-type items (bags, reagent and soul bags, quivers, ammo pouches) this quest rewards.
function Chain.Bags(id) return ns.BAG_QUESTS and ns.BAG_QUESTS[id] end
-- Slots, kind ("bag", "reagent bag", "quiver", ...) and, when the quest only gives it by chance,
-- a note saying how. nil when the item is not a bag-type item.
function Chain.Bag(itemID)
	local b = ns.BAGS and ns.BAGS[itemID]
	if b then return b[1], b[2], b[3] end
end
-- Who starts a quest: name, "npc" / "object" / "item", then area ID, x, y for up to two zones.
-- Only kept for bag quests and the quests before them in their chains.
function Chain.Starter(id) return ns.STARTERS and ns.STARTERS[id] end

-- Everything the windows show about one quest. nil if the quest is not in the data.
function Chain.Info(id)
	local row = ns.QUESTS[id]
	if not row then return nil end
	build()
	local info = {
		id = id, name = row[NAME], level = Chain.Level(id), required = Chain.RequiredLevel(id),
		repeatable = row[FLAGS] == 1,
	}
	local path, index = mainPath(id)
	info.path, info.index, info.total = path, index, #path
	info.isChain = #path > 1

	-- Quests this one unlocks that are not the next step of the main chain.
	local onPath = {}
	for _, q in ipairs(path) do onPath[q] = true end
	info.unlocks = {}
	for _, f in ipairs(list(follow, id)) do
		if not onPath[f] then info.unlocks[#info.unlocks + 1] = f end
	end

	local b = row[BREAD]
	if b and b > 0 and ns.QUESTS[b] then info.breadcrumbFor = b end
	-- Breadcrumb quests that lead to this one.
	info.breadcrumbs = list(breadFrom, id)

	if row[INST] and row[INST] > 0 and ns.INSTANCES[row[INST]] then
		info.instance = row[INST]
	end
	local inst, q, dist = nearestInstance(id)
	if inst and dist > 0 then
		info.leadsTo = { instance = inst, quest = q, steps = dist }
	end

	-- Final reward: the last quest of the chain (or this quest when it stands alone).
	local last = path[#path]
	if info.breadcrumbFor and not info.isChain and Chain.Allowed(info.breadcrumbFor) then
		local p = mainPath(info.breadcrumbFor)
		last = p[#p]
	end
	if last ~= id then
		info.finalQuest = last
		info.finalRewards = Chain.Rewards(last)
	end
	return info
end

function Chain.InstanceName(key)
	local i = ns.INSTANCES[key]
	return i and i[1], i and i[2]
end
