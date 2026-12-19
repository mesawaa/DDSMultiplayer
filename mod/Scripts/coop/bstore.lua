-- DDS Multiplayer (co-op): the general store of the Bends.
--
-- The store's owner (coop/bends.lua, Bends.PEOPLE "store") stands inside his shop on the main
-- street, at a white rack like the one of Marco's clothes corner: the same two pieces of
-- shop furniture, with hats and folded clothes on its boards and a lamp over it, against the
-- shop's back wall. The mod's key by him opens the clothes screen with what he sells: the
-- scarf jacket in colours of his own, tinted sports sunglasses, a few frames (coop/look.lua,
-- `shop = "bends"` and `bends = true`). Every game builds its own copy; nothing is saved.
--
-- The room: x 20414..21276, y 20080 (the street's wall, with the door) .. 20540 (the back
-- wall; east of x 20900 it goes back to 20744), floor at 110. The rack takes the back wall
-- from x 20550 to 20850, where the layout has a wardrobe and a drawer: those are hidden.

local Core = require("core")
local World = require("coop.world")
local Avatar = require("coop.avatar")
local Bends = require("coop.bends")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_BSTORE_GEN") or 0) + 1
_G.DDSMP_BSTORE_GEN = GEN
local function live() return rawget(_G, "DDSMP_BSTORE_GEN") == GEN end

local BStore = { ID = "bends", NAME = "The store owner", TITLE = "GENERAL STORE", STORE = "General store" }

local FLOOR = 110
local STAND = FLOOR + 88
local WALL = 20540               -- the back wall, on the room's side
-- The rack: its two pieces stand at one end of it and reach 300 to the west; its boards are
-- 6 to 38 in front of the wall, their tops at the heights below (as at Marco's).
local RACK = { x = 20850, long = 300, back = WALL - 6, middle = WALL - 22, front = WALL - 38,
    boards = { 125, 189, 224.5, 264, 296, 328, 360 } }
local ROOM = { x0 = 20414, x1 = 21276, y0 = 20080, y1 = WALL,
    doors = { { wall = "y0", at = 20500, half = 70 }, { wall = "y1", at = 20490, half = 70 } } }
local PIECES = "/Game/StaticMeshes/Interior/Shops/"
local SPOT = { x = 20584, y = 20351, z = STAND, yaw = -70 }
local FITTING = { x = 20720, y = 20345, z = STAND }
local VIEWPOINT = { x = 20700, y = 20112 }
local REACH = 230
local BUILD_RANGE = 3500
local CLOTHES = "/Game/MiddleEast/Meshes/"
local HAT_DROP = 173

local PILE = {
    SM_clothes_B_03 = { len = 32, top = 6, w = 92, t = 16 },
    SM_clothes_A_05 = { len = 47, top = 7, w = 70, t = 22 },
}
local function across(count, step)
    local out, middle = {}, RACK.x - RACK.long / 2
    for i = 1, count do out[i] = middle + (i - (count + 1) / 2) * step end
    return out
end
local PILE_X, HAT_X = across(4, 75), across(6, 50)
local LAYOUT = {
    hats = {
        { board = 5, meshes = { "Hats_Hair/SK_ma_hat_cap_02", "Hats_Hair/SK_ma_hat_casual_set_beanie_01", "Hats_Hair/SK_ma_hat_flatcap_01",
            "Hats_Hair/SK_ma_hat_cap_01", "Hats_Hair/SK_ma_hat_beret_01", "Hats_Hair/SK_ma_hat_country_02" } },
        { board = 4, meshes = { "Hats_Hair/SK_ma_hat_flatcap_01", "Hats_Hair/SK_ma_hat_cap_01", "Hats_Hair/SK_ma_hat_cap_02",
            "Hats_Hair/SK_ma_hat_country_02", "Hats_Hair/SK_ma_hat_casual_set_beanie_01", "Hats_Hair/SK_ma_hat_beret_01" } },
    },
    piles = {
        { board = 3, mesh = "SM_clothes_A_05", scale = 0.55, count = 2, step = 6 },
        { board = 3, mesh = "SM_clothes_B_03", scale = 0.62, count = 3, step = 4.5 },
        { board = 3, mesh = "SM_clothes_A_05", scale = 0.55, count = 2, step = 6 },
        { board = 3, mesh = "SM_clothes_B_03", scale = 0.62, count = 3, step = 4.5 },
        { board = 2, mesh = "SM_clothes_B_03", scale = 0.62, count = 3, step = 4.5 },
        { board = 2, mesh = "SM_clothes_A_05", scale = 0.55, count = 2, step = 6 },
        { board = 2, mesh = "SM_clothes_B_03", scale = 0.62, count = 3, step = 4.5 },
        { board = 2, mesh = "SM_clothes_A_05", scale = 0.55, count = 2, step = 6 },
    },
    lamp = { x = 20700, y = 20315, z = FLOOR + 250, intensity = 2600, radius = 520 },
}
BStore.SPOT, BStore.FITTING, BStore.VIEWPOINT, BStore.LAYOUT, BStore.RACK = SPOT, FITTING, VIEWPOINT, LAYOUT, RACK

-- The owner's place inside the shop (the Bends module puts him there and the story finds him there).
for _, who in ipairs(Bends.PEOPLE) do
    if who.key == "store" then
        who.x, who.y, who.yaw = SPOT.x, SPOT.y, SPOT.yaw
        who.look.glasses = "SK_ma_glass_03#MI_glass_purple"
    end
end

local built = nil        -- { owner, props = {}, todo }
local hidden = false

local function owner()
    local p = nil
    pcall(function() p = Bends.state().people.store end)
    if p and valid(p.body) then return p end
    return nil
end

local function clear()
    local b = built
    built = nil
    if not b or World.gone then return end
    for _, a in ipairs(b.props or {}) do pcall(function() if valid(a) then a:K2_DestroyActor() end end) end
end

local function build(player)
    clear()
    local world = player:GetWorld()
    local b = { owner = player:GetAddress(), props = {}, todo = {} }
    built = b
    hidden = false
    local function put(class, x, y, z, rotation, solid)
        local a = world:SpawnActor(StaticFindObject(class), { X = x, Y = y, Z = z }, rotation or { Pitch = 0, Yaw = 0, Roll = 0 })
        if not solid then a:SetActorEnableCollision(false) end
        b.props[#b.props + 1] = a
        return a
    end
    local function later(fn) b.todo[#b.todo + 1] = fn end
    -- the layout's wardrobe and drawer where the rack goes: out of sight, nothing to bump into
    -- (found by a trace, which only meets what is there now; the layout may be Scout's or ours)
    later(function()
        local function meet(x0, y0, z0, x1, y1, z1)
            local hit = {}
            if Core.system():LineTraceSingle(player, { X = x0, Y = y0, Z = z0 }, { X = x1, Y = y1, Z = z1 }, 0, false, {}, 0, hit, true, {}, {}, 0) then
                local a = hit.Actor:get()
                if valid(a) and Core.alive(a) then return a end
            end
        end
        local tries = { { 20750, 20300, FLOOR + 90, 20750, 20700, FLOOR + 90 }, { 20816, 20403, FLOOR + 120, 20816, 20403, FLOOR - 20 },
            { 20790, 20380, FLOOR + 30, 20790, 20700, FLOOR + 30 } }
        for _, t in ipairs(tries) do
            local a = meet(table.unpack(t))
            local m = ""
            pcall(function() m = a.StaticMeshComponent.StaticMesh:GetFName():ToString() end)
            if m == "closetBig01" or m == "SM_Classic_Commode_Drawer_2" then
                a:SetActorHiddenInGame(true)
                a:SetActorEnableCollision(false)
                log("General store: the layout's %s is hidden", m)
            end
        end
    end)
    -- the rack itself: the furniture shop's two pieces, turned to the room
    for _, it in ipairs({ { "storeRack01-300cm_bottom", FLOOR }, { "storeRack01-300cm_top", FLOOR + 150 } }) do
        later(function()
            local m = Avatar.asset(PIECES .. it[1] .. "." .. it[1])
            if not m then
                log("General store: no piece %s", it[1])
                return
            end
            local a = put("/Script/Engine.StaticMeshActor", RACK.x, WALL, it[2], { Pitch = 0, Yaw = 180, Roll = 0 }, true)
            a:SetMobility(2)
            a.StaticMeshComponent:SetStaticMesh(m)
        end)
    end
    for _, row in ipairs(LAYOUT.hats) do
        local top = RACK.boards[row.board]
        for i, name in ipairs(row.meshes) do
            later(function()
                local m = Avatar.mesh(name)
                if not m or not HAT_X[i] then return end
                local a = put("/Script/Engine.SkeletalMeshActor", HAT_X[i], RACK.middle, top - HAT_DROP, { Pitch = 0, Yaw = 180, Roll = 0 })
                a.SkeletalMeshComponent:SetSkeletalMesh(m, true)
            end)
        end
    end
    local slot = {}
    for _, it in ipairs(LAYOUT.piles) do
        slot[it.board] = (slot[it.board] or 0) + 1
        local x = PILE_X[slot[it.board]]
        local piece = PILE[it.mesh]
        later(function()
            local m = Avatar.asset(CLOTHES .. it.mesh .. "." .. it.mesh)
            if not m or not x or not piece then return end
            local s = it.scale
            for n = 1, it.count do
                local z = RACK.boards[it.board] + piece.t * s / 2 + (n - 1) * it.step
                -- (spawned turned as at Marco's, where the pieces were laid by eye: a spawn does not
                -- take a pitch as written. What came of it is then turned a quarter with the rack.)
                local a = put("/Script/Engine.StaticMeshActor", x, RACK.back - piece.top * s, z, { Pitch = 90, Yaw = 0, Roll = 0 })
                a:SetMobility(2)
                pcall(function()
                    local math = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
                    a:K2_SetActorRotation(math:ComposeRotators(a:K2_GetActorRotation(), { Pitch = 0, Yaw = -90, Roll = 0 }), false)
                end)
                a.StaticMeshComponent:SetStaticMesh(m)
                a:SetActorScale3D({ X = s, Y = s, Z = s })
            end
        end)
    end
    later(function()
        local it = LAYOUT.lamp
        local l = put("/Script/Engine.PointLight", it.x, it.y, it.z)
        local c = l.LightComponent
        c:SetMobility(2)
        c:SetIntensity(it.intensity)
        c:SetAttenuationRadius(it.radius)
        c:SetLightColor({ R = 1, G = 0.95, B = 0.88, A = 1 }, true)
        c:SetCastShadows(false)
    end)
    -- no tags on the shop's walls (the ceiling is looked for: the room is the layout's)
    later(function()
        local NoTag = require("coop.notag")
        local top = FLOOR + 290
        pcall(function()
            local hit = {}
            if Core.system():LineTraceSingle(player, { X = 20700, Y = 20280, Z = FLOOR + 60 }, { X = 20700, Y = 20280, Z = FLOOR + 700 }, 0, false, {}, 0, hit, true, {}, {}, 0) then
                top = FLOOR + 60 + hit.Distance
            end
        end)
        local room = { x0 = ROOM.x0, x1 = ROOM.x1, y0 = ROOM.y0, y1 = ROOM.y1, floor = FLOOR, ceiling = top }
        for _, a in ipairs(NoTag.panels(world, room, ROOM.doors)) do b.props[#b.props + 1] = a end
    end)
    log("General store: %d thing(s) for the rack to follow", #b.todo)
end

Core.onTick(function()
    local b = built
    if not live() or not b or not b.todo or #b.todo == 0 then return end
    local player = World.player()
    if not player or player:GetAddress() ~= b.owner then
        b.todo = nil
        return
    end
    for _ = 1, 2 do
        local fn = table.remove(b.todo, 1)
        if not fn then break end
        local ok, e = pcall(fn)
        if not ok then log("General store: %s", tostring(e)) end
    end
end)

function BStore.distance()
    local player = World.player()
    if not player then return math.huge end
    local l = player:K2_GetActorLocation()
    return math.sqrt((l.X - SPOT.x) ^ 2 + (l.Y - SPOT.y) ^ 2 + ((l.Z - SPOT.z) * 2) ^ 2)
end

function BStore.near() return built ~= nil and owner() ~= nil and BStore.distance() <= REACH end

-- The owner out of the picture while the clothes screen shows the customer, and back.
function BStore.hide(on)
    on = on == true
    local p = owner()
    if not p or hidden == on then return end
    hidden = on
    if Core.crumb then Core.crumb("general store: owner hidden %s", tostring(on)) end
    for _, a in ipairs(p.actors or {}) do
        pcall(function() if valid(a) then a:SetActorHiddenInGame(on) end end)
    end
end

-- (his talk is coop/letters.lua's: the story's while he has something to tell, a shopkeeper's
-- after that, which leads to the screen; without either the screen opens directly)
function BStore.talk()
    -- (in the middle of a talk the key opens nothing)
    local busy = false
    pcall(function() busy = World.player().inDialogue == true end)
    if busy then return true end
    local L = package.loaded["coop.letters"]
    if L and L.shopTalk then
        local ok, talks = pcall(L.shopTalk)
        return ok and talks == true
    end
    return false
end

BStore.wanted = function()
    local s = Bends.state()
    return s ~= nil and s.active == true
end

Core.every(1, function()
    if not live() then return end
    local player = World.player()
    if not player or not BStore.wanted() then
        if built then clear() end
        return
    end
    if built and built.owner ~= player:GetAddress() then built = nil end
    local l = player:K2_GetActorLocation()
    local far = (l.X - SPOT.x) ^ 2 + (l.Y - SPOT.y) ^ 2 > BUILD_RANGE * BUILD_RANGE
    if built and far then
        clear()
    elseif not built and not far then
        local ok, e = pcall(Avatar.batch, build, player)
        if not ok then log("General store: %s", tostring(e)) end
    end
end)

World.listen("loading", function()
    if not live() or not built then return end
    local player = World.player()
    if player and player:GetAddress() == built.owner then clear() else built = nil end
end)

function BStore.shutdown() clear() end
function BStore.built() return built end      -- (for test scripts)

return BStore
