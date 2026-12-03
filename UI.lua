-- Quest Scout: shows quest level, chain role, dungeon lead and final reward in the quest giver windows,
-- and lists the quests that reward bags, quivers and ammo pouches (/qsc bags).
local ADDON, ns = ...
local Chain = ns.Chain

local DEFAULTS = { list = true, hover = true, box = true, logBox = true, sellMarker = true,
	bagsKind = "all", bagsHideDone = true, bagsUpgrades = true }
local db
ns.Game = {}

local COLORS = {
	title = { 1, 0.82, 0 }, normal = { 1, 1, 1 }, dim = { 0.65, 0.65, 0.65 },
	good = { 0.3, 0.9, 0.3 }, warn = { 1, 0.45, 0.3 },
}
local ICON_DONE = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local ICON_HERE = "|TInterface\\ChatFrame\\ChatFrameExpandArrow:14|t"
local ICON_LOCK = "|TInterface\\PetBattles\\PetBattle-LockIcon:14|t"
local MAX_STEPS = 10

---------------------------------------------------------------------------
-- Item quality (loaded on demand, remembered across sessions)
---------------------------------------------------------------------------
local pending = {}
local refreshQueued = false
local Refresh -- defined below

local function queueRefresh()
	if refreshQueued then return end
	refreshQueued = true
	C_Timer.After(0.2, function()
		refreshQueued = false
		Refresh()
	end)
end

local function requestItem(itemID)
	if pending[itemID] then return end
	pending[itemID] = true
	C_Item.RequestLoadItemDataByID(itemID)
end

local function quality(itemID)
	local q = C_Item.GetItemQualityByID(itemID)
	if q then
		db.quality[itemID] = q
		return q
	end
	requestItem(itemID)
	return db.quality[itemID]
end

local function bestQuality(items)
	local best
	for _, id in ipairs(items or {}) do
		local q = quality(id)
		if q and (not best or q > best) then best = q end
	end
	return best
end

local function rewardWord(items)
	local q = bestQuality(items)
	if q and q >= 4 then return "epic reward" end
	if q and q == 3 then return "rare reward" end
end

local KIND_ORDER = { "bag", "reagent bag", "soul bag", "quiver", "ammo pouch" }
local KIND_RANK = {}
for i, k in ipairs(KIND_ORDER) do KIND_RANK[k] = i end

-- "14 slot bag", "6 slot reagent bag", "12 slot quiver"
local function bagText(itemID)
	local slots, kind, chance = Chain.Bag(itemID)
	if slots then return (chance and "maybe " or "") .. slots .. " slot " .. kind end
end

-- All bag-type choices of a quest, biggest first: "10 slot bag or 12 slot quiver".
local function bagWords(items)
	local list = {}
	for _, id in ipairs(items or {}) do
		if Chain.Bag(id) then list[#list + 1] = id end
	end
	table.sort(list, function(a, b)
		local sa, ka = Chain.Bag(a)
		local sb, kb = Chain.Bag(b)
		if sa ~= sb then return sa > sb end
		local ra, rb = KIND_RANK[ka] or 99, KIND_RANK[kb] or 99
		if ra ~= rb then return ra < rb end
		return a < b
	end)
	local words, seen = {}, {}
	for _, id in ipairs(list) do
		local t = bagText(id)
		if not seen[t] then seen[t] = true; words[#words + 1] = t end
	end
	if #words > 0 then return table.concat(words, " or ") end
end

---------------------------------------------------------------------------
-- Short tags for the quest lists
---------------------------------------------------------------------------
local function levelText(level)
	if level and level > 0 then return "[" .. level .. "] " end
	return ""
end

-- Repeatable / daily / weekly. The game knows this for quests it offers or that are in your log;
-- what it says is remembered per quest, because the quest data misses it for many Forever quests.
local REPEAT_WORDS = { [1] = "daily", [2] = "weekly" }
function ns.NoteRepeat(questID, repeatable, frequency)
	if not (db and questID) then return end
	local word = (frequency and REPEAT_WORDS[frequency]) or ((repeatable or (frequency and frequency > 0)) and "repeatable")
	if word then db.repeatable[questID] = word end
end

local function noteRepeatFromLog(questID)
	if C_QuestLog.IsRepeatableQuest then
		local ok, rep = pcall(C_QuestLog.IsRepeatableQuest, questID)
		if ok and rep == true then ns.NoteRepeat(questID, true) end
	end
end

local function repeatWord(info)
	return (db and db.repeatable[info.id]) or (info.repeatable and "repeatable") or nil
end

local function listTags(info)
	local parts = {}
	if info.breadcrumbFor then parts[#parts + 1] = "breadcrumb" end
	if info.isChain then
		parts[#parts + 1] = "chain " .. info.index .. "/" .. info.total
	elseif not info.breadcrumbFor then
		parts[#parts + 1] = "standalone"
	end
	local again = repeatWord(info)
	if again then parts[#parts + 1] = again end
	if info.instance then
		local _, raid = Chain.InstanceName(info.instance)
		parts[#parts + 1] = raid and "raid" or "dungeon"
	elseif info.leadsTo then
		local _, raid = Chain.InstanceName(info.leadsTo.instance)
		parts[#parts + 1] = raid and "leads to raid" or "leads to dungeon"
	end
	local word = rewardWord(info.finalRewards or Chain.Rewards(info.id))
	if word then parts[#parts + 1] = word end
	local bags = bagWords(Chain.Bags(info.id))
	if bags then
		parts[#parts + 1] = bags
	elseif info.finalQuest then
		bags = bagWords(Chain.Bags(info.finalQuest))
		if bags then parts[#parts + 1] = bags .. " at the end" end
	end
	return " (" .. table.concat(parts, ", ") .. ")"
end

-- Title text for a quest list entry. gameLevel wins over the data's level when the game sends one.
function ns.DecorateTitle(questID, title, gameLevel, available)
	if not (db and db.list) then return title end
	local info = Chain.Info(questID)
	local level = (gameLevel and gameLevel > 0) and gameLevel or (info and info.level)
	local text = levelText(level) .. (title or "")
	if available and info then text = text .. listTags(info) end
	return text
end

---------------------------------------------------------------------------
-- Full description (hover tooltip and the box beside the quest window)
---------------------------------------------------------------------------
local function questName(id)
	return Chain.Name(id) or ("Quest " .. id)
end

local function stepLine(q, n, current)
	local level = Chain.Level(q)
	local text = (n and (n .. ". ") or "") .. questName(q) .. (level and (" [" .. level .. "]") or "")
	local req = Chain.RequiredLevel(q)
	local g = ns.Game
	if q == current then
		return ICON_HERE .. " " .. text .. " - this quest", "title"
	elseif C_QuestLog.IsQuestFlaggedCompleted(q) then
		return ICON_DONE .. " " .. text .. " - done", "dim"
	elseif C_QuestLog.IsOnQuest(q) then
		return "   " .. text .. " - in your quest log", "normal"
	elseif req and g.level and req > g.level then
		return ICON_LOCK .. " " .. text .. " - needs level " .. req, "warn"
	end
	return "   " .. text, "normal"
end

-- Which steps to list for long chains: first, last and a window around this quest.
local function visibleSteps(total, index)
	if total <= MAX_STEPS then
		local all = {}
		for i = 1, total do all[#all + 1] = i end
		return all
	end
	local show, out = { [1] = true, [total] = true }, {}
	local from = math.max(2, math.min(index - 3, total - MAX_STEPS + 2))
	for i = from, math.min(total - 1, from + MAX_STEPS - 3) do show[i] = true end
	local last = 0
	for i = 1, total do
		if show[i] then
			if i > last + 1 then out[#out + 1] = false end
			out[#out + 1] = i
			last = i
		end
	end
	return out
end

local function itemLine(itemID)
	local name = C_Item.GetItemNameByID(itemID)
	local icon = C_Item.GetItemIconByID(itemID)
	local q = quality(itemID)
	if not name then requestItem(itemID) end
	local color = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
	local text = (icon and ("|T" .. icon .. ":16|t ") or "") .. (name or ("Item " .. itemID))
	local notes = {}
	if q and q >= 3 then notes[#notes + 1] = q >= 4 and "epic" or "rare" end
	notes[#notes + 1] = bagText(itemID)
	if #notes > 0 then text = text .. " (" .. table.concat(notes, ", ") .. ")" end
	if color then return text, { color.r, color.g, color.b } end
	return text, COLORS.normal
end

-- Returns a list of { text, color } lines. gameLevel: level the game reports, if any.
function ns.Describe(questID, gameLevel)
	local info = Chain.Info(questID)
	local lines = {}
	local function add(text, color) lines[#lines + 1] = { text, COLORS[color] or color or COLORS.normal } end
	add("Quest Scout", "title")
	if not info then
		if gameLevel and gameLevel > 0 then add("Level " .. gameLevel) end
		add("No chain data for this quest.", "dim")
		return lines
	end
	local g = ns.Game
	local level = (gameLevel and gameLevel > 0) and gameLevel or info.level
	local levelLine = level and ("Level " .. level) or "Level unknown"
	if info.required and info.required > 1 then
		levelLine = levelLine .. ", needs level " .. info.required
		if g.level and info.required > g.level then
			add(levelLine .. " (you are " .. g.level .. ")", "warn")
		else
			add(levelLine)
		end
	else
		add(levelLine)
	end

	if info.breadcrumbFor then
		add("Breadcrumb quest (optional)")
		add("Leads you to: " .. questName(info.breadcrumbFor))
	end
	if info.isChain then
		if info.index == 1 then
			add("Starts a chain of " .. info.total .. " quests")
		else
			add("Step " .. info.index .. " of " .. info.total .. " in a chain")
		end
	elseif not info.breadcrumbFor then
		add("Standalone quest")
	end
	local again = repeatWord(info)
	if again then add((again:gsub("^%l", string.upper)) .. " quest") end

	if info.instance then
		local name, raid = Chain.InstanceName(info.instance)
		add((raid and "Raid quest: " or "Dungeon quest: ") .. name, "good")
	end
	if info.leadsTo then
		local name, raid = Chain.InstanceName(info.leadsTo.instance)
		local steps = info.leadsTo.steps
		add("Leads to a " .. (raid and "raid" or "dungeon") .. " quest: " .. name ..
			" (" .. steps .. (steps == 1 and " step on)" or " steps on)"), "good")
	end

	if #info.unlocks > 0 then
		local names = {}
		for i = 1, math.min(3, #info.unlocks) do names[i] = questName(info.unlocks[i]) end
		local more = #info.unlocks > 3 and (" and " .. (#info.unlocks - 3) .. " more") or ""
		add("Also unlocks: " .. table.concat(names, ", ") .. more)
	end

	if #info.breadcrumbs > 0 then
		add(" ")
		add(#info.breadcrumbs == 1 and "Breadcrumb quest (optional)" or "Breadcrumb quests (optional)", "title")
		for i = 1, math.min(4, #info.breadcrumbs) do add(stepLine(info.breadcrumbs[i], nil, questID)) end
		if #info.breadcrumbs > 4 then add("   and " .. (#info.breadcrumbs - 4) .. " more", "dim") end
	end

	if info.isChain then
		add(" ")
		add("Chain steps", "title")
		for _, i in ipairs(visibleSteps(info.total, info.index)) do
			if i then
				add(stepLine(info.path[i], i, questID))
			else
				add("   ...", "dim")
			end
		end
	end

	if info.finalRewards and #info.finalRewards > 0 then
		add(" ")
		add("Reward at the end: " .. questName(info.finalQuest), "title")
		for _, id in ipairs(info.finalRewards) do
			add(itemLine(id))
			lines[#lines][3] = id -- item lines can be hovered in the box
		end
	elseif info.finalQuest then
		add(" ")
		add("No item reward listed for " .. questName(info.finalQuest) .. ".", "dim")
	end
	return lines
end

local function fillTooltip(tip, lines)
	for _, l in ipairs(lines) do
		tip:AddLine(l[1], l[2][1], l[2][2], l[2][3], false)
	end
end

---------------------------------------------------------------------------
-- Hover tooltip on quest list entries
---------------------------------------------------------------------------
local function onEnter(button)
	if not (db and db.hover) or not button.qsQuest then return end
	GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
	fillTooltip(GameTooltip, ns.Describe(button.qsQuest, button.qsLevel))
	GameTooltip:Show()
	button.qsTip = true
end

local function onLeave(button)
	if button.qsTip then
		button.qsTip = nil
		GameTooltip:Hide()
	end
end

local function hookHover(button)
	if button.qsHooked then return end
	button.qsHooked = true
	button:HookScript("OnEnter", onEnter)
	button:HookScript("OnLeave", onLeave)
end

---------------------------------------------------------------------------
-- Gossip window (C_GossipInfo quest lists)
---------------------------------------------------------------------------
local function gossipDisplay(info)
	if info.isIgnored then return IGNORED_QUEST_DISPLAY end
	if info.isTrivial then return TRIVIAL_QUEST_DISPLAY end
	return NORMAL_QUEST_DISPLAY
end

local function decorateGossip(button, info, available)
	if not (button and info and info.questID) then return end
	button.qsQuest, button.qsLevel = available and info.questID or nil, info.questLevel
	ns.NoteRepeat(info.questID, info.repeatable, info.frequency)
	hookHover(button)
	local text = ns.DecorateTitle(info.questID, info.title, info.questLevel, available)
	button:SetFormattedText(gossipDisplay(info), text)
	if button.Resize then button:Resize() end
end

-- Hooked on the mixins so every button made from them (including the ones the list measures
-- heights with) gets the longer text before its height is taken.
if GossipAvailableQuestButtonMixin then
	hooksecurefunc(GossipAvailableQuestButtonMixin, "Setup", function(self, info) decorateGossip(self, info, true) end)
end
if GossipActiveQuestButtonMixin then
	hooksecurefunc(GossipActiveQuestButtonMixin, "Setup", function(self, info) decorateGossip(self, info, false) end)
end

local function refreshGossip()
	if not (GossipFrame and GossipFrame:IsShown() and GossipFrame.GreetingPanel) then return end
	local box = GossipFrame.GreetingPanel.ScrollBox
	if not (box and box.ForEachFrame) then return end
	box:ForEachFrame(function(frame)
		local data = frame.GetElementData and frame:GetElementData()
		if data and data.info and data.buttonType == GOSSIP_BUTTON_TYPE_AVAILABLE_QUEST then
			decorateGossip(frame, data.info, true)
		elseif data and data.info and data.buttonType == GOSSIP_BUTTON_TYPE_ACTIVE_QUEST then
			decorateGossip(frame, data.info, false)
		end
	end)
end

---------------------------------------------------------------------------
-- Quest greeting window (QuestFrame list for NPCs without gossip)
---------------------------------------------------------------------------
local function refreshGreeting()
	if not (QuestFrameGreetingPanel and QuestFrameGreetingPanel:IsShown()) then return end
	local pool = QuestFrameGreetingPanel.titleButtonPool
	if not pool then return end
	for button in pool:EnumerateActive() do
		local index, questID, title, available = button:GetID(), nil, nil, button.isActive == 0
		if available then
			local _, frequency, isRepeatable, _, id = GetAvailableQuestInfo(index)
			questID = id
			ns.NoteRepeat(questID, isRepeatable, frequency)
			title = GetAvailableTitle(index)
		else
			questID = GetActiveQuestID(index)
			title = GetActiveTitle(index)
		end
		if questID and title then
			button.qsQuest, button.qsLevel = available and questID or nil, nil
			hookHover(button)
			button:SetText(ns.DecorateTitle(questID, title, nil, available))
			button:SetHeight(math.max(button:GetTextHeight() + 2, button.Icon and button.Icon:GetHeight() or 0))
		end
	end
end

---------------------------------------------------------------------------
-- Box beside the quest detail page
---------------------------------------------------------------------------
-- The game puts the quest giver's portrait to the right of the window; the box goes below it.
local function boxAnchor(window, x, y)
	local scene = QuestModelScene
	if scene and scene:IsShown() and scene:GetParent() == window then
		local text = scene.ModelTextFrame
		if text and text:IsShown() then return text, "BOTTOMLEFT", 0, -4 end
		return scene, "BOTTOMLEFT", 0, -4
	end
	return window, "TOPRIGHT", x, y
end

-- Invisible hover areas over the reward lines: the box itself is a tooltip and can't be hovered.
local function hotEnter(hot)
	if not hot.itemID then return end
	GameTooltip:SetOwner(hot, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(hot.itemID)
	GameTooltip:Show()
end

local function hotLeave(hot)
	if GameTooltip:GetOwner() == hot then GameTooltip:Hide() end
end

local function placeHotspots(box, lines)
	box.qsHot = box.qsHot or {}
	local used, name = 0, box:GetName()
	for i, l in ipairs(lines) do
		local fs = l[3] and name and _G[name .. "TextLeft" .. i]
		if fs then
			used = used + 1
			local hot = box.qsHot[used]
			if not hot then
				hot = CreateFrame("Button", nil, box)
				hot:EnableMouse(true)
				hot:SetScript("OnEnter", hotEnter)
				hot:SetScript("OnLeave", hotLeave)
				box.qsHot[used] = hot
			end
			hot.itemID = l[3]
			hot:ClearAllPoints()
			hot:SetPoint("TOP", fs, "TOP", 0, 1)
			hot:SetPoint("BOTTOM", fs, "BOTTOM", 0, -1)
			hot:SetPoint("LEFT", box, "LEFT", 6, 0)
			hot:SetPoint("RIGHT", box, "RIGHT", -6, 0)
			hot:Show()
		end
	end
	for i = used + 1, #box.qsHot do
		box.qsHot[i].itemID = nil
		box.qsHot[i]:Hide()
	end
end

local function placeBox(box, window, questID, x, y)
	box:SetOwner(window, "ANCHOR_NONE")
	box:SetFrameStrata("HIGH")
	box:ClearAllPoints()
	local anchor, point, ax, ay = boxAnchor(window, x, y)
	box:SetPoint("TOPLEFT", anchor, point, ax, ay)
	local lines = ns.Describe(questID)
	fillTooltip(box, lines)
	box:Show()
	placeHotspots(box, lines)
end

-- NPC quest window (before you accept)
local box
local function hideBox()
	if box then box:Hide() end
end

local function showBox()
	if not (db.box and QuestFrameDetailPanel and QuestFrameDetailPanel:IsShown()) then hideBox(); return end
	local questID = GetQuestID and GetQuestID()
	if not questID or questID == 0 then hideBox(); return end
	if not box then
		box = CreateFrame("GameTooltip", "QuestScoutBox", QuestFrame, "GameTooltipTemplate")
	end
	noteRepeatFromLog(questID)
	placeBox(box, QuestFrame, questID, 4, -30)
end

-- Quest log on the world map (quests you already have)
local logBox
local function hideLogBox()
	if logBox then logBox:Hide() end
end

local function showLogBox()
	local details = QuestMapFrame and QuestMapFrame.DetailsFrame
	if not (db.logBox and details and details:IsShown()) then hideLogBox(); return end
	local questID = details.questID
	if not questID or questID == 0 then hideLogBox(); return end
	local window = QuestMapFrame:GetParent() or WorldMapFrame
	if not logBox then
		logBox = CreateFrame("GameTooltip", "QuestScoutLogBox", window, "GameTooltipTemplate")
	end
	noteRepeatFromLog(questID)
	placeBox(logBox, window, questID, 4, -30)
end

---------------------------------------------------------------------------
-- Coin marker on the reward choice that sells for the most
---------------------------------------------------------------------------
-- Works on any reward area: the NPC quest window (offer and hand-in) and the quest log on the map.
-- Links are looked up the same way the game does when you shift-click a reward.
local function markRewardFrame(frame, inLog)
	if not frame then return end
	local buttons = frame.RewardButtons or {}
	for _, b in ipairs(buttons) do
		if b.qsCoin then b.qsCoin:Hide() end
	end
	if not db.sellMarker or not frame:IsShown() then return end
	local best, bestPrice, count, missing = nil, 0, 0, false
	for _, b in ipairs(buttons) do
		if b.type == "choice" and b.objectType == "item" and b:IsShown() then
			local link = inLog and GetQuestLogItemLink("choice", b:GetID()) or (not inLog and GetQuestItemLink("choice", b:GetID()))
			if link then
				count = count + 1
				local price = select(11, C_Item.GetItemInfo(link))
				if price == nil then
					missing = true
					local id = C_Item.GetItemInfoInstant(link)
					if id then requestItem(id) end
				elseif price > bestPrice then
					best, bestPrice = b, price
				end
			end
		end
	end
	if count < 2 or not best or missing then return end
	if not best.qsCoin then
		local t = best:CreateTexture(nil, "OVERLAY", nil, 7)
		t:SetSize(16, 16)
		t:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
		-- Top right of the icon: Pawn draws its upgrade arrow on the left.
		local icon = best.Icon or best.icon
		t:SetPoint("TOPRIGHT", icon or best, "TOPRIGHT", 4, 4)
		best.qsCoin = t
	end
	best.qsCoin:Show()
end

local function markBestSell()
	markRewardFrame(QuestInfoRewardsFrame, false)
end

local function markLogBestSell()
	markRewardFrame(MapQuestInfoRewardsFrame, true)
end

-- Adds a line to item tooltips over the marked choice.
local function onRewardTooltip(tip)
	if not db or not db.sellMarker then return end
	local owner = tip:GetOwner()
	if owner and owner.qsCoin and owner.qsCoin:IsShown() then
		tip:AddLine("Quest Scout: sells for the most of these choices", 1, 0.82, 0)
		tip:Show()
	end
end

---------------------------------------------------------------------------
-- Bag quests window (/qsc bags)
---------------------------------------------------------------------------
local FILTERS = {
	{ key = "all", label = "All" },
	{ key = "bag", label = "Bags" },
	{ key = "reagent bag", label = "Reagent" },
	{ key = "soul bag", label = "Soul" },
	{ key = "quiver", label = "Quivers" },
	{ key = "ammo pouch", label = "Ammo" },
}
local ROW_HEIGHT = 52
local CHANCE_COLOR = "|cffff8040"

local function placeText(area, x, y)
	local name = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
	name = name or ("Zone " .. area)
	if x and x > 0 then return ("%s %.1f, %.1f"):format(name, x, y) end
	return name
end

-- "Verna Furlbrow, Westfall 59.9, 19.4" (two zones for quest givers that move, like the Darkmoon Faire)
local function whereText(questID)
	local s = Chain.Starter(questID)
	if not s then return nil end
	if s[2] == "item" then return "the item " .. s[1] end
	local places = {}
	for i = 3, #s, 3 do places[#places + 1] = placeText(s[i], s[i + 1], s[i + 2]) end
	if #places == 0 then return s[1] end
	return s[1] .. ", " .. table.concat(places, " or ")
end

-- Where to go for a quest: its own giver, or the first quest of its chain.
-- Returns a short line for the list and a longer one for the hover tooltip.
function ns.BagStart(questID)
	local info = Chain.Info(questID)
	if info and info.isChain and info.index > 1 then
		local first = info.path[1]
		local s, from = Chain.Starter(first), whereText(first)
		local chain = "Chain step " .. info.index .. " of " .. info.total
		if s and s[2] == "item" then
			local long = s[1] == questName(first) and ("Start the chain with the item " .. s[1])
				or ("Start the chain with " .. questName(first) .. " from the item " .. s[1])
			return chain .. ", starts with the item " .. s[1], long
		end
		return chain .. (from and (", starts at " .. from) or ""),
			"Start the chain with " .. questName(first) .. (from and (" from " .. from) or "")
	end
	local from = whereText(questID)
	if from then return "From " .. from, "From " .. from end
end

local function questOrder(a, b)
	local da, dbn = C_QuestLog.IsQuestFlaggedCompleted(a), C_QuestLog.IsQuestFlaggedCompleted(b)
	if da ~= dbn then return not da end
	local la = Chain.RequiredLevel(a) or Chain.Level(a) or 0
	local lb = Chain.RequiredLevel(b) or Chain.Level(b) or 0
	if la ~= lb then return la < lb end
	return a < b
end

-- One row per bag-type reward this character can get by quest. Copies of a quest (same name and
-- giver, different ID) count once and are done if any copy is done. Not done first, then by level.
function ns.BagRows()
	local rows = {}
	for itemID, bag in pairs(ns.BAGS or {}) do
		local groups, keys = {}, {}
		for q, items in pairs(ns.BAG_QUESTS or {}) do
			for _, i in ipairs(items) do
				if i == itemID and Chain.Allowed(q) then
					local s = Chain.Starter(q)
					local key = (Chain.Name(q) or q) .. "|" .. (s and s[1] or "")
					if not groups[key] then groups[key] = {}; keys[#keys + 1] = key end
					table.insert(groups[key], q)
				end
			end
		end
		if #keys > 0 then
			local quests, done, level = {}, true, nil
			for _, key in ipairs(keys) do
				local g = groups[key]
				table.sort(g)
				local pick = g[1]
				for _, q in ipairs(g) do
					if C_QuestLog.IsQuestFlaggedCompleted(q) or C_QuestLog.IsOnQuest(q) then pick = q; break end
				end
				quests[#quests + 1] = pick
				if not C_QuestLog.IsQuestFlaggedCompleted(pick) then done = false end
				local l = Chain.RequiredLevel(pick) or Chain.Level(pick) or 0
				if not level or l < level then level = l end
			end
			table.sort(quests, questOrder)
			rows[#rows + 1] = { item = itemID, slots = bag[1], kind = bag[2], chance = bag[3],
				quests = quests, done = done, level = level }
		end
	end
	table.sort(rows, function(a, b)
		if a.done ~= b.done then return not a.done end
		if a.level ~= b.level then return a.level < b.level end
		if a.slots ~= b.slots then return a.slots > b.slots end
		return a.item < b.item
	end)
	return rows
end

-- What the character already carries, per kind: the slots a quest bag must beat to be an upgrade.
-- Bags: the smallest normal bag in the four bag slots (0 while a slot is empty).
-- Soul and reagent bags: the biggest one equipped. Quivers and ammo pouches share one number,
-- the biggest of either, since a hunter only uses one.
local BAG_KINDS = { [1] = { [0] = "bag", [1] = "soul bag", [11] = "reagent bag" },
	[11] = { [2] = "quiver", [3] = "ammo pouch" } }

local function bagSlotInfo(bag)
	local C = C_Container
	local slots = (C and C.GetContainerNumSlots and C.GetContainerNumSlots(bag))
		or (GetContainerNumSlots and GetContainerNumSlots(bag)) or 0
	local inv = C and C.ContainerIDToInventoryID and C.ContainerIDToInventoryID(bag)
	local itemID = inv and GetInventoryItemID and GetInventoryItemID("player", inv)
	if not itemID or slots == 0 then return nil, 0 end
	local getInfo = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	local _, _, _, _, _, classID, subID = getInfo(itemID)
	local kinds = BAG_KINDS[classID]
	return kinds and kinds[subID] or "other", slots
end

function ns.EquippedBags()
	local have = { bag = nil, ["soul bag"] = 0, ["reagent bag"] = 0, quiver = 0 }
	local bagSlots = NUM_BAG_SLOTS or 4
	local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or bagSlots
	for bag = 1, math.max(last, bagSlots) do
		local kind, slots = bagSlotInfo(bag)
		if kind == "bag" then
			if not have.bag or slots < have.bag then have.bag = slots end
		elseif kind == "ammo pouch" or kind == "quiver" then
			have.quiver = math.max(have.quiver, slots)
		elseif kind then
			if have[kind] then have[kind] = math.max(have[kind], slots) end
		elseif bag <= bagSlots then
			have.bag = 0 -- an empty bag slot: any bag is an upgrade
		end
	end
	have.bag = have.bag or 0
	have["ammo pouch"] = have.quiver
	return have
end

-- Rows for one filter tab ("all" or a kind), optionally without the done ones and,
-- given what the character carries (ns.EquippedBags), without the ones that are no bigger.
function ns.BagFilter(rows, kind, hideDone, have)
	local out = {}
	for _, r in ipairs(rows) do
		if (kind == "all" or r.kind == kind) and not (hideDone and r.done)
			and not (have and r.slots <= (have[r.kind] or 0)) then
			out[#out + 1] = r
		end
	end
	return out
end

local function trim(s) return (s:gsub("^%s+", "")) end

-- The lines of a row: name (with chance), slots, quest and status, where to go.
function ns.BagRowText(r)
	local name = C_Item.GetItemNameByID(r.item)
	if not name then requestItem(r.item) end
	local q = quality(r.item)
	local color = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
	local nameText = name or ("Item " .. r.item)
	if color and color.hex then nameText = color.hex .. nameText .. "|r" end
	if r.chance then nameText = nameText .. " " .. CHANCE_COLOR .. "(chance)|r" end
	local first = r.quests[1]
	local questText, questColor = stepLine(first)
	questText = trim(questText)
	if #r.quests > 1 then questText = questText .. " (+" .. (#r.quests - 1) .. " more)" end
	local where = ns.BagStart(first)
	return nameText, r.slots .. " slot " .. r.kind, questText, COLORS[questColor] or COLORS.normal, where
end

local bagsFrame

local function rowEnter(row)
	local r = row.data
	if not r then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetItemByID(r.item)
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Quest Scout", COLORS.title[1], COLORS.title[2], COLORS.title[3])
	if r.chance then
		local c = COLORS.warn
		GameTooltip:AddLine("Not a sure reward: " .. r.chance, c[1], c[2], c[3], true)
	end
	for _, q in ipairs(r.quests) do
		local text, color = stepLine(q)
		local c = COLORS[color] or COLORS.normal
		GameTooltip:AddLine(trim(text), c[1], c[2], c[3], true)
		local _, long = ns.BagStart(q)
		if long then
			local d = COLORS.dim
			GameTooltip:AddLine("   " .. long, d[1], d[2], d[3], true)
		end
	end
	GameTooltip:Show()
end

local function rowLeave(row)
	if GameTooltip:GetOwner() == row then GameTooltip:Hide() end
end

local function oneLine(fs, parent)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	fs:SetPoint("RIGHT", parent, "RIGHT", -6, 0)
end

local function makeRow(parent)
	local row = CreateFrame("Button", nil, parent)
	row:SetHeight(ROW_HEIGHT)
	row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(34, 34)
	row.icon:SetPoint("TOPLEFT", row, "TOPLEFT", 4, -8)
	row.slots = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	row.slots:SetPoint("TOPRIGHT", row, "TOPRIGHT", -6, -6)
	row.slots:SetJustifyH("RIGHT")
	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, 2)
	row.name:SetPoint("RIGHT", row.slots, "LEFT", -8, 0)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.quest = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.quest:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -4)
	oneLine(row.quest, row)
	row.where = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	row.where:SetPoint("TOPLEFT", row.quest, "BOTTOMLEFT", 0, -3)
	oneLine(row.where, row)
	row:SetScript("OnEnter", rowEnter)
	row:SetScript("OnLeave", rowLeave)
	return row
end

local function selectTab(f, index)
	if PanelTemplates_SetTab then
		PanelTemplates_SetTab(f, index)
	else
		for i, tab in ipairs(f.tabs) do
			if i == index then tab:LockHighlight() else tab:UnlockHighlight() end
		end
	end
end

local function renderBags()
	local f = bagsFrame
	if not (f and f:IsShown()) then return end
	local all = ns.BagRows()
	local hideDone = db.bagsHideDone
	f.hideDone:SetChecked(hideDone)
	f.upgrades:SetChecked(db.bagsUpgrades)
	local have = db.bagsUpgrades and ns.EquippedBags() or nil

	-- Tabs: only kinds this character can get, each with how many it lists.
	local prev, selected
	for i, filter in ipairs(FILTERS) do
		local tab = f.tabs[i]
		if #ns.BagFilter(all, filter.key, false) > 0 then
			tab:SetText(filter.label .. " (" .. #ns.BagFilter(all, filter.key, hideDone, have) .. ")")
			if PanelTemplates_TabResize then PanelTemplates_TabResize(tab, 0) end
			tab:ClearAllPoints()
			if prev then
				tab:SetPoint("TOPLEFT", prev, "TOPRIGHT", 4, 0)
			else
				tab:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 10, 2)
			end
			tab:Show()
			prev = tab
			if filter.key == db.bagsKind then selected = i end
		else
			tab:Hide()
		end
	end
	if not selected then selected, db.bagsKind = 1, "all" end
	selectTab(f, selected)

	local rows = ns.BagFilter(all, db.bagsKind, hideDone, have)
	local content, width = f.content, f.content:GetWidth()
	for i, r in ipairs(rows) do
		local row = f.rows[i] or makeRow(content)
		f.rows[i] = row
		row.data = r
		local name, slots, quest, questColor, where = ns.BagRowText(r)
		row.icon:SetTexture(C_Item.GetItemIconByID(r.item) or 134400)
		row.name:SetText(name)
		row.slots:SetText(slots)
		row.quest:SetText(quest)
		row.quest:SetTextColor(questColor[1], questColor[2], questColor[3])
		row.where:SetText(where or "")
		row:SetAlpha(r.done and 0.6 or 1)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
		row:SetWidth(width)
		row:Show()
	end
	for i = #rows + 1, #f.rows do
		f.rows[i].data = nil
		f.rows[i]:Hide()
	end
	f.shownRows = #rows

	if #all == 0 then
		f.empty:SetText("No quests for this character reward a bag, quiver or ammo pouch.")
	elseif #rows == 0 and have and #ns.BagFilter(all, db.bagsKind, hideDone) > 0 then
		f.empty:SetText("Your bags are already this big. Untick Upgrades only to see the rest.")
	elseif #rows == 0 then
		f.empty:SetText("You have done all of these. Untick Hide done to see them.")
	else
		f.empty:SetText("")
	end
	content:SetHeight(math.max(#rows * ROW_HEIGHT, 1))
end

function ns.ToggleBags()
	if not bagsFrame then
		local f = CreateFrame("Frame", "QuestScoutBags", UIParent, "BasicFrameTemplateWithInset")
		f:SetSize(500, 520)
		f:SetPoint("CENTER")
		f:SetFrameStrata("DIALOG")
		f:SetMovable(true)
		f:SetClampedToScreen(true)
		f:EnableMouse(true)
		f:RegisterForDrag("LeftButton")
		f:SetScript("OnDragStart", f.StartMoving)
		f:SetScript("OnDragStop", f.StopMovingOrSizing)
		local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		if not f.TitleText then title:SetPoint("TOP", f, "TOP", 0, -5) end
		title:SetText("Quest Scout: bag quests")

		local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
		scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -30)
		scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -32, 40)
		local content = CreateFrame("Frame", nil, scroll)
		content:SetSize(452, 1)
		scroll:SetScrollChild(content)
		f.content, f.rows = content, {}
		f.empty = content:CreateFontString(nil, "OVERLAY", "GameFontDisable")
		f.empty:SetPoint("TOP", content, "TOP", 0, -20)

		-- Bottom bar: Hide done and Upgrades only inside the window, kind tabs hanging below it.
		local function checkBox(text, key, x, tip)
			local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
			cb:SetSize(24, 24)
			cb:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, 9)
			local label = cb.Text or cb.text
			if not label then
				label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
				label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
			end
			label:SetText(text)
			cb:SetScript("OnClick", function(self)
				db[key] = self:GetChecked() and true or false
				renderBags()
			end)
			cb:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:AddLine(text, 1, 1, 1)
				GameTooltip:AddLine(tip, nil, nil, nil, true)
				GameTooltip:Show()
			end)
			cb:SetScript("OnLeave", rowLeave)
			return cb
		end
		f.hideDone = checkBox("Hide done", "bagsHideDone", 12,
			"Leave out bags from quests you have already done.")
		f.upgrades = checkBox("Upgrades only", "bagsUpgrades", 130,
			"Leave out bags that are no bigger than your smallest equipped bag, or your quiver, ammo pouch, soul bag or reagent bag.")

		local useTabs = PanelTemplates_SetTab ~= nil
		f.tabs = {}
		for i, filter in ipairs(FILTERS) do
			local tab = CreateFrame("Button", "QuestScoutBagsTab" .. i, f,
				useTabs and "PanelTabButtonTemplate" or "UIPanelButtonTemplate")
			tab:SetID(i)
			if not useTabs then tab:SetSize(76, 22) end
			tab:SetScript("OnClick", function()
				db.bagsKind = filter.key
				renderBags()
			end)
			f.tabs[i] = tab
		end
		if PanelTemplates_SetNumTabs then PanelTemplates_SetNumTabs(f, #FILTERS) end

		f:HookScript("OnShow", renderBags)
		if UISpecialFrames then table.insert(UISpecialFrames, "QuestScoutBags") end -- Escape closes it
		f:Hide()
		bagsFrame = f
	end
	if bagsFrame:IsShown() then bagsFrame:Hide() else bagsFrame:Show() end
end

---------------------------------------------------------------------------
-- Refresh, settings, events
---------------------------------------------------------------------------
Refresh = function()
	refreshGossip()
	refreshGreeting()
	if box and box:IsShown() then showBox() end
	if logBox and logBox:IsShown() then showLogBox() end
	markBestSell()
	markLogBestSell()
	renderBags()
end

local function updateGame()
	local g = ns.Game
	g.raceID = select(3, UnitRace("player"))
	g.classID = select(3, UnitClass("player"))
	g.level = UnitLevel("player")
	Chain.Reset()
end

local function registerSettings()
	if not (Settings and Settings.RegisterVerticalLayoutCategory) then return end
	local category = Settings.RegisterVerticalLayoutCategory("Quest Scout")
	local function addBox(key, name, tip)
		local setting = Settings.RegisterAddOnSetting(category, "QuestScout_" .. key, key, db, "boolean", name, DEFAULTS[key])
		Settings.CreateCheckbox(category, setting, tip)
	end
	addBox("list", "Level and tags in quest lists", "Shows [level] before each quest and short tags like (chain 2/5, breadcrumb, leads to dungeon, rare reward) in the quest giver's list.")
	addBox("hover", "Details when hovering a quest", "Hover a quest in the quest giver's list to see its chain, dungeon and final reward.")
	addBox("box", "Details beside the quest text", "Shows the chain, dungeon and final reward next to the quest window when you read a quest.")
	addBox("logBox", "Details beside your quest log", "Shows the same details next to the map when you open a quest in your quest log.")
	addBox("sellMarker", "Mark the reward that sells for the most", "Puts a gold coin on the reward choice with the highest sell price, in the quest window and in your quest log.")
	Settings.RegisterAddOnCategory(category)
	ns.category = category
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, arg1, arg2)
	if event == "ADDON_LOADED" and arg1 == ADDON then
		QuestScoutDB = QuestScoutDB or {}
		db = QuestScoutDB
		for k, v in pairs(DEFAULTS) do if db[k] == nil then db[k] = v end end
		db.quality = db.quality or {}
		db.repeatable = db.repeatable or {}
		updateGame()
		registerSettings()

		if QuestFrameGreetingPanel then
			QuestFrameGreetingPanel:HookScript("OnShow", refreshGreeting)
		end
		if QuestFrameGreetingPanel_OnShow then hooksecurefunc("QuestFrameGreetingPanel_OnShow", refreshGreeting) end
		if GossipFrame and GossipFrame.Update then hooksecurefunc(GossipFrame, "Update", refreshGossip) end
		if QuestFrameDetailPanel then
			QuestFrameDetailPanel:HookScript("OnShow", function() C_Timer.After(0, function() showBox(); markBestSell() end) end)
			QuestFrameDetailPanel:HookScript("OnHide", hideBox)
		end
		if QuestMapFrame_ShowQuestDetails then
			hooksecurefunc("QuestMapFrame_ShowQuestDetails", function() C_Timer.After(0, function() showLogBox(); markLogBestSell() end) end)
		end
		if QuestMapFrame and QuestMapFrame.DetailsFrame then
			QuestMapFrame.DetailsFrame:HookScript("OnHide", hideLogBox)
		end
		if QuestFrameRewardPanel then
			QuestFrameRewardPanel:HookScript("OnShow", function() C_Timer.After(0, markBestSell) end)
		end
		if TooltipDataProcessor and Enum.TooltipDataType then
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onRewardTooltip)
		end
		for _, e in ipairs({ "PLAYER_LEVEL_UP", "ITEM_DATA_LOAD_RESULT", "QUEST_COMPLETE", "QUEST_TURNED_IN", "PLAYER_LOGIN",
			"BAG_CONTAINER_UPDATE", "BAG_UPDATE_DELAYED" }) do
			pcall(self.RegisterEvent, self, e)
		end
	elseif event == "PLAYER_LOGIN" then
		updateGame()
	elseif event == "PLAYER_LEVEL_UP" then
		updateGame()
		ns.Game.level = arg1 or ns.Game.level
		queueRefresh()
	elseif event == "ITEM_DATA_LOAD_RESULT" then
		if pending[arg1] then
			pending[arg1] = nil
			queueRefresh()
		end
	elseif event == "QUEST_COMPLETE" then
		C_Timer.After(0, markBestSell)
	elseif event == "QUEST_TURNED_IN" then
		Chain.Reset()
		queueRefresh()
	elseif event == "BAG_CONTAINER_UPDATE" or event == "BAG_UPDATE_DELAYED" then
		renderBags() -- a bag swapped in or out changes what counts as an upgrade (only while open)
	end
end)

SLASH_QUESTSCOUT1 = "/questscout"
SLASH_QUESTSCOUT2 = "/qsc"
SlashCmdList.QUESTSCOUT = function(msg)
	if (msg or ""):lower():match("^%s*bags?%s*$") then
		ns.ToggleBags()
		return
	end
	if ns.category and Settings.OpenToCategory then
		Settings.OpenToCategory(ns.category:GetID())
	end
	print("|cffffd100Quest Scout:|r type /qsc bags for quests that reward bags, quivers and ammo pouches.")
end
