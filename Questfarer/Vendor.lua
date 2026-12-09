-- Sells grays and repairs at vendors (Shift skips), warns when bags or quest log are nearly full,
-- and marks the items your quests still need.

local _, ns = ...
local QF = ns.QF

local V = {}
QF.Vendor = V

local BAG_WARN = 2      -- free slots left
local LOG_WARN = 1      -- free quest log slots left
local SELL_DELAY = 0.2  -- seconds, so the server keeps up
local QUEST_ITEM_CLASS = 12

local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local getItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount

-- Items the route still needs: item objectives in the quest log, and what the guide's next steps collect

local NEED_CACHE = 1 -- seconds
local needs, needsAt = nil, -10

local function objectiveItem(o)
    if o.type ~= "item" or not o.text then return nil end
    return o.text:match("^(.-):%s*%d+%s*/%s*%d+$") or o.text:match("^%d+%s*/%s*%d+%s+(.+)$")
end

function V:Needs()
    if needs and GetTime() - needsAt < NEED_CACHE then return needs end
    needs, needsAt = { ids = {}, names = {} }, GetTime()
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and C_QuestLog.GetQuestObjectives then
            for _, o in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
                local name = objectiveItem(o)
                if name and not needs.names[name] then
                    needs.names[name] = { quest = info.title, count = o.numRequired }
                end
            end
        end
    end
    local steps = QF.steps or {}
    for i = (QF.char and QF.char.step) or 1, #steps do
        local s = steps[i]
        for _, id in ipairs(s.need or {}) do
            needs.ids[id] = needs.ids[id] or { quest = s.title }
        end
    end
    return needs
end

-- nil, or { quest = title or nil, count = n or nil }
function V:NeededFor(id)
    if not id then return nil end
    local n = self:Needs()
    local name = getItemInfo(id)
    return (name and n.names[name]) or n.ids[id]
end

local function needText(need)
    local count = need.count and need.count > 1 and (need.count .. " ") or ""
    return "Questfarer: " .. count .. "needed for " .. (need.quest or "your guide")
end

local function addNeedLine(tip, id)
    if tip ~= GameTooltip and tip ~= ItemRefTooltip then return end
    local need = V:NeededFor(id)
    if need then
        local c = QF.W.colors.accent
        tip:AddLine(needText(need), c[1], c[2], c[3])
    end
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip, data)
        addNeedLine(tip, data and data.id)
    end)
else
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
        tip:HookScript("OnTooltipSetItem", function(self)
            local _, link = self:GetItem()
            addNeedLine(self, link and tonumber(link:match("item:(%d+)")))
        end)
    end
end

local function junkInBags()
    local list, total = {}, 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.quality == 0 and not info.hasNoValue and not info.isLocked then
                local price = select(11, getItemInfo(info.itemID))
                local classID = select(12, getItemInfo(info.itemID))
                if price and price > 0 and classID ~= QUEST_ITEM_CLASS and not V:NeededFor(info.itemID) then
                    table.insert(list, { bag = bag, slot = slot, id = info.itemID })
                    total = total + price * (info.stackCount or 1)
                end
            end
        end
    end
    return list, total
end

-- onDone runs after the last sale so repairs can use the money
function V:SellJunk(onDone)
    local list, total = junkInBags()
    if #list == 0 then
        onDone()
        return
    end
    self.selling = true
    local i = 0
    local function nextSale()
        if not self.selling or not (MerchantFrame and MerchantFrame:IsShown()) then return end
        i = i + 1
        local item = list[i]
        if not item then
            self.selling = false
            QF:Print(("Sold %d gray item%s for %s."):format(#list, #list == 1 and "" or "s", QF:FormatMoney(total)))
            C_Timer.After(0.5, onDone) -- the money arrives a moment after the last sale
            return
        end
        local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
        if info and info.itemID == item.id then C_Container.UseContainerItem(item.bag, item.slot) end
        C_Timer.After(SELL_DELAY, nextSale)
    end
    nextSale()
end

function V:Repair()
    if not (CanMerchantRepair and CanMerchantRepair()) then return end
    local cost, canRepair = GetRepairAllCost()
    if not canRepair or not cost or cost <= 0 then return end
    if GetMoney() < cost then
        QF:Print(("Repairs cost %s, and you don't have that much."):format(QF:FormatMoney(cost)))
        return
    end
    RepairAllItems()
    QF:Print("Repaired everything for " .. QF:FormatMoney(cost) .. ".")
end

QF:On("MERCHANT_SHOW", function(self)
    if IsShiftKeyDown() then return end
    local function repair()
        if self.db.autoRepair and MerchantFrame and MerchantFrame:IsShown() then V:Repair() end
    end
    if self.db.autoSell then V:SellJunk(repair) else repair() end
end)

QF:On("MERCHANT_CLOSED", function()
    V.selling = false
    StaticPopup_Hide("QUESTFARER_SOLD")
end)

-- A sale can't be stopped, but it can be undone: a sold item the route needs offers a buyback

StaticPopupDialogs.QUESTFARER_SOLD = {
    text = "You sold %s, which you need for %s.\n\nBuy it back?",
    button1 = "Buy back",
    button2 = "Keep it sold",
    OnAccept = function(_, link)
        if not (MerchantFrame and MerchantFrame:IsShown()) then return end
        for i = GetNumBuybackItems(), 1, -1 do
            if GetBuybackItemLink(i) == link then
                BuybackItem(i)
                return
            end
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
}

local seenCount, seenLink = 0, nil

local function lastBuyback()
    local n = GetNumBuybackItems and GetNumBuybackItems() or 0
    return n, n > 0 and GetBuybackItemLink(n) or nil
end

QF:On("MERCHANT_SHOW", function() seenCount, seenLink = lastBuyback() end)

QF:On("MERCHANT_UPDATE", function()
    local n, link = lastBuyback()
    -- a new sale adds to the end; a buyback only shortens the list
    local sold = link and (n > seenCount or (n == seenCount and link ~= seenLink))
    seenCount, seenLink = n, link
    if not sold then return end
    local id = tonumber(link:match("item:(%d+)"))
    local need = V:NeededFor(id)
    if not need then return end
    C_Timer.After(0.3, function()
        if need.count and getItemCount(id) >= need.count then return end -- only extras were sold
        if MerchantFrame and MerchantFrame:IsShown() then
            StaticPopup_Show("QUESTFARER_SOLD", link, need.quest or "your guide", link)
        end
    end)
end)

local function freeBagSlots()
    local free = 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local n, family = C_Container.GetContainerNumFreeSlots(bag)
        if family == 0 then free = free + (n or 0) end
    end
    return free
end

local function questLogCount()
    local n = 0
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and not info.isHidden then n = n + 1 end
    end
    local max = (C_QuestLog.GetMaxNumQuestsCanAccept and C_QuestLog.GetMaxNumQuestsCanAccept()) or MAX_QUESTLOG_QUESTS or 20
    return n, max
end

function V:Check()
    self.bagsFree = freeBagSlots()
    self.logCount, self.logMax = questLogCount()
    QF:RequestUpdate()
end

local function bagsFull() return V.bagsFree and V.bagsFree <= BAG_WARN end
local function logFull() return V.logCount and V.logMax - V.logCount <= LOG_WARN end

QF:AddBar({
    icon = "Interface\\Icons\\INV_Misc_Bag_08",
    color = { 0.72, 0.36, 0.16 },
    text = function()
        if not QF.db.fullWarning then return nil end
        local parts = {}
        if bagsFull() then
            table.insert(parts, V.bagsFree == 0 and "Your bags are full" or ("Bags: " .. V.bagsFree .. " free"))
        end
        if logFull() then table.insert(parts, ("Quest log: %d/%d"):format(V.logCount, V.logMax)) end
        return #parts > 0 and ("|cffffffff" .. table.concat(parts, "   ") .. "|r") or nil
    end,
    onClick = function()
        if logFull() and not bagsFull() then
            if QF.Cleanup:Count() > 0 then QF.Cleanup:Open() else ToggleQuestLog() end
        else
            ToggleAllBags()
        end
    end,
    tooltip = function(tip)
        tip:AddLine("Running out of room", 1, 1, 1)
        if bagsFull() then tip:AddLine("Sell or destroy something so you can loot quest items.", 0.85, 0.85, 0.87, true) end
        if logFull() then
            tip:AddLine("A full quest log stops the guide from accepting quests.", 0.85, 0.85, 0.87, true)
            local n = QF.Cleanup:Count()
            if n > 0 and not bagsFull() then
                tip:AddLine(("Click: clean up %d quest%s your route no longer uses."):format(n, n == 1 and "" or "s"), 0.6, 0.8, 1, true)
            end
        end
    end,
})

QF:On("PLAYER_LOGIN", function() C_Timer.After(2, function() V:Check() end) end)
QF:On("BAG_UPDATE_DELAYED", function() V:Check() end)
QF:On("QUEST_LOG_UPDATE", function()
    if V.checkQueued then return end
    V.checkQueued = true
    C_Timer.After(1, function()
        V.checkQueued = false
        V:Check()
    end)
end)
