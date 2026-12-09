-- Questfarer - Navigation: real walking, flight and boat routes to the current step
-- The engine is Shortest Path Forever by cjber (GPL-3.0-or-later). Questfarer ships it as Questfarer_Nav and loads
-- it on demand, or uses the standalone addon when that one is enabled. Without either, Paths.lua guides as before.

local _, ns = ...
local QF = ns.QF

local Nav = {}
QF.Nav = Nav

local OWNER = "Questfarer"
local BUNDLED = "Questfarer_Nav"
local STANDALONE = "ShortestPathForever"
local RETRY = 1     -- seconds between tries while the engine starts or you fight
local REFRESH = 0.5 -- seconds a read of the journey stays fresh
local ATTACH_TRIES = 30
local DOCK = 40     -- yards from a dock that count as having reached it

local function addons()
    return C_AddOns or {}
end

local function isLoaded(name)
    local f = addons().IsAddOnLoaded or IsAddOnLoaded
    return f and f(name) and true or false
end

local function plainText(text)
    return (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "")
end

-- Loads the engine once. True when there is an API to talk to.
function Nav:Start()
    if self.api then return true end
    if not QF.db.nav or self.failed or self.source then return false end
    if isLoaded(STANDALONE) then
        self.source = "standalone"
    else
        local load = addons().LoadAddOn or LoadAddOn
        if not load then
            self.failed = "this client can't load addons on demand"
            return false
        end
        local ok, loaded, reason = pcall(load, BUNDLED)
        if not (ok and loaded) then
            self.failed = ok and (reason or "not installed") or tostring(loaded)
            QF:Debug("Navigation not loaded:", self.failed)
            return false
        end
        self.source = "bundled"
        self:Configure()
    end
    return self:Attach(0)
end

-- The engine can finish starting a moment after it loads, so its API is waited for
function Nav:Attach(tries)
    local api = ShortestPathForever and ShortestPathForever.API
    if type(api) ~= "table" or type(api.Navigate) ~= "function" then
        if tries >= ATTACH_TRIES then
            self.failed = "the navigation engine didn't start"
            return false
        end
        C_Timer.After(RETRY, function() self:Attach(tries + 1) end)
        return false
    end
    self.api = api
    if api.SetArrowShown then pcall(api.SetArrowShown, OWNER, false) end
    self:Push()
    return true
end

-- On the copy we ship Questfarer is the guide: our compass, map line and step card stand in for the engine's arrow
-- (and the game marker it places), its line, pins and trackers, and nothing but our steps starts a journey. The copy
-- has no settings page of its own, so this is set each time it loads.
local SETTINGS = {
    arrow = false, mapLine = false, mapGoal = false, minimapGoal = false, minimapFlights = false, minimapPins = false,
    worldMapMarks = false, hideQuestPins = false, nearbyTab = false, nearbyMapButton = false, journeyTracker = false,
    tracker = false, alerts = false, flightPathReminder = false, journeyHint = false, minimapHint = false,
    npcArrows = false, stats = false, whatsNew = false, mapPinRoutes = false,
    restedxp = false, guidelime = false, dugi = false, zygor = false, tomtomFollow = false,
    -- the engine's own road weighting, written back over the 150 that 1.5.2 saved
    followRoads = true, roadDetour = 50,
}

-- Crossings where the engine finds a climb players can't make: go to the road or lift first.
-- Keyed "from zone>to zone".
local VIA = {
    ["1431>1434"] = { map = 1434, x = 37.7, y = 2.3, title = "the road to Stranglethorn" },
    ["1434>1431"] = { map = 1434, x = 37.7, y = 2.3, title = "the road to Duskwood" },
    -- the engine shuns the guarded Great Lift and climbs down the cliffs instead
    ["1413>1441"] = { map = 1413, x = 44.0, y = 93.0, title = "the Great Lift" },
    ["1441>1413"] = { map = 1441, x = 31.9, y = 23.9, title = "the Great Lift" },
}

function Nav:Configure()
    ShortestPathForeverDB = ShortestPathForeverDB or {}
    for k, v in pairs(SETTINGS) do ShortestPathForeverDB[k] = v end
    QF.db.navSeeded = nil
end

function Nav:Active()
    return QF.db.nav and self.api ~= nil
end

local function placed(step)
    return step.map and step.x and step.y and true or false
end

-- The next step with a place after this one, in this guide or the first of the next one
local function ahead(from)
    local at = QF.char.step or 1
    for i, step in ipairs(QF.steps) do
        if step == from then
            at = i
            break
        end
    end
    for i = at + 1, #QF.steps do
        if placed(QF.steps[i]) then return QF.steps[i] end
    end
    local guide = QF.guide and QF.guide.next and QF.guides[QF.guide.next]
    for _, step in ipairs(guide and guide.steps or {}) do
        if QF:StepApplies(step) then
            QF:PrepareStep(step, guide)
            if placed(step) then return step end
        end
    end
end

-- Where a note leads: its own place, else the next step that has one
function Nav:NoteTarget(step)
    if placed(step) then return step end
    return ahead(step)
end

-- the engine says "Walk to %s", so this names a person or a place, not what to do there
local PLACE = { complete = "the quest area", level = "the grinding spot", go = "the marker" }

local function targetName(step)
    if step.npc then return step.npc end
    if step.place then return step.place end
    return PLACE[step.type] or plainText(QF:StepText(step))
end

local function stepTarget(step)
    if QF.noGuideForLevel or not step then return nil end
    -- a note without a place ("Run to Ashenvale") leads to where the guide goes next, by a flight you know if
    -- that's quicker
    if step.type == "note" then step = Nav:NoteTarget(step) end
    if not (step and placed(step)) then return nil end
    local title = targetName(step)
    -- the guide's way in first (a cave mouth), then the step
    local vm, vx, vy, vi
    if QF.Paths then vm, vx, vy, vi = QF.Paths:ViaTarget(step) end
    if vm then
        return { map = vm, x = vx / 100, y = vy / 100, title = title,
            key = ("cp%d:%d:%.1f:%.1f"):format(vi, vm, vx, vy) }
    end
    return {
        map = step.map, x = step.x / 100, y = step.y / 100, title = title,
        key = ("%d:%.1f:%.1f"):format(step.map, step.x, step.y),
    }
end

-- seconds from you to a step by the engine's routes, nil when it can't say
function Nav:SecondsTo(step)
    local api = self:Active() and self.api
    if not (api and api.Estimate and placed(step)) then return nil end
    local map = C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then return nil end
    local px, py = pos:GetXY()
    local ok, seconds = pcall(api.Estimate, map, px, py, step.map, step.x / 100, step.y / 100)
    return ok and seconds or nil
end

local function viaRoad(target)
    if not target or Nav:OnTaxi() then return target end
    local here = C_Map.GetBestMapForUnit("player")
    local v = here and VIA[here .. ">" .. target.map]
    if not v then return target end
    return {
        map = v.map, x = v.x / 100, y = v.y / 100, title = v.title,
        key = ("via:%d:%.1f:%.1f>%s"):format(v.map, v.x, v.y, target.key),
    }
end

-- Hands the current step to the engine. The engine refuses calls in combat, so a refused one is tried again.
function Nav:Push()
    local api = self.api
    if not (api and QF.db.nav) then return end
    local target = viaRoad(stepTarget(QF:CurrentStep()))
    if not target then
        if self.sent then pcall(api.Cancel, OWNER) end
        self.sent, self.pending = nil, nil
        return
    end
    if self.sent == target.key then return end
    local ok, accepted = pcall(api.Navigate, OWNER, target.map, target.x, target.y, target.title, "quest")
    if ok and accepted then
        self.sent, self.pending, self.docked = target.key, nil, nil
        self.journey, self.read = nil, 0
    else
        self.pending = true
        self:Retry()
    end
end

function Nav:Retry()
    if self.retrying then return end
    self.retrying = true
    C_Timer.After(RETRY, function()
        self.retrying = false
        if self.pending then self:Push() end
    end)
end

function Nav:Stop()
    if self.api and self.sent then pcall(self.api.Cancel, OWNER) end
    self.sent, self.pending, self.journey = nil, nil, nil
end

-- The engine's journey and next turn, while it guides our step. Read at most twice a second.
function Nav:Read()
    if not (self:Active() and self.sent) then return nil end
    local now = GetTime()
    if self.journey ~= nil and now - (self.read or 0) < REFRESH then return self.journey or nil end
    self.read = now
    local okJ, journey = pcall(self.api.Journey)
    local okG, guidance = pcall(self.api.Guidance)
    if not (okJ and type(journey) == "table" and journey.owner == OWNER) then
        self.journey = false
        return nil
    end
    journey.guidance = okG and type(guidance) == "table" and guidance.owner == OWNER and guidance or nil
    self.journey = journey
    return journey
end

function Nav:OnTaxi()
    local taxi = UnitOnTaxi and UnitOnTaxi("player")
    return not (issecretvalue and issecretvalue(taxi)) and taxi and true or false
end

-- Where a ride leg sends you: the flight master or dock until you're on your way, then where it goes.
-- A flight starts as you take off; a boat can't be told from the pier, so reaching its dock is enough.
function Nav:RideTarget(leg)
    if leg.mode == "flight" then
        return self:OnTaxi() and leg.to or leg.from
    end
    local from = leg.from
    if not (from and from.map and from.x and from.y) then return leg.to end
    local key = ("%d:%.3f:%.3f"):format(from.map, from.x, from.y)
    if key ~= self.docked then
        local d = QF:DistanceTo({ map = from.map, x = from.x * 100, y = from.y * 100 })
        if d and d <= DOCK then self.docked = key end
    end
    return key == self.docked and leg.to or from
end

-- The point the arrow should aim at: the end of the leg under way, so a walk points at the flight master, the dock
-- or the step itself, never at a turn on a road you didn't take. Nil means use Paths.lua.
function Nav:Next()
    -- a passed checkpoint moves the target on
    local step = QF:CurrentStep()
    if step and step.via and not InCombatLockdown() then self:Push() end
    local journey = self:Read()
    if not journey then return nil end
    local leg = journey.legs and journey.legs[1]
    -- a Hearthstone or teleport is cast where you stand: until you cast it the arrow keeps to the way on foot,
    -- and the step card still offers the ride
    if leg and leg.mode == "teleport" then return nil end
    local label = leg and journey.legs[2] and plainText(leg.text) or nil
    local point
    if leg and leg.mode ~= "walk" then
        point = self:RideTarget(leg)
    elseif leg then
        point = leg.to
    else
        local g = journey.guidance
        point = g and g.point
    end
    if not (point and point.map and point.x and point.y) then return nil end
    return point.map, point.x * 100, point.y * 100, label or (leg and plainText(leg.text)), journey.secondsLeft
end

local function minutes(seconds)
    if not seconds or seconds < 60 then return nil end
    return ("%d min"):format(math.floor(seconds / 60 + 0.5))
end

-- For the step card: the rides on the way ("Fly to Darkshire") and the time left. Nil route while it's all on foot.
function Nav:Summary()
    local journey = self:Read()
    if not journey then return nil end
    local rides = {}
    for _, leg in ipairs(journey.legs or {}) do
        if leg.mode ~= "walk" and #rides < 2 then
            local text = plainText(leg.text)
            if #rides > 0 then text = text:gsub("^%u", string.lower) end
            table.insert(rides, text)
        end
    end
    return #rides > 0 and table.concat(rides, ", then ") or nil, minutes(journey.secondsLeft)
end

function Nav:Status()
    if not QF.db.nav then return "Off: the arrow uses Questfarer's own checkpoints." end
    if self.api then
        return self.source == "standalone" and "On, using your Shortest Path Forever addon."
            or "On, using Questfarer Navigation."
    end
    if self.failed then return "Not running (" .. self.failed .. "): the arrow uses Questfarer's own checkpoints." end
    return "Starting."
end

function Nav:Apply()
    if QF.db.nav then
        self.failed = nil
        if self.api then
            self:Push()
        elseif self.source then
            self:Attach(0)
        else
            self:Start()
        end
    else
        self:Stop()
    end
    if QF.NavLine then QF.NavLine:Refresh() end
end

hooksecurefunc(QF, "OnStepChanged", function() Nav:Push() end)
hooksecurefunc(QF, "OnStepMoved", function() Nav:Push() end)

hooksecurefunc(QF, "SettingsChanged", function()
    if QF.db.nav == Nav.applied then return end
    Nav.applied = QF.db.nav
    Nav:Apply()
end)

QF:On("PLAYER_LOGIN", function()
    if QF.db.nav == nil then QF.db.nav = true end
    Nav.applied = QF.db.nav
    Nav:Start()
end)

QF:On("PLAYER_REGEN_ENABLED", function()
    if Nav.pending then Nav:Push() end
end)

-- a road detour (VIA) ends at the zone border
QF:On("ZONE_CHANGED_NEW_AREA", function() Nav:Push() end)
