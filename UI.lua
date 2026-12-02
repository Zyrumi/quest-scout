-- Quest Scout: shows quest level, chain role, dungeon lead and final reward in the quest giver windows.
local ADDON, ns = ...
local Chain = ns.Chain

local DEFAULTS = { list = true, hover = true, box = true, logBox = true, sellMarker = true }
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

---------------------------------------------------------------------------
-- Short tags for the quest lists
---------------------------------------------------------------------------
local function levelText(level)
	if level and level > 0 then return "[" .. level .. "] " end
	return ""
end

local function listTags(info)
	local parts = {}
	if info.breadcrumbFor then parts[#parts + 1] = "breadcrumb" end
	if info.isChain then
		parts[#parts + 1] = "chain " .. info.index .. "/" .. info.total
	elseif not info.breadcrumbFor then
		parts[#parts + 1] = "standalone"
	end
	if info.instance then
		local _, raid = Chain.InstanceName(info.instance)
		parts[#parts + 1] = raid and "raid" or "dungeon"
	elseif info.leadsTo then
		local _, raid = Chain.InstanceName(info.leadsTo.instance)
		parts[#parts + 1] = raid and "leads to raid" or "leads to dungeon"
	end
	local word = rewardWord(info.finalRewards or Chain.Rewards(info.id))
	if word then parts[#parts + 1] = word end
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
	if q and q >= 3 then text = text .. (q >= 4 and " (epic)" or " (rare)") end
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
	if info.required then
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
	if info.repeatable then add("Repeatable", "dim") end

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
			questID = select(5, GetAvailableQuestInfo(index))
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
-- Refresh, settings, events
---------------------------------------------------------------------------
Refresh = function()
	refreshGossip()
	refreshGreeting()
	if box and box:IsShown() then showBox() end
	if logBox and logBox:IsShown() then showLogBox() end
	markBestSell()
	markLogBestSell()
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
		for _, e in ipairs({ "PLAYER_LEVEL_UP", "ITEM_DATA_LOAD_RESULT", "QUEST_COMPLETE", "QUEST_TURNED_IN", "PLAYER_LOGIN" }) do
			pcall(self.RegisterEvent, self, e)
		end
	elseif event == "PLAYER_LOGIN" then
		updateGame()
	elseif event == "PLAYER_LEVEL_UP" then
		updateGame()
		ns.Game.level = arg1 or ns.Game.level
	elseif event == "ITEM_DATA_LOAD_RESULT" then
		if pending[arg1] then
			pending[arg1] = nil
			queueRefresh()
		end
	elseif event == "QUEST_COMPLETE" then
		C_Timer.After(0, markBestSell)
	elseif event == "QUEST_TURNED_IN" then
		Chain.Reset()
	end
end)

SLASH_QUESTSCOUT1 = "/questscout"
SLASH_QUESTSCOUT2 = "/qsc"
SlashCmdList.QUESTSCOUT = function()
	if ns.category and Settings.OpenToCategory then
		Settings.OpenToCategory(ns.category:GetID())
	end
end
