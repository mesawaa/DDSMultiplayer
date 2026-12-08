-- OTTO'S: the local shop of North Bends, in the room built as a pawn shop.
--
-- The room is the sector's own: a counter under bars across it, cabinets on the wall behind,
-- a cash machine outside, and the slot machines of coop/slots.lua at its west wall. This
-- module makes it a shop, while the player is near and the Bends are in the world:
--   - what stands in the room besides the sector's pieces (coop/pawnroom.lua): the bars and
--     counter that close the cage on its west side, two racks with goods, the till, things in
--     pawn, lamps with their light;
--   - the pawnbroker behind the counter, one of the street's people with a name of his own.
--     He is talked to as the game's shopkeepers are, and his sale answer opens the game's BUY
--     window with what the gas station sells, at its prices (a row of its own in the game's
--     shop table, kept the same as the gas station's). The game's map shows the shop as it
--     shows its own. Winning scratch tickets are cashed with him (coop/lotto.lua);
--   - nobody gets behind the counter: unseen walls stand over it, for people only;
--   - nothing can be sprayed inside (coop/notag.lua).
-- Every game makes all of this for itself; nothing of it is saved or sent.

local Core = require("core")
local World = require("coop.world")
local Repl = require("coop.repl")
local ROOM_PIECES = require("coop.pawnroom")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_PAWN_GEN") or 0) + 1
_G.DDSMP_PAWN_GEN = GEN
local function live() return rawget(_G, "DDSMP_PAWN_GEN") == GEN end

local Pawn = {}

-- The room: the faces of its walls, its floor and ceiling; its door in the south wall.
Pawn.ROOM = { x0 = 26187, x1 = 26847, y0 = 24180, y1 = 24740, floor = 129.7, ceiling = 429.7 }
local ROOM = Pawn.ROOM
local DOOR = { wall = "y0", at = 26512, half = 75 }
Pawn.NEAR, Pawn.FAR = 6000, 8000         -- the room is furnished this near the player, and emptied this far

-- The pawnbroker: where he stands and looks, who he is, what he says first.
Pawn.KEEPER = { x = 26512, y = 24566, yaw = -90, name = "Otto", hello = "Buying, or just out of the rain?",
    class = "/Game/Skeletal/NPC/StreetPopulation/streetPersonMale07BP.streetPersonMale07BP_C" }
local KEEPER = Pawn.KEEPER

-- The shop: its row in the game's shop table (a copy of the gas station's, under its own name).
Pawn.ROW = "SHOP-BENDS-PAWN"
Pawn.LIKE = "SHOP-AMY"
Pawn.NAME, Pawn.TEXT = "OTTO'S", "A local shop with basic items and slot machines"
local DB = "/Game/DataTables/ShopDatabase.ShopDatabase"
local P = { list = "ShopProducts_9_7832D5B44318B6677AC337AC9D3E48C9", id = "ProductID_2_61D18C814F9413C4177AA3B03A69AE14",
    price = "ProductPrice_5_328C964B4BE6AF79ACFB95BA8AA2E907", name = "ShopName_3_26074EFA4B31008BC4205ABEE3669139",
    text = "ShopDescription_5_82611B7E4BBA7B9175B3B4BF1B096C5A" }
local SHOP_CLASS = "/Game/Economic/shopInstance.shopInstance_C"
local DIALOGUE = "/Game/Interactive/dialogueInstance.dialogueInstance_C"

-- The light under each lamp of the room.
Pawn.LIGHT = { intensity = 1500, radius = 750, color = { R = 1, G = 0.86, B = 0.66, A = 1 }, drop = 30 }
-- Unseen walls over the counters (middle and size), for people only: the front, the side,
-- the corner between the side counter and the cabinets.
local WALLS = {
    { 26573, 24436, 335, 548, 14, 190 },
    { 26306, 24590, 335, 14, 300, 190 },
    { 26315, 24725, 185, 32, 30, 112 },
}

local function active() return World.extras() and Core.config.PawnShop ~= false end

local asset = Core.asset

local function loadClass(path)
    local class = StaticFindObject(path)
    if valid(class) then return class end
    pcall(function() LoadAsset((path:gsub("%.[^.]*$", ""))) end)
    class = StaticFindObject(path)
    if valid(class) then return class end
    return nil
end

function Pawn.holds(x, y)
    return x > ROOM.x0 - 40 and x < ROOM.x1 + 40 and y > ROOM.y0 - 40 and y < ROOM.y1 + 40
end

---------------------------------------------------------------- the stock

local rowsAt = nil       -- the shop table the row was last made in

-- The row is there and holds what the gas station's row holds.
local function ensureRow()
    local db = Core.class(DB) or asset(DB)
    if not db then return false end
    local ok, e = pcall(function()
        local from = db:FindRow(Pawn.LIKE)
        if from == nil then error("no row " .. Pawn.LIKE) end
        local have = nil
        pcall(function() have = db:FindRow(Pawn.ROW) end)
        local fresh = have == nil or rowsAt ~= db:GetAddress()
        if have == nil then
            db:AddRow(Pawn.ROW, from)
            have = db:FindRow(Pawn.ROW)
        end
        if fresh then
            have[P.name] = FText(Pawn.NAME)
            have[P.text] = FText(Pawn.TEXT)
            rowsAt = db:GetAddress()
        end
        local want = {}
        from[P.list]:ForEach(function(_, el)
            local p = el:get()
            want[#want + 1] = { id = p[P.id]:ToString(), price = tonumber(p[P.price]) or 0 }
        end)
        local list = have[P.list]
        local n, same = list:GetArrayNum(), true
        if n ~= #want then
            same = false
        else
            for i = 1, n do
                if list[i][P.id]:ToString() ~= want[i].id or list[i][P.price] ~= want[i].price then same = false break end
            end
        end
        if same then return end
        if n > #want then
            pcall(function() list:Empty() end)
            n = list:GetArrayNum()
        end
        for i, p in ipairs(want) do
            if i <= n then
                list[i][P.id] = FName(p.id)
                list[i][P.price] = p.price + 0.0
            else
                list[i] = { [P.id] = FName(p.id), [P.price] = p.price + 0.0 }
            end
        end
        log("Pawn shop: %d products on sale", #want)
    end)
    if not ok then
        log("Pawn shop: its stock could not be made: %s", tostring(e))
        return false
    end
    return true
end
Pawn.ensureRow = ensureRow

---------------------------------------------------------------- the room

local room = nil         -- { owner, actors, npc, shop, dialogue, lights }
local failed = nil       -- the player it could not be made for

local function noSave(a)
    pcall(function() if valid(a.RamaSave) then a.RamaSave:K2_DestroyComponent(a) end end)
end

local function destroy(a)
    pcall(function() if Core.alive(a) then a:K2_DestroyActor() end end)
end

local function clear()
    local r = room
    room = nil
    if not r or World.gone then return end
    local player = World.player()
    if not player or player:GetAddress() ~= r.owner then return end      -- another world: its actors went with it
    destroy(r.dialogue)
    destroy(r.shop)
    destroy(r.npc)
    for _, a in ipairs(r.actors) do destroy(a) end
end
Pawn.clear = clear

-- The furniture shopkeeper's lines, with the sale answer as it is (see coop/kshop.lua).
local function talkTemplate()
    for _, d in ipairs(Core.actors(DIALOGUE) or {}) do
        if Core.alive(d) then
            local v = Repl.export(d, { "dialogueLines" }).dialogueLines
            if type(v) == "string" and v:find('"Show me your products"', 1, true) and v:find('"How can I help you?"', 1, true) then
                local back = nil
                pcall(function() back = d.tradeReturnID end)
                return { text = v, back = back }
            end
        end
    end
    return nil
end

local function spawnKeeper(player, r)
    local class = loadClass(KEEPER.class)
    if not class then error("no class for the pawnbroker") end
    local ai = StaticFindObject("/Script/AIModule.Default__AIBlueprintHelperLibrary")
    local at = { X = KEEPER.x, Y = KEEPER.y, Z = ROOM.floor + 90 }
    local rot = { Pitch = 0, Yaw = KEEPER.yaw, Roll = 0 }
    local npc = Core.call(ai, "SpawnAIFromClass", table.pack(player, class, nil, at, rot, true), table.pack(nil))
    if not valid(npc) then error("the pawnbroker did not spawn") end
    r.npc = npc
    for _, name in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = npc[name] if valid(c) then c:K2_DestroyComponent(npc) end end)
    end
    -- he stays where he is put: what his own blueprints do every frame is switched off
    pcall(function() npc:SetActorTickEnabled(false) end)
    pcall(function() npc:GetController():SetActorTickEnabled(false) end)
    pcall(function() npc.StandStill = true end)
    pcall(function() npc.bUseControllerRotationYaw = false end)
    pcall(function()
        local cm = npc.CharacterMovement
        cm.bOrientRotationToMovement = false
        cm.bUseControllerDesiredRotation = false
        cm:DisableMovement()
        cm:SetComponentTickEnabled(false)
    end)
    pcall(function() npc:K2_SetActorLocationAndRotation(at, rot, false, {}, true) end)
    pcall(function() npc.characterName = FText(KEEPER.name) end)
    pcall(function() npc.characterSurname = FText("") end)
    pcall(function() npc.characterFullName = FText(KEEPER.name) end)
    pcall(function() npc.isStreetPerson = false end)
    pcall(function() npc.needsDrugs = false end)
end

local function openShop(player, r)
    local t = talkTemplate()
    if not t then error("no shopkeeper's talk to copy") end
    if not ensureRow() then error("no row") end
    local world = player:GetWorld()
    local sc = loadClass(SHOP_CLASS)
    if not sc then error("no shop class") end
    -- (the game's map shows a shop where its shop actor is)
    r.shop = world:SpawnActor(sc, { X = KEEPER.x, Y = KEEPER.y, Z = ROOM.floor }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(r.shop) then error("the shop did not spawn") end
    noSave(r.shop)
    r.shop.ShopID = FName(Pawn.ROW)
    pcall(function() r.shop.DisableMap = false end)
    local a, b = t.text:find('"How can I help you?"', 1, true)
    local text = t.text:sub(1, a - 1) .. '"' .. KEEPER.hello .. '"' .. t.text:sub(b + 1)
    r.dialogue = world:SpawnActor(StaticFindObject(DIALOGUE), { X = KEEPER.x, Y = KEEPER.y, Z = ROOM.floor - 300 }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(r.dialogue) then error("the talk did not spawn") end
    noSave(r.dialogue)
    Repl.importRaw(r.dialogue, "dialogueLines", text)
    if t.back ~= nil then pcall(function() r.dialogue.tradeReturnID = t.back end) end
    local npc = r.npc
    npc.shopOwner = true
    npc.shopReference = r.shop
    r.dialogue.talkerRef = npc
    npc.curDialogue = r.dialogue
end

local function build(player)
    local world = player:GetWorld()
    local r = { owner = player:GetAddress(), actors = {}, lights = {} }
    room = r
    local class = StaticFindObject("/Script/Engine.StaticMeshActor")
    local function put(meshPath, x, y, z, yaw, sx, sy, sz)
        local mesh = asset(meshPath)
        if not mesh then
            log("Pawn shop: model %s is not available", meshPath)
            return nil
        end
        local a = world:SpawnActor(class, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        r.actors[#r.actors + 1] = a
        a:SetMobility(2)
        a.StaticMeshComponent:SetStaticMesh(mesh)
        a:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw or 0, Roll = 0 }, false, {}, true)
        a:SetActorScale3D({ X = sx or 1, Y = sy or 1, Z = sz or 1 })
        return a
    end
    for _, p in ipairs(ROOM_PIECES) do
        local a = put(p.mesh, p.x, p.y, p.z, p.yaw, p.sx, p.sy, p.sz)
        if a then
            if p.solid ~= true then a:SetActorEnableCollision(false) end
            if p.tag == "lamp" then
                local l = world:SpawnActor(StaticFindObject("/Script/Engine.PointLight"), { X = p.x, Y = p.y, Z = p.z - Pawn.LIGHT.drop }, { Pitch = 0, Yaw = 0, Roll = 0 })
                r.actors[#r.actors + 1] = l
                local c = l.LightComponent
                c:SetMobility(2)
                pcall(function() c.SpecularScale = 0.3 end)
                c:SetIntensity(Pawn.LIGHT.intensity * (p.power or 1))
                c:SetAttenuationRadius(Pawn.LIGHT.radius)
                c:SetLightColor(Pawn.LIGHT.color, true)
                c:SetCastShadows(false)
            end
        end
    end
    -- the unseen walls
    for _, w in ipairs(WALLS) do
        local a = put("/Engine/BasicShapes/Cube.Cube", w[1], w[2], w[3], 0, w[4] / 100, w[5] / 100, w[6] / 100)
        if a then
            a:SetActorHiddenInGame(true)
            local c = a.StaticMeshComponent
            c:SetCollisionEnabled(3)
            c:SetCollisionResponseToAllChannels(0)
            c:SetCollisionResponseToChannel(2, 2)       -- people
        end
    end
    pcall(function()
        for _, a in ipairs(require("coop.notag").panels(world, ROOM, { DOOR })) do r.actors[#r.actors + 1] = a end
    end)
    spawnKeeper(player, r)
    openShop(player, r)
    log("Pawn shop: the room is set up (%d pieces), %s keeps it", #r.actors, KEEPER.name)
end

local function nearRoom(player, range)
    local there = false
    pcall(function() there = require("coop.bends").state().active == true end)
    if not there then return false end
    local l = player:K2_GetActorLocation()
    return math.abs(l.X - (ROOM.x0 + ROOM.x1) / 2) < range and math.abs(l.Y - (ROOM.y0 + ROOM.y1) / 2) < range
end

Core.every(1, function()
    if not live() then return end
    local player = World.player()
    if not player or World.joining or World.gone then return end
    local me = player:GetAddress()
    if room and room.owner ~= me then room = nil end       -- another world: its actors went with it
    if failed and failed ~= me then failed = nil end
    if room and (not active() or not nearRoom(player, Pawn.FAR) or not Core.alive(room.npc) or not Core.alive(room.shop) or not Core.alive(room.dialogue)) then
        clear()
        return
    end
    if not room then
        if failed or not active() or not nearRoom(player, Pawn.NEAR) then return end
        local ok, e = xpcall(function() build(player) end, debug.traceback)
        if not ok then
            log("Pawn shop: the room could not be set up: %s", tostring(e))
            clear()
            failed = me
        end
        return
    end
    ensureRow()
end)

-- Scratch tickets are cashed with him as with the game's shopkeepers.
pcall(function()
    local Lotto = require("coop.lotto")
    if type(Lotto.SHOPS) ~= "table" then return end
    for i = #Lotto.SHOPS, 1, -1 do
        if Lotto.SHOPS[i].key == "pawn" then table.remove(Lotto.SHOPS, i) end
    end
    Lotto.SHOPS[#Lotto.SHOPS + 1] = { key = "pawn", find = function()
        if live() and room and Core.alive(room.npc) then return { room.npc } end
        return {}
    end }
end)

-- A save loaded from inside the game: the level stays, so the room is taken away (and made
-- again for the new player).
World.listen("loading", function()
    if live() then clear() end
end)

World.listen("stop", function()
    if live() and not active() then clear() end
end)

pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_LoadFromFile", function()
    if live() then rowsAt = nil end
end)

-- For reloading the module while developing.
function Pawn.shutdown() clear() end
function Pawn.rebuild() clear() failed = nil end
function Pawn.state() return room end

return Pawn
