-- DDS Multiplayer (co-op): the player's own look at their hideouts.
--
-- A hideout can have a colour, and it can be put away:
--   on the map (M), a right click on a hideout's icon gives it the next colour of a short row
--     (after the last, the game's own again); a left click puts it away or brings it back.
--   A hideout put away is faint on the map, has no icon over it in the world, none from the
--     Kowloon locator, and is not offered where things are sent to a hideout (the furniture and
--     equipment shops' delivery, the apartment's "move items").
-- This is each player's own (it is kept with the player's other choices, coop/colours.lua),
-- nothing of it is sent: who rents many rooms in Kowloon keeps the list short, and two players
-- can tell their places apart.
--
-- The icon a rented hideout has over it in the world is the rent area's own. The city's rooms
-- go without it while the Kowloon locator draws them (its icons stand in for it); with the
-- locator's markers put away, or set to people only, they have it again.

local Core = require("core")
local World = require("coop.world")
local Colours = require("coop.colours")

local log, valid = Core.log, Core.valid

local Hideouts = {}

local GEN = (rawget(_G, "DDSMP_HIDEOUTS_GEN") or 0) + 1
_G.DDSMP_HIDEOUTS_GEN = GEN
local function live() return rawget(_G, "DDSMP_HIDEOUTS_GEN") == GEN end

Hideouts.ROW = { "FF3B30", "FF8A1C", "F0C419", "5FC23A", "2EC4B6", "3D6BFF", "8A4DFF", "E04FB0", "F2F2F2" }
Hideouts.FAINT = 0.5            -- how much of a hideout put away is left on the map
Hideouts.MATCH = 400            -- a map icon belongs to the hideout within this of it (cm)
Hideouts.STILL = 6              -- a click: the mouse moved less than this between down and up
Hideouts.YELLOW = { R = 1, G = 0.7157, B = 0, A = 1 }      -- the map's own colour of a hideout

local AREA = "/Game/Interactive/rentAppartmentArea.rentAppartmentArea_C"
local EQ = "/Game/GUI/EquipmentShopping/EquipmentShopInterfaceWidget.EquipmentShopInterfaceWidget_C"
local MODE = "/Game/AppartmentSystem/appartmentModeWidget.appartmentModeWidget_C"

---------------------------------------------------------------- what the player chose

local function all()
    local t = Colours.pref("hideouts")
    return type(t) == "table" and t or {}
end

local function write(id, change)
    local now = {}
    for k, v in pairs(all()) do now[k] = { hex = v.hex, hidden = v.hidden } end
    local e = now[id] or {}
    change(e)
    now[id] = (e.hex or e.hidden) and e or nil
    Colours.setPref("hideouts", now)
end

function Hideouts.hidden(id) local e = all()[id] return e ~= nil and e.hidden == true end
function Hideouts.hex(id) local e = all()[id] return e and e.hex or nil end
function Hideouts.colour(id)
    local hex = Hideouts.hex(id)
    return hex and Colours.fromHex(hex) or nil
end

function Hideouts.toggle(id)
    write(id, function(e) e.hidden = (not e.hidden) or nil end)
    Hideouts.changed = os.clock()
    return Hideouts.hidden(id)
end

function Hideouts.nextColour(id)
    local at = 0
    local hex = Hideouts.hex(id)
    for i, h in ipairs(Hideouts.ROW) do if h == hex then at = i end end
    local to = Hideouts.ROW[at + 1]
    write(id, function(e) e.hex = to end)
    Hideouts.changed = os.clock()
    return to
end

function Hideouts.setColour(id, hex)
    hex = hex and Colours.clean(hex) or nil
    write(id, function(e) e.hex = hex end)
    Hideouts.changed = os.clock()
end

---------------------------------------------------------------- the hideouts in the world

local areas, areasAt = {}, -100

local function idOf(a)
    local id = nil
    pcall(function() id = a.HideoutID:ToString() end)
    return id ~= "" and id or nil
end

-- The rented hideouts: { actor, id, x, y }, looked up again every two seconds.
local function rented()
    local now = os.clock()
    if now - areasAt < 2 then return areas end
    areasAt = now
    local out = {}
    for _, a in ipairs(Core.actors(AREA) or {}) do
        pcall(function()
            if valid(a) and (a.areaRented == true or a.areaForever == true) then
                local id = idOf(a)
                if id then
                    local l = a:K2_GetActorLocation()
                    out[#out + 1] = { actor = a, id = id, x = l.X, y = l.Y }
                end
            end
        end)
    end
    areas = out
    return out
end
Hideouts.rented = rented

local function locatorDraws()
    if not (World.extras() and Core.experimental and Core.experimental("KowloonLocator")) then return false end
    if Colours.pref("kowloonMarksOff") == true then return false end
    return Colours.pref("kowloonMarks") ~= "people"
end

-- The icons over the hideouts: coloured, away for the ones put away (and for the city's rooms
-- the locator draws).
local shown = {}                -- id -> what was last set ("hide", or the colour's hex, or "")
Core.every(1, function()
    if not live() or not World.player() then return end
    local draws = nil
    for _, e in ipairs(rented()) do
        pcall(function()
            local m = e.actor.marker
            if not valid(m) then return end
            local hide = Hideouts.hidden(e.id)
            if not hide and e.id:sub(1, 13) == "DDSMP-KOWLOON" then
                if draws == nil then draws = locatorDraws() end
                hide = draws
            end
            local want = hide and "hide" or (Hideouts.hex(e.id) or "")
            local key = e.id .. tostring(m:GetAddress())
            if shown[key] == want then return end
            shown[key] = want
            m:SetHiddenInGame(hide, false)
            if not hide then
                local w = m:GetUserWidgetObject()
                if valid(w) and valid(w.Image_0) then
                    w.Image_0:SetColorAndOpacity(Hideouts.colour(e.id) or { R = 1, G = 1, B = 1, A = 1 })
                end
            end
        end)
    end
end)

---------------------------------------------------------------- the map

local MAP = "/Game/GUI/WorldMap/worldMapWidget.worldMapWidget_C"
local MARKER = "/Game/GUI/WorldMap/worldMapUI_Marker.worldMapUI_Marker_C"

local press = nil               -- { left, id, x, y } from a button going down over a hideout's icon
local over = nil                -- the hideout whose icon the mouse is on, as the last frame saw it
local entered = nil             -- { address, id }: the icon the mouse went onto and has not left

-- The hideout a map icon stands for: the map lays the world out as (y, -x) times its scale.
local function hideoutOf(map, w)
    local id = nil
    pcall(function()
        local scale = map.mapScale
        local p = w.basePostion
        if not scale or scale == 0 then return end
        local wx, wy = -p.Y / scale, p.X / scale
        local best = Hideouts.MATCH ^ 2
        for _, e in ipairs(rented()) do
            local d = (e.x - wx) ^ 2 + (e.y - wy) ^ 2
            if d < best then best, id = d, e.id end
        end
    end)
    return id
end
Hideouts.hideoutOf = hideoutOf

-- (the map sets its icons up again now and then: what the icon has is looked at every time)
local function paint(w, id)
    local want = Hideouts.colour(id) or Hideouts.YELLOW
    local faint = Hideouts.hidden(id) and Hideouts.FAINT or 1
    local c = w.icon.ColorAndOpacity
    if math.abs(c.R - want.R) > 0.01 or math.abs(c.G - want.G) > 0.01 or math.abs(c.B - want.B) > 0.01 then
        w.icon:SetColorAndOpacity(want)
    end
    if math.abs(w.RenderOpacity - faint) > 0.01 then w:SetRenderOpacity(faint) end
end

local icons, iconsAt = {}, 0      -- widget address -> its hideout, or false

local function theMap() return Core.widgetsNamed("worldMapWidget_C", true)[1] end

-- How far the map has been pulled: a drag moves it, a click does not.
local function pulled(map)
    local x, y = nil, nil
    pcall(function()
        local t = map.worldMapImage.RenderTransform.Translation
        x, y = t.X, t.Y
    end)
    return x, y
end

Core.onTick(function()
    if not live() or not World.player() then return end
    local open = false
    pcall(function() open = World.player().mapOpen == true end)
    if not open then
        press, over, entered, icons = nil, nil, nil, {}
        return
    end
    local map = theMap()
    if not valid(map) then return end
    local now = nil
    local clock = os.clock()
    if clock >= iconsAt then icons, iconsAt = {}, clock + 0.5 end
    -- (every marker widget on screen: the map's own list does not always hold the ones it shows)
    for _, w in ipairs(Core.widgetsNamed("worldMapUI_Marker_C", true)) do
        pcall(function()
            if valid(w) and w.isCustom ~= true and w:IsVisible() then
                -- (which hideout an icon is, and its colour: twice a second; the mouse every time)
                local address = w:GetAddress()
                local id = icons[address]
                if id == nil then
                    id = hideoutOf(map, w) or false
                    icons[address] = id
                    if id then paint(w, id) end
                end
                if id then
                    if not now and (w:IsHovered() or (valid(w.icon) and w.icon:IsHovered())) then now = id end
                end
            end
        end)
    end
    over = now
end)

-- The mouse goes onto an icon and off it: the icon's own word for it.
Core.Hooks.add(MARKER .. ":OnMouseEnter", function(ctx)
    if not live() then return end
    pcall(function()
        local w = ctx:get()
        local map = theMap()
        if not valid(w) or not valid(map) or w.isCustom == true then return end
        local id = hideoutOf(map, w)
        entered = id and { address = w:GetAddress(), id = id } or nil
    end)
end)
Core.Hooks.add(MARKER .. ":OnMouseLeave", function(ctx)
    if not live() or not entered then return end
    pcall(function() if ctx:get():GetAddress() == entered.address then entered = nil end end)
end)

-- The buttons: the map takes every press on it for itself, so the player's controller never
-- sees one. The map is told of the press and of the release, and so is this.
function Hideouts.mapDown(map)
    press = nil
    local id = over or (entered and entered.id)
    if not id then return end
    local left = false
    -- (the map starts a drag on the left button only)
    pcall(function() left = map.mouseIsDraging == true end)
    local x, y = pulled(map)
    press = { left = left, id = id, x = x, y = y, at = os.clock() }
end

function Hideouts.mapUp(map)
    local p = press
    press = nil
    if not p then return end
    local x, y = pulled(map)
    local still = not (x and p.x) or (math.abs(x - p.x) < Hideouts.STILL and math.abs(y - p.y) < Hideouts.STILL)
    local id = over or (entered and entered.id)
    if not still or id ~= p.id then return end
    if p.left then Hideouts.toggle(p.id) else Hideouts.nextColour(p.id) end
    Hideouts.clicks = (Hideouts.clicks or 0) + 1
end

-- (for test scripts: the icon the mouse is taken to be on)
function Hideouts.testOver(w, id) entered = id and { address = w:GetAddress(), id = id } or nil end

Core.Hooks.add(MAP .. ":OnMouseButtonDown", function(ctx)
    if not live() or not World.player() then return end
    local map = ctx:get()
    if valid(map) then pcall(Hideouts.mapDown, map) end
end)
Core.Hooks.add(MAP .. ":OnMouseButtonUp", function(ctx)
    if not live() or not World.player() then return end
    local map = ctx:get()
    if valid(map) then pcall(Hideouts.mapUp, map) end
end)

---------------------------------------------------------------- where things are sent to a hideout

-- The shops' delivery list: a row's Index is its hideout's place in the shop's own list.
Core.Hooks.add(EQ .. ":renderAppartments", function(ctx)
    if not live() or not World.player() then return end
    local w = ctx:get()
    pcall(function()
        if not valid(w) or not valid(w.ListOfHideouts) then return end
        local first, chosenAway = nil, false
        for i = 0, w.ListOfHideouts:GetChildrenCount() - 1 do
            local row = w.ListOfHideouts:GetChildAt(i)
            local area = w.CurHideoutList[row.Index + 1]
            local id = valid(area) and idOf(area) or nil
            if id and Hideouts.hidden(id) then
                row:SetVisibility(1)
                if w.selectedDeliveryIndex == row.Index then chosenAway = true end
            elseif first == nil then
                first = row.Index
            end
        end
        -- (what was chosen is one put away: the first that is left, and the list drawn again)
        if chosenAway and first ~= nil then
            w.selectedDeliveryIndex = first
            w:renderAppartments()
        end
    end)
end)

-- The apartment's "move items" list: every row knows its hideout.
Core.Hooks.add(MODE .. ":ShowShipmentPanel", function(ctx)
    if not live() or not World.player() then return end
    local w = ctx:get()
    pcall(function()
        if not valid(w) or not valid(w.appartmentList) then return end
        for i = 0, w.appartmentList:GetChildrenCount() - 1 do
            local row = w.appartmentList:GetChildAt(i)
            local area = row.AppartmentRef
            local id = valid(area) and idOf(area) or nil
            if id and Hideouts.hidden(id) then row:SetVisibility(1) end
        end
    end)
end)

return Hideouts
