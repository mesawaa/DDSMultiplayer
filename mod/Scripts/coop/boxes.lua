-- BOXED FURNITURE (experimental switch "BoxedFurniture"): pieces of a hideout's furniture
-- and workstation equipment can be carried in the backpack, packed in a cardboard box.
--
--   - Into the backpack: the hideout's stock (what the game's "store" puts away, the APARTMENT
--     MANAGER's inventory list) goes there through the manager's MOVE ITEMS: next to the
--     other hideouts the move can go to, the backpack is one more place to choose. Free of
--     charge; what does not fit stays in the stock. Only what the game lets the player store
--     gets into the stock at all: containers and equipment that still hold something are
--     refused by the game itself.
--   - Out of the backpack: on entering the furniture mode of a hideout every box in the
--     backpack is unpacked into that hideout's stock, from where it is placed as a bought
--     piece is (furniture), or from a workstation (its equipment). Opening a workstation of
--     a hideout does the same for the equipment boxes.
--   - In the backpack a box is an item of its own per piece of equipment: ITEM-BOXED-<id>,
--     with the piece's name, picture and description; 10 kg for furniture, 3 kg for
--     workstation equipment (jars, trays, mixers, dryers, mills, the laptop ...).
--   - On the ground a box is the game's bare pickup with a cardboard box for a model.
--
-- The item rows are made in every game whether the switch is on or not, so an inventory or
-- a save that holds boxes is the same in every game with the mod. Nothing here is sent:
-- boxes are inventory items, the stock of a hideout travels with coop/homes.lua, dropped
-- pickups with coop/dyn.lua.

local Core = require("core")
local World = require("coop.world")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_BOXES_GEN") or 0) + 1
_G.DDSMP_BOXES_GEN = GEN
local function live() return rawget(_G, "DDSMP_BOXES_GEN") == GEN end

local Boxes = { stats = { rows = 0, packed = 0, unpacked = 0, dropped = 0, dressed = 0, full = 0 } }
Boxes.PREFIX = "ITEM-BOXED-"
Boxes.HEAVY, Boxes.LIGHT = 10.0, 3.0            -- kg: furniture, workstation equipment
Boxes.SIZE_HEAVY, Boxes.SIZE_LIGHT = 40.0, 12.0  -- room taken in the backpack (a medium one holds 125)
Boxes.CATEGORY = 2                               -- an item category no vanilla item has
Boxes.EQ_WORKSTATION = 3                         -- equipment category of workstation equipment

local EQ_DB = "/Game/DataTables/EquipmentDatabase.EquipmentDatabase"
local ITEM_DB = "/Game/DataTables/ItemDatabase.ItemDatabase"
local CARRIER = "/Game/Interactive/pickupItemBase.pickupItemBase_C"
local MESH_HEAVY = "/Game/MiddleEast/Meshes/SM_Cardboard_box_01.SM_Cardboard_box_01"
local MESH_LIGHT = "/Game/AbandonedLaboratory/Meshes/SM_CardboardBox_01_SM_CardboardBox_01_LOD0.SM_CardboardBox_01_SM_CardboardBox_01_LOD0"
local PLAYER = "/Game/Player/playerCharacterBP.playerCharacterBP_C"
local MODE = "/Game/AppartmentSystem/appartmentModeWidget.appartmentModeWidget_C"
local ROW = "/Game/AppartmentSystem/AppManageShippmentListItem.AppManageShippmentListItem_C"
local DROP = "/Game/Player/Inventory/itemDropWidget.itemDropWidget_C"
local STRINGS = "/Game/StringTables/strTable_Errors.strTable_Errors"

-- The item row's fields (the game's NewItemStructure), the equipment row's
-- (appartmentEquipment) and the pickup data's (inventoryItemStruct).
local R = {
    name = "Name_2_FF6B1B3640DC8500F30969AD1A856723", desc = "Description_4_35628C2940A2D525609C95B5117627A9",
    icon = "Icon_7_9183F95946ADBF277F39248EA95CF966", size = "Size_11_DA41073149E4068109A8AB8E696904F9",
    weight = "Weight_13_021ECC0A46EA3F14A02418AA4DB9743B", actor = "ActorClass_16_F5DFA0B44AED17EA1ACCD6BAA11A44E6",
    cat = "Category_20_4D582CF747C56D9FA5FEB3BB8E3352EF", stack = "CanStack_23_F3E61B4F4566F31AF4248FAAF5A8CA86",
    stackMax = "StackMaxSize_26_8F7C50134A1C333C95AC528E9B2D8226", defAmount = "DefaultAmount_28_92DC36D146C4C881302ADB822BE4DA16",
    maxAmount = "MaxAmount_30_A9F0786545866BB36EC0868C59DA7E92",
}
local E = {
    name = "Name_2_8A9A811049970E7E457E42A7203FEFEB", desc = "Description_4_5BDE9D2C4DB589001751F392B42CC593",
    cat = "Category_13_8A6CC0FB4389B3045160EFB604DEF997", icon = "Icon_7_C099379A4645F526989E00A2E1FEBD82",
}
local D = { desc = "Desc_15_C67A089C4E33FD18F2A111BA47FD6ACE" }

local function on() return Core.experimental("BoxedFurniture") end

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset(path) end)
    if valid(o) then return o end
    pcall(function() LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function str(x)
    local ok, s = pcall(function() return x:ToString() end)
    return ok and type(s) == "string" and s or nil
end

-- The game's own words of its error table (a short English line if the table is not there).
local function gameText(key, fallback)
    local ok, t = pcall(function()
        return StaticFindObject("/Script/Engine.Default__KismetTextLibrary"):TextFromStringTable(FName(STRINGS), key)
    end)
    if ok and t ~= nil and str(t) and str(t) ~= "" then return t end
    return FText(fallback)
end

local function message(player, text)
    pcall(function() player.HUD:displayQuickMessage(text) end)
end

---------------------------------------------------------------- the item rows

local rowsAt = nil              -- address of the item table the rows were added to
local equipment = {}            -- equipment id -> { light = bool, name = string }

function Boxes.itemOf(eqId) return Boxes.PREFIX .. eqId end
function Boxes.equipmentOf(itemId)
    if type(itemId) ~= "string" or itemId:sub(1, #Boxes.PREFIX) ~= Boxes.PREFIX then return nil end
    return itemId:sub(#Boxes.PREFIX + 1)
end
function Boxes.isLight(eqId) return equipment[eqId] ~= nil and equipment[eqId].light end

-- Adds one item row per piece of equipment to the game's item table (once per table
-- object). Returns true when the rows are there.
local function ensureRows()
    local idb = Core.class(ITEM_DB) or asset(ITEM_DB)
    local edb = Core.class(EQ_DB) or asset(EQ_DB)
    if not idb or not edb then return false end
    local address = idb:GetAddress()
    if rowsAt == address and Boxes.probe then
        -- (a table loaded anew can sit where the last one was)
        local ok, row = pcall(function() return idb:FindRow(Boxes.probe) end)
        if ok and row ~= nil then return true end
    end
    local carrier = asset(CARRIER)
    if not carrier then return false end
    local names = {}
    local ok, e = pcall(function()
        StaticFindObject("/Script/Engine.Default__DataTableFunctionLibrary"):GetDataTableRowNames(edb, names)
    end)
    if not ok or #names == 0 then
        if not Boxes.toldRows then log("Boxes: the equipment table could not be read: %s", tostring(e)) end
        Boxes.toldRows = true
        return false
    end
    local made, failed = 0, 0
    for _, n in ipairs(names) do
        local id = str(n:get())
        if id and id ~= "None" then
            local okRow, err = pcall(function()
                local r = edb:FindRow(id)
                local cat = tonumber(r[E.cat]) or 0
                local light = cat == Boxes.EQ_WORKSTATION
                local name = str(r[E.name]) or id
                equipment[id] = { light = light, name = name }
                local item = Boxes.itemOf(id)
                Boxes.probe = Boxes.probe or item
                local have = nil
                pcall(function() have = idb:FindRow(item) end)
                if have ~= nil then return end
                local row = {
                    [R.name] = FText(name), [R.desc] = FText(str(r[E.desc]) or ""),
                    [R.size] = light and Boxes.SIZE_LIGHT or Boxes.SIZE_HEAVY,
                    [R.weight] = light and Boxes.LIGHT or Boxes.HEAVY,
                    [R.actor] = carrier, [R.cat] = Boxes.CATEGORY, [R.stack] = false,
                    [R.stackMax] = 1, [R.defAmount] = 0, [R.maxAmount] = 0,
                }
                local icon = r[E.icon]
                if icon and valid(icon) then row[R.icon] = icon end
                idb:AddRow(item, row)
                made = made + 1
            end)
            if not okRow then
                failed = failed + 1
                if failed == 1 then log("Boxes: the row of %s could not be made: %s", id, tostring(err)) end
            end
        end
    end
    rowsAt = address
    Boxes.stats.rows = made
    log("Boxes: %d box items in the item table (%d pieces of equipment, %d failed)", made, #names, failed)
    return true
end
Boxes.ensureRows = ensureRows

---------------------------------------------------------------- backpack and stock

-- The boxes an inventory holds: list of { item, eq, guid }.
local function boxesIn(inv)
    local out = {}
    pcall(function()
        inv.ItemNames:ForEach(function(i, el)
            local item = str(el:get())
            local eq = Boxes.equipmentOf(item)
            if eq then
                local g = inv.ItemLocalGuids[i]
                out[#out + 1] = { item = item, eq = eq, guid = { A = g.A, B = g.B, C = g.C, D = g.D } }
            end
        end)
    end)
    return out
end
Boxes.boxesIn = boxesIn

local function countItem(inv, item)
    local n = 0
    pcall(function()
        inv.ItemNames:ForEach(function(_, el) if str(el:get()) == item then n = n + 1 end end)
    end)
    return n
end

-- Puts one box into the player's inventory. Returns true when it is there.
local function give(player, eqId)
    local inv = player.InventoryComponent
    local item = Boxes.itemOf(eqId)
    local all = {}
    local fits = false
    pcall(function()
        inv:AddItem(FName(item), FText(""), 1, 0, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, true, all, {}, {})
        fits = all.AllAdded ~= false
    end)
    if not fits then return false end
    local before = countItem(inv, item)
    inv:AddItem(FName(item), FText(""), 1, 0, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, false, {}, {}, {})
    return countItem(inv, item) > before
end
Boxes.give = function(eqId) local p = World.player() return p ~= nil and ensureRows() and give(p, eqId) end

-- The stock of a hideout: equipment id -> { index (0-based), quantity }.
local function stock(area)
    local out = {}
    pcall(function()
        area.appartmentInventoryNames:ForEach(function(i, el)
            local id = str(el:get())
            if id then out[id] = { index = i - 1, quantity = tonumber(area.appartmentInventoryQuantities[i]) or 0 } end
        end)
    end)
    return out
end
Boxes.stock = stock

local function eqData()
    return { [E.name] = FText(""), [E.desc] = FText(""), [E.cat] = 0 }
end

local function rented(area)
    local ok, yes = pcall(function() return area.areaRented == true and area.areaForever ~= true end)
    return ok and yes
end

-- Every box of the backpack (only the equipment boxes: `lightOnly`) goes into the stock of
-- the hideout. Returns how many.
local function unpack(player, area, lightOnly)
    if not valid(area) or not rented(area) then return 0 end
    local inv = player.InventoryComponent
    local n = 0
    for _, b in ipairs(boxesIn(inv)) do
        if not lightOnly or Boxes.isLight(b.eq) then
            local before = countItem(inv, b.item)
            pcall(function() inv:RemoveItem(b.guid, 1) end)
            if countItem(inv, b.item) < before then
                local ok, e = pcall(function() area:addInventoryItem(eqData(), FName(b.eq), 1) end)
                if ok then
                    n = n + 1
                else
                    -- (back where it was: nothing may be lost)
                    give(player, b.eq)
                    log("Boxes: %s could not be put into the stock: %s", b.eq, tostring(e))
                end
            end
        end
    end
    if n > 0 then
        Boxes.stats.unpacked = Boxes.stats.unpacked + n
        pcall(function() player.InventoryWidget:RefreshInventory() end)
        log("Boxes: %d box(es) unpacked into %s", n, str(area.HideoutID) or "?")
    end
    return n
end
Boxes.unpack = unpack

-- What the manager's MOVE ITEMS list holds, as { eq, quantity }.
local function moveList(w)
    local out = {}
    local area = w.appartmentRef
    if not valid(area) then return out end
    local names = {}
    pcall(function() area.appartmentInventoryNames:ForEach(function(i, el) names[i - 1] = str(el:get()) end) end)
    pcall(function()
        local list = w.AppManageList_1
        list.StoredIndexes:ForEach(function(i, el)
            local idx = el:get()
            local q = tonumber(list.StoredIndexesQuan[i]) or 0
            if names[idx] and q > 0 then out[#out + 1] = { eq = names[idx], quantity = q } end
        end)
    end)
    return out
end

-- The MOVE ITEMS list into the backpack, as far as it fits.
local function toBackpack(w)
    local player = World.player()
    if not player or not valid(w) or not ensureRows() then return end
    local area = w.appartmentRef
    if not valid(area) then return end
    local moved, left = 0, 0
    for _, e in ipairs(moveList(w)) do
        for _ = 1, e.quantity do
            local s = stock(area)[e.eq]
            if not s or s.quantity <= 0 then break end
            if give(player, e.eq) then
                area:removeInventoryItem(s.index, 1)
                moved = moved + 1
            else
                left = left + 1
            end
        end
    end
    -- (what the game does after a move: the list emptied, the panel closed, all shown again)
    pcall(function()
        w.AppManageList_1.StoredIndexes:Empty()
        w.AppManageList_1.StoredIndexesQuan:Empty()
    end)
    pcall(function() w.ShipmentPanel:SetVisibility(1) end)
    pcall(function() w.appartmentList:ClearChildren() end)
    pcall(function() w:SetupWidget(area, nil) end)
    pcall(function() w:RenderManager() end)
    Boxes.stats.packed = Boxes.stats.packed + moved
    if left > 0 then
        Boxes.stats.full = Boxes.stats.full + left
        message(player, gameText("QM-CANT-FIT-ITEM", "Not enough space"))
    end
    log("Boxes: %d piece(s) of %s packed into the backpack, %d did not fit", moved, str(area.HideoutID) or "?", left)
end
Boxes.toBackpack = toBackpack

---------------------------------------------------------------- the backpack among the places to move to

local rows = {}                  -- address of our row in the manager -> the manager

local function backpackIcon(player)
    local idb = Core.class(ITEM_DB) or asset(ITEM_DB)
    local icon = nil
    pcall(function()
        local id = str(player.InventoryComponent.CurBackpackID)
        if not id or id == "None" then id = "ITEM-MEDIUM-BACKPACK" end
        local r = idb:FindRow(id)
        icon = r[R.icon]
        Boxes.backpackName = str(r[R.name])
    end)
    return valid(icon) and icon or nil
end

Core.Hooks.add(MODE .. ":ShowShipmentPanel", function(ctx)
    if not live() or not on() then return end
    local w = ctx:get()
    if not valid(w) or not valid(w.appartmentRef) then return end
    local player = World.player()
    local lib, class = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"), asset(ROW)
    if not player or not valid(lib) or not class then return end
    local row = lib:Create(w, class, nil)
    if not valid(row) then return end
    -- (no hideout and no villa: the row's own click does nothing but count the price)
    row:Setup(nil, w, nil)
    local icon = backpackIcon(player)
    if icon then pcall(function() row.ApIcon:SetBrushFromTexture(icon, false) end) end
    pcall(function() row.txtApName:SetText(FText(Boxes.backpackName or "Backpack")) end)
    pcall(function() row.txtArea:SetText(FText("")) end)
    w.appartmentList:AddChildWrapBox(row)
    rows[row:GetAddress()] = true
end)

Core.Hooks.add(ROW .. ":BndEvt__Button_0_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature", function(ctx)
    if not live() then return end
    local row = ctx:get()
    if not valid(row) or not rows[row:GetAddress()] then return end
    rows[row:GetAddress()] = nil
    if not on() then return end
    local ok, e = pcall(toBackpack, row.AppModeWidget)
    if not ok then log("Boxes: moving into the backpack failed: %s", tostring(e)) end
end)

---------------------------------------------------------------- unpacking

Core.Hooks.add(PLAYER .. ":enterAppartmentMode", function(ctx)
    if not live() or not on() then return end
    local player = ctx:get()
    local me = World.player()
    if not valid(player) or not me or player:GetAddress() ~= me:GetAddress() then return end
    if player.inAppartmentMode ~= true or not valid(player.curAppartment) or not ensureRows() then return end
    if unpack(player, player.curAppartment, false) > 0 then
        pcall(function() player.appModeWidget:SetupWidget(player.curAppartment, nil) end)
    end
end)

Core.Hooks.add(PLAYER .. ":workStationMode", function(ctx)
    if not live() or not on() then return end
    local player = ctx:get()
    local me = World.player()
    if not valid(player) or not me or player:GetAddress() ~= me:GetAddress() then return end
    if not valid(player.curAppartment) or not ensureRows() then return end
    if unpack(player, player.curAppartment, true) > 0 then
        pcall(function() player.curWorkStation.drugStationUI:renderEquipment() end)
    end
end)

---------------------------------------------------------------- the box on the ground

-- The game drops an item as its row's pickup class with the item's data; the bare pickup
-- does not learn which item it is. The one just dropped is told, and marked in its data
-- so that it is known again wherever it shows up.
local function dress(a, item)
    local eq = Boxes.equipmentOf(item)
    if not eq then return false end
    pcall(function() if str(a.ItemID) ~= item then a.ItemID = FName(item) end end)
    pcall(function() if str(a.data[D.desc]) ~= item then a.data[D.desc] = FText(item) end end)
    pcall(function()
        local c = a.Model
        if not valid(c) then return end
        local mesh = asset(Boxes.isLight(eq) and MESH_LIGHT or MESH_HEAVY)
        local have = c.StaticMesh
        if mesh and not (have and valid(have) and have:GetAddress() == mesh:GetAddress()) then
            c:SetStaticMesh(mesh)
            Boxes.stats.dressed = Boxes.stats.dressed + 1
        end
    end)
    return true
end
Boxes.dress = dress

local function bare(a)
    local ok, yes = pcall(function() return a:GetClass():GetFName():ToString() == "pickupItemBase_C" end)
    return ok and yes
end

local function scan()
    for _, a in ipairs(Core.actors(CARRIER) or {}) do
        if bare(a) and Core.alive(a) then
            local item = str(a.ItemID)
            if not Boxes.equipmentOf(item) then
                local mark = nil
                pcall(function() mark = str(a.data[D.desc]) end)
                if Boxes.equipmentOf(mark) then item = mark end
            end
            if Boxes.equipmentOf(item) then dress(a, item) end
        end
    end
end
Boxes.scan = scan

Core.Hooks.add(DROP .. ":OnDrop", function(_, _, _, operation)
    if not live() then return end
    local item = nil
    pcall(function() item = str(operation:get().Payload.ItemID) end)
    if not Boxes.equipmentOf(item) then return end
    local player = World.player()
    if not player then return end
    local at = player:K2_GetActorLocation()
    local best, bestD = nil, 400 * 400
    for _, a in ipairs(Core.actors(CARRIER) or {}) do
        if bare(a) and Core.alive(a) and str(a.ItemID) == "None" then
            local l = a:K2_GetActorLocation()
            local d = (l.X - at.X) ^ 2 + (l.Y - at.Y) ^ 2 + (l.Z - at.Z) ^ 2
            if d < bestD then best, bestD = a, d end
        end
    end
    if not best then
        log("Boxes: the dropped %s was not found on the ground", item)
        return
    end
    dress(best, item)
    Boxes.stats.dropped = Boxes.stats.dropped + 1
    log("Boxes: %s dropped as a box", item)
end)

---------------------------------------------------------------- keeping it in order

-- (the rows as early as the item table is there: an inventory read from a save may hold boxes)
pcall(ensureRows)
Core.every(2, function()
    if not live() then return end
    if not ensureRows() or not World.player() or World.joining then return end
    local ok, e = pcall(scan)
    if not ok then log("Boxes: %s", tostring(e)) end
end)

World.listen("loading", function()
    if not live() then return end
    rowsAt = nil
end)

-- The rows are in the table before a load ends, so that an inventory read from the save
-- finds its boxes.
pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_LoadFromFile", function()
    if not live() then return end
    rowsAt = nil
    local ok, e = pcall(ensureRows)
    if not ok then log("Boxes: %s", tostring(e)) end
end)

Boxes.state = function() return { rowsAt = rowsAt, equipment = equipment, probe = Boxes.probe } end
return Boxes
