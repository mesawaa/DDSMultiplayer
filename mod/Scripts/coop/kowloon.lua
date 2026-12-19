-- Kowloon: the walled city of the Kowloon City addon as three sale areas of the game.
--
-- The addon (a mod of its own, ../KowloonCity) puts the city's walls, rooms and people into
-- the world; it knows nothing of the game's areas. Here the city becomes three areas side by
-- side, west to east: "West Kowloon", "Mid Kowloon", "East Kowloon":
--
--   - the game's own actors of a sale area are put into each: a DrugSaleArea with the places
--     where clients wait, a box in which tags count for it (its third of the city: any wall
--     can be sprayed on, the addon makes its walls of the kind the game asks for), and the
--     rooms that can be rented, each with the area the game rents and the camera it shows;
--   - the areas themselves (their rows in the game's table, their entries in the sale area
--     manager's lists, unlocking, their clients, what a save may hold of them, the maps) are
--     areas coop/bends.lua looks after: they are handed over to that.
--
-- Where things are comes from the addon: city.zone in its folder (written with the city by
-- its generator) lists the city's box, the areas' shares of it, the waiting places and the
-- rooms; state.txt says whether the city is in the world. Without the addon nothing here
-- does anything.
--
-- Nothing of it goes into a save (see coop/bends.lua).

local Core = require("core")
local Repl = require("coop.repl")
local Bends = require("coop.bends")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KOWLOON_GEN") or 0) + 1
_G.DDSMP_KOWLOON_GEN = GEN
local function live() return rawget(_G, "DDSMP_KOWLOON_GEN") == GEN end

local Kowloon = {}
Kowloon.DIR = Core.MOD_DIR .. "/../KowloonCity"

-- The areas, west to east (the order city.zone has their shares of the city in). Three times the clients
-- and dealers of the game's fullest areas (those have two to four clients and one or two
-- dealers). What sells: the list of the row an area starts as, with these numbers. The middle
-- one, with the way in, comes first; then the west one once the middle has respect, then the
-- east one once the west has.
local DEMAND = { ["DRUG-MARIHUANA"] = { 1.0, 1.0 }, ["DRUG-AMPHETAMINE"] = { 1.2, 1.0 }, ["DRUG-HEROIN"] = { 1.6, 1.3 }, ["DRUG-METH"] = { 1.2, 1.2 },
                 ["DRUG-DMT"] = { 0.4, 1.0 }, ["DRUG-MUSHROOMS"] = { 0.5, 1.0 }, ["DRUG-LSD"] = { 0.4, 1.0 } }
Kowloon.ZONES = {
    { id = "KOWLOON_WEST", name = "West Kowloon", group = "kowloon", from = "CEMETERY01", level = 16, after = "KOWLOON_MID", respect = 500,
      gain = 1.0, quality = 0.5, clients = 12, dealers = 6, every = 120, demand = DEMAND },
    { id = "KOWLOON_MID", name = "Mid Kowloon", group = "kowloon", from = "CEMETERY01", level = 15, after = "OLD_TOWN01", respect = 700,
      gain = 1.0, quality = 0.5, clients = 12, dealers = 6, every = 120, demand = DEMAND },
    { id = "KOWLOON_EAST", name = "East Kowloon", group = "kowloon", from = "CEMETERY01", level = 17, after = "KOWLOON_WEST", respect = 500,
      gain = 1.0, quality = 0.5, clients = 12, dealers = 6, every = 120, demand = DEMAND },
}

-- The apartments Mike sells in the city: three whole top floors, by the key city.zone has for
-- each (`from`: the game's hideout whose row an apartment's row starts as: what a hideout adds
-- to its area comes with it; `save`: a save station hangs in it; `picture`: its picture in the
-- game's lists, under assets/kowloon). The addon clears such a floor of its inner walls and of
-- what stood on it; the way in is its stairs. A key city.zone does not have is a floor the
-- city was made without. Every other room to live in is had with a key: coop/kkeys.lua.
-- `boosts`: what it adds to its area in place of the row's numbers (coop/bends.lua HB).
Kowloon.HIDEOUTS = {
    mike1 = { id = "DDSMP-KOWLOON-FLOOR-W", from = "HIDEOUT-STING-BUILDING-FLOOR", boosts = { clients = 4, dealers = 2 }, name = "West Kowloon top floor", level = 18, price = 6500, sort = 30, save = true,
        picture = "../kowloon/hideout_top", text = "A whole floor under the roof of a West Kowloon block. Nobody above, nobody passing through." },
    mike2 = { id = "DDSMP-KOWLOON-FLOOR-E", from = "HIDEOUT-STING-BUILDING-FLOOR", boosts = { clients = 4, dealers = 2 }, name = "East Kowloon top floor", level = 20, price = 6500, sort = 32, save = true,
        picture = "../kowloon/hideout_big", text = "A whole floor under the roof of an East Kowloon block. Nobody above, nobody passing through." },
    mike3 = { id = "DDSMP-KOWLOON-FLOOR-M", from = "HIDEOUT-STING-BUILDING-FLOOR", boosts = { clients = 4, dealers = 2 }, name = "Mid Kowloon top floor", level = 16, price = 4500, sort = 31, save = true,
        picture = "../kowloon/hideout_w2", text = "The top floor of a Mid Kowloon block, all of it. Smaller than the other two." },
}

local POINT = "/Game/Interactive/DrugSale/DrugSalePoint.DrugSalePoint_C"
local AREA = "/Game/Interactive/DrugSale/DrugSaleArea.DrugSaleArea_C"
local GIZMO = "/Game/TerritorySpraying/sprayAreaGizmo.sprayAreaGizmo_C"
local RENT = "/Game/Interactive/rentAppartmentArea.rentAppartmentArea_C"
local PICKER = "/Game/AppartmentSystem/appartmentWallPicker.appartmentWallPicker_C"
local VIEWER = "/Game/AppartmentSystem/appartmentViewerPawn.appartmentViewerPawn_C"
local STATION = "/Game/Interactive/saveStation.saveStation_C"
local PLAIN = "/Script/Engine.StaticMeshActor"
local CUBE = "/Engine/BasicShapes/Cube.Cube"
local KINDS = "/Game/PhysicalMaterials/"

local S = { world = nil, made = false, areas = {}, hides = {}, lookAt = 0, told = {} }

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

-- A property set from text, the way the engine reads a default (names, vectors, arrays).
local function importText(o, name, text)
    local done = false
    local c = o:GetClass()
    for _ = 1, 12 do
        if done or not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                if not done and p:GetFName():ToString() == name then
                    done = pcall(function() p:ImportText(text, p:ContainerPtrToValuePtr(o), 0, o) end)
                end
            end)
        end)
        local ok, super = pcall(function() return c:GetSuperStruct() end)
        if not ok then break end
        c = super
    end
    return done
end

local function setArray(o, name, objects)
    local none = {}
    for i = 1, #objects do none[i] = "None" end
    if not importText(o, name, "(" .. table.concat(none, ",") .. ")") then return false end
    local ok = true
    for i, a in ipairs(objects) do
        if not pcall(function() o[name][i] = a end) then ok = false end
    end
    return ok
end

-- One of the game's actors put into the world; nothing of it may go into the game's save.
local function spawn(world, path, x, y, z, yaw)
    local class = asset(path)
    if not class then error("no class " .. path) end
    local a = world:SpawnActor(class, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw or 0, Roll = 0 })
    if not valid(a) then error("nothing made of " .. path) end
    for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = a[k] if valid(c) then c:K2_DestroyComponent(a) end end)
    end
    return a
end

---------------------------------------------------------------- what the addon says

-- "in <number>" while the city is in the world (the number changes each time it comes in)
local function cityIn()
    local f = io.open(Kowloon.DIR .. "/state.txt", "r")
    if not f then return nil end
    local line = f:read("l") or ""
    f:close()
    return line:match("^in%s+(%S+)")
end

-- The addon says "home" before that when a save is loaded inside the city: what is round the
-- player is in, the rest is still being built. Enough for the areas and the rented rooms.
local function homeIn()
    local f = io.open(Kowloon.DIR .. "/state.txt", "r")
    if not f then return false end
    local line = f:read("l") or ""
    f:close()
    return line:match("^home") ~= nil or line:match("^in%s") ~= nil
end

-- city.zone: B the city's box, Z an area's share of it (y from, to; west to east), S a place
-- where a client waits, H a room to rent, V a bare room the mod sets up itself (the slot
-- machines, the dance floor, the barber, the shop: key, floor, middle, half sizes, door)
local function sites()
    local f = io.open(Kowloon.DIR .. "/city.zone", "r")
    if not f then return nil end
    local out = { points = {}, rooms = {}, parts = {}, venues = {} }
    for line in f:lines() do
        local kind, rest = line:match("^(%u) (.*)$")
        local v = {}
        for w in (rest or ""):gmatch("%S+") do v[#v + 1] = tonumber(w) or w end
        if kind == "B" and #v >= 6 then
            out.box = { x0 = v[1], x1 = v[2], y0 = v[3], y1 = v[4], z0 = v[5], z1 = v[6] }
        elseif kind == "Z" and #v >= 2 then
            out.parts[#out.parts + 1] = { y0 = v[1], y1 = v[2] }
        elseif kind == "S" and #v >= 4 then
            out.points[#out.points + 1] = { x = v[1], y = v[2], z = v[3], night = v[4] == 1 }
        elseif kind == "V" and #v >= 10 then
            out.venues[v[1]] = { key = v[1], level = v[2], x = v[3], y = v[4], floor = v[5] - 140, hx = v[6], hy = v[7], dx = v[9], dy = v[10] }
        elseif kind == "H" and #v >= 10 then
            out.rooms[#out.rooms + 1] = { key = v[1], level = v[2], x = v[3], y = v[4], z = v[5], hx = v[6], hy = v[7], hz = v[8], dx = v[9], dy = v[10],
                station = #v >= 14 and { v[11], v[12], v[13], v[14] } or nil }
        elseif kind == "F" and #v >= 1 then
            out.whole = out.whole or {}
            out.whole[v[1]] = #v >= 11 and { x0 = v[8], x1 = v[9], y0 = v[10], y1 = v[11] } or true
        end
    end
    f:close()
    -- (F: a whole floor; its door is where the stairs come up; the box of its stairs)
    for _, r in ipairs(out.rooms) do
        r.whole = out.whole and out.whole[r.key] or nil
        if type(r.whole) == "table" then r.stair = r.whole end
    end
    if not out.box or #out.points == 0 then return nil end
    -- (a city.zone without shares: equal ones)
    if #out.parts ~= #Kowloon.ZONES then
        out.parts = {}
        local w = (out.box.y1 - out.box.y0) / #Kowloon.ZONES
        for k = 1, #Kowloon.ZONES do out.parts[k] = { y0 = out.box.y0 + (k - 1) * w, y1 = out.box.y0 + k * w } end
    end
    return out
end

-- which of the areas a place is in
local function partAt(city, y)
    for k, q in ipairs(city.parts) do
        if y < q.y1 or k == #city.parts then return k end
    end
end

---------------------------------------------------------------- the game's actors of the area

local function vector(x, y, z) return string.format("(X=%.1f,Y=%.1f,Z=%.1f)", x, y, z) end

-- Furniture goes only where the line of the player's view meets a surface of the game's
-- "floor", "wall" or "ceiling" kind, and the city's floors and walls are of none of them. A
-- room to rent is lined with unseen plates of those kinds, a finger off its own surfaces: only
-- the view's line meets them (nobody walks into them, nothing rests on them), so that things
-- can be put on the floor, hung on the walls and from the ceiling. No plate across the door.
local ROOM_UP = 140          -- from a room's middle to its floor and to its ceiling
local plates = nil            -- (while a room is lined: the plates made, for whoever wants them)
local function plate(world, kind, x, y, z, sx, sy, sz)
    if sx < 2 and sy < 2 then return end
    local a = world:SpawnActor(StaticFindObject(PLAIN), { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then error("no plate") end
    a:SetMobility(2)
    local c = a.StaticMeshComponent
    c:SetStaticMesh(asset(CUBE))
    a:SetActorScale3D({ X = sx / 100, Y = sy / 100, Z = sz / 100 })
    local m = asset(KINDS .. kind .. "PhysMat." .. kind .. "PhysMat")
    if m then c:SetPhysMaterialOverride(m) end
    c:SetCollisionEnabled(1)
    c:SetCollisionResponseToAllChannels(0)
    c:SetCollisionResponseToChannel(3, 2)
    c:SetCollisionResponseToChannel(4, 2)
    c:SetCastShadow(false)
    a:SetActorHiddenInGame(true)
    if plates then plates[#plates + 1] = a end
    return a
end

-- The walls a room's door may be in: the sides the tile inside the door lies at
-- ({ N, S, W, E }: north is the higher x, west the lower y).
local function doorSides(r)
    return { N = math.abs(r.dx - (r.x + r.hx)) < 60, S = math.abs(r.dx - (r.x - r.hx)) < 60,
             W = math.abs(r.dy - (r.y - r.hy)) < 60, E = math.abs(r.dy - (r.y + r.hy)) < 60 }
end

-- The top of what a room stands on, as the view's line meets it (a room on the street stands on
-- the map's own ground, a little above or below where the city puts its floor, and that ground
-- may come in only after the room is made): the highest of four points half way to the corners,
-- near where the floor should be; nil when nothing is met. The room's own floor plate is let
-- through meanwhile.
local KSL = nil
local function floorTop(r, own)
    local player = Core.player()
    if not player then return nil end
    if own then own:SetActorEnableCollision(false) end
    KSL = (KSL and valid(KSL)) and KSL or StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local want = r.z - ROOM_UP
    local top = nil
    for _, d in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } }) do
        local px, py = r.x + d[1] * r.hx / 2, r.y + d[2] * r.hy / 2
        local hit = {}
        local ok = KSL:LineTraceSingle(player, { X = px, Y = py, Z = want + 60 }, { X = px, Y = py, Z = want - 80 }, 1, false, {}, 0, hit, true, {}, {}, 0)
        if ok then
            local hz = nil
            pcall(function() hz = hit.ImpactPoint.Z end)
            if hz and hz > want - 60 and hz < want + 20 and (not top or hz > top) then top = hz end
        end
    end
    if own then own:SetActorEnableCollision(true) end
    return top
end

local function line(world, r, into)
    plates = into
    local x, y, z, hx, hy = r.x, r.y, r.z, r.hx, r.hy
    local high = 2 * ROOM_UP - 2
    -- (the floor's plate just over what the room stands on, so the view meets the plate first)
    local ok, top = pcall(floorTop, r)
    local fz = (ok and top) and math.max(top + 2, z - ROOM_UP + 1) or (z - ROOM_UP + 4)
    local floor = plate(world, "floor", x, y, fz, 2 * hx, 2 * hy, 1)
    plate(world, "ceiling", x, y, z + ROOM_UP - 1, 2 * hx, 2 * hy, 1)
    local door = doorSides(r)
    local GAP = 58
    -- (a wall along y at one x, or along x at one y; in two parts where the door is)
    local function wall(side, alongY, at, from, to, gapAt)
        local function part(a, b)
            if b - a < 2 then return end
            if alongY then plate(world, "wall", at, (a + b) / 2, z, 1, b - a, high)
            else plate(world, "wall", (a + b) / 2, at, z, b - a, 1, high) end
        end
        if door[side] then
            part(from, gapAt - GAP)
            part(gapAt + GAP, to)
        else part(from, to) end
    end
    wall("N", true, x + hx - 1, y - hy, y + hy, r.dy)
    wall("S", true, x - hx + 1, y - hy, y + hy, r.dy)
    wall("W", false, y - hy + 1, x - hx, x + hx, r.dx)
    wall("E", false, y + hy - 1, x - hx, x + hx, r.dx)
    plates = nil
    return floor
end

-- On a whole floor the stairs stand in a box of walls: plates on the outer faces of those
-- walls, so that things hang on them too. Where a wall is is found by the view's line, from
-- outside the box towards it, a tile at a time (the floor's walls are in the world by then);
-- none where the box lies against the room's own wall or is open. Gives how many were made.
local function stairPlates(world, r, into)
    local b = r.stair
    local player = Core.player()
    if not b or not player then return 0 end
    KSL = (KSL and valid(KSL)) and KSL or StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local high, z = 2 * ROOM_UP - 2, r.z - 20
    local made = 0
    -- (a side: along y at x = at, or along x at y = at; `out`: +1 or -1, the way out of the box)
    local function side(alongY, at, out, from, to)
        local wallAt = alongY and r.x or r.y
        local half = alongY and r.hx or r.hy
        if math.abs(at - (wallAt + out * half)) < 40 then return end
        local n = math.max(1, math.floor((to - from) / 100 + 0.5))
        local step = (to - from) / n
        for i = 0, n - 1 do
            local m = from + (i + 0.5) * step
            local a = alongY and { X = at + out * 50, Y = m, Z = z } or { X = m, Y = at + out * 50, Z = z }
            local c = alongY and { X = at - out * 30, Y = m, Z = z } or { X = m, Y = at - out * 30, Z = z }
            local hit = {}
            local ok = KSL:LineTraceSingle(player, a, c, 1, false, {}, 0, hit, true, {}, {}, 0)
            local face = nil
            if ok then pcall(function() face = alongY and hit.ImpactPoint.X or hit.ImpactPoint.Y end) end
            if face and math.abs(face - at) < 30 then
                plates = into
                if alongY then plate(world, "wall", face + out * 1.5, m, r.z, 1, step, high)
                else plate(world, "wall", m, face + out * 1.5, r.z, step, 1, high) end
                plates = nil
                made = made + 1
            end
        end
    end
    side(true, b.x1, 1, b.y0, b.y1)
    side(true, b.x0, -1, b.y0, b.y1)
    side(false, b.y0, -1, b.x0, b.x1)
    side(false, b.y1, 1, b.x0, b.x1)
    return made
end

-- A save station on the wall the door is in, beside the door: { x, y, z, yaw }.
local function stationPlace(r)
    local door = doorSides(r)
    local OFF, UP = 4, 20
    local function beside(at, middle, half)
        local to = at + (middle >= at and 115 or -115)
        if math.abs(to - middle) > half - 45 then to = at + (middle >= at and -115 or 115) end
        return to
    end
    if door.N and not (door.W or door.E) then return { r.x + r.hx - OFF, beside(r.dy, r.y, r.hy), r.z + UP, 180 } end
    if door.S and not (door.W or door.E) then return { r.x - r.hx + OFF, beside(r.dy, r.y, r.hy), r.z + UP, 0 } end
    if door.W then return { beside(r.dx, r.x, r.hx), r.y - r.hy + OFF, r.z + UP, 90 } end
    if door.E then return { beside(r.dx, r.x, r.hx), r.y + r.hy - OFF, r.z + UP, -90 } end
    return { r.x + r.hx - OFF, r.y, r.z + UP, 180 }
end

-- A room made a hideout of the game: the camera the game shows it with, what points at it, the
-- area that is rented, the plates for furniture, its save station. `r`: its middle x y z, half
-- sizes hx hy, the tile inside its door dx dy. `h`: as an entry of Kowloon.HIDEOUTS. `k`: which
-- of the areas it is in. Gives what Kowloon keeps of it: { h, actor, pawn, at }.
local function setUp(world, r, h, k)
    -- (the camera looks into the room from over its door; on a whole floor, where the door is
    -- the stairs, from the far side towards them)
    local yaw = math.deg(math.atan(r.y - r.dy, r.x - r.dx))
    if r.whole then yaw = (yaw + 180) % 360 end
    -- (the camera hangs on an arm round the room's middle and is turned with the mouse:
    -- short enough to stay inside the walls all the way round. The pawn itself sets
    -- its arm from these two numbers only while it is being made, so the arm is set too.
    -- In a large room the arm lifts the camera up to the ceiling: the arm's foot goes
    -- down so that the camera stays 30 under the ceiling at most.)
    local arm = (math.min(r.hx, r.hy) - 35) / 0.883
    local lower = math.max(0, arm * 0.469 - (ROOM_UP - 30 + 40))
    local pawn = spawn(world, VIEWER, r.x, r.y, r.z - 40 - lower, yaw)
    pawn.camRotOffset = -28
    pawn.camArmLength = arm
    pawn.SpringArm.TargetArmLength = arm
    pawn.SpringArm:K2_SetRelativeRotation({ Pitch = -28, Yaw = 0, Roll = 0 }, false, {}, false)
    local picker = spawn(world, PICKER, r.x, r.y, r.z + 60, yaw)
    picker.appartmentViewer = pawn
    local rent = spawn(world, RENT, r.x, r.y, r.z, 0)
    importText(rent, "HideoutID", h.id)
    importText(rent, "AreaSizeStatic", vector(r.hx, r.hy, r.hz or 135))
    importText(rent, "areaSize", vector(r.hx, r.hy, r.hz or 135))
    rent.wallPickerRef = picker
    rent.OriginalInstance = true
    rent.HideoutSortingIndex = h.sort
    rent.areaMinLevel = h.level
    rent.areaPrice = h.price
    rent.areaSaveStation = h.save == true
    -- (up to the ceiling and down to the floor, so that what hangs or stands there is in it)
    local hz = ROOM_UP + 6
    rent.Overlap:SetBoxExtent({ X = r.hx, Y = r.hy, Z = hz }, true)
    local zone = Kowloon.ZONES[k]
    h.half, h.area, h.zone, h.group = { r.hx, r.hy, hz }, zone.name, zone.id, "kowloon"
    local e = { h = h, actor = rent, pawn = pawn, picker = picker, at = { r.x, r.y, r.z }, extra = {} }
    local lined, why = pcall(line, world, r, e.extra)
    plates = nil
    if lined then e.room, e.floor = r, why end
    if not lined then log("Kowloon: the room '%s' could not be lined for furniture: %s", tostring(h.id), tostring(why)) end
    if h.save then
        -- (where city.zone says, else beside the door)
        local p = r.station or stationPlace(r)
        local made, what = pcall(spawn, world, STATION, p[1], p[2], p[3], p[4])
        if made then e.extra[#e.extra + 1] = what else log("Kowloon: no save station in the room '%s': %s", tostring(h.id), tostring(what)) end
    end
    return e
end

-- For coop/kkeys.lua: a room of the city made a hideout while the areas stand (nil otherwise).
-- It is handed to coop/bends.lua with the others from then on.
function Kowloon.addRoom(r, h)
    local player = Core.player()
    if not S.made or not player or S.world ~= player:GetAddress() or not S.parts then return nil end
    local k = #S.parts
    for i, q in ipairs(S.parts) do if r.y < q.y1 then k = i break end end
    local e = setUp(player:GetWorld(), r, h, k)
    S.hides[#S.hides + 1] = e
    return e
end

-- Waiting places outside the walls, one for each area and by day only: a client or a dealer of
-- the area now and then waits out there (the game picks one of an area's places at random, so
-- one among the area's own is rare). { area, x, y, z, yaw }: the bus stop north of the west
-- gate, the benches by the basketball courts, the quay by the fish stall.
Kowloon.OUTSIDE = {
    { "KOWLOON_WEST", -18650, -6760, 150, 180 },
    { "KOWLOON_MID", -35750, -1270, 150, 0 },
    { "KOWLOON_EAST", -17150, 8600, 206, 180 },
}

local function make(player, city)
    local world = player:GetWorld()
    local b = city.box
    local cx = (b.x0 + b.x1) / 2
    local areas, gizmos, count, all = {}, {}, 0, {}
    for k, z in ipairs(Kowloon.ZONES) do
        local q = city.parts[k]
        local cy = (q.y0 + q.y1) / 2
        -- the places where clients wait, then the area that has them
        local points = {}
        for _, p in ipairs(city.points) do
            if partAt(city, p.y) == k then
                local a = spawn(world, POINT, p.x, p.y, p.z, 0)
                a.nightTime = p.night
                points[#points + 1] = a
                all[#all + 1] = a
            end
        end
        if #points == 0 then error("no waiting places in " .. z.id) end
        for _, o in ipairs(Kowloon.OUTSIDE) do
            if o[1] == z.id then
                local a = spawn(world, POINT, o[2], o[3], o[4], o[5])
                a.nightTime = false
                points[#points + 1] = a
                all[#all + 1] = a
            end
        end
        local area = spawn(world, AREA, cx, cy, b.z0 + 200, 0)
        area.AreaID = z.id
        if not setArray(area, "salePoints", points) then error("the waiting places could not be given to " .. z.id) end
        -- the box in which tags count for the area: its share of the city, a little more to the
        -- city's outer sides (no passers-by of the game's are sent into it, so the game's list
        -- of such boxes does not get it)
        local y0 = q.y0 - (k == 1 and 150 or 0)
        local y1 = q.y1 + (k == #Kowloon.ZONES and 150 or 0)
        local hx, hy, hz = (b.x1 - b.x0) / 2 + 150, (y1 - y0) / 2, (b.z1 - b.z0) / 2 + 150
        local gizmo = spawn(world, GIZMO, cx, (y0 + y1) / 2, (b.z0 + b.z1) / 2, 0)
        gizmo.saleAreaAffected = z.id
        gizmo.secondary = false
        importText(gizmo, "gizmoSizing", vector(hx, hy, hz))
        gizmo.Box:SetBoxExtent({ X = hx, Y = hy, Z = hz }, true)
        areas[k], gizmos[k] = area, gizmo
        count = count + #points
    end
    -- the rooms to rent: the camera the game shows a room with, what points at it, the area that is rented
    local hides = {}
    for _, r in ipairs(city.rooms) do
        local h = Kowloon.HIDEOUTS[r.key]
        if h then
            local ok, e = pcall(function() hides[#hides + 1] = setUp(world, r, h, partAt(city, r.y)) end)
            if not ok then log("Kowloon: the room '%s' could not be set up: %s", tostring(r.key), tostring(e)) end
        end
    end
    S.areas, S.gizmos, S.hides, S.box, S.parts, S.points = areas, gizmos, hides, b, city.parts, all
    log("Kowloon: %d areas are in the world: %d waiting places, %d rooms to rent", #areas, count, #hides)
end

---------------------------------------------------------------- the loop

local function tick()
    local player = Core.player()
    if not player then
        S.world, S.made, S.areas = nil, false, {}
        return
    end
    local address = player:GetAddress()
    -- (a save is being loaded in the running game: nothing is made for the old player)
    if S.stale and S.stale.address == address and os.clock() - S.stale.at < 90 then return end
    S.stale = nil
    if S.world ~= address then
        S.world, S.made, S.areas, S.hides, S.lookAt, S.failed = address, false, {}, {}, 0, false
    end
    if S.made then
        for _, a in ipairs(S.areas) do
            if not valid(a) then
                S.made, S.areas = false, {}
                return
            end
        end
        -- (handed over again and again: the other side forgets with every new world)
        for k, z in ipairs(Kowloon.ZONES) do Bends.present(z.id, S.areas[k]) end
        for _, x in ipairs(S.hides) do
            if valid(x.actor) then Bends.rented(x.h, x.actor) end
        end
        return
    end
    if S.failed or os.clock() < S.lookAt then return end
    S.lookAt = os.clock() + 1
    if not homeIn() then return end
    local city = sites()
    if not city then
        if not S.told.sites then
            S.told.sites = true
            log("Kowloon: the city is in the world, but its city.zone was not found or lists nothing: no area")
        end
        return
    end
    S.venues = city.venues
    local ok, e = xpcall(make, debug.traceback, player, city)
    if ok then S.made = true else
        S.failed = true
        log("Kowloon: the areas could not be made: %s", tostring(e))
    end
end

Core.every(2, function()
    if not live() then return end
    local ok, e = pcall(tick)
    if not ok then log("Kowloon: %s", tostring(e)) end
end)

-- A save loaded from inside the game keeps the level and replaces the player: the areas, waiting
-- places and rooms made for the old player are still standing and would be made a second time
-- for the new one (every room twice in the game's list of hideouts). They are taken away now,
-- while the old player is here.
require("coop.world").listen("loading", function()
    if not live() or not S.made then return end
    local player = Core.player()
    if not player or player:GetAddress() ~= S.world then return end
    local function gone(a) pcall(function() if Core.alive(a) then a:K2_DestroyActor() end end) end
    local n = 0
    for _, x in ipairs(S.hides or {}) do
        for _, a in ipairs(x.extra or {}) do gone(a) end
        gone(x.picker)
        gone(x.pawn)
        gone(x.actor)
        n = n + 1
    end
    for _, a in ipairs(S.points or {}) do gone(a) end
    for _, a in ipairs(S.gizmos or {}) do gone(a) end
    for _, a in ipairs(S.areas or {}) do gone(a) end
    S.made, S.areas, S.gizmos, S.hides, S.points = false, {}, {}, {}, {}
    S.stale = { address = S.world, at = os.clock() }
    log("Kowloon: a save is loaded in the running game: the areas and %d rooms taken away", n)
end)

---------------------------------------------------------------- clients up in the city

-- The game puts a client (or a dealer) down where they wait, often a floor or more up in the
-- city, and the city's floors stand in the world only near the player: one put down far off
-- falls to the street, away from their marker, which stays where they wait. So a client whose
-- marker is in the city is held at the marker's floor while that floor is not there (in the
-- air, not moving), and set down on it once it is; one that has fallen is put back up. A client
-- that has walked off from their marker is left alone.
local CLIENTS = { "/Game/Skeletal/NPC/Klienci/saleClientMaleBP.saleClientMaleBP_C", "/Game/Skeletal/NPC/Klienci/saleClientFemaleBP.saleClientFemaleBP_C" }
Kowloon.STOREY = 300
Kowloon.HOLD_NEAR = 250          -- a client this near their marker (flat) is still at it
local held = {}                  -- address of a client -> true while held in the air
Kowloon.held = held
local KSL = nil

-- The floor at a place, looked for from a little over the storey `z` to a little under it.
local function floorAt(npc, x, y, z)
    KSL = KSL or StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local hit = {}
    local ok, yes = pcall(function()
        return KSL:LineTraceSingle(npc, { X = x, Y = y, Z = z + 60 }, { X = x, Y = y, Z = z - 60 }, 0, false, { npc }, 0, hit, true, {}, {}, 0)
    end)
    if ok and yes then return hit.ImpactPoint.Z end
    return nil
end

local function holdClients()
    if not S.made or not S.box then return end
    local z0 = S.box.z0 or 100
    for _, path in ipairs(CLIENTS) do
        for _, npc in ipairs(Core.actors(path) or {}) do
            pcall(function()
                local key = npc:GetAddress()
                local marker = npc.saleMarker
                if not valid(marker) then held[key] = nil return end
                local m, l = marker:K2_GetActorLocation(), npc:K2_GetActorLocation()
                local mv = npc.CharacterMovement
                if not Kowloon.zoneAt(m.X, m.Y) or (l.X - m.X) ^ 2 + (l.Y - m.Y) ^ 2 > Kowloon.HOLD_NEAR ^ 2 then
                    if held[key] then
                        held[key] = nil
                        mv:SetMovementMode(1, 0)
                    end
                    return
                end
                local storey = z0 + Kowloon.STOREY * math.floor((m.Z - z0 + 60) / Kowloon.STOREY)
                local floor = floorAt(npc, l.X, l.Y, storey)
                local want = (floor or storey) + npc.CapsuleComponent:GetScaledCapsuleHalfHeight() + 2
                if floor then
                    if held[key] or l.Z < storey - 100 then
                        npc:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = want }, false, {}, true)
                        mv:SetMovementMode(1, 0)
                        held[key] = nil
                    end
                else
                    if not held[key] then
                        mv:SetMovementMode(0, 0)
                        held[key] = true
                    end
                    if math.abs(l.Z - want) > 20 then npc:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = want }, false, {}, true) end
                end
            end)
        end
    end
end

Core.every(0.5, function()
    if not live() then return end
    local ok, e = pcall(holdClients)
    if not ok then log("Kowloon: clients: %s", tostring(e)) end
end)

---------------------------------------------------------------- the maps

-- The map on M: each area's name in the middle of its share of the city. Shady's map: an
-- outline and a marker each, like the game's areas have. Both map pictures with the city
-- painted on are in assets/kowloon (made by mapext/maps/paint_kowloon.py, which also gives the
-- outlines' places): one for a world with the Bends in it as well, one without.
local MAPS = {
    { name = "WEST KOWLOON", at = { -25300, -6950, 245 }, index = 23, picture = "../kowloon/zone_kowloon_w", corner = { 630, 954 }, pin = { 801, 996 } },
    { name = "MID KOWLOON", at = { -25300, 150, 245 }, index = 24, picture = "../kowloon/zone_kowloon_m", corner = { 957, 952 }, pin = { 1088, 999 } },
    { name = "EAST KOWLOON", at = { -25300, 7250, 245 }, index = 25, picture = "../kowloon/zone_kowloon_e", corner = { 1220, 950 }, pin = { 1352, 996 } },
}
for k, z in ipairs(Kowloon.ZONES) do
    local m = MAPS[k]
    Bends.addZone(z, {
        mapName = { id = z.id, name = m.name, at = m.at },
        shady = { id = z.id, index = m.index, picture = m.picture, at = m.corner, pin = m.pin },
    })
end

-- Shady's map ends just south of the port, and the game shows it on a sheet that scrolls:
-- low on the screen at first, its south end under the bar at the bottom and under the panel
-- that comes up for the area under the mouse. With the city in the world a strip of picture
-- (assets/kowloon/shady_low.png, Kowloon.SHADY_MORE rows) is laid under the map with the
-- city's front on it, and the map is held in one place, a little smaller: its first row
-- Kowloon.SHADY_TOP below the screen's top, the strip's last row at least Kowloon.SHADY_CLEAR
-- above the screen's bottom (the panel is 182 high), and the sheet no higher than what the
-- screen shows of it, so that there is nothing to scroll. (All in the units the screen is laid
-- out in: 1080 from top to bottom.)
Kowloon.SHADY_MORE = 164
Kowloon.SHADY_SCALE = 0.84
Kowloon.SHADY_TOP = 121
Kowloon.SHADY_CLEAR = 219
-- The game's layout of that screen: the sheet's window begins 400 from the left and 40 from
-- the top and ends 30 above the bottom; the map's box begins 160 down the sheet, is as wide
-- as the window and shows the picture (2048 x 1024) as large as fits, in its middle.
local SHEET = { left = 400, top = 40, bottom = 30, pad = 160, spare = 10 }
local lows = {}             -- per screen: the strip, the box's height as the game had it
local function unitsOfScreen()
    local wu, hu = 1920, 1080
    pcall(function()
        local lib = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        local player = Core.player()
        local size, scale = lib:GetViewportSize(player), lib:GetViewportScale(player)
        if scale > 0.05 and size.X > 100 and size.Y > 100 then wu, hu = size.X / scale, size.Y / scale end
    end)
    return wu, hu
end
Bends.shadyExtra = function(w)
    local holder = valid(w.mainMap) and w.mainMap:GetParent()
    if not valid(holder) then return end
    local box = holder:GetParent()
    local key = tostring(w:GetAddress())
    local have = lows[key]
    if have and not (valid(have.strip) and valid(have.strip:GetParent()) and have.strip:GetParent():GetAddress() == holder:GetAddress()) then
        lows[key], have = nil, nil
    end
    if not S.made then
        -- (the city has left the world: the screen as the game lays it out)
        if have then
            have.strip:SetVisibility(1)
            pcall(function() box.Slot:SetAutoSize(true) end)
            holder:SetRenderScale({ X = 1, Y = 1 })
            holder:SetRenderTranslation({ X = 0, Y = 0 })
        end
        return
    end
    for k, old in pairs(lows) do if not valid(old.strip) then lows[k] = nil end end
    if not have then
        local t = Bends.picture("../kowloon/shady_low")
        if not t then return end
        local img = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), w.WidgetTree)
        img:SetBrushFromTexture(t, true)
        local slot = holder:AddChildToCanvas(img)
        -- (hung from the holder's middle: a child hung from its top edge would make the holder
        -- as high as that child reaches, and the map smaller in its box)
        slot:SetAnchors({ Minimum = { X = 0, Y = 0.5 }, Maximum = { X = 0, Y = 0.5 } })
        slot:SetAutoSize(true)
        slot:SetPosition({ X = 0, Y = 512 })
        have = { strip = img }
        lows[key] = have
    end
    have.strip:SetVisibility(3)
    local wu, hu = unitsOfScreen()
    local high = hu - SHEET.top - SHEET.bottom - SHEET.pad - SHEET.spare
    local fits = math.min((wu - SHEET.left) / 2048, high / 1024)
    local rows = 1024 + Kowloon.SHADY_MORE
    local scale = math.min(Kowloon.SHADY_SCALE, (hu - Kowloon.SHADY_CLEAR - Kowloon.SHADY_TOP) / (fits * rows))
    local top = SHEET.top + SHEET.pad + (high - 1024 * fits) / 2
    if valid(box) and valid(box.Slot) then
        box.Slot:SetAutoSize(false)
        box.Slot:SetSize({ X = 0, Y = high })
    end
    holder:SetRenderTransformPivot({ X = 0.5, Y = 0 })
    holder:SetRenderScale({ X = scale, Y = scale })
    holder:SetRenderTranslation({ X = 0, Y = (Kowloon.SHADY_TOP - top) / fits })
end
Bends.mapPicture = function(base, bendsIn)
    if not S.made then return nil end
    return "../kowloon/" .. base .. (bendsIn and "_bk" or "_k")
end

Kowloon.state = function() return S end

---------------------------------------------------------------- a room looked at from the computer

-- The addon builds the city round the player only. While the game shows one of the rooms to
-- rent from the computer (its camera is the view), the addon is told to build round that room:
-- a line "x y z time" in focus.txt of its folder, written anew every second, which it reads.
local focusOn = false
Core.every(1, function()
    if not live() then return end
    local at = nil
    if S.made and #S.hides > 0 then
        pcall(function()
            local player = Core.player()
            local pc = player and Core.statics():GetPlayerController(player, 0)
            local view = valid(pc) and pc:GetViewTarget()
            if not valid(view) then return end
            local address = view:GetAddress()
            for _, x in ipairs(S.hides) do
                if x.pawn and valid(x.pawn) and x.pawn:GetAddress() == address then at = x.at end
            end
        end)
    end
    if at then
        local f = io.open(Kowloon.DIR .. "/focus.txt", "w")
        if f then
            f:write(string.format("%.0f %.0f %.0f %d\n", at[1], at[2], at[3], os.time()))
            f:close()
            focusOn = true
        end
    elseif focusOn then
        focusOn = false
        os.remove(Kowloon.DIR .. "/focus.txt")
    end
end)

-- Which of the areas (1 west .. 3 east) a y of the city is in; nil while the areas are not made.
function Kowloon.partOf(y)
    if not S.made or not S.parts then return nil end
    for k, q in ipairs(S.parts) do
        if y < q.y1 or k == #S.parts then return k end
    end
end

-- The id of the area a point of the city is in (nil outside the city, or while it is out of
-- the world).
function Kowloon.zoneAt(x, y)
    local b = S.box
    if not S.made or not b or not S.parts then return nil end
    if x < b.x0 - 150 or x > b.x1 + 150 or y < b.y0 - 150 or y > b.y1 + 150 then return nil end
    for k, q in ipairs(S.parts) do
        if y < q.y1 or k == #S.parts then return Kowloon.ZONES[k].id end
    end
end

-- A room to rent in the area a point is in, for the city's landlords (coop/kshop.lua): its
-- place in the game's list of hideouts on offer (from 0), a room nobody has rented first;
-- nil when the list has none of that area.
function Kowloon.roomOnOffer(x, y)
    local zone = Kowloon.zoneAt(x, y)
    local manager = Core.find("appartmentManager_C")
    if not zone or not manager then return nil end
    local mine = {}
    for _, e in ipairs(S.hides or {}) do
        if e.h.zone == zone and valid(e.actor) then mine[e.actor:GetAddress()] = e end
    end
    local free, any = nil, nil
    pcall(function()
        manager.appartmentList:ForEach(function(i, item)
            local a = item:get()
            local e = valid(a) and mine[a:GetAddress()]
            if e then
                any = any or (i - 1)
                if not free and a.areaRented ~= true then free = i - 1 end
            end
        end)
    end)
    return free or any
end

-- The city's rooms that are rented now (Mike's top floors and the rooms had with a key): the
-- middle of each { x, y, z } and its floor (z), its id. Empty while the areas are not made.
function Kowloon.rented()
    local out = {}
    local player = Core.player()
    if not S.made or not player or S.world ~= player:GetAddress() then return out end
    for _, e in ipairs(S.hides or {}) do
        pcall(function()
            if valid(e.actor) and e.actor.areaRented == true then
                out[#out + 1] = { id = e.h.id, x = e.at[1], y = e.at[2], z = e.at[3], floor = e.at[3] - ROOM_UP }
            end
        end)
    end
    return out
end

-- The walls round a whole floor's stairs get their plates once the player is near (above). A
-- room's floor plate is looked at again while the player is near it (what the room stands on is
-- there by then) and lifted over it when it is under it.
Core.every(3, function()
    if not live() or not S.made then return end
    local player = Core.player()
    if not player then return end
    local ok, l = pcall(function() return player:K2_GetActorLocation() end)
    if not ok or not l then return end
    for _, e in ipairs(S.hides or {}) do
        local r, fl = e.room, e.floor
        if r and r.stair and not e.stairDone and (l.X - r.x) ^ 2 + (l.Y - r.y) ^ 2 < 2500 ^ 2 and math.abs(l.Z - r.z) < 1000 then
            local ok2, n = pcall(stairPlates, player:GetWorld(), r, e.extra)
            plates = nil
            e.stairTries = (e.stairTries or 0) + 1
            if ok2 and n > 0 then
                e.stairDone = true
                log("Kowloon: %d plates on the walls round the stairs of '%s'", n, tostring(e.h.id))
            elseif e.stairTries >= 20 then
                e.stairDone = true
                log("Kowloon: no walls found round the stairs of '%s' (%s)", tostring(e.h.id), tostring(n))
            end
        end
        if r and fl and (l.X - r.x) ^ 2 + (l.Y - r.y) ^ 2 < 4000 ^ 2 and math.abs(l.Z - r.z) < 1500 then
            pcall(function()
                if not valid(fl) then return end
                local top = floorTop(r, fl)
                local at = fl:K2_GetActorLocation()
                if top and top + 2 > at.Z + 0.25 then
                    fl:K2_SetActorLocation({ X = at.X, Y = at.Y, Z = top + 2 }, false, {}, true)
                    log("Kowloon: the floor of '%s' lifted from %.1f to %.1f", tostring(e.h.id), at.Z, top + 2)
                end
            end)
        end
    end
end)

-- (The game's white house over a rented room, the rent area's own marker, is seen to by
-- coop/hideouts.lua: the city's rooms go without it while the locator draws them.)

-- Whether the city is in the world (the addon's state.txt says so).
function Kowloon.inWorld() return cityIn() ~= nil end

-- Whether a point lies in the city's box (5 m round it included) while the city is in the
-- world. The addon's residents and keepers are the game's street people, made by the addon in
-- each game for itself: coop/pop.lua must not take them for passers-by to share or take away.
local box, holdAt, holdIn = nil, -10, false
function Kowloon.holds(x, y)
    -- (the people who walk in the park outside the city's box: coop/kpark.lua)
    local P = package.loaded["coop.kpark"]
    if P and P.holds and P.holds(x, y) then return true end
    local b = S.box or box
    if not b then
        if box == false then return false end
        local s = sites()
        box = s and s.box or false
        b = box
        if not b then return false end
    end
    if x < b.x0 - 500 or x > b.x1 + 500 or y < b.y0 - 500 or y > b.y1 + 500 then return false end
    local now = os.clock()
    if now - holdAt > 3 then holdAt, holdIn = now, cityIn() ~= nil end
    return holdIn
end

-- A room of the city that the mod sets up itself (the slot machines, the dance floor, the
-- barber, the shop): its middle (x, y), its floor, half its size (hx, hy), its door (dx, dy).
-- Nothing while the city is out of the world. `range`: only with the player this near it.
local venueAt, venueIn = 0, false
function Kowloon.venue(key, range)
    local v = S.venues and S.venues[key]
    local player = v and Core.player()
    if not player or S.world ~= player:GetAddress() then return nil end
    local now = os.clock()
    if now - venueAt > 3 then venueAt, venueIn = now, cityIn() ~= nil end
    if not venueIn then return nil end
    if range then
        local l = Core.playerAt(player)
        if math.abs(l.X - v.x) > range or math.abs(l.Y - v.y) > range or math.abs(l.Z - v.floor) > 1500 then return nil end
    end
    return v
end

-- The rooms of the co-op mod whose key begins with `prefix` and goes on with a number ("slots_": the
-- dens with slot machines), in the order of their numbers; nil while the city is not known.
function Kowloon.venues(prefix)
    if not S.made or not S.venues then return nil end
    local list = {}
    for key, v in pairs(S.venues) do
        local n = type(key) == "string" and key:sub(1, #prefix) == prefix and tonumber(key:sub(#prefix + 1))
        if n then list[#list + 1] = { n = n, v = v } end
    end
    table.sort(list, function(a, b) return a.n < b.n end)
    return list
end

return Kowloon
