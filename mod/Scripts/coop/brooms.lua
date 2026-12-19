-- DDS Multiplayer (co-op): back rooms of the Bends.
--
-- Three things about doors of the sector that were locked for good:
--
--   - The general store's door on the main street is open (its owner keeps shop inside,
--     coop/bstore.lua).
--   - The five cellar cells on the lane behind the blocks, a storeroom and an office can be
--     opened with a lockpick. The doors are the layout's own; what is changed is set on
--     them where they stand, by place, in every game alike (so the lock's state is shared
--     the way any door's is, coop/sync.lua).
--   - In each of those rooms a box stands that can be searched with the mod's key: a few
--     things of little or some worth, picked by chance. A box is searched once by whoever
--     comes first; it has something again a few days later. The host keeps what was searched
--     (Guests.worldData) and hands out what is found.
--
-- The rooms get the invisible panels that keep spray tags off their walls (coop/notag.lua).

local Core = require("core")
local World = require("coop.world")
local Net = require("net")
local Guests = require("coop.guests")
local Bends = require("coop.bends")
local Look = require("coop.look")
local Hud = require("coop.hud")

local log, valid = Core.log, Core.valid

local BRooms = { stats = { doors = 0, searched = 0, refused = 0 } }

local GEN = (rawget(_G, "DDSMP_BROOMS_GEN") or 0) + 1
_G.DDSMP_BROOMS_GEN = GEN
local function live() return rawget(_G, "DDSMP_BROOMS_GEN") == GEN end

BRooms.REFILL = 4               -- game days until a searched box has something again
BRooms.RANGE = 9000             -- the doors are looked for while the player is this near one
BRooms.REACH = 150

-- Doors by place. open: never locked. pick: can be opened with a lockpick.
BRooms.DOORS = {
    { x = 20500, y = 20074, open = true },
    { x = 26400, y = 19965, pick = true }, { x = 26080, y = 19965, pick = true }, { x = 25770, y = 19965, pick = true },
    { x = 25450, y = 19965, pick = true }, { x = 25140, y = 19965, pick = true },
    { x = 27732, y = 16213, pick = true },
    { x = 25050, y = 24135, pick = true },
}

-- The rooms: their walls' faces, floor and ceiling; the door's place along the wall it is
-- in; where the box stands (x, y, yaw) and which model it is. (coop/bdoors.lua adds its rooms.)
local BOX = { wood = "/Game/MiddleEast/Meshes/SM_Wooden_Box_02.SM_Wooden_Box_02", card = "/Game/MiddleEast/Meshes/SM_Cardboard_box_02.SM_Cardboard_box_02",
    crate = "/Game/Environment_Props/Meshes/Crate_3.Crate_3" }
local function cell(id, door)
    return { id = id, x0 = door - 143, x1 = door + 155, y0 = 19972, y1 = 20335, floor = 110, ceiling = 380,
        doors = { { wall = "y0", at = door, half = 60 } }, box = { door + 70, 20270, 20 }, model = "card" }
end
BRooms.ROOMS = {
    cell("cell1", 26400), cell("cell2", 26080), cell("cell3", 25770), cell("cell4", 25450), cell("cell5", 25140),
    { id = "storeroom", x0 = 27163, x1 = 28068, y0 = 16220, y1 = 16674, floor = 130, ceiling = 430,
      doors = { { wall = "y0", at = 27732, half = 60 } }, box = { 27960, 16590, 35 }, model = "crate", rich = true },
    { id = "office", x0 = 24075, x1 = 25135, y0 = 24142, y1 = 25005, floor = 109, ceiling = 379,
      doors = { { wall = "y0", at = 25050, half = 60 } }, box = { 24210, 24900, -25 }, model = "wood", rich = true },
}

-- What a box may hold: { item, fewest, most, amount of one, weight }.
BRooms.LOOT = {
    { "ITEM-BOBBY-PINS", 2, 6, 1, 6 }, { "ITEM-SPRAYPAINT", 1, 2, 3, 4 }, { "ITEM-WATER-BOTTLE", 1, 3, 1, 3 },
    { "ITEM-LOTTO-FRESH", 1, 3, 1, 3 }, { "ITEM-SEED-GHETTO-KUSH", 2, 5, 1, 2 }, { "ITEM-SEED-STONER-HAZE", 2, 4, 1, 1 },
    { "ITEM-WATCH", 1, 1, 1, 1 }, { "ITEM-PHONE", 1, 1, 1, 1 }, { "ITEM-BRACELET", 1, 1, 1, 1 }, { "ITEM-NECKLACE", 1, 1, 1, 0.6 },
    { "CASH", 40, 260, 1, 5 },
}
BRooms.RICH = { { "ITEM-GOLD-BAR-SMALL", 1, 1, 1, 1 }, { "ITEM-NECKLACE", 1, 1, 1, 2 }, { "CASH", 300, 900, 1, 3 } }

---------------------------------------------------------------- the doors

local set = {}          -- door actor address -> true: this actor has what it is to have

local function nearAny(l, range)
    range = range or BRooms.RANGE
    for _, d in ipairs(BRooms.DOORS) do
        if (l.X - d.x) ^ 2 + (l.Y - d.y) ^ 2 < range * range then return true end
    end
    return false
end

local doorsAt, doorsFrom = 0, 0     -- the next look, and when the player came near

local function doors()
    local n = 0
    for _, a in ipairs(Core.actors("/Game/Interactive/doorBase.doorBase_C") or {}) do
        local addr = a:GetAddress()
        if not set[addr] then
            pcall(function()
                if not Core.alive(a) then return end
                local l = a:K2_GetActorLocation()
                for _, d in ipairs(BRooms.DOORS) do
                    if math.abs(l.X - d.x) < 30 and math.abs(l.Y - d.y) < 30 then
                        if d.open then
                            a.neverLock = true
                            a.doorLocked = false
                        else
                            a.canLockpick = true
                            a.resetLockpick = true
                        end
                        set[addr] = true
                        n = n + 1
                    end
                end
            end)
        end
    end
    if n > 0 then
        BRooms.stats.doors = BRooms.stats.doors + n
        log("Back rooms: %d door(s) of the Bends set (%d in all)", n, BRooms.stats.doors)
    end
end

---------------------------------------------------------------- what was searched

local function today()
    local d = 0
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) or 0 end)
    return d
end

local guestDone = {}        -- a guest's copy: room id -> the day it was searched
local function done()
    if World.role == "guest" then return guestDone end
    return Guests.worldData("brooms")
end

local function full(id)
    local d = tonumber(done()[id])
    return d == nil or today() - d >= BRooms.REFILL or today() < d
end
BRooms.full = full

local function roll(room)
    local out = {}
    local function pick(list)
        local sum = 0
        for _, it in ipairs(list) do sum = sum + it[5] end
        local r = math.random() * sum
        for _, it in ipairs(list) do
            r = r - it[5]
            if r <= 0 then return it end
        end
        return list[#list]
    end
    local picks = math.random(2, 3)
    for _ = 1, picks do
        local it = pick(BRooms.LOOT)
        out[#out + 1] = { it[1], math.random(it[2], it[3]), it[4] }
    end
    if room.rich and math.random() < 0.6 then
        local it = pick(BRooms.RICH)
        out[#out + 1] = { it[1], math.random(it[2], it[3]), it[4] }
    end
    return out
end

local NAMES = { ["ITEM-BOBBY-PINS"] = "bobby pins", ["ITEM-SPRAYPAINT"] = "spray paint", ["ITEM-WATER-BOTTLE"] = "water", ["ITEM-LOTTO-FRESH"] = "scratch tickets",
    ["ITEM-SEED-GHETTO-KUSH"] = "seeds", ["ITEM-SEED-STONER-HAZE"] = "seeds", ["ITEM-WATCH"] = "a watch", ["ITEM-PHONE"] = "a phone", ["ITEM-BRACELET"] = "a bracelet",
    ["ITEM-NECKLACE"] = "a necklace", ["ITEM-GOLD-BAR-SMALL"] = "a small gold bar" }

-- Puts what was found into the player's pockets (money into the wallet) and says what it was.
local function take(items)
    local player = World.player()
    if not player or type(items) ~= "table" then return end
    local said = {}
    for _, it in ipairs(items) do
        local id, n, amount = tostring(it[1]), math.floor(tonumber(it[2]) or 0), tonumber(it[3]) or 1
        if n > 0 then
            if id == "CASH" then
                pcall(function() player:addMoney(n, true, {}) end)
                said[#said + 1] = "$" .. n
            elseif NAMES[id] then
                pcall(function()
                    player.InventoryComponent:AddItem(FName(id), FText(""), n, amount, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, true, false, -1, false, false, {}, {}, {})
                end)
                said[#said + 1] = NAMES[id]
            end
        end
    end
    pcall(Hud.toast, #said > 0 and ("Found: " .. table.concat(said, ", ")) or "Nothing", 5)
end

local function roomOf(id)
    for _, r in ipairs(BRooms.ROOMS) do if r.id == id then return r end end
end

local waiting = nil         -- a guest's search the host has not answered: { id, at }
function BRooms.search(id)
    local room = roomOf(id)
    if not room or not room.box or not full(id) then return false end
    if World.role == "guest" then
        if waiting and os.clock() - waiting.at < 5 then return false end
        waiting = { id = id, at = os.clock() }
        Net.send("brs", { r = id })
        return true
    end
    done()[id] = today()
    BRooms.stats.searched = BRooms.stats.searched + 1
    take(roll(room))
    if World.role == "host" then Net.send("brf", { d = done() }) end
    return true
end

Net.on("brs", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local room = type(data.r) == "string" and roomOf(data.r) or nil
    if not room or not room.box or not full(room.id) then
        BRooms.stats.refused = BRooms.stats.refused + 1
        Net.send("brg", { r = data.r, i = {} }, sender)
        Net.send("brf", { d = done() }, sender)
        return
    end
    done()[room.id] = today()
    BRooms.stats.searched = BRooms.stats.searched + 1
    Net.send("brg", { r = room.id, i = roll(room) }, sender)
    Net.send("brf", { d = done() })
end)
Net.on("brg", function(sender, data)
    if not live() or World.role ~= "guest" or not waiting or waiting.id ~= data.r then return end
    waiting = nil
    take(data.i)
end)
Net.on("brf", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.d) ~= "table" then return end
    local t = {}
    for id, d in pairs(data.d) do if roomOf(id) and tonumber(d) then t[id] = tonumber(d) end end
    guestDone = t
end)
World.listen("peer", function(id)
    if live() and World.role == "host" then Net.send("brf", { d = done() }, id) end
end)

---------------------------------------------------------------- the boxes and the panels

local built = nil       -- { owner, props = {} }

local function clear()
    local b = built
    built = nil
    if not b or World.gone then return end
    for _, a in ipairs(b.props or {}) do pcall(function() if valid(a) then a:K2_DestroyActor() end end) end
end

local function build(player)
    clear()
    local world = player:GetWorld()
    local b = { owner = player:GetAddress(), props = {} }
    built = b
    local NoTag = require("coop.notag")
    for _, room in ipairs(BRooms.ROOMS) do
        pcall(function()
            -- (a room may have no box: only its panels)
            local m = room.box and Core.asset(BOX[room.model])
            if m then
                -- (onGround: the box stands on whatever is under it there, not on the room's floor)
                local z = room.floor
                if room.onGround then
                    local hit = {}
                    local ok, got = pcall(function()
                        return Core.system():LineTraceSingle(player, { X = room.box[1], Y = room.box[2], Z = room.floor + 200 }, { X = room.box[1], Y = room.box[2], Z = room.floor - 50 }, 0, false, {}, 0, hit, true, {}, {}, 0)
                    end)
                    if ok and got == true and tonumber(hit.Distance) then z = room.floor + 200 - hit.Distance end
                end
                local a = world:SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), { X = room.box[1], Y = room.box[2], Z = z },
                    { Pitch = 0, Yaw = room.box[3], Roll = 0 })
                a:SetMobility(2)
                a.StaticMeshComponent:SetStaticMesh(m)
                b.props[#b.props + 1] = a
            end
        end)
        pcall(function()
            for _, a in ipairs(NoTag.panels(world, room, room.doors)) do b.props[#b.props + 1] = a end
        end)
    end
    log("Back rooms: %d piece(s) put up in %d rooms", #b.props, #BRooms.ROOMS)
end

local function on()
    local s = Bends.state()
    return s ~= nil and s.active == true
end

Core.every(2, function()
    if not live() then return end
    local player = World.player()
    if not player or not on() then
        if built then clear() end
        return
    end
    if built and built.owner ~= player:GetAddress() then built, set, doorsFrom, doorsAt = nil, {}, os.clock(), 0 end
    local l = player:K2_GetActorLocation()
    local near = nearAny(l)
    -- (often while the player has just come near, then seldom: the doors of the Bends come in once)
    local now = os.clock()
    if not near then doorsFrom, doorsAt = now, 0 end
    if near and now >= doorsAt then
        doorsAt = now + (now - doorsFrom < 30 and 2 or 15)
        pcall(doors)
    end
    -- (taken down only well outside the range: a player at its edge would have them made over and over)
    if built and not near and not nearAny(l, BRooms.RANGE * 1.4) then
        clear()
    elseif not built and near then
        local ok, e = pcall(build, player)
        if not ok then log("Back rooms: %s", tostring(e)) end
    end
end)

World.listen("loading", function()
    if not live() then return end
    set = {}
    if not built then return end
    local player = World.player()
    if player and player:GetAddress() == built.owner then clear() else built = nil end
end)

---------------------------------------------------------------- the mod's key at a box

local function boxNear()
    local player = World.player()
    if not player or not built or not on() then return nil end
    local busy = false
    pcall(function() busy = player.inDialogue == true or player.inventoryOpen == true end)
    if busy then return nil end
    local l = player:K2_GetActorLocation()
    for _, room in ipairs(BRooms.ROOMS) do
        if room.box and math.abs(l.Z - 88 - room.floor) < 120 and (l.X - room.box[1]) ^ 2 + (l.Y - room.box[2]) ^ 2 < BRooms.REACH * BRooms.REACH and full(room.id) then return room.id end
    end
    return nil
end
BRooms.boxNear = boxNear

local UNDER = rawget(_G, "DDSMP_BROOMS_UNDER") or Look.takeover
_G.DDSMP_BROOMS_UNDER = UNDER
local function key(name) return tostring(Core.config[name] or "?") end
BRooms.takeover = {
    isOpen = function() return UNDER.isOpen() end,
    near = function() return (live() and not UNDER.isOpen() and boxNear() ~= nil) or UNDER.near() end,
    prompt = function()
        if live() and boxNear() then return key("WardrobeKey"), "Search" end
        return UNDER.prompt()
    end,
    toggle = function()
        local id = live() and not UNDER.isOpen() and boxNear() or nil
        if id then BRooms.search(id) else UNDER.toggle() end
    end,
    move = function(...) if UNDER.move then return UNDER.move(...) end end,
    choose = function(...) if UNDER.choose then return UNDER.choose(...) end end,
}
Look.takeover = BRooms.takeover

function BRooms.shutdown()
    clear()
    if Look.takeover == BRooms.takeover then Look.takeover = UNDER end
end
function BRooms.built() return built end       -- (for test scripts)

return BRooms
