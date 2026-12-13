-- DDS Multiplayer (co-op): garage bays and two house doors of the Bends that open.
--
-- The sector's layout has ten garage bays and two house doors that are models only: a frame
-- and a wing that never move, with a closed room behind each. Here every one of them gets
-- the game's own door in its place:
--
--   - a bay: the game's garage door where the model wing hangs (the model frame stays, the
--     game's garage door has none), locked, to be opened with a lockpick;
--   - a house door: the game's door with the same frame and wing, locked, to be opened with
--     a lockpick.
--
-- The layout itself is not changed: the model wing (for a house door also the frame) and
-- the unseen block that closed a bay are looked for where they stand, hidden and walked
-- through. That works the same whether the mod or DDS Scout puts the layout up.
--
-- The doors are made in every game alike and are in no save. Which lock is picked is shared
-- like any door's (coop/sync.lua, by place); a house door's opening too. A garage door's
-- opening is told here (the game has no call of its own for it that could be watched).
--
-- The rooms behind are back rooms like the others (coop/brooms.lua): panels that keep spray
-- tags off their walls, and in some a box to search.

local Core = require("core")
local World = require("coop.world")
local Net = require("net")
local Bends = require("coop.bends")
local BRooms = require("coop.brooms")
local Layout = require("coop.layout")

local log, valid = Core.log, Core.valid

local BDoors = { stats = { made = 0, hidden = 0, told = 0, heard = 0 } }

local GEN = (rawget(_G, "DDSMP_BDOORS_GEN") or 0) + 1
_G.DDSMP_BDOORS_GEN = GEN
local function live() return rawget(_G, "DDSMP_BDOORS_GEN") == GEN end

local GARAGE = "/Game/Interactive/GarageDoors/garage3m01.garage3m01_C"
local GARAGE_BASE = "/Game/Interactive/garageDoorBase.garageDoorBase_C"
local DOOR_BASE = "/Game/Interactive/doorBase.doorBase_C"

-- The bays: where the wing's frame stands (the garage door's own place), the far wall of the
-- room behind it, and whether a box stands in it. All face the same way: the room lies
-- toward smaller y.
BDoors.BAYS = {
    { x = 25050, y = 16565, back = 15995, box = "card" }, { x = 25550, y = 16565, back = 15995 },
    { x = 26050, y = 16565, back = 15995, box = "wood" }, { x = 26550, y = 16565, back = 15995 },
    { x = 17600, y = 14985, back = 14420, box = "crate" }, { x = 18100, y = 14985, back = 14420 }, { x = 18600, y = 14985, back = 14420, box = "card" },
    { x = 23120, y = 22675, back = 22105 }, { x = 23620, y = 22675, back = 22105, box = "wood" }, { x = 24120, y = 22675, back = 22105 },
}
local BAY_Z, BAY_YAW, BAY_HALF = 100, 90, 230

-- The house doors: the game's door class, its place and turn, and the models it stands for
-- (looked for within `r` of the place).
BDoors.HOUSES = {
    { id = "house", cls = "/Game/Interactive/Doors/doorsExtWood03.doorsExtWood03_C", x = 14965, y = 18704, z = 113, yaw = 84, models = { "Door02Frame", "Door02Wing" }, r = 70 },
    { id = "annex", cls = "/Game/Interactive/Doors/doorsExtWood01.doorsExtWood01_C", x = 27227, y = 24165, z = 110, yaw = -90, models = { "Door01Frame", "Door01Wing" }, r = 70 },
}

-- Their rooms, as coop/brooms.lua wants them.
BDoors.ROOMS = {
    -- (the house has no floor of its own: the ground rises through it, and the box stands on
    -- that. No box in the annex: somebody works there, coop/bdyers.lua, as in bay 6.)
    { id = "house", x0 = 14710, x1 = 15272, y0 = 18239, y1 = 18701, floor = 113, ceiling = 388,
      doors = { { wall = "y1", at = 14965, half = 60 } }, box = { 14810, 18330, 30 }, model = "wood", rich = true, onGround = true },
    { id = "annex", x0 = 26905, x1 = 27461, y0 = 24170, y1 = 24733, floor = 100, ceiling = 380,
      doors = { { wall = "y0", at = 27227, half = 60 } } },
}

-- The rooms and their doors' places join the back rooms' lists (once: this file may be read again).
if not rawget(_G, "DDSMP_BDOORS_LISTED") then
    _G.DDSMP_BDOORS_LISTED = true
    for i, b in ipairs(BDoors.BAYS) do
        local room = { id = "bay" .. i, x0 = b.x - BAY_HALF, x1 = b.x + BAY_HALF, y0 = b.back, y1 = b.y - 10, floor = 105, ceiling = 380,
            doors = { { wall = "y1", at = b.x, half = 150 } } }
        if b.box then room.box, room.model = { b.x + 130, b.back + 75, (i * 37) % 50 - 25 }, b.box end
        BRooms.ROOMS[#BRooms.ROOMS + 1] = room
        BRooms.DOORS[#BRooms.DOORS + 1] = { x = b.x, y = b.y, pick = true }
    end
    for _, r in ipairs(BDoors.ROOMS) do BRooms.ROOMS[#BRooms.ROOMS + 1] = r end
    for _, h in ipairs(BDoors.HOUSES) do BRooms.DOORS[#BRooms.DOORS + 1] = { x = h.x, y = h.y, pick = true } end
end

---------------------------------------------------------------- the doors of this world

local made = nil        -- { owner, bays = { [i] = actor }, houses = { [i] = actor }, gone = { key = true }, scanAt }
local seenOpen = {}     -- bay -> whether its door was open when last looked at
local quiet = {}        -- bay -> until when its opening is not told (it is moving as another game said)

local function on()
    local s = Bends.state()
    return s ~= nil and s.active == true
end

local function standing(path, x, y)
    for _, a in ipairs(Core.actors(path) or {}) do
        local hit = false
        pcall(function()
            local l = a:K2_GetActorLocation()
            hit = math.abs(l.X - x) < 20 and math.abs(l.Y - y) < 20
        end)
        if hit then return a end
    end
    return nil
end

local function spawn(world, path, x, y, z, yaw)
    local cls = Core.asset(path)
    if not cls then return nil end
    -- (unturned first, then put in place, as the layout's own pieces are)
    local a = world:SpawnActor(cls, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then return nil end
    pcall(function() a:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw, Roll = 0 }, false, {}, true) end)
    -- nothing of it may go into the game's save
    for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = a[k] if valid(c) then c:K2_DestroyComponent(a) end end)
    end
    return a
end

-- What the layout put where a real door stands now: a model by name, the unseen block of a
-- bay. `want` = { { key, x, y, r, name (part of the model's name), zMin, zMax } }.
local function wanted()
    local out = {}
    for i, b in ipairs(BDoors.BAYS) do
        out[#out + 1] = { key = "wing" .. i, x = b.x, y = b.y, r = 12, name = "garageDoor3mWing", z0 = 300, z1 = 380 }
        out[#out + 1] = { key = "block" .. i, x = b.x, y = b.y, r = 12, name = "Cube", z0 = 200, z1 = 240 }
    end
    for i, h in ipairs(BDoors.HOUSES) do
        for n, name in ipairs(h.models) do out[#out + 1] = { key = "house" .. i .. "_" .. n, x = h.x, y = h.y, r = h.r, name = name, z0 = h.z - 20, z1 = h.z + 20 } end
    end
    return out
end

local function putAway(a)
    pcall(function()
        a:SetActorHiddenInGame(true)
        a:SetActorEnableCollision(false)
    end)
end

local function meshName(a)
    local name = ""
    pcall(function() name = a.StaticMeshComponent.StaticMesh:GetFName():ToString() end)
    return name
end

local function fits(w, a)
    local hit = false
    pcall(function()
        local l = a:K2_GetActorLocation()
        hit = math.abs(l.X - w.x) <= w.r and math.abs(l.Y - w.y) <= w.r and l.Z >= w.z0 and l.Z <= w.z1 and meshName(a):find(w.name, 1, true) ~= nil
    end)
    return hit
end

-- Hides what is still to hide. The mod's own layout says which actor a piece is; when DDS
-- Scout shows the layout the world's model actors are gone through, seldom.
local function hideModels()
    local left = {}
    for _, w in ipairs(wanted()) do if not made.gone[w.key] then left[#left + 1] = w end end
    if #left == 0 then return end
    local n = 0
    if Layout.shown() then
        for _, w in ipairs(left) do
            for _, got in ipairs(Layout.actorsAt(w.x, w.y, w.r)) do
                if valid(got.actor) and fits(w, got.actor) then
                    putAway(got.actor)
                    made.gone[w.key] = true
                    n = n + 1
                end
            end
        end
    elseif os.clock() >= (made.scanAt or 0) then
        made.scanAt = os.clock() + 8
        for _, a in ipairs(FindAllOf("StaticMeshActor") or {}) do
            for _, w in ipairs(left) do
                if not made.gone[w.key] and valid(a) and fits(w, a) then
                    putAway(a)
                    made.gone[w.key] = true
                    n = n + 1
                end
            end
        end
    end
    if n > 0 then
        BDoors.stats.hidden = BDoors.stats.hidden + n
        log("Bends doors: %d model piece(s) put away (%d still looked for)", n, #left - n)
    end
end

local function build(player)
    local world = player:GetWorld()
    made = { owner = player:GetAddress(), bays = {}, houses = {}, gone = {} }
    seenOpen, quiet = {}, {}
    local n = 0
    for i, b in ipairs(BDoors.BAYS) do
        local a = standing(GARAGE_BASE, b.x, b.y)
        if not a then
            a = spawn(world, GARAGE, b.x, b.y, BAY_Z, BAY_YAW)
            if a then
                n = n + 1
                pcall(function()
                    a.garageLocked = true
                    a.canLockpick = true
                end)
            end
        end
        made.bays[i] = a
        seenOpen[i] = false
    end
    for i, h in ipairs(BDoors.HOUSES) do
        local a = standing(DOOR_BASE, h.x, h.y)
        if not a then
            a = spawn(world, h.cls, h.x, h.y, h.z, h.yaw)
            if a then
                n = n + 1
                pcall(function()
                    a.doorLocked = true
                    a.canLockpick = true
                    a.canBreach = false
                    a.resetLockpick = true
                end)
            end
        end
        made.houses[i] = a
    end
    BDoors.stats.made = BDoors.stats.made + n
    if World.role == "guest" then Net.send("bdg", { q = true }, Net.S.owner) end
    log("Bends doors: %d real door(s) put in (%d bays, %d house doors)", n, #BDoors.BAYS, #BDoors.HOUSES)
end

local function clear()
    local m = made
    made = nil
    if not m or World.gone then return end
    for _, list in ipairs({ m.bays, m.houses }) do
        for _, a in pairs(list) do pcall(function() if valid(a) and Core.alive(a) then a:K2_DestroyActor() end end) end
    end
end

---------------------------------------------------------------- a garage door's opening, shared

local function isOpen(a)
    local ok, v = pcall(function() return a.garageOpen == true end)
    return ok and v == true
end

local function tell(i, open)
    if not World.shared() then return end
    for _, id in ipairs(World.targets()) do Net.send("bdg", { i = i, o = open }, id) end
    BDoors.stats.told = BDoors.stats.told + 1
end

-- (the host passes a guest's on to the other guests)
Net.on("bdg", function(sender, data)
    if not live() or not World.active then return end
    if World.role == "host" and not World.isPeer(sender) then return end
    if World.role == "guest" and sender ~= Net.S.owner then return end
    -- (q: a guest whose doors have just been made asks which bays stand open)
    if data.q == true then
        if World.role == "host" and made then
            for n, a in pairs(made.bays) do
                if Core.alive(a) and isOpen(a) then Net.send("bdg", { i = n, o = true }, sender) end
            end
        end
        return
    end
    local i, open = tonumber(data.i), data.o == true
    if not i or not BDoors.BAYS[i] then return end
    if World.role == "host" then
        for id in pairs(World.inWorld) do if id ~= sender then Net.send("bdg", { i = i, o = open }, id) end end
    end
    BDoors.stats.heard = BDoors.stats.heard + 1
    local a = made and made.bays[i]
    if not a or not Core.alive(a) then return end
    seenOpen[i] = open
    if isOpen(a) ~= open then
        quiet[i] = os.clock() + 8
        pcall(function()
            -- (a locked door does not move; the lock's own state comes with coop/sync.lua)
            local locked = a.garageLocked
            a.garageLocked = false
            a:toggleGarageDoor()
            a.garageLocked = locked
        end)
    end
end)

Core.every(0.5, function()
    if not live() or not made or not World.shared() then return end
    local now = os.clock()
    for i, a in pairs(made.bays) do
        if Core.alive(a) then
            if quiet[i] then
                if now >= quiet[i] then quiet[i] = nil end
            else
                local open = isOpen(a)
                if open ~= seenOpen[i] then
                    seenOpen[i] = open
                    tell(i, open)
                end
            end
        end
    end
end)

---------------------------------------------------------------- upkeep

Core.every(2, function()
    if not live() then return end
    local player = World.player()
    if not player or not on() then
        if made then clear() end
        return
    end
    if made and made.owner ~= player:GetAddress() then made = nil end
    if not made then
        local ok, e = pcall(build, player)
        if not ok then log("Bends doors: %s", tostring(e)) end
    end
    if made then
        local ok, e = pcall(hideModels)
        if not ok then log("Bends doors: %s", tostring(e)) end
    end
end)

World.listen("loading", function()
    if not live() or not made then return end
    local player = World.player()
    if player and player:GetAddress() == made.owner then clear() else made = nil end
end)

function BDoors.shutdown() clear() end
function BDoors.made() return made end       -- (for test scripts)

return BDoors
