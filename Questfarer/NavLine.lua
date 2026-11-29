-- Questfarer - NavLine: the route to the current step on the world map, as dots flowing along it

local _, ns = ...
local QF = ns.QF
local W = QF.W

local Line = {}
QF.NavLine = Line

local TICK = 1 / 30    -- seconds between frames of the flow
local REBUILD = 0.5    -- seconds between reads of the route
-- on screen, however far the map is zoomed
local DOT = 7
local SPACING = { walk = 20, ride = 34 }
local SPEED = 28       -- pixels a second
local MAX_DOTS = 300
local LATER = 0.45     -- alpha of the legs after the one under way

local GOLD = { 0.95, 0.77, 0.35 }
local SKY = { 0.45, 0.78, 1 }
local SEA = { 0.40, 0.86, 0.80 }
local KIND = {
    walk = { color = GOLD },
    flight = { color = SKY },
    boat = { color = SEA },
    zeppelin = { color = SEA },
    passage = { color = SEA },
}

local function plain(v)
    if v == nil or (issecretvalue and issecretvalue(v)) then return nil end
    return v
end

-- a place { map, x, y } (0-1) on the map being shown, in 0-1 of that map, or nil
local function project(place, mapID)
    if not (place and place.map and place.x and place.y) then return nil end
    if place.map == mapID then return place.x, place.y end
    if not (C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos) then return nil end
    local cont, world = C_Map.GetWorldPosFromMapPos(place.map, CreateVector2D(place.x, place.y))
    if not (cont and world) then return nil end
    local _, pos = C_Map.GetMapPosFromWorldPos(cont, world, mapID)
    if not pos then return nil end
    return pos:GetXY()
end

local function playerOn(mapID)
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return nil end
    local x, y = pos:GetXY()
    x, y = plain(x), plain(y)
    if not x or (x == 0 and y == 0) then return nil end
    return x, y
end

-- the route as runs of points, each run one leg: the leg under way first, along the engine's walk
function Line:Runs(mapID)
    local journey = QF.Nav and QF.Nav:Read()
    if not journey then return {} end
    local runs = {}
    local first = journey.legs and journey.legs[1]
    if first and first.mode ~= "walk" and QF.Nav:RideTarget(first) == first.from then
        -- the few steps to the flight master or dock, before the ride itself
        local px, py = playerOn(mapID)
        local fx, fy = project(first.from, mapID)
        if px and fx then
            table.insert(runs, { pts = { { px, py }, { fx, fy } }, kind = KIND.walk })
        end
    end
    for i, leg in ipairs(journey.legs or {}) do
        local kind = KIND[leg.mode]
        if kind then
            local pts = {}
            local g = journey.guidance
            if i == 1 and leg.mode == "walk" and g and g.waypoints then
                local px, py = playerOn(mapID)
                if px then table.insert(pts, { px, py }) end
                for k = g.index or 1, #g.waypoints do
                    local x, y = project(g.waypoints[k], mapID)
                    if x then table.insert(pts, { x, y }) end
                end
            else
                local fx, fy = project(leg.from, mapID)
                local tx, ty = project(leg.to, mapID)
                if fx and tx then
                    pts[1], pts[2] = { fx, fy }, { tx, ty }
                end
            end
            if #pts >= 2 then
                table.insert(runs, { pts = pts, kind = kind, later = i > 1, ride = leg.mode ~= "walk" })
            end
        end
    end
    return runs
end

function Line:Shown()
    if not (QF.db.navLine and QF.Nav and QF.Nav:Active()) then return false end
    -- the standalone addon draws its own line unless its player turned it off
    if QF.Nav.source == "standalone" then
        local db = ShortestPathForeverDB
        return type(db) == "table" and db.mapLine == false
    end
    return true
end

function Line:Create(canvas)
    local f = CreateFrame("Frame", nil, canvas)
    f:SetAllPoints(canvas)
    self.frame, self.dots = f, {}
    local elapsed, since = 0, 0
    f:SetScript("OnUpdate", function(frame, dt)
        elapsed, since = elapsed + dt, since + dt
        local ok, err = true, nil
        if since >= REBUILD then
            since = 0
            ok, err = pcall(self.Build, self)
        end
        if ok and elapsed >= TICK then
            elapsed = 0
            ok, err = pcall(self.Flow, self)
        end
        if not ok then
            -- one report, then the line stays off until the next /reload
            frame:SetScript("OnUpdate", nil)
            frame:Hide()
            QF:Debug("Route line stopped:", err)
        end
    end)
end

-- canvas pixels for every run
function Line:Build()
    local map = _G.WorldMapFrame
    local canvas = self.frame:GetParent()
    local mapID = map:GetMapID()
    local w, h = canvas:GetWidth(), canvas:GetHeight()
    self.scale = canvas:GetEffectiveScale() / UIParent:GetEffectiveScale()
    self.runs = self:Shown() and mapID and self:Runs(mapID) or {}
    for _, run in ipairs(self.runs) do
        local px, len = {}, { 0 }
        for k, p in ipairs(run.pts) do
            px[k] = { p[1] * w, -p[2] * h }
            if k > 1 then
                local dx, dy = px[k][1] - px[k - 1][1], px[k][2] - px[k - 1][2]
                len[k] = len[k - 1] + math.sqrt(dx * dx + dy * dy)
            end
        end
        run.px, run.len = px, len
    end
    if #self.runs == 0 then
        for _, d in ipairs(self.dots) do d:Hide() end
    end
end

local function pointAt(run, d)
    local len, px = run.len, run.px
    for k = 2, #len do
        if d <= len[k] then
            local seg = len[k] - len[k - 1]
            local t = seg > 0 and (d - len[k - 1]) / seg or 0
            return px[k - 1][1] + (px[k][1] - px[k - 1][1]) * t, px[k - 1][2] + (px[k][2] - px[k - 1][2]) * t
        end
    end
end

-- dots running along every leg, towards the step
function Line:Flow()
    local runs, s = self.runs, self.scale or 1
    if not runs or #runs == 0 then return end
    local now = GetTime()
    local n = 0
    for _, run in ipairs(runs) do
        local total = run.len[#run.len]
        local gap = (run.ride and SPACING.ride or SPACING.walk) / s
        local d = (now * SPEED / s) % gap
        local c, a = run.kind.color, run.later and LATER or 1
        while d <= total and n < MAX_DOTS do
            local x, y = pointAt(run, d)
            if x then
                n = n + 1
                local dot = self.dots[n]
                if not dot then
                    dot = self.frame:CreateTexture(nil, "OVERLAY")
                    dot:SetTexture(W.MEDIA .. "shape_circle.tga")
                    self.dots[n] = dot
                end
                local size = (run.ride and DOT + 1 or DOT - 2) / s
                dot:SetSize(size, size)
                -- fading in at the start of each leg
                local fade = math.min(1, d / (gap * 1.5))
                dot:SetVertexColor(math.min(1, c[1] + 0.25), math.min(1, c[2] + 0.25), math.min(1, c[3] + 0.25),
                    a * (0.35 + 0.65 * fade))
                dot:ClearAllPoints()
                dot:SetPoint("CENTER", self.frame, "TOPLEFT", x, y)
                dot:Show()
            end
            d = d + gap
        end
    end
    for i = n + 1, #self.dots do self.dots[i]:Hide() end
end

function Line:Refresh()
    local map = _G.WorldMapFrame
    local canvas = map and map.ScrollContainer and map.ScrollContainer.Child
    if not (canvas and map:IsShown()) then return end
    if not self.frame then self:Create(canvas) end
    W.AboveMap(self.frame, canvas, 1)
    self:Build()
    self:Flow()
end

local function refresh()
    local ok, err = pcall(Line.Refresh, Line)
    if not ok then QF:Debug("Route line:", err) end
end

QF:On("PLAYER_LOGIN", function()
    if QF.db.navLine == nil then QF.db.navLine = true end
    local map = _G.WorldMapFrame
    if map then
        map:HookScript("OnShow", refresh)
        if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", refresh) end
        if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", refresh) end
    end
end)
