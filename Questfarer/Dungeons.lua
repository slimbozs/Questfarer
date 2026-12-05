-- Questfarer - the dungeon journal: level range, entrance, quests and boss loot for each dungeon

local _, ns = ...
local QF = ns.QF
local W = QF.W
local C = W.colors

local D = {}
QF.Dungeons = D

local WIDTH, HEIGHT = 720, 520
local TITLE_H = 32
local RAIL_W = 196
local RAIL_ROW = 24
local HEAD_H = 50
local MARGIN = 18
local BAR_ROOM = 20
local CONTENT_W = WIDTH - RAIL_W - 1 - MARGIN - BAR_ROOM
local QUEST_ROW, BOSS_ROW, ITEM_ROW, SECTION_ROW = 34, 22, 19, 26
local STATUS_W = 82
local ITEM_ICON = 15

local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local STATUS = {
    done = { "Done", C.muted },
    log = { "In your log", C.good },
    route = { "On your route", C.accent },
    way = { "On the way", C.accent },
    pickup = { "Pick up", C.text },
    later = { "Level %d", C.muted },
    chain = { "Chain first", C.purple },
}
local CHAIN_BTN_W = 84
local CHAIN_LIST = 12 -- longest lead-in listed in full in the tooltip

local function zoneName(map)
    local info = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
    return info and info.name or nil
end

local function setWaypoint(map, x, y, label)
    if not (map and C_Map and C_Map.SetUserWaypoint and C_Map.CanSetUserWaypointOnMap(map)) then
        QF:Print("The map can't take a waypoint there.")
        return
    end
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, x / 100, y / 100))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
    QF:Print(("Map pin: %s, %s %.1f, %.1f."):format(label, zoneName(map) or "", x, y))
end

-- Show the way: a short side guide to the entrance, so the arrow and the map route lead there.
-- Not in guideOrder, so no guide list shows it, but a /reload on it still finds it.
local function wayGuideName(d)
    return "Dungeon: " .. d.name
end

local function registerWay(d)
    if not (d.map and d.x and d.y) then return end
    local name = wayGuideName(d)
    QF.guides[name] = {
        name = name, side = true, way = d.key, ability = d.name, map = d.map, minLevel = 1,
        steps = {
            { go = true, text = "to the entrance of " .. d.name, place = d.name, x = d.x, y = d.y, radius = 30 },
            { note = "You are at the entrance of " .. d.name .. ". Press Onward to go back to your quest guide.",
                place = d.name, x = d.x, y = d.y },
        },
    }
end

for _, d in ipairs(QF.DungeonData or {}) do registerWay(d) end

-- what the route still does from the current guide on: the quests it picks up,
-- and in which guide it first meets each npc
function D:Route()
    local from = QF.guide and QF.guide.name or ""
    if QF.guide and QF.guide.side then
        from = QF.char.sideReturn and QF.char.sideReturn.guide or ""
    end
    local key = from
    if self.route and self.routeKey == key then return self.route end
    local route = { quests = {}, npcs = {} }
    local ahead = from == "" or not QF.guides[from]
    for _, name in ipairs(QF.guideOrder) do
        local g = QF.guides[name]
        ahead = ahead or name == from
        if g and ahead and not g.side and QF:GuideApplies(g) then
            for _, s in ipairs(g.steps) do
                if QF:StepApplies(s) then
                    if type(s.accept) == "number" and not route.quests[s.accept] then route.quests[s.accept] = name end
                    if s.npc and not route.npcs[s.npc] then route.npcs[s.npc] = name end
                end
            end
        end
    end
    self.route, self.routeKey = route, key
    return route
end

-- mask holds one bit per class or race id
local function hasBit(mask, id)
    return math.floor(mask / 2 ^ ((id or 1) - 1)) % 2 == 1
end

local function forMe(q)
    if q.classes and not hasBit(q.classes, select(3, UnitClass("player"))) then return false end
    if q.races and not hasBit(q.races, select(3, UnitRace("player"))) then return false end
    return true
end

-- a lead-in entry is a quest id, or a list of copies where any one will do
local function needDone(need)
    if type(need) ~= "table" then return QF:IsTurnedIn(need) end
    for _, id in ipairs(need) do
        if QF:IsTurnedIn(id) then return true end
    end
    return false
end

local function needTitle(need)
    local id = type(need) == "table" and need[1] or need
    return QF.DungeonNeeds[id] or ("Quest " .. id)
end

-- quests of the lead-in chain not handed in yet, and how many it has
local function needsLeft(q)
    if not q.needs then return 0, 0 end
    local left = 0
    for _, need in ipairs(q.needs) do
        if not needDone(need) then left = left + 1 end
    end
    return left, #q.needs
end

-- the guide where your route picks up the rest of the chain, if it does
local function routeDoesChain(q)
    local route, first = D:Route(), nil
    for _, need in ipairs(q.needs or {}) do
        if not needDone(need) then
            local ids = type(need) == "table" and need or { need }
            local found
            for _, id in ipairs(ids) do found = found or route.quests[id] end
            if not found then return nil end
            first = first or found
        end
    end
    return first
end

local function duration(minutes)
    minutes = math.max(5, math.floor(minutes / 5 + 0.5) * 5)
    if minutes < 60 then return ("about %d min"):format(minutes) end
    local h, m = math.floor(minutes / 60), minutes % 60
    return m == 0 and ("about %d h"):format(h) or ("about %d h %d min"):format(h, m)
end

-- the side guide for the chain, when there is one for this character
local function chainGuide(q)
    local g = q.chain and QF.guides[q.chain]
    return g and QF:GuideApplies(g) and g or nil
end

function D:QuestStatus(q)
    local ids = { q.id }
    for _, id in ipairs(q.alt or {}) do ids[#ids + 1] = id end
    for _, id in ipairs(ids) do
        if QF:IsTurnedIn(id) then return "done" end
    end
    for _, id in ipairs(ids) do
        if C_QuestLog.GetLogIndexForQuestID(id) then return "log" end
    end
    if needsLeft(q) > 0 then return "chain" end
    if UnitLevel("player") < (q.min or 1) then return "later" end
    local route = self:Route()
    if route.quests[q.id] then return "route" end
    return (q.from == "npc" and route.npcs[q.giver]) and "way" or "pickup"
end

-- fits: you are in its level range, near: a few levels short
local function fit(d, level)
    if level >= d.min - 1 and level <= d.max then return "fits" end
    if level < d.min - 1 and level >= d.min - 4 then return "near" end
    return nil
end

local function bestFor(level)
    local near
    for _, d in ipairs(QF.DungeonData) do
        local f = fit(d, level)
        if f == "fits" then return d.key end
        near = near or (f == "near" and d.key)
    end
    return near or QF.DungeonData[1].key
end

local function dungeon(key)
    for _, d in ipairs(QF.DungeonData) do
        if d.key == key then return d end
    end
end

-- Rows. Each kind has a pool that is handed out again on every redraw.

local pools = {}

local function take(kind, create)
    local pool = pools[kind]
    if not pool then
        pool = { n = 0 }
        pools[kind] = pool
    end
    pool.n = pool.n + 1
    local row = pool[pool.n]
    if not row then
        row = create()
        pool[pool.n] = row
    end
    row:ClearAllPoints()
    row:Show()
    return row
end

local function releaseAll()
    for _, pool in pairs(pools) do
        for i = 1, #pool do pool[i]:Hide() end
        pool.n = 0
    end
end

local function hoverBg(row)
    local bg = W.Box(row, 6)
    W.Color(bg, C.surfaceHover, 0)
    row:SetScript("OnLeave", function()
        W.Color(bg, C.surfaceHover, 0)
        GameTooltip:Hide()
    end)
    return bg
end

local function newSection(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(CONTENT_W, SECTION_ROW)
    f.text = W.Text(f, "GameFontNormalSmall", C.accent, 11)
    f.text:SetPoint("BOTTOMLEFT", 0, 6)
    f.text:SetWordWrap(false)
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
    line:SetPoint("RIGHT")
    line:SetHeight(1)
    W.Color(line, C.border)
    return f
end

local function newNote(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(CONTENT_W, 18)
    f.text = W.Text(f, "GameFontHighlightSmall", C.muted)
    f.text:SetPoint("TOPLEFT", 4, -2)
    f.text:SetWidth(CONTENT_W - 8)
    return f
end

local function questTooltip(owner, q, where)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:AddLine(q.title, 1, 0.82, 0)
    if where and where ~= "" then GameTooltip:AddLine(where, 0.9, 0.9, 0.9, true) end
    GameTooltip:AddLine(("Quest level %d, you can take it at %d."):format(q.level, q.min), 0.7, 0.7, 0.7)
    local left, total = needsLeft(q)
    local status = D:QuestStatus(q)
    if left > 0 and status == "chain" then
        local p = C.purple
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(("A chain comes first: %d of %d quests left"):format(left, total), p[1], p[2], p[3])
        for i, need in ipairs(q.needs) do
            if i > CHAIN_LIST then
                GameTooltip:AddLine(("   and %d more"):format(total - CHAIN_LIST), 0.6, 0.64, 0.72)
                break
            end
            if needDone(need) then
                GameTooltip:AddLine(("   %d. %s, done"):format(i, needTitle(need)), 0.5, 0.53, 0.6)
            else
                GameTooltip:AddLine(("   %d. %s"):format(i, needTitle(need)), 0.9, 0.9, 0.9)
            end
        end
        local g, onRoute = chainGuide(q), routeDoesChain(q)
        if onRoute then
            GameTooltip:AddLine("Your route does this chain, in " .. onRoute .. ".", 0.93, 0.76, 0.42, true)
        elseif g then
            local level = g.minLevel or 1
            if q.minutes then
                GameTooltip:AddLine(("Chain guide: %s from the first quest giver."):format(
                    duration(q.minutes * left / total)), 0.93, 0.76, 0.42, true)
            end
            if level > UnitLevel("player") then
                GameTooltip:AddLine(("Solo from level %d."):format(level), 0.6, 0.64, 0.72)
            else
                GameTooltip:AddLine("Start chain: the guide walks you through it, then back to your route.", 0.5, 0.9, 0.5, true)
            end
        else
            GameTooltip:AddLine("No guide for this one: the chain is long or goes through a dungeon or raid.", 0.6, 0.64, 0.72, true)
        end
    end
    local met = q.from == "npc" and D:Route().npcs[q.giver]
    if met then GameTooltip:AddLine("Your route meets " .. q.giver .. " in " .. met .. ".", 0.93, 0.76, 0.42, true) end
    if q.map and owner.quest then GameTooltip:AddLine("Click for a waypoint to the quest giver.", 0.5, 0.9, 0.5) end
    GameTooltip:Show()
end

local function newQuest(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(CONTENT_W, QUEST_ROW)
    local bg = hoverBg(b)
    b.mark = b:CreateTexture(nil, "ARTWORK")
    b.mark:SetSize(7, 7)
    b.mark:SetPoint("TOPLEFT", 6, -8)
    b.status = W.Text(b, "GameFontHighlightSmall", C.text, 11)
    b.status:SetPoint("TOPLEFT", 18, -5)
    b.status:SetWidth(STATUS_W)
    b.status:SetWordWrap(false)
    b.title = W.Text(b, "GameFontHighlight", C.text, 13)
    b.title:SetPoint("TOPLEFT", 18 + STATUS_W, -4)
    b.title:SetWidth(CONTENT_W - 26 - STATUS_W)
    b.title:SetWordWrap(false)
    b.where = W.Text(b, "GameFontHighlightSmall", C.muted, 11)
    b.where:SetPoint("TOPLEFT", b.title, "BOTTOMLEFT", 0, -2)
    b.where:SetWidth(CONTENT_W - 26 - STATUS_W)
    b.where:SetWordWrap(false)
    b:SetScript("OnEnter", function(self)
        W.Color(bg, C.surfaceHover, 1)
        questTooltip(self, self.quest, self.where:GetText())
    end)
    b:SetScript("OnClick", function(self)
        local q = self.quest
        if q.map then setWaypoint(q.map, q.x, q.y, q.giver) end
    end)
    b.chainBtn = W.Button(b, "Start chain", CHAIN_BTN_W, 20, function(btn)
        local g = chainGuide(btn:GetParent().quest)
        if g then
            QF.ClassQuests:Start(g.name)
            D:Refresh()
        end
    end)
    W.BorderColor(b.chainBtn, C.purple, 0.8)
    b.chainBtn.label:SetTextColor(C.purple[1], C.purple[2], C.purple[3])
    b.chainBtn:SetPoint("RIGHT", -6, 0)
    b.chainBtn:HookScript("OnEnter", function(btn)
        local row = btn:GetParent()
        questTooltip(btn, row.quest, row.where:GetText())
    end)
    b.chainBtn:HookScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function newBoss(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(CONTENT_W, BOSS_ROW)
    f.mark = f:CreateTexture(nil, "ARTWORK")
    f.mark:SetSize(8, 8)
    f.mark:SetPoint("LEFT", 5, -1)
    W.SetMark(f.mark, C.frame)
    f.name = W.Text(f, "GameFontHighlight", C.text, 13)
    f.name:SetPoint("LEFT", 18, 0)
    f.name:SetWordWrap(false)
    f.level = W.Text(f, "GameFontHighlightSmall", C.muted, 11)
    f.level:SetPoint("LEFT", f.name, "RIGHT", 6, -1)
    f.level:SetWordWrap(false)
    return f
end

local function newItem(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(CONTENT_W - 18, ITEM_ROW)
    local bg = hoverBg(b)
    b.icon = W.IconFrame(b, ITEM_ICON)
    b.icon:SetPoint("LEFT", 2, 0)
    b.name = W.Text(b, "GameFontHighlight", C.text, 12)
    b.name:SetPoint("LEFT", b.icon, "RIGHT", 7, 0)
    b.name:SetWordWrap(false)
    b.info = W.Text(b, "GameFontHighlightSmall", C.muted, 11)
    b.info:SetPoint("LEFT", b.name, "RIGHT", 8, 0)
    b.info:SetWordWrap(false)
    b:SetScript("OnEnter", function(self)
        W.Color(bg, C.surfaceHover, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink("item:" .. self.itemID)
        GameTooltip:Show()
    end)
    b:SetScript("OnClick", function(self)
        local link = select(2, getItemInfo(self.itemID))
        if not link then return end
        if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
            ChatEdit_InsertLink(link)
        elseif IsModifiedClick and IsModifiedClick("DRESSUP") and DressUpItemLink then
            DressUpItemLink(link)
        end
    end)
    return b
end

local function fillItem(row, id)
    row.itemID = id
    local name, link, quality, _, minLevel, _, _, _, _, icon = getItemInfo(id)
    row.icon:SetIcon(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    row.name:SetText(name or QF.DungeonItems[id] or ("item " .. id))
    local c = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if c then
        row.name:SetTextColor(c.r, c.g, c.b)
    else
        row.name:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    end
    local info = {}
    if minLevel and minLevel > 1 then info[#info + 1] = "level " .. minLevel end
    if link and QF.Gear and QF.Gear.Upgrade then
        local ok, gain = pcall(QF.Gear.Upgrade, QF.Gear, link)
        if ok and gain then info[#info + 1] = "|cff7bc77fupgrade|r" end
    end
    row.info:SetText(table.concat(info, ", "))
end

-- The window

function D:Layout()
    local d = dungeon(QF.char.dungeon) or dungeon(bestFor(UnitLevel("player")))
    if not d then return end
    self.shown = d
    for key, b in pairs(self.railButtons) do b:SetSelected(key == d.key) end
    self.title:SetText(d.name)
    local zone = zoneName(d.map)
    self.sub:SetText(("Level %d-%d%s"):format(d.min, d.max, zone and (", entrance in " .. zone) or ""))

    releaseAll()
    local child = self.scroll.child
    local y = 0
    local function place(row, height, x)
        row:SetPoint("TOPLEFT", x or 0, -y)
        y = y + height
    end

    local mine, counts = {}, {}
    for _, q in ipairs(d.quests) do
        if forMe(q) then
            local s = self:QuestStatus(q)
            mine[#mine + 1] = { q = q, status = s }
            counts[s] = (counts[s] or 0) + 1
        end
    end
    local head = take("section", function() return newSection(child) end)
    local open = (counts.route or 0) + (counts.way or 0) + (counts.pickup or 0)
    local summary = ""
    if #mine > 0 then
        summary = (":  %d to pick up, %d in your log"):format(open, counts.log or 0)
        if counts.chain then summary = summary .. (", %d after a chain"):format(counts.chain) end
    end
    head.text:SetText("QUESTS" .. summary)
    place(head, SECTION_ROW)
    if #mine == 0 then
        local note = take("note", function() return newNote(child) end)
        note.text:SetText("No quests for your character here.")
        place(note, 20)
    end
    for _, e in ipairs(mine) do
        local q, row = e.q, take("quest", function() return newQuest(child) end)
        row.quest = q
        local label, c = unpack(STATUS[e.status])
        row.status:SetText(label:format(q.min))
        row.status:SetTextColor(c[1], c[2], c[3])
        W.SetMark(row.mark, c, e.status ~= "log" and e.status ~= "route" and e.status ~= "way")
        local g = e.status == "chain" and chainGuide(q)
        local showBtn = g and not (QF.guide and QF.guide.name == g.name) and not routeDoesChain(q)
        row.chainBtn:SetShown(showBtn and true or false)
        if showBtn then
            local ready = UnitLevel("player") >= (g.minLevel or 1)
            row.chainBtn:SetText(ready and "Start chain" or ("Level " .. g.minLevel))
            row.chainBtn:SetActive(ready)
        end
        local textW = CONTENT_W - 26 - STATUS_W - (showBtn and (CHAIN_BTN_W + 8) or 0)
        row.title:SetWidth(textW)
        row.where:SetWidth(textW)
        row.title:SetText(q.title)
        local tc = e.status == "done" and C.muted or C.text
        row.title:SetTextColor(tc[1], tc[2], tc[3])
        local where
        if q.from == "inside" then
            where = q.giver .. ", inside the dungeon"
        elseif q.from == "item" then
            where = "Starts from " .. q.giver .. ", which drops in the dungeon"
        elseif q.giver then
            local z = zoneName(q.map)
            where = q.giver .. (z and (", " .. z) or "")
        else
            where = ""
        end
        row.where:SetText(where)
        place(row, QUEST_ROW)
    end

    y = y + 8
    head = take("section", function() return newSection(child) end)
    head.text:SetText("BOSSES AND LOOT")
    place(head, SECTION_ROW)
    for _, boss in ipairs(d.bosses) do
        local row = take("boss", function() return newBoss(child) end)
        row.name:SetText(boss.name)
        row.level:SetText("level " .. boss.level)
        place(row, BOSS_ROW)
        for _, id in ipairs(boss.loot) do
            local item = take("item", function() return newItem(child) end)
            fillItem(item, id)
            place(item, ITEM_ROW, 18)
        end
        y = y + 4
    end
    child:SetHeight(math.max(1, y + 6))
    self.scroll:Sync()
end

local function createRailButton(rail, d, index)
    local b = CreateFrame("Button", nil, rail)
    b:SetSize(RAIL_W - 12, RAIL_ROW - 2)
    b:SetPoint("TOPLEFT", 6, -8 - (index - 1) * RAIL_ROW)
    b.bg = W.Box(b, 6)
    W.Color(b.bg, C.selected, 0)
    b.mark = b:CreateTexture(nil, "ARTWORK")
    b.mark:SetSize(8, 8)
    b.mark:SetPoint("CENTER", b, "LEFT", 10, 0)
    b.label = W.Text(b, "GameFontHighlight", C.text, 12)
    b.label:SetPoint("LEFT", 20, 0)
    b.label:SetWordWrap(false)
    b.label:SetText((d.name:gsub("^The ", "")))
    b.range = W.Text(b, "GameFontHighlightSmall", C.muted, 11)
    b.range:SetPoint("RIGHT", -6, 0)
    b.range:SetWordWrap(false)
    b.range:SetText(d.min .. "-" .. d.max)
    function b:Paint()
        local f = fit(d, UnitLevel("player"))
        local on = self.selected
        W.SetMark(self.mark, f and C.accent or C.frame, f ~= "fits")
        self.mark:SetShown(f ~= nil or on)
        local c = on and C.accent or (f and C.text or C.muted)
        self.label:SetTextColor(c[1], c[2], c[3])
        W.Color(self.bg, on and C.selected or C.surfaceHover, on and 1 or 0)
    end
    function b:SetSelected(on)
        self.selected = on
        self:Paint()
    end
    b:SetScript("OnClick", function()
        QF.char.dungeon = d.key
        D.scroll:SetVerticalScroll(0)
        D:Layout()
    end)
    b:SetScript("OnEnter", function(self)
        if not self.selected then W.Color(self.bg, C.surfaceHover, 1) end
    end)
    b:SetScript("OnLeave", function(self) self:Paint() end)
    return b
end

function D:ApplyPoint()
    local f = self.frame
    f:ClearAllPoints()
    local p = QF.db.dungeonsPoint
    if p then
        f:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        f:SetPoint("CENTER")
    end
end

function D:Create()
    if self.frame then return end
    local f = CreateFrame("Frame", "QuestfarerDungeonsFrame", UIParent)
    self.frame = f
    f:SetSize(WIDTH, HEIGHT)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:Hide()
    W.Panel(f)
    table.insert(UISpecialFrames, "QuestfarerDungeonsFrame")
    f.onMoved = function(frame)
        local left, top = frame:GetLeft(), frame:GetTop()
        if left and top then QF.db.dungeonsPoint = { "TOPLEFT", "BOTTOMLEFT", left, top } end
    end
    self:ApplyPoint()

    local h = W.Header(f, TITLE_H)
    h.title:SetText("Questfarer  |cffccb387Dungeons|r")
    local close = W.IconButton(h, 24, nil, "x", "Close", function() f:Hide() end)
    close:SetPoint("RIGHT", -4, 0)

    local rail = CreateFrame("Frame", nil, f)
    rail:SetPoint("TOPLEFT", 1, -(TITLE_H + 1))
    rail:SetPoint("BOTTOMLEFT", 1, 1)
    rail:SetWidth(RAIL_W)
    local railLine = rail:CreateTexture(nil, "BORDER")
    railLine:SetPoint("TOPRIGHT", 0, -8)
    railLine:SetPoint("BOTTOMRIGHT", 0, 8)
    railLine:SetWidth(1)
    W.Color(railLine, C.border)
    self.railButtons = {}
    for i, d in ipairs(QF.DungeonData) do self.railButtons[d.key] = createRailButton(rail, d, i) end

    local left = RAIL_W + 1 + MARGIN
    self.title = W.Text(f, "GameFontNormalLarge", C.text)
    self.title:SetPoint("TOPLEFT", left, -(TITLE_H + 12))
    self.title:SetWordWrap(false)
    self.sub = W.Text(f, "GameFontHighlightSmall", C.muted)
    self.sub:SetPoint("TOPLEFT", self.title, "BOTTOMLEFT", 0, -3)
    self.sub:SetWordWrap(false)
    local way = W.Button(f, "Show the way", 104, 22, function()
        local d = D.shown
        if d and QF.guides[wayGuideName(d)] then QF.ClassQuests:Start(wayGuideName(d)) end
    end, "primary")
    way:SetPoint("TOPRIGHT", -BAR_ROOM, -(TITLE_H + 14))

    local scroll = W.ScrollArea(f)
    self.scroll = scroll
    scroll:SetPoint("TOPLEFT", left, -(TITLE_H + 1 + HEAD_H + 8))
    scroll:SetPoint("BOTTOMRIGHT", -BAR_ROOM, 10)
    scroll.child:SetWidth(CONTENT_W)
    scroll.bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 7, 0)
    scroll.bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 7, 0)

    f:SetScript("OnShow", function()
        local w, hh = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
        if w > 0 and hh > 0 then f:SetScale(math.min(1, (w - 20) / WIDTH, (hh - 20) / HEIGHT)) end
        D:Layout()
    end)
end

function D:Refresh()
    if self.frame and self.frame:IsShown() then self:Layout() end
end

-- a burst of item info or quest log events redraws once
function D:RequestRefresh()
    if self.pending or not (self.frame and self.frame:IsShown()) then return end
    self.pending = true
    C_Timer.After(0.3, function()
        self.pending = false
        self:Refresh()
    end)
end

function D:Toggle()
    if not (QF.db and QF.char and QF.player and QF.DungeonData) then return end
    self:Create()
    self.frame:SetShown(not self.frame:IsShown())
end

function D:Open(key)
    if not (QF.db and QF.char and QF.player and QF.DungeonData) then return end
    if key then QF.char.dungeon = key end
    self:Create()
    self.frame:Show()
    self.frame:Raise()
    self:Layout()
end

QF:On("GET_ITEM_INFO_RECEIVED", function() D:RequestRefresh() end)
QF:On("QUEST_LOG_UPDATE", function() D:RequestRefresh() end)
QF:On("PLAYER_LEVEL_UP", function() D:RequestRefresh() end)
