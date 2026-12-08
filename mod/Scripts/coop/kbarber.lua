-- The barber of the Kowloon city addon: in the room of the city that once held a second
-- dance floor. Every game builds its own copy while its player is near: a stool, a dresser
-- with a mirror above it against the wall opposite the door, two posters, a few bottles, one
-- light, and a man of the city who stands beside the stool. He is one of the city's keepers
-- (coop/kshop.lua gives him his name, his talk and what he says to a face he knows); asking
-- him for a new look opens the hair screen (coop/look.lua), as at the barbershop in town.
-- Nothing of it is saved, nothing of it is on a map.

local Core = require("core")
local World = require("coop.world")
local Avatar = require("coop.avatar")
local KShop = require("coop.kshop")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KBARBER_GEN") or 0) + 1
_G.DDSMP_KBARBER_GEN = GEN
local function live() return rawget(_G, "DDSMP_KBARBER_GEN") == GEN end

local KBarber = { ID = "barber", TITLE = "BARBER", STORE = "Barber", NAME = "Barber", FOCUS = { up = 70, at = 0.5 }, FOV = 50 }

local VENUE = "dance"             -- the room's name in the city's file
local KEY = 5001                  -- his number among the city's keepers
local RANGE = 3000
local HEIGHT = 270                -- floor to ceiling
local MAN = "/Game/Skeletal/NPC/StreetPopulation/streetPersonMale07BP.streetPersonMale07BP_C"

local MESH = {
    mirror = "/Game/ModularBarInterior/Meshes/BarProps/Restroom/SM_Mirror.SM_Mirror",
    dresser = "/Game/StaticMeshes/Furniture/SM_Classic_Commode_2.SM_Classic_Commode_2",
    stool = "/Game/AssetPacks/ModernKitchen/StaticMeshes/CounterStool.CounterStool",
    waterfall = "/Game/StaticMeshes/Posters/decoPosterMesh_Poster03.decoPosterMesh_Poster03",
    friend = "/Game/StaticMeshes/Posters/decoPosterMesh_Poster01.decoPosterMesh_Poster01",
    bottle = "/Game/AbandonedLaboratory/Meshes/SM_Flask_04_SM_Flask_04_LOD0.SM_Flask_04_SM_Flask_04_LOD0",
    jar = "/Game/AbandonedLaboratory/Meshes/SM_Flask_03_SM_Flask_03_LOD0.SM_Flask_03_SM_Flask_03_LOD0",
    white = "/Game/RubbleDebrisTrash/Models/SM_BottleD.SM_BottleD",
    fluid = "/Game/Interactive/Additives/FluidBottle.FluidBottle",
    rag = "/Game/RubbleDebrisTrash/Models/SM_Cloth_02.SM_Cloth_02",
}
-- Each piece: d = how far from the wall opposite the door, u = how far along it from the
-- mirror's middle, z above the floor, yaw as if the wall faced -X (turned with the room).
-- The dresser is 170 wide, 44 deep, 86 high; the mirror 135 x 71 at this size, its middle 152
-- up; the stool's pivot is 80 above its feet; the posters are 80 wide and 112 high.
KBarber.PROPS = {
    { m = "dresser", d = 23, u = 0, z = 0, yaw = 90 },
    { m = "mirror", d = 1, u = 0, z = 152, yaw = 0, s = { X = 1, Y = 0.5, Z = 0.5 } },
    { m = "stool", d = 112, u = 0, z = 80, yaw = 22 },
    { m = "waterfall", d = 1.5, u = -130, z = 172.5, yaw = 0, roll = -1.5, collide = false },
    { m = "friend", d = 1.5, u = 130, z = 172.5, yaw = 0, roll = 2, collide = false },
    { m = "bottle", d = 12, u = -72, z = 85.5, collide = false },
    { m = "jar", d = 12, u = -55, z = 85.5, collide = false },
    { m = "rag", d = 25, u = 12, z = 85.5, yaw = 90, collide = false },
    { m = "fluid", d = 12, u = 50, z = 85.5, yaw = 15, collide = false },
    { m = "white", d = 12, u = 66, z = 85.5, collide = false },
}
KBarber.LIGHT = { d = 150, u = 30, z = 195, i = 2400, r = 560 }
KBarber.STATION = 0               -- the mirror's middle, along the wall from the room's middle
KBarber.MAN = { d = 118, u = 85, yaw = 180 }
KBarber.WALL = 0                  -- how far inside the room's edge the wall's face is

local built = nil        -- { owner, actors, man, room }

-- The room's measures for the pieces: the wall opposite the door, and which way it faces.
local function layout(v)
    local sgn = (v.dy > v.y) and -1 or 1
    local wall = v.y + sgn * (v.hy - KBarber.WALL)
    local cx = v.x + KBarber.STATION
    local L = { sgn = sgn, floor = v.floor }
    function L.at(d, u) return cx - sgn * u, wall - sgn * d end
    function L.yaw(a) return ((a or 0) + sgn * 90) % 360 end
    return L
end

local function clear()
    local b = built
    built = nil
    if not b or World.gone then return end
    for _, a in ipairs(b.actors) do pcall(function() if valid(a) then a:K2_DestroyActor() end end) end
end

local function place(v)
    local L = layout(v)
    local x, y = L.at(KBarber.MAN.d, KBarber.MAN.u)
    return { key = KEY, use = "barber", trade = "barber", level = 0, x = x, y = y, z = v.floor + 90, yaw = L.yaw(KBarber.MAN.yaw), sit = false }
end

local function spawnMan(player, pl)
    local class = StaticFindObject(MAN)
    if not valid(class) then
        pcall(function() LoadAsset((MAN:gsub("%.[^.]*$", ""))) end)
        class = StaticFindObject(MAN)
    end
    if not valid(class) then error("no class for the barber") end
    local ai = StaticFindObject("/Script/AIModule.Default__AIBlueprintHelperLibrary")
    local rot = { Pitch = 0, Yaw = pl.yaw, Roll = 0 }
    local npc = Core.call(ai, "SpawnAIFromClass", table.pack(player, class, nil, { X = pl.x, Y = pl.y, Z = pl.z + 10 }, rot, true), table.pack(nil))
    if not valid(npc) then error("the barber did not spawn") end
    -- he is this game's alone: never in a save
    pcall(function() if valid(npc.RamaSave) then npc.RamaSave:K2_DestroyComponent(npc) end end)
    pcall(function() npc.StandStill = true end)
    pcall(function() npc:K2_SetActorRotation(rot, false) end)
    return npc
end

local function build(player, v)
    local world = player:GetWorld()
    local b = { owner = player:GetAddress(), actors = {}, room = v }
    built = b
    local L = layout(v)
    local class = StaticFindObject("/Script/Engine.StaticMeshActor")
    for _, it in ipairs(KBarber.PROPS) do
        local m = Avatar.asset(MESH[it.m])
        if m then
            local x, y = L.at(it.d, it.u)
            local a = world:SpawnActor(class, { X = x, Y = y, Z = v.floor + it.z }, { Pitch = 0, Yaw = L.yaw(it.yaw), Roll = it.roll or 0 })
            if valid(a) then
                b.actors[#b.actors + 1] = a
                a:SetMobility(2)
                a.StaticMeshComponent:SetStaticMesh(m)
                if it.s then a:SetActorScale3D(it.s) end
                if it.collide == false then a:SetActorEnableCollision(false) end
            end
        else
            log("Kowloon barber: mesh %s is not available", it.m)
        end
    end
    pcall(function()
        local it = KBarber.LIGHT
        local x, y = L.at(it.d, it.u)
        local l = world:SpawnActor(StaticFindObject("/Script/Engine.PointLight"), { X = x, Y = y, Z = v.floor + it.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if not valid(l) then return end
        b.actors[#b.actors + 1] = l
        local c = l.LightComponent
        c:SetMobility(2)
        pcall(function() c.SpecularScale = 0 end)
        c:SetIntensity(it.i)
        c:SetAttenuationRadius(it.r)
        c:SetLightColor({ R = 1, G = 0.9, B = 0.78, A = 1 }, true)
        c:SetCastShadows(false)
    end)
    -- no tags on the room's walls
    pcall(function()
        local NoTag = require("coop.notag")
        local room = { x0 = v.x - v.hx, x1 = v.x + v.hx, y0 = v.y - v.hy, y1 = v.y + v.hy, floor = v.floor, ceiling = v.floor + HEIGHT }
        local doors = { { wall = (L.sgn > 0) and "y0" or "y1", at = v.dx, half = 70 } }
        for _, a in ipairs(NoTag.panels(world, room, doors)) do b.actors[#b.actors + 1] = a end
    end)
    local pl = place(v)
    local ok, npc = pcall(spawnMan, player, pl)
    if ok then
        b.man = npc
        b.actors[#b.actors + 1] = npc
    else
        log("Kowloon barber: %s", tostring(npc))
    end
    log("Kowloon barber: built (%d pieces, the barber %s)", #b.actors, tostring(ok))
end

-- The place among the city's keepers, for as long as the room is known.
local function register(v)
    local pl = place(v)
    for i, e in ipairs(KShop.EXTRA) do
        if e.key == KEY then
            e.x, e.y, e.z, e.yaw = pl.x, pl.y, pl.z, pl.yaw
            return KShop.EXTRA[i]
        end
    end
    KShop.EXTRA[#KShop.EXTRA + 1] = pl
    local known = KShop.places()
    local there = false
    for _, e in ipairs(known) do if e.key == KEY then there = true end end
    if not there and #known > 0 then
        known[#known + 1] = pl
        if KShop.adopt then KShop.adopt(pl) end
    end
    return pl
end

function KBarber.distance()
    local player = World.player()
    local b = built
    if not player or not b then return math.huge end
    local l = player:K2_GetActorLocation()
    return math.sqrt((l.X - b.room.x) ^ 2 + (l.Y - b.room.y) ^ 2 + ((l.Z - (b.room.floor + 90)) * 2) ^ 2)
end

-- Asked for a new look: the hair screen, the player looking at a figure like them in the
-- corner beside the station.
KShop.onBarber = function(pl)
    if not live() or not built or not pl or pl.key ~= KEY then return end
    local v, L = built.room, layout(built.room)
    local Look = package.loaded["coop.look"]
    if not Look or not Look.openShop then return end
    local o = KShop.open()[KEY]
    KBarber.NAME = (o and o.name) or "Barber"
    KBarber.FITTING = { x = v.x + 172, y = v.y + L.sgn * 20, z = v.floor + 88 }
    KBarber.VIEWPOINT = { x = v.x - 43, y = v.y + L.sgn * 20 }
    local ok, e = pcall(Look.openShop, KBarber)
    if not ok or e == false then log("Kowloon barber: the hair screen did not open: %s", tostring(e)) end
end

Core.every(1, function()
    if not live() then return end
    local player = World.player()
    if not player then return end
    if built and built.owner ~= player:GetAddress() then built = nil end      -- another world: its actors are gone
    local v = nil
    if World.extras() and Core.config.KowloonShop ~= false then
        pcall(function() v = require("coop.kowloon").venue(VENUE, RANGE) end)
    end
    if not v then
        if built then
            local busy = false
            pcall(function() busy = player.inDialogue == true end)
            if not busy then clear() end
        end
        return
    end
    register(v)
    if built and built.man and not Core.alive(built.man) then clear() end
    if not built and os.clock() - (KBarber.builtAt or -100) > 10 then
        KBarber.builtAt = os.clock()
        local ok, e = xpcall(function() build(player, v) end, debug.traceback)
        if not ok then
            log("Kowloon barber: %s", tostring(e))
            clear()
        end
    end
end)

-- A save loaded from inside the game: the level stays, so what was built is taken away (it
-- is built again for the new player).
World.listen("loading", function()
    if not live() or not built then return end
    local player = World.player()
    if player and player:GetAddress() == built.owner then clear() else built = nil end
end)

function KBarber.shutdown() clear() end
function KBarber.state() return built end

return KBarber
