-- Keys can be dropped on the ground.
--
-- The game lets a key lie in the world (each key item has its pickup, and what is picked up
-- gives the key back with the uses the pickup was made with), but its inventory refuses to
-- drop one: dragged out of the inventory, a key gets the "cannot be dropped" message. Here
-- the drop is made after the game has refused it: the key's pickup is put at the player's
-- hands with the uses the key has left, and the key leaves the pockets (the backpack, the
-- container it was dragged out of). The apartment keys' pickup has no model of its own: it
-- is given the one the other two keys have.
--
-- A pickup made here is one of the game's own things: it is saved with the game, and what
-- another player's game needs of it travels like any other dropped item (coop/dyn.lua).

local Core = require("core")
local World = require("coop.world")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KEYDROP_GEN") or 0) + 1
_G.DDSMP_KEYDROP_GEN = GEN
local function live() return rawget(_G, "DDSMP_KEYDROP_GEN") == GEN end

local KeyDrop = { stats = { dropped = 0 } }

-- key item -> its pickup
KeyDrop.KEYS = {
    ["ITEM-FACTORY-KEY"] = "/Game/Interactive/pickupItems/keyFactoryPass.keyFactoryPass_C",
    ["ITEM-ELECTRIC-BOX-KEY"] = "/Game/Interactive/pickupItems/keyElectricBox.keyElectricBox_C",
    ["ITEM-APPARTMENT-KEY"] = "/Game/Interactive/pickupItems/keyAppartment.keyAppartment_C",
}
-- key item -> function(pickup, uses): a key that has no pickup class of its own makes the
-- bare pickup it was given its own (coop/gate.lua)
KeyDrop.OWN = {}
local MESH = "/Game/Interactive/pickupItems/itemMeshes/tempKeyMesh.tempKeyMesh"
local BARE = "/Game/Interactive/pickupItems/keyAppartment.keyAppartment_C"
local DROP = "/Game/Player/Inventory/itemDropWidget.itemDropWidget_C"

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function sameGuid(a, b)
    return a.A == b.A and a.B == b.B and a.C == b.C and a.D == b.D
end

-- Does this inventory hold the item of that guid?
local function holds(inv, guid)
    local found = false
    pcall(function()
        inv.ItemLocalGuids:ForEach(function(_, el)
            if sameGuid(el:get(), guid) then found = true end
        end)
    end)
    return found
end

-- A pickup without a model gets the keys' model (the apartment keys').
local function model(a)
    pcall(function()
        local c = a.Model
        if not valid(c) then return end
        local have = c.StaticMesh
        if have and valid(have) then return end
        local mesh = asset(MESH)
        if mesh then c:SetStaticMesh(mesh) end
    end)
end

-- Puts the pickup of a key at the player's hands. `uses`: what the key has left.
function KeyDrop.put(player, id, uses)
    local class = asset(KeyDrop.KEYS[id] or "")
    if not class then return nil end
    local l, f = player:K2_GetActorLocation(), player:GetActorForwardVector()
    local at = { X = l.X + f.X * 45, Y = l.Y + f.Y * 45, Z = l.Z + 35 }
    local a = player:GetWorld():SpawnActor(class, at, { Pitch = 0, Yaw = math.random(0, 359), Roll = 0 })
    if not valid(a) then return nil end
    local own = KeyDrop.OWN[id]
    if own then
        local ok, e = pcall(own, a, uses)
        if not ok then log("KeyDrop: %s could not be made: %s", id, tostring(e)) end
    end
    model(a)
    -- (what the game's own drop does with its pickups: how much it holds, that a player
    -- dropped it, and that it falls)
    pcall(function() a.quantity = math.max(1, math.floor(uses or 1)) end)
    pcall(function() a.dropedByPlayer = true end)
    pcall(function()
        a.Model:SetSimulatePhysics(true)
        a.Model:SetUseCCD(true, FName("None"))
    end)
    pcall(function() Core.system():K2_SetTimer(a, "resetDroped", 4.0, false) end)
    return a
end

Core.Hooks.add(DROP .. ":OnDrop", function(_, _, _, operation)
    if not live() then return end
    local w, id = nil, nil
    pcall(function()
        w = operation:get().Payload
        id = w.ItemID:ToString()
    end)
    if not id or not KeyDrop.KEYS[id] or not valid(w) then return end
    local player = World.player()
    if not player then return end
    local guid, uses = nil, 1
    pcall(function() guid = w.LocalGuid end)
    pcall(function() uses = w.CurAmount end)
    if not guid then return end
    -- where it lies: the player's own inventory (pockets and backpack) or the container that is open
    local inv = nil
    pcall(function() if holds(player.InventoryComponent, guid) then inv = player.InventoryComponent end end)
    if not inv then
        pcall(function()
            local c = player.curContainer
            if valid(c) and holds(c.InventoryComponent, guid) then inv = c.InventoryComponent end
        end)
    end
    if not inv then
        log("KeyDrop: the %s that was dragged is in no inventory at hand", id)
        return
    end
    local a = KeyDrop.put(player, id, uses)
    if not a then
        log("KeyDrop: no pickup could be made for %s", id)
        return
    end
    pcall(function() inv:RemoveItem(guid, 1) end)
    if holds(inv, guid) then
        -- (it could not be taken out: no second key may come of it)
        pcall(function() a:K2_DestroyActor() end)
        log("KeyDrop: the %s could not be taken out of the inventory", id)
        return
    end
    KeyDrop.stats.dropped = KeyDrop.stats.dropped + 1
    -- the game's "cannot be dropped" message goes, and the inventory shows what is left
    for _, e in ipairs(FindAllOf("inventoryErrorWidget_C") or {}) do
        pcall(function() if e:IsValid() and e:IsInViewport() then e:RemoveFromParent() end end)
    end
    pcall(function() player.InventoryWidget:RefreshInventory() end)
    pcall(function() player:checkForIllegals() end)
    log("KeyDrop: a %s with %s uses left was dropped", id, tostring(uses))
end)

-- The apartment keys' pickup wherever it lies (one a save brought back, one another player dropped).
Core.every(3, function()
    if not live() or not World.player() then return end
    for _, a in ipairs(Core.actors(BARE) or {}) do model(a) end
end)

return KeyDrop
