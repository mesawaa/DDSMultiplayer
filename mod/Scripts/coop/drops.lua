-- Dead drops of the mod's own areas (Kowloon, the Bends).
--
-- Two things:
--
--   - Dead drops in Kowloon and more in South Bends. A drop of the game is two actors: the
--     container a package lies in, and a marker the game picks drops by. Here the container is
--     the game's own (a trash can, a bin, a vent shaft) and stays in the game's save like any
--     of them, so a package that waits in it is kept with the world; the marker is made anew
--     in every session and is in no save, so the place exists only while the mod and the
--     place's part of the map are there. A container the save brought back is taken again
--     (by its number) instead of making a second one.
--
--   - The game picks a drop among all of them wherever they are; it only knows the two sides
--     of the town. A drop that lies in one of the mod's areas is not picked while that area is
--     locked: for as long, its marker has no container, which is how the game (and the
--     market's own delivery) tells a drop that cannot be used. A drop a package is already on
--     its way to is left alone.

local Core = require("core")
local World = require("coop.world")
local Repl = require("coop.repl")
local Bends = require("coop.bends")
local Kowloon = require("coop.kowloon")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_DROPS_GEN") or 0) + 1
_G.DDSMP_DROPS_GEN = GEN
local function live() return rawget(_G, "DDSMP_DROPS_GEN") == GEN end

local Drops = {}

local CAN = "/Game/Interactive/Containers/DeadDrops/dd_trashCan.dd_trashCan_C"
local BIN = "/Game/Interactive/Containers/DeadDrops/dd_trashBinConcrete.dd_trashBinConcrete_C"
local SHAFT = "/Game/Interactive/Containers/DeadDrops/dd_ventShaft02.dd_ventShaft02_C"
local BASE = "/Game/Interactive/Containers/DeadDrops/deadDropBase.deadDropBase_C"
local MARKER = "/Game/LocationMarkers/smug_DeadDrop.smug_DeadDrop_C"
local ORDER = "/Game/Interactive/orderInstance.orderInstance_C"
local GIZMO = "/Game/TerritorySpraying/sprayAreaGizmo.sprayAreaGizmo_C"

-- The places. `id`: the container's number (kept in the save) and the end of the marker's
-- name; `site`: the part of the map it belongs to; `box`: where the container stands
-- (x, y, z, yaw); `mark`: where the game's map marker for a package shows (in the lane before
-- it); `name`: what the game calls the place in the task and in the message.
-- Kowloon: all on the ground, against a wall of a wide lane, a yard or the middle court,
-- most of them in the middle part.
local GROUND = 103
Drops.PLACES = {
    { id = 201, site = "kowloon", cls = CAN, box = { -23528, 350, GROUND, 0 }, mark = { -23680, 350 }, name = "Kowloon court trash can" },
    { id = 202, site = "kowloon", cls = BIN, box = { -26928, -550, GROUND, 0 }, mark = { -27080, -550 }, name = "Kowloon south court trash bin" },
    { id = 203, site = "kowloon", cls = CAN, box = { -24772, -2350, GROUND, 0 }, mark = { -24620, -2350 }, name = "Kowloon court corner trash can" },
    { id = 204, site = "kowloon", cls = SHAFT, box = { -21550, -2528, GROUND, 90 }, mark = { -21550, -2680 }, name = "Kowloon north lane vent shaft" },
    { id = 205, site = "kowloon", cls = BIN, box = { -28550, 2928, GROUND, 90 }, mark = { -28550, 3080 }, name = "Kowloon south lane trash bin" },
    { id = 206, site = "kowloon", cls = CAN, box = { -30150, -2928, GROUND, 0 }, mark = { -30150, -3080 }, name = "Kowloon south yard trash can" },
    { id = 207, site = "kowloon", cls = SHAFT, box = { -25050, 3172, GROUND, 90 }, mark = { -25050, 3020 }, name = "Kowloon court east vent shaft" },
    { id = 208, site = "kowloon", cls = CAN, box = { -23028, -8450, GROUND, 0 }, mark = { -23180, -8450 }, name = "West Kowloon lane trash can" },
    { id = 209, site = "kowloon", cls = BIN, box = { -21528, -9350, GROUND, 0 }, mark = { -21680, -9350 }, name = "West Kowloon yard trash bin" },
    { id = 210, site = "kowloon", cls = SHAFT, box = { -26928, -6050, GROUND, 0 }, mark = { -27080, -6050 }, name = "West Kowloon vent shaft" },
    { id = 211, site = "kowloon", cls = CAN, box = { -28028, 6550, GROUND, 0 }, mark = { -28180, 6550 }, name = "East Kowloon lane trash can" },
    { id = 212, site = "kowloon", cls = BIN, box = { -24528, 7950, GROUND, 0 }, mark = { -24680, 7950 }, name = "East Kowloon yard trash bin" },
    { id = 213, site = "kowloon", cls = SHAFT, box = { -21550, 4172, GROUND, 90 }, mark = { -21550, 4020 }, name = "East Kowloon vent shaft" },
    -- outside the walls: the quay, the bus stop, the basketball courts, the playground
    { id = 214, site = "kowloon", cls = CAN, box = { -17330, 7450, 156, 0 }, mark = { -17180, 7450 }, name = "Kowloon quay trash can" },
    { id = 215, site = "kowloon", cls = CAN, box = { -18810, -7450, 101, 0 }, mark = { -18650, -7450 }, name = "Kowloon bus stop trash can" },
    { id = 216, site = "kowloon", cls = BIN, box = { -35990, 1060, 103, 0 }, mark = { -35800, 1060 }, name = "Kowloon courts trash bin" },
    { id = 217, site = "kowloon", cls = CAN, box = { -35081, -8900, 105, 0 }, mark = { -34930, -8900 }, name = "Kowloon playground trash can" },
}
local function nameOf(id) return "DEAD-DX-" .. id end

local S = { world = nil, made = {}, zones = {}, shut = {}, boxes = nil, boxesAt = 0, lookAt = 0 }

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function siteIn(site)
    if site == "kowloon" then
        local ok, st = pcall(Kowloon.state)
        return ok and st and st.made == true and Kowloon.inWorld()
    end
    local ok, st = pcall(Bends.state)
    return ok and st and st.active == true
end

local function orders() return Core.actors(ORDER) or {} end

-- an order is on its way to the place of that name
local function awaited(name)
    for _, o in ipairs(orders()) do
        local yes = false
        pcall(function() yes = Core.alive(o) and o.smuggleLocationStringID:ToString() == name end)
        if yes then return true end
    end
    return false
end

---------------------------------------------------------------- the places

-- the containers the world has, by number (those of the list only)
local function containers()
    local mine, out = {}, {}
    for _, p in ipairs(Drops.PLACES) do mine[p.id] = true end
    for _, a in ipairs(Core.actors(BASE) or {}) do
        pcall(function()
            if not Core.alive(a) then return end
            local id = a.deadDropID
            if mine[id] then
                out[id] = out[id] or {}
                out[id][#out[id] + 1] = a
            end
        end)
    end
    return out
end

local function place(player, p, have)
    local world = player:GetWorld()
    local box = nil
    -- of several with the number (one made before the save's own came back) the one a package
    -- waits in stays
    for _, a in ipairs(have or {}) do
        local busy = false
        pcall(function() busy = a.retrieveTaskID > 0 end)
        if not box or busy then box = a end
    end
    for _, a in ipairs(have or {}) do
        if a ~= box then pcall(function() a:K2_DestroyActor() end) end
    end
    if box then
        -- (the save has it where it stood when it was written)
        local l = box:K2_GetActorLocation()
        if math.abs(l.X - p.box[1]) > 3 or math.abs(l.Y - p.box[2]) > 3 or math.abs(l.Z - p.box[3]) > 3 then
            box:K2_SetActorLocationAndRotation({ X = p.box[1], Y = p.box[2], Z = p.box[3] }, { Pitch = 0, Yaw = p.box[4], Roll = 0 }, false, {}, true)
        end
    else
        -- (a guest's world gets the container from the host's)
        if World.role == "guest" then return false end
        local class = asset(p.cls)
        if not class then error("no class " .. p.cls) end
        box = world:SpawnActor(class, { X = p.box[1], Y = p.box[2], Z = p.box[3] }, { Pitch = 0, Yaw = p.box[4], Roll = 0 })
        if not valid(box) then error("no container made") end
        box.deadDropID = p.id
    end
    local class = asset(MARKER)
    if not class then error("no marker class") end
    local m = world:SpawnActor(class, { X = p.mark[1], Y = p.mark[2], Z = p.box[3] + 5 }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(m) then error("no marker made") end
    for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = m[k] if valid(c) then c:K2_DestroyComponent(m) end end)
    end
    m.locationIDNam = nameOf(p.id)
    -- (no number: the marker would look for its container by it and take it, whatever its area)
    m.dropContainerID = 0
    m.secondSide = true
    m.DeadDropName = FText(p.name)
    m.locationName = FText(p.name)
    S.made[p.id] = { marker = m, box = box }
    return true
end

local function places(player)
    local have = nil
    local n = 0
    for _, p in ipairs(Drops.PLACES) do
        local got = S.made[p.id]
        if got and not (Core.alive(got.marker) and Core.alive(got.box)) then
            pcall(function() if Core.alive(got.marker) then got.marker:K2_DestroyActor() end end)
            S.made[p.id], got = nil, nil
        end
        if not got and siteIn(p.site) then
            have = have or containers()
            local ok, e = pcall(place, player, p, have[p.id])
            if ok and e then n = n + 1
            elseif not ok and not S["told" .. p.id] then
                S["told" .. p.id] = true
                log("Drops: the drop %d could not be made: %s", p.id, tostring(e))
            end
        end
    end
    if n > 0 then
        S.lookAt = 0
        log("Drops: %d dead drop(s) are in the world", n)
    end
    return n
end

---------------------------------------------------------------- only in unlocked areas

-- the boxes of the mod's areas: { id, x0, x1, y0, y1 }
local function areaBoxes()
    if S.boxes and os.clock() < S.boxesAt then return S.boxes end
    local ids, out = {}, {}
    for _, z in ipairs(Bends.ZONES) do ids[z.id] = true end
    for _, g in ipairs(Core.actors(GIZMO) or {}) do
        pcall(function()
            if not Core.alive(g) then return end
            local id = g.saleAreaAffected:ToString()
            if not ids[id] then return end
            local l, e = g:K2_GetActorLocation(), g.Box:GetScaledBoxExtent()
            out[#out + 1] = { id = id, x0 = l.X - e.X, x1 = l.X + e.X, y0 = l.Y - e.Y, y1 = l.Y + e.Y }
        end)
    end
    S.boxes, S.boxesAt = out, os.clock() + (#out >= #Bends.ZONES and 60 or 6)
    return out
end

local function zoneAt(x, y)
    for _, b in ipairs(areaBoxes()) do
        if x >= b.x0 and x <= b.x1 and y >= b.y0 and y <= b.y1 then return b.id end
    end
    return nil
end

-- The area of the mod's a drop lies in (nil: none of them).
function Drops.zoneOf(marker)
    local id = nil
    pcall(function()
        local l = marker:K2_GetActorLocation()
        id = zoneAt(l.X, l.Y)
    end)
    return id
end

local function containerOf(m)
    local key = m:GetAddress()
    local c = S.shut[key]
    if c and Core.alive(c) then return c end
    for _, got in pairs(S.made) do
        if got.marker:GetAddress() == key and Core.alive(got.box) then return got.box end
    end
    -- (a marker of the map's layout: its container is the one with its number)
    local id, found = nil, nil
    pcall(function() id = m.dropContainerID end)
    if id and id ~= 0 then
        for _, a in ipairs(Core.actors(BASE) or {}) do
            pcall(function() if not found and Core.alive(a) and a.deadDropID == id then found = a end end)
        end
    end
    return found
end

local function gate()
    local open, n = {}, 0
    for _, m in ipairs(Core.actors(MARKER) or {}) do
        pcall(function()
            if not Core.alive(m) then return end
            local key = m:GetAddress()
            -- (the areas' boxes come into the world some time after the markers: a marker that is
            -- in none of them is asked about again now and then)
            local known = S.zones[key]
            if not known or (not known.zone and os.clock() >= known.again) then
                known = { zone = Drops.zoneOf(m), again = os.clock() + 20 }
                S.zones[key] = known
            end
            local zone = known.zone
            if not zone then return end
            if open[zone] == nil then open[zone] = Bends.unlocked(zone) end
            local linked = valid(m.dropContainer)
            -- (a package on its way to a drop needs it, whatever its area is now)
            if open[zone] or (not linked and awaited(m.locationIDNam:ToString())) then
                if not linked then
                    local c = containerOf(m)
                    if c then
                        m.dropContainer = c
                        S.shut[key] = nil
                        n = n + 1
                    end
                end
            elseif linked then
                local c = m.dropContainer
                local busy = false
                pcall(function() busy = c.retrieveTaskID ~= 0 end)
                if not busy and not awaited(m.locationIDNam:ToString()) then
                    S.shut[key] = c
                    pcall(function() m.dropContainer = nil end)
                    if valid(m.dropContainer) then Repl.import(m, { dropContainer = "None" }) end
                    if valid(m.dropContainer) and not S.told then
                        S.told = true
                        log("Drops: a drop of a locked area could not be closed")
                    end
                end
            end
        end)
    end
    -- (an order that was waiting for its place finds it now)
    if n > 0 then
        for _, o in ipairs(orders()) do pcall(function() if Core.alive(o) then o:getSmuggleLocRef() end end) end
    end
end

Core.every(2, function()
    if not live() then return end
    local player = Core.player()
    if not player then return end
    local address = player:GetAddress()
    -- (a save is being loaded in the running game: nothing is made for the old player)
    if S.stale and S.stale.address == address and os.clock() - S.stale.at < 90 then return end
    if S.world ~= address then S = { world = address, made = {}, zones = {}, shut = {}, boxes = nil, boxesAt = 0, lookAt = 0 } end
    local ok, e = pcall(places, player)
    if not ok then log("Drops: %s", tostring(e)) end
    if os.clock() >= S.lookAt then
        S.lookAt = os.clock() + 4
        ok, e = pcall(gate)
        if not ok then log("Drops: by area: %s", tostring(e)) end
    end
end)

-- A package on its way to one of the places that is not in the world yet (the city comes in
-- some time after a save is loaded) does not arrive before the place is there.
Core.every(1, function()
    if not live() or not S.world then return end
    for _, o in ipairs(orders()) do
        pcall(function()
            if not Core.alive(o) then return end
            local name = o.smuggleLocationStringID:ToString()
            for _, p in ipairs(Drops.PLACES) do
                if nameOf(p.id) == name and not S.made[p.id] and o.recoverTimer < 10 then o.recoverTimer = 10 end
            end
        end)
    end
end)

Drops.state = function() return S end
Drops.nameOf = nameOf

-- A save loaded from inside the game keeps the level and replaces the player: the markers put
-- in for the old player would stand twice (the containers are the save's: the next pass keeps
-- one of each).
World.listen("loading", function()
    if not live() then return end
    local player = Core.player()
    if not player or player:GetAddress() ~= S.world then return end
    local n = 0
    for _, got in pairs(S.made or {}) do
        pcall(function() if Core.alive(got.marker) then got.marker:K2_DestroyActor() n = n + 1 end end)
    end
    S = { world = S.world, made = {}, zones = {}, shut = {}, boxes = nil, boxesAt = 0, lookAt = 0,
        stale = { address = S.world, at = os.clock() } }
    log("Drops: a save is loaded in the running game: %d markers taken away", n)
end)

return Drops
