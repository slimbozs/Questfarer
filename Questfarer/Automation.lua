-- Questfarer - Automation, guide quests only, Shift pauses it

local _, ns = ...
local QF = ns.QF

local TAXI_ICON, TRAINER_ICON = 132057, 132058
local GUARD_MENU = 4 -- more options than a trainer or flight master has

-- quests whose event only starts when you click Accept yourself
local MANUAL_ACCEPT = {
    [1447] = true, -- The Missing Diplomat: Dashel Stonefist's fight
}

local function paused()
    return IsShiftKeyDown()
end

-- A short record of NPC windows, kept in the saved variables so an NPC that stops answering can be looked into
-- after the /reload that frees it
local TRACE_MAX = 40

local function npcName(unit)
    local name = UnitName(unit or "npc")
    if name == nil or (issecretvalue and issecretvalue(name)) then return "-" end
    return name
end

local function trace(what)
    local db = QF.db
    if not db then return end
    db.dialogTrace = db.dialogTrace or {}
    local t = db.dialogTrace
    table.insert(t, ("%s %.2f %s [%s]%s"):format(date("%H:%M:%S"), GetTime(), what, npcName(),
        IsShiftKeyDown() and " shift" or ""))
    while #t > TRACE_MAX do table.remove(t, 1) end
end

for _, event in ipairs({ "GOSSIP_SHOW", "GOSSIP_CLOSED", "QUEST_GREETING", "QUEST_PROGRESS", "QUEST_FINISHED" }) do
    QF:On(event, function() trace(event) end)
end
QF:On("QUEST_DETAIL", function() trace("QUEST_DETAIL " .. tostring(GetQuestID())) end)
QF:On("QUEST_COMPLETE", function()
    trace(("QUEST_COMPLETE %s choices=%d"):format(tostring(GetQuestID()), GetNumQuestChoices() or 0))
end)
QF:On("QUEST_ACCEPTED", function(_, _, id) trace("QUEST_ACCEPTED " .. tostring(id)) end)
QF:On("QUEST_TURNED_IN", function(_, _, id) trace("QUEST_TURNED_IN " .. tostring(id)) end)
QF:On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, _, kind) trace("interaction show " .. tostring(kind)) end)
QF:On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, _, kind) trace("interaction hide " .. tostring(kind)) end)
-- clicking an NPC targets it, so a click that opens nothing still shows up
QF:On("PLAYER_TARGET_CHANGED", function()
    if UnitExists("target") and not UnitIsPlayer("target") and not UnitCanAttack("player", "target") then
        trace("target " .. npcName("target"))
    end
end)

local function frameState(f)
    if not f then return "none" end
    return ("%s,%s,%.2f"):format(f:IsShown() and "shown" or "hidden", f:IsVisible() and "visible" or "unseen",
        f.GetEffectiveAlpha and f:GetEffectiveAlpha() or 1)
end

local function interacting(kind)
    local pim, types = C_PlayerInteractionManager, Enum and Enum.PlayerInteractionType
    if not (pim and pim.IsInteractingWithNpcOfType and types and types[kind]) then return "?" end
    return tostring(pim.IsInteractingWithNpcOfType(types[kind]))
end

-- /qf unstick: closes whatever NPC window the game still thinks is open, which /reload otherwise does
function QF:Unstick()
    trace(("state npc=%s exists=%s quest=%s gossip=%s questID=%s talking gossip=%s quest=%s"):format(
        npcName(), tostring(UnitExists("npc")), frameState(QuestFrame), frameState(GossipFrame),
        tostring(GetQuestID and GetQuestID()), interacting("Gossip"), interacting("QuestGiver")))
    local copy = {}
    for i, line in ipairs(self.db.dialogTrace or {}) do copy[i] = line end
    self.db.stuckReports = self.db.stuckReports or {}
    table.insert(self.db.stuckReports, { when = date("%Y-%m-%d %H:%M:%S"), lines = copy })
    while #self.db.stuckReports > 5 do table.remove(self.db.stuckReports, 1) end
    CloseQuest()
    if C_GossipInfo and C_GossipInfo.CloseGossip then C_GossipInfo.CloseGossip() elseif CloseGossip then CloseGossip() end
    self:Print("Closed the NPC window the game still had open. Talk to the NPC again. If this keeps happening, "
        .. "please report it: what happened is saved at your next /reload.")
end

-- Gossip

local function selectGossipOptionByIcon(icon, pattern)
    if not (C_GossipInfo and C_GossipInfo.GetOptions) then return false end
    local options = C_GossipInfo.GetOptions() or {}
    for i, opt in ipairs(options) do
        local name = (opt.name or ""):lower()
        if opt.icon == icon or (pattern and name:find(pattern)) then
            trace("picks option " .. tostring(opt.gossipOptionID or opt.orderIndex))
            if opt.gossipOptionID then
                C_GossipInfo.SelectOption(opt.gossipOptionID, "", true)
            elseif opt.orderIndex and C_GossipInfo.SelectOptionByIndex then
                C_GossipInfo.SelectOptionByIndex(opt.orderIndex, "", true)
            else
                return false
            end
            return true
        end
    end
    return false
end

-- A quest the guide sends you for that its giver doesn't offer is passed over, so the guide doesn't wait for it

local function listed(step, offered)
    local title = step.qtitle or step.title
    for _, q in ipairs(offered) do
        if step.qid and q.id == step.qid then return true end
        -- some windows give no quest ID
        if title and q.title == title and (step.qtitle or not q.id or q.id == 0) then return true end
    end
    return false
end

-- offered: { { id, title }... } from the giver's window, empty when it went straight to its goods
function QF:CheckOffered(offered)
    local step = self:CurrentStep()
    if not (step and step.type == "accept" and step.npc) then return end
    local npc = UnitName("npc")
    if (issecretvalue and issecretvalue(npc)) or npc ~= step.npc then return end
    local key = step.qid or step.qtitle
    if not key or listed(step, offered) then return end
    if self:IsTurnedIn(step.qid, step.qtitle) or self:FindInLog(step.qid, step.qtitle) then return end
    -- shown a moment ago, or it can't be offered yet
    if step.qid and self.offeredQuest == step.qid then return end
    if step.optional and not step.elite then return end -- something has to happen first, like Thorsen's ambush
    if #self:MissingQuestsFor(step) > 0 then return end
    self.char.unoffered = self.char.unoffered or {}
    self.char.unoffered[key] = true
    self:Print(("%s doesn't offer \"%s\" to you, most likely you've done it or what it leads to. Skipping it.")
        :format(npc, self:QuestTitle(step.qid, step.qtitle)))
    self:RequestUpdate()
end

-- offered after all: go back to it if the guide went past
function QF:Offered(id)
    local unoffered = self.char.unoffered
    self.offeredQuest = id
    if not (unoffered and unoffered[id]) then return end
    unoffered[id] = nil
    for i = 1, math.min(self.char.step - 1, #self.steps) do
        local s = self.steps[i]
        if s.type == "accept" and s.qid == id and not s.manualDone then
            self.char.step = i
            break
        end
    end
    self:RequestUpdate()
end

-- older versions also passed over quests that couldn't be offered yet
function QF:DropUnoffered()
    local unoffered, keep = self.char.unoffered, {}
    if not unoffered then return end
    self.char.unoffered = nil -- so they don't count as done below
    for key in pairs(unoffered) do
        local step = self.acceptStep[key]
        local early = step and step.optional and not step.elite
        if not step or (not early and not self:FindInLog(key) and #self:MissingQuestsFor(step) == 0) then
            keep[key] = true
        end
    end
    self.char.unoffered = keep
end

QF:On("PLAYER_LOGIN", function(self)
    C_Timer.After(2, function() self:DropUnoffered() end)
end)

QF:On("QUEST_ACCEPTED", function(self, _, questID)
    if questID then self:Offered(questID) end
end)

local function gossipOffered()
    local offered = {}
    for _, q in ipairs(C_GossipInfo.GetAvailableQuests and C_GossipInfo.GetAvailableQuests() or {}) do
        table.insert(offered, { id = q.questID, title = q.title })
    end
    return offered
end

local function greetingOffered()
    local offered = {}
    for i = 1, GetNumAvailableQuests() do
        local id = GetAvailableQuestInfo and select(5, GetAvailableQuestInfo(i))
        table.insert(offered, { id = id, title = GetAvailableTitle(i) })
    end
    return offered
end

-- A giver with more than one quest shows a list first. Picking from it inside the show event could leave
-- the window half closed and the NPC deaf until /reload, so the pick waits a moment and reads the list again.
local PICK_DELAY = 0.15
local pickToken = 0
local picked = {} -- quest key -> GetTime() of the last pick, so one window never picks the same quest twice

local function pickLater(fn)
    pickToken = pickToken + 1
    local token = pickToken
    C_Timer.After(PICK_DELAY, function()
        if token == pickToken then fn() end
    end)
end

local function cancelPick()
    pickToken = pickToken + 1
end

local function fresh(id, title)
    local key = (id and id ~= 0) and id or title
    if not key then return true end
    local t = picked[key]
    if t and GetTime() - t < 3 then return false end
    picked[key] = GetTime()
    return true
end

local function gossipPick(self)
    if self.db.autoTurnin and C_GossipInfo.GetActiveQuests then
        for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
            if q.isComplete and self:WantsTurnin(q.questID, q.title) and fresh(q.questID, q.title) then
                self:Debug("Gossip: turning in", q.questID, q.title)
                trace("picks turn-in " .. tostring(q.questID))
                C_GossipInfo.SelectActiveQuest(q.questID)
                return
            end
        end
    end

    if self.db.autoAccept and C_GossipInfo.GetAvailableQuests then
        for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
            if self:WantsAccept(q.questID, q.title) and fresh(q.questID, q.title) then
                self:Debug("Gossip: accepting", q.questID, q.title)
                trace("picks quest " .. tostring(q.questID))
                C_GossipInfo.SelectAvailableQuest(q.questID)
                return
            end
        end
    end

    if not self.db.autoGossip then return end
    local step = self:CurrentStep()
    if not step then return end
    -- a city guard's directions ("Class Trainer", "Flight Master") are a long list: only the step's own NPC
    -- or a short trainer or flight master menu is picked from
    local options = C_GossipInfo.GetOptions and C_GossipInfo.GetOptions() or {}
    if not (step.npc and UnitName("npc") == step.npc) and #options > GUARD_MENU then return end
    if step.type == "fly" or step.type == "getfp" then
        selectGossipOptionByIcon(TAXI_ICON, "fly")
    elseif step.type == "train" then
        selectGossipOptionByIcon(TRAINER_ICON, "train")
    end
end

QF:On("GOSSIP_SHOW", function(self)
    self.talkedTo = UnitGUID("npc")
    self:CheckOffered(gossipOffered())
    if paused() then return end
    pickLater(function() gossipPick(self) end)
end)

-- Quest greeting (older NPC window with a quest list)

local function greetingPick(self)
    if self.db.autoTurnin then
        for i = 1, GetNumActiveQuests() do
            local title, isComplete = GetActiveTitle(i)
            local id = GetActiveQuestID and GetActiveQuestID(i)
            if isComplete and self:WantsTurnin(id, title) and fresh(id, title) then
                trace("picks turn-in " .. tostring(id or title))
                SelectActiveQuest(i)
                return
            end
        end
    end
    if self.db.autoAccept then
        for i = 1, GetNumAvailableQuests() do
            local title = GetAvailableTitle(i)
            local id
            if GetAvailableQuestInfo then
                id = select(5, GetAvailableQuestInfo(i))
            end
            if self:WantsAccept(id, title) and fresh(id, title) then
                trace("picks quest " .. tostring(id or title))
                SelectAvailableQuest(i)
                return
            end
        end
    end
end

QF:On("QUEST_GREETING", function(self)
    self.talkedTo = UnitGUID("npc")
    self:CheckOffered(greetingOffered())
    if paused() then return end
    pickLater(function() greetingPick(self) end)
end)

-- the window closed before the pick: nothing to pick from
QF:On("GOSSIP_CLOSED", function() cancelPick() end)
QF:On("QUEST_FINISHED", function() cancelPick() end)

-- Quest window

QF:On("QUEST_DETAIL", function(self)
    local id, title = GetQuestID(), GetTitleText()
    if id then self:Offered(id) end
    if self.db.debug then
        local map = C_Map.GetBestMapForUnit("player")
        local pos = map and C_Map.GetPlayerMapPosition(map, "player")
        local x, y = 0, 0
        if pos then x, y = pos:GetXY() end
        self:Print(("[debug] Quest %s \"%s\" from %s  map=%s x=%.1f y=%.1f"):format(
            tostring(id), tostring(title), tostring(UnitName("npc")), tostring(map), x * 100, y * 100))
    end
    if paused() or not self.db.autoAccept or MANUAL_ACCEPT[id] then return end
    if self:WantsAccept(id, title) then
        trace("AcceptQuest")
        AcceptQuest()
    end
end)

QF:On("QUEST_ACCEPT_CONFIRM", function(self, _, _, questTitle)
    -- escort quests started by someone else
    if paused() or not self.db.autoAccept then return end
    if self:WantsAccept(nil, questTitle) then
        trace("ConfirmAcceptQuest")
        ConfirmAcceptQuest()
    end
end)

QF:On("QUEST_PROGRESS", function(self)
    if paused() or not self.db.autoTurnin then return end
    local id, title = GetQuestID(), GetTitleText()
    if self:WantsTurnin(id, title) and IsQuestCompletable() then
        trace("CompleteQuest")
        CompleteQuest()
    end
end)

QF:On("QUEST_COMPLETE", function(self)
    local id, title = GetQuestID(), GetTitleText()
    self.lastCompleteTitle = title
    if id and title then self.titleCache[id] = title end
    if paused() or not self.db.autoTurnin then return end
    if not self:WantsTurnin(id, title) then return end
    local choices = GetNumQuestChoices()
    if choices <= 1 then
        trace("GetQuestReward")
        GetQuestReward(1)
    else
        self:Print("|cffffff00Choose your reward|r for |cffffd100" .. tostring(title) .. "|r (" .. choices .. " choices).")
        PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959)
    end
end)

-- Flight paths

local function taxiNodes()
    -- { {name=, slot=, reachable=} }
    local list = {}
    if C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and GetTaxiMapID then
        local mapID = GetTaxiMapID()
        local nodes = mapID and C_TaxiMap.GetAllTaxiNodes(mapID)
        if nodes and #nodes > 0 then
            for _, n in ipairs(nodes) do
                local reachable = true
                if Enum and Enum.FlightPathState and n.state ~= nil then
                    reachable = n.state == Enum.FlightPathState.Reachable
                end
                table.insert(list, { name = n.name, slot = n.slotIndex, reachable = reachable })
            end
            return list
        end
    end
    for i = 1, NumTaxiNodes() do
        local name = TaxiNodeName(i)
        local typ = TaxiNodeGetType and TaxiNodeGetType(i)
        table.insert(list, { name = name, slot = i, reachable = (typ == nil or typ == "REACHABLE") })
    end
    return list
end

-- flight paths seen on a flight master's map, kept in the travel journal
function QF:KnowsFlightPath(name)
    local fps = self.char and self.char.journal and self.char.journal.flightPaths
    if not fps then return false end
    name = name:lower()
    for node in pairs(fps) do
        if node:lower():find(name, 1, true) then return true end
    end
    return false
end

QF:On("TAXIMAP_OPENED", function(self)
    local step = self:CurrentStep()
    if not step then return end

    -- the journal may not have seen this flight path yet: the map shows it now
    if step.ifunknown and self.char.journal and self.char.journal.flightPaths then
        local want = step.ifunknown:lower()
        for _, n in ipairs(taxiNodes()) do
            if n.name and n.reachable and n.name:lower():find(want, 1, true) then
                self.char.journal.flightPaths[n.name] = true
                self:Update()
                step = self:CurrentStep()
                if not step then return end
                break
            end
        end
    end

    if step.type == "getfp" then
        -- learned automatically when the map opens
        self:Print("Flight path: |cffffd100" .. tostring(step.getfp) .. "|r learned.")
        self:CompleteCurrent()
        -- keep the map open if a flight is next or Shift is held
        local nxt = self.steps[self.char.step + 1]
        if not (nxt and nxt.type == "fly") and not paused() then
            C_Timer.After(0.3, function()
                if CloseTaxiMap then CloseTaxiMap() end
            end)
        end
        return
    end

    if step.type == "fly" and self.db.autoFlight and not paused() then
        local dest = tostring(step.fly):lower()
        for _, n in ipairs(taxiNodes()) do
            if n.name and n.reachable and n.name:lower():find(dest, 1, true) then
                self:Print("Flying to |cffffd100" .. n.name .. "|r")
                TakeTaxiNode(n.slot)
                self.flightTaken = true
                return
            end
        end
        self:Print("|cffff6666No flight path matches \"" .. step.fly .. "\". Pick it yourself.|r")
    end
end)

-- Trainer

-- GetTrainerServiceInfo has an old and a new signature
local function serviceInfo(i)
    local name, a, b = GetTrainerServiceInfo(i)
    if type(b) == "number" then
        return name, a      -- new: name, category, iconID, ...
    end
    return name, b          -- old: name, rank, category
end

function QF:CountTrainable()
    if not GetNumTrainerServices then return 0 end
    local n, count = GetNumTrainerServices() or 0, 0
    for i = 1, n do
        local _, cat = serviceInfo(i)
        if cat == "available" then count = count + 1 end
    end
    return count
end

-- back to front, the list changes when you buy
function QF:TrainAll()
    if not GetNumTrainerServices then return end
    local n = GetNumTrainerServices() or 0
    local money = GetMoney()
    local bought = 0
    for i = n, 1, -1 do
        local name, cat = serviceInfo(i)
        if cat == "available" then
            local cost = GetTrainerServiceCost and GetTrainerServiceCost(i) or 0
            if cost <= money then
                BuyTrainerService(i)
                money = money - cost
                bought = bought + 1
            end
        end
    end
    if bought > 0 then
        self:Print("Learned " .. bought .. " spell(s).")
    elseif self:CountTrainable() > 0 then
        self:Print("|cffff6666Not enough money for more spells.|r")
    else
        self:Print("No new spells to learn right now.")
    end
end

-- none left = training done for this level
function QF:CheckTrainerDone()
    if not self.trainerOpen then return end
    self.trainableLeft = self:CountTrainable()
    if self.trainableLeft == 0 then
        self.char.lastTrainLevel = UnitLevel("player")
    end
    self:RequestUpdate()
end

QF:On("TRAINER_SHOW", function(self)
    self.trainerOpen = true
    self.classTrainer = not (IsTradeskillTrainer and IsTradeskillTrainer())
    local skip = paused() -- read Shift now, not 0.3s later
    -- give the list time to fill
    C_Timer.After(0.3, function()
        if self.db.autoTrain and not skip then
            self:TrainAll()
        end
        self:CheckTrainerDone()
    end)
end)

QF:On("TRAINER_UPDATE", function(self)
    C_Timer.After(0.2, function() self:CheckTrainerDone() end)
end)

QF:On("TRAINER_CLOSED", function(self)
    self.trainerOpen = false
    -- you've seen what's new and picked what you wanted
    if self.classTrainer then
        self.char.lastTrainLevel = UnitLevel("player")
        self.classTrainer = nil
    end
    self:RequestUpdate()
end)

-- a giver who also sells goes straight to them when it has nothing for you
QF:On("MERCHANT_SHOW", function(self)
    local guid = UnitGUID("npc")
    if not guid or (issecretvalue and issecretvalue(guid)) then return end
    if guid ~= self.talkedTo then self:CheckOffered({}) end
end)

QF:On("MERCHANT_CLOSED", function(self)
    self.talkedTo = nil
end)
