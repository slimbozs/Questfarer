-- Clean up the quest log: abandon quests your route no longer uses. Dungeon and class quests are always kept.

local _, ns = ...
local QF = ns.QF
local W = QF.W
local C = W.colors

local CL = {}
QF.Cleanup = CL

local WIDTH, TITLE_H, ROW_H, ROWS = 440, 30, 26, 12
local MARGIN = 14

-- quest log headers for quests a player picks up on purpose: listed, but not ticked
local PROFESSIONS = {
    ["First Aid"] = true, Fishing = true, Cooking = true, Alchemy = true, Blacksmithing = true,
    Enchanting = true, Engineering = true, Herbalism = true, Leatherworking = true, Mining = true,
    Skinning = true, Tailoring = true, Seasonal = true, Special = true,
}

-- quest tags that mean a dungeon or a raid
local GROUP_TAGS = { [62] = true, [81] = true }

local function addQuest(set, v)
    if type(v) == "number" then
        set.ids[v] = true
    elseif type(v) == "string" then
        set.titles[v:lower()] = true
    end
end

local function addStep(set, s)
    addQuest(set, s.accept)
    addQuest(set, s.turnin)
    if type(s.complete) == "table" then
        for _, v in ipairs(s.complete) do addQuest(set, v) end
        for _, t in ipairs(s.titles or {}) do addQuest(set, t) end
    else
        addQuest(set, s.complete)
    end
    if (s.accept or s.turnin or s.complete) and s.title then addQuest(set, s.title) end
end

local function applicable(g)
    local list = {}
    for _, s in ipairs(g.steps) do
        if QF:StepApplies(s) then table.insert(list, s) end
    end
    return list
end

-- every quest the route still takes, does or hands in, from your step on
function CL:RouteQuests()
    local set = { ids = {}, titles = {} }
    local guide, from = QF.guide, QF.char.step or 1
    local steps = QF.steps
    if guide and guide.side then
        for _, s in ipairs(steps) do addStep(set, s) end
        local back = QF.char.sideReturn
        guide = back and QF.guides[back.guide]
        from = back and back.step or 1
        steps = guide and applicable(guide) or {}
    end
    local ahead = not (guide and not guide.side)
    for _, name in ipairs(QF.guideOrder) do
        local g = QF.guides[name]
        if g == guide then
            ahead = true
            for i = from, #steps do addStep(set, steps[i]) end
        elseif ahead and not g.side and QF:GuideApplies(g) then
            for _, s in ipairs(applicable(g)) do addStep(set, s) end
        end
    end
    return set
end

-- dungeon quests with their lead-ins, and the quests of class and chain guides
function CL:KeptQuests()
    local dungeon = { ids = {}, titles = {}, names = {} }
    for _, d in ipairs(QF.DungeonData or {}) do
        dungeon.names[d.name:lower()] = true
        for _, q in ipairs(d.quests or {}) do
            dungeon.ids[q.id] = true
            for _, need in ipairs(q.needs or {}) do
                if type(need) == "table" then
                    for _, id in ipairs(need) do dungeon.ids[id] = true end
                else
                    dungeon.ids[need] = true
                end
            end
        end
    end
    local class = { ids = {}, titles = {} }
    for _, g in pairs(QF.guides) do
        if g.side and not g.way then
            for _, s in ipairs(g.steps) do addStep(g.chain and dungeon or class, s) end
        end
    end
    return dungeon, class
end

local function has(set, id, title)
    return (id and set.ids[id]) or (title and set.titles[title:lower()]) or false
end

local function groupTag(id)
    if not (id and C_QuestLog.GetQuestTagInfo) then return false end
    local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
    return ok and type(info) == "table" and GROUP_TAGS[info.tagID] == true
end

-- the quests in your log you could drop, and what was kept
function CL:Scan()
    local route = self:RouteQuests()
    local dungeon, class = self:KeptQuests()
    local className = UnitClass("player")
    className = className and className:lower()
    local list, kept = {}, { route = 0, dungeon = 0, class = 0 }
    local header
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and info.isHeader then
            header = info.title
        elseif info and not info.isHidden and info.title then
            local id, title = info.questID, info.title
            local h = header and header:lower()
            if has(route, id, title) then
                kept.route = kept.route + 1
            elseif has(dungeon, id, title) or (h and dungeon.names[h]) or groupTag(id) then
                kept.dungeon = kept.dungeon + 1
            elseif has(class, id, title) or (h and h == className) then
                kept.class = kept.class + 1
            else
                local q = { id = id, title = title, level = info.level or 0, checked = true }
                if C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) then
                    q.reason, q.checked = "Complete: hand it in", false
                elseif header and PROFESSIONS[header] then
                    q.reason, q.checked = header, false
                elseif QF:IsTrivialQuestLevel(q.level) then
                    q.reason = "Gray"
                else
                    q.reason = "Not on your route"
                end
                table.insert(list, q)
            end
        end
    end
    table.sort(list, function(a, b)
        if a.checked ~= b.checked then return a.checked end
        if a.level ~= b.level then return a.level < b.level end
        return a.title < b.title
    end)
    return list, kept
end

local function abandon(id)
    if not C_QuestLog.GetLogIndexForQuestID(id) then return false end
    C_QuestLog.SetSelectedQuest(id)
    C_QuestLog.SetAbandonQuest()
    C_QuestLog.AbandonQuest()
    return true
end

function CL:AbandonChecked()
    local n = 0
    for _, q in ipairs(self.list or {}) do
        if q.checked and abandon(q.id) then n = n + 1 end
    end
    if n > 0 then QF:Print(n == 1 and "Abandoned 1 quest." or ("Abandoned %d quests."):format(n)) end
    C_Timer.After(0.6, function() CL:Refresh() end)
end

local function countChecked()
    local n = 0
    for _, q in ipairs(CL.list or {}) do
        if q.checked then n = n + 1 end
    end
    return n
end

local function goText()
    local n = countChecked()
    return n == 1 and "Abandon 1 quest" or ("Abandon %d quests"):format(n)
end

function CL:Paint()
    if not self.go.armed then self.go:SetText(goText()) end
    self.go:SetActive(countChecked() > 0)
    local k = self.kept
    local parts = {}
    if k.route > 0 then table.insert(parts, k.route .. " on your route") end
    if k.dungeon > 0 then table.insert(parts, k.dungeon .. " dungeon") end
    if k.class > 0 then table.insert(parts, k.class .. " class") end
    self.keptText:SetText(#parts > 0 and ("Kept: " .. table.concat(parts, ", ")) or "")
    self.listFrame:Render()
end

function CL:Refresh()
    if not (self.frame and self.frame:IsShown()) then return end
    local old = {}
    for _, q in ipairs(self.list or {}) do old[q.id] = q.checked end
    self.list, self.kept = self:Scan()
    for _, q in ipairs(self.list) do
        if old[q.id] ~= nil then q.checked = old[q.id] end
    end
    self.listFrame:SetItems(self.list)
    self:Paint()
end

local function createRow(row)
    row.check = W.CheckBox(row, 14)
    row.check:SetPoint("LEFT", 12, 0)
    row.level = W.Text(row, "GameFontHighlightSmall", C.muted)
    row.level:SetPoint("LEFT", row.check, "RIGHT", 8, 0)
    row.level:SetWidth(24)
    row.level:SetJustifyH("RIGHT")
    row.reason = W.Text(row, "GameFontHighlightSmall", C.muted)
    row.reason:SetPoint("RIGHT", -6, 0)
    row.reason:SetJustifyH("RIGHT")
    row.title = W.Text(row, "GameFontHighlightSmall", C.text)
    row.title:SetPoint("LEFT", row.level, "RIGHT", 8, 0)
    row.title:SetPoint("RIGHT", row.reason, "LEFT", -8, 0)
    row.title:SetJustifyH("LEFT")
    row.title:SetWordWrap(false)
    row:EnableMouse(true)
    row:SetScript("OnMouseUp", function(self)
        if not self.item then return end
        self.item.checked = not self.item.checked
        CL:Paint()
    end)
    row:SetScript("OnEnter", function(self)
        if not self.item then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.item.title, 1, 1, 1)
        GameTooltip:AddLine(self.item.reason, C.muted[1], C.muted[2], C.muted[3])
        GameTooltip:AddLine("Click: tick or untick", 0.6, 0.8, 1)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function fillRow(row, q)
    row.item = q
    row.check:SetChecked(q.checked)
    row.level:SetText(q.level > 0 and q.level or "")
    local c = q.reason == "Gray" and { 0.62, 0.62, 0.62 } or C.text
    row.title:SetTextColor(c[1], c[2], c[3])
    row.title:SetText(q.title)
    row.reason:SetText(q.reason)
end

local function setAll(on)
    for _, q in ipairs(CL.list or {}) do q.checked = on end
    CL:Paint()
end

function CL:Create()
    if self.frame then return end
    local f = CreateFrame("Frame", "QuestfarerCleanupFrame", UIParent)
    self.frame = f
    local listH = ROWS * ROW_H
    f:SetSize(WIDTH, TITLE_H + 56 + listH + 54)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetPoint("CENTER")
    f:Hide()
    W.Panel(f)
    table.insert(UISpecialFrames, "QuestfarerCleanupFrame")

    local h = W.Header(f, TITLE_H)
    h.title:SetText("Questfarer  |cffccb387Clean up quests|r")
    local close = W.IconButton(h, 24, nil, "x", "Close", function() f:Hide() end)
    close:SetPoint("RIGHT", -4, 0)

    local intro = W.Text(f, "GameFontHighlightSmall", C.muted)
    intro:SetPoint("TOPLEFT", MARGIN, -(TITLE_H + 12))
    intro:SetWidth(WIDTH - 2 * MARGIN)
    intro:SetJustifyH("LEFT")
    intro:SetText("Quests your route no longer uses. Ticked ones are abandoned. " ..
        "Quests on your route, dungeon quests and class quests are always kept.")

    local list = W.List(f, WIDTH - 2 * MARGIN + 14, ROW_H, ROWS, createRow, fillRow,
        { fixed = true, empty = "Nothing to clean up: every quest in your log is still useful." })
    list:SetPoint("TOPLEFT", MARGIN, -(TITLE_H + 50))
    list:SetPoint("RIGHT", -MARGIN, 0)
    self.listFrame = list

    self.keptText = W.Text(f, "GameFontHighlightSmall", C.muted)
    self.keptText:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 2, -8)

    local all = W.Button(f, "All", 52, 22, function() setAll(true) end)
    all:SetPoint("BOTTOMLEFT", MARGIN, 12)
    local none = W.Button(f, "None", 52, 22, function() setAll(false) end)
    none:SetPoint("LEFT", all, "RIGHT", 6, 0)

    self.go = W.ConfirmButton(f, goText, 150, 22, function() CL:AbandonChecked() end, "Click again to abandon")
    self.go:SetPoint("BOTTOMRIGHT", -MARGIN, 12)

    f:SetScript("OnShow", function() CL:Refresh() end)
end

function CL:Open()
    if not (QF.db and QF.char and QF.player) then return end
    self:Create()
    self.frame:Show()
    self.frame:Raise()
end

function CL:Toggle()
    if not (QF.db and QF.char and QF.player) then return end
    self:Create()
    self.frame:SetShown(not self.frame:IsShown())
end

-- how many quests you could drop, for the full quest log bar
function CL:Count()
    local list = self:Scan()
    local n = 0
    for _, q in ipairs(list) do
        if q.checked then n = n + 1 end
    end
    return n
end

QF:On("QUEST_LOG_UPDATE", function()
    if CL.pending or not (CL.frame and CL.frame:IsShown()) then return end
    CL.pending = true
    C_Timer.After(0.3, function()
        CL.pending = false
        CL:Refresh()
    end)
end)
