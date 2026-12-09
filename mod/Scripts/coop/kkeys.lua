-- APARTMENT KEYS of the Kowloon city addon.
--
-- The city's landlords and locksmiths (coop/kshop.lua) sell keys: one kind for each of the
-- city's three areas and each of three sizes of room. With such a key in the pockets, standing
-- in a room of that area and size that nobody lives in (city.zone of the addon lists them,
-- lines A: homes, bunk rooms, stores of things and workshops, none of them a shop, a den or a
-- room with somebody at a fixed place, none near the yard in the middle of the city), the
-- player holds SPACE and the room is theirs:
--   - the key is used up;
--   - the room is a hideout of the game from then on, owned for good, for everybody in the
--     world, whoever claimed it: the area the game rents, its camera, the plates furniture
--     goes on (coop/kowloon.lua makes them, coop/bends.lua keeps its row and what a save holds);
--   - the addon is told (claimed.txt in its folder, the time first, written anew every few
--     seconds) and leaves out what stood in the room, keeps the city's people out of it and
--     lets nothing lie about in it.
-- The rooms claimed are a fact of the world: the host keeps them (Guests.worldData) and tells
-- the guests; a guest asks the host for a room.

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Guests = require("coop.guests")
local Hud = require("coop.hud")
local Look = require("coop.look")
local Kowloon = require("coop.kowloon")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KKEYS_GEN") or 0) + 1
_G.DDSMP_KKEYS_GEN = GEN
local function live() return rawget(_G, "DDSMP_KKEYS_GEN") == GEN end

local KKeys = { stats = { claimed = 0, built = 0, refused = 0 } }
KKeys.HOLD = 1.2                                  -- seconds SPACE is held
KKeys.PRICE = { 800, 1500, 2600 }                 -- a landlord's price by size
KKeys.SIZES = { "small", "medium", "large" }
KKeys.AREAS = { "West", "Mid", "East" }
-- (the pictures the game's lists show for such a room, by size)
local PICTURE = { "../kowloon/hideout_gate", "../kowloon/hideout_mid", "../kowloon/hideout_big" }
local FROM_HIDE = { "HIDEOUT-OLDTOWN-SMALL-APT", "HIDEOUT-OLD-MARKET-SHOP", "HIDEOUT-STING-BUILDING-FLOOR" }

local DB = "/Game/DataTables/ItemDatabase.ItemDatabase"
local FROM = "ITEM-APPARTMENT-KEY"
local NAME, DESC = "Name_2_FF6B1B3640DC8500F30969AD1A856723", "Description_4_35628C2940A2D525609C95B5117627A9"

-- The key of an area (1 west .. 3 east) and a size (1 small .. 3 large).
function KKeys.item(area, size) return string.format("ITEM-KOWLOON-KEY-%d%d", area, size) end
function KKeys.itemName(area, size) return string.format("%s Kowloon key (%s)", KKeys.AREAS[area], KKeys.SIZES[size]) end
KKeys.ITEMS = {}
for a = 1, 3 do for s = 1, 3 do KKeys.ITEMS[KKeys.item(a, s)] = { area = a, size = s } end end

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

-- The keys' rows in the game's item table (once per table object): the apartment key's row
-- with other names.
local rowsAt = nil
function KKeys.ensureItems()
    local db = Core.class(DB) or asset(DB)
    if not db then return false end
    local address = db:GetAddress()
    if rowsAt == address then
        local ok, row = pcall(function() return db:FindRow(KKeys.item(1, 1)) end)
        if ok and row ~= nil then return true end
    end
    local ok, e = pcall(function()
        for id, k in pairs(KKeys.ITEMS) do
            local have = nil
            pcall(function() have = db:FindRow(id) end)
            if have == nil then db:AddRow(id, db:FindRow(FROM)) end
            local r = db:FindRow(id)
            r[NAME] = FText(KKeys.itemName(k.area, k.size))
            r[DESC] = FText(string.format("The key to a %s room in %s Kowloon. No number on it.", KKeys.SIZES[k.size], KKeys.AREAS[k.area]))
        end
    end)
    if not ok then
        if not KKeys.told then log("Kowloon keys: the keys could not be added to the item table: %s", tostring(e)) end
        KKeys.told = true
        return false
    end
    rowsAt = address
    log("Kowloon keys: nine keys are in the item table (%x)", address)
    return true
end

---------------------------------------------------------------- the rooms a key opens

-- city.zone, lines A: number, level, middle x y z, half sizes, size, area (0..2), door tile x y
local rooms = { stamp = nil, byId = {}, byLevel = {}, n = 0 }
local function readRooms()
    local f = io.open(Kowloon.DIR .. "/city.zone", "r")
    local out = { byId = {}, byLevel = {}, n = 0 }
    if f then
        for l in f:lines() do
            if l:sub(1, 2) == "A " then
                local v = {}
                for w in l:sub(3):gmatch("%S+") do v[#v + 1] = tonumber(w) end
                if #v >= 11 then
                    local r = { id = v[1], level = v[2], x = v[3], y = v[4], z = v[5], hx = v[6], hy = v[7], hz = 135, size = v[8], area = v[9] + 1, dx = v[10], dy = v[11] }
                    out.byId[r.id] = r
                    out.byLevel[r.level] = out.byLevel[r.level] or {}
                    table.insert(out.byLevel[r.level], r)
                    out.n = out.n + 1
                end
            end
        end
        f:close()
    end
    return out
end

-- The room a place is in (nil: none a key opens).
function KKeys.roomAt(x, y, z)
    local list = rooms.byLevel[math.floor((z - 190) / 300 + 0.5)]
    if not list then return nil end
    for _, r in ipairs(list) do
        if math.abs(x - r.x) < r.hx and math.abs(y - r.y) < r.hy and math.abs(z - 50 - r.z) < 140 then return r end
    end
end

---------------------------------------------------------------- the rooms claimed

-- id -> the name of who claimed it. The host's are the world's; a guest has what the host said.
local guestList = {}
local function claims()
    if World.role == "guest" then return guestList end
    local d = Guests.worldData("kkeys")
    d.rooms = type(d.rooms) == "table" and d.rooms or {}
    return d.rooms
end
KKeys.claims = claims

local function hideOf(r)
    return {
        id = "DDSMP-KOWLOON-ROOM-" .. r.id, from = FROM_HIDE[r.size], level = 1, price = 0, sort = 40 + r.size,
        name = string.format("%s Kowloon room, floor %d", KKeys.AREAS[r.area], r.level + 1),
        text = string.format("A %s room in %s Kowloon, yours with its key.", KKeys.SIZES[r.size], KKeys.AREAS[r.area]),
        picture = PICTURE[r.size],
        -- (a claimed room adds nothing to its area)
        boosts = { respect = 0, respectPerc = 0, respectDrop = 0, exp = 0, saleSpeed = 0, clients = 0, dealers = 0 },
    }
end

-- What stands in the world of each claimed room; made anew in every world.
local built, builtIn = {}, nil
local wrote, wroteAt = nil, -100

local function tellAddon()
    local lines = { tostring(os.time()) }
    local ids = {}
    for id in pairs(claims()) do ids[#ids + 1] = tonumber(id) end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local r = rooms.byId[id]
        if r then
            lines[#lines + 1] = string.format("%.0f %.0f %.0f %.0f %.0f %.0f", r.x - r.hx - 8, r.x + r.hx + 8, r.y - r.hy - 8, r.y + r.hy + 8, r.z - 140, r.z + 160)
        end
    end
    local body = table.concat(lines, "\n", 2)
    local now = os.clock()
    if body == wrote and now - wroteAt < 10 then return end
    local f = io.open(Kowloon.DIR .. "/claimed.txt", "w")
    if not f then return end
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
    wrote, wroteAt = body, now
end

local function build()
    local S = Kowloon.state()
    if not S.made then return end
    if builtIn ~= S.world then built, builtIn = {}, S.world end
    for id in pairs(claims()) do
        id = tonumber(id)
        local r = id and rooms.byId[id]
        local e = r and built[id]
        if r and e and valid(e.actor) and e.actor.areaForever == true then
            -- (a save made before the rooms were plain rented ones brings "forever" back)
            pcall(function()
                e.actor.areaForever = false
                local box = e.actor.Overlap
                box:SetCollisionEnabled(0)
                Core.after(0.3, function()
                    if live() and valid(e.actor) then pcall(function() e.actor.Overlap:SetCollisionEnabled(1) end) end
                end)
            end)
            log("Kowloon keys: room %d is a plain rented hideout again", id)
        end
        if r and not (e and valid(e.actor)) then
            local ok, why = pcall(function()
                e = Kowloon.addRoom(r, hideOf(r))
                if not e then return end
                built[id] = e
                -- (rented, which with no price is owned for good; coop/bends.lua then gives it its row and what
                -- the save holds of it. Never the game's "forever": such an area has no furniture mode.)
                e.actor.areaRented = true
                pcall(function() e.actor.areaForever = false end)
                KKeys.stats.built = KKeys.stats.built + 1
                log("Kowloon keys: room %d is a hideout (%s)", id, e.h.name)
                Core.after(9, function()
                    if not live() or not valid(e.actor) then return end
                    pcall(function() e.actor.areaRented = true end)
                    pcall(function() e.actor.areaForever = false end)
                    pcall(function() e.actor:unlockAppartment() end)
                    pcall(function() local am = Core.find("appartmentManager_C") if valid(am) then am:refreshAppartments() end end)
                    -- (whoever stands in the room came in before it was anybody's: the room's box is
                    -- switched off and on, so that the game takes them as having walked in now)
                    pcall(function()
                        local box = e.actor.Overlap
                        local was = box:GetCollisionEnabled()
                        box:SetCollisionEnabled(0)
                        Core.after(0.3, function()
                            if live() and valid(e.actor) then pcall(function() e.actor.Overlap:SetCollisionEnabled(was) end) end
                        end)
                    end)
                end)
            end)
            if not ok then
                built[id] = { failed = true, actor = nil }
                log("Kowloon keys: room %d could not be made a hideout: %s", id, tostring(why))
            end
        end
    end
end

---------------------------------------------------------------- claiming

-- The keys in the pockets: item id -> how many.
local held, heldAt = {}, -10
local function pockets(player)
    local now = os.clock()
    if now - heldAt < 1 then return held end
    heldAt, held = now, {}
    pcall(function()
        player.InventoryComponent.ItemNames:ForEach(function(_, el)
            local id = el:get():ToString()
            if KKeys.ITEMS[id] then held[id] = (held[id] or 0) + 1 end
        end)
    end)
    return held
end

-- The room the player could claim now, and the key for it.
local can, canAt = nil, -10
local function candidate()
    local now = os.clock()
    if now - canAt < 0.3 then return can end
    canAt, can = now, nil
    local player = World.player()
    if not player or rooms.n == 0 or not Kowloon.state().made then return nil end
    local keys = pockets(player)
    if next(keys) == nil then return nil end
    local busy = false
    pcall(function() busy = player.inDialogue == true or player.inventoryOpen == true end)
    if busy then return nil end
    local l = player:K2_GetActorLocation()
    local r = KKeys.roomAt(l.X, l.Y, l.Z)
    if not r or claims()[tostring(r.id)] or claims()[r.id] then return nil end
    local id = KKeys.item(r.area, r.size)
    if not keys[id] then return nil end
    can = { room = r, item = id }
    return can
end
KKeys.candidate = candidate

local function myName()
    local n = nil
    pcall(function() n = Net.myName and Net.myName() end)
    return type(n) == "string" and n or "player"
end

local function accept(id, who)
    claims()[tostring(id)] = who or "player"
    KKeys.stats.claimed = KKeys.stats.claimed + 1
    wrote = nil
    log("Kowloon keys: room %d is claimed by %s", id, tostring(who))
end

local function sendList(target)
    if World.role ~= "host" then return end
    local ids = {}
    for id in pairs(claims()) do ids[#ids + 1] = tonumber(id) end
    Net.send("kkl", { r = ids }, target)
end

local pending = nil                  -- a guest's claim the host has not answered: { id, item, at }
local function claim(c)
    local player = World.player()
    if not player then return end
    local inv = player.InventoryComponent
    local before = held[c.item] or 0
    pcall(function() inv:RemoveItemOfType(FName(c.item), 1) end)
    heldAt = -10
    if (pockets(player)[c.item] or 0) >= before then
        log("Kowloon keys: the key %s could not be taken out of the pockets", c.item)
        return
    end
    canAt = -10
    if World.role == "guest" then
        pending = { id = c.room.id, item = c.item, at = os.clock() }
        Net.send("kkc", { r = c.room.id, n = myName() })
    else
        accept(c.room.id, myName())
        sendList()
        tellAddon()
    end
    Hud.toast("The room is yours", 4)
end

local function giveBack(item)
    local player = World.player()
    if not player or not KKeys.ensureItems() then return end
    pcall(function()
        player.InventoryComponent:AddItem(FName(item), FText(""), 1, 1, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, false, {}, {}, {})
    end)
    heldAt = -10
end

Net.on("kkc", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local id = tonumber(data.r)
    if not id or not rooms.byId[id] or claims()[tostring(id)] then
        KKeys.stats.refused = KKeys.stats.refused + 1
        Net.send("kkn", { r = id }, sender)
        return
    end
    accept(id, type(data.n) == "string" and data.n:sub(1, 40) or "guest")
    sendList()
    tellAddon()
end)
Net.on("kkn", function(sender, data)
    if not live() or World.role ~= "guest" then return end
    if pending and pending.id == tonumber(data.r) then
        giveBack(pending.item)
        pending = nil
        Hud.toast("Somebody has that room already", 4)
    end
end)
Net.on("kkl", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.r) ~= "table" then return end
    local t = {}
    for _, id in ipairs(data.r) do if tonumber(id) then t[tostring(math.floor(tonumber(id)))] = "player" end end
    guestList = t
    if pending and t[tostring(pending.id)] then pending = nil end
    wrote, canAt = nil, -10
end)
World.listen("peer", function(id) if live() then sendList(id) end end)
World.listen("start", function() if live() then guestList, pending, wrote = {}, nil, nil end end)
World.listen("stop", function() if live() then guestList, pending, wrote = {}, nil, nil end end)

-- SPACE held in a room that can be claimed
local SPACE = nil
local holdFrom = nil
Core.every(0.1, function()
    if not live() then return end
    local c = candidate()
    -- (SPACE is held for the room, so it does not make the player jump there)
    if (c ~= nil) ~= (KKeys.noJump ~= nil) then
        pcall(function()
            local player = World.player()
            if c then
                KKeys.noJump = player.JumpMaxCount
                player.JumpMaxCount = 0
            else
                player.JumpMaxCount = (KKeys.noJump or 0) > 0 and KKeys.noJump or 1
                KKeys.noJump = nil
            end
        end)
    end
    if not c then holdFrom = nil return end
    local down = KKeys.testHold == true
    pcall(function()
        local pc = Core.statics():GetPlayerController(World.player(), 0)
        SPACE = SPACE or { KeyName = FName("SpaceBar") }
        if pc:IsInputKeyDown(SPACE) == true then down = true end
    end)
    if not down then holdFrom = nil return end
    holdFrom = holdFrom or os.clock()
    if os.clock() - holdFrom >= KKeys.HOLD then
        holdFrom, KKeys.testHold = nil, nil
        local ok, e = pcall(claim, c)
        if not ok then log("Kowloon keys: claiming room %d: %s", c.room.id, tostring(e)) end
    end
end)

-- The prompt, in the chain of the mod's places.
local UNDER = rawget(_G, "DDSMP_KKEYS_UNDER") or Look.takeover
_G.DDSMP_KKEYS_UNDER = UNDER
KKeys.takeover = {
    isOpen = function() return UNDER.isOpen() end,
    near = function() return (live() and not UNDER.isOpen() and candidate() ~= nil) or UNDER.near() end,
    prompt = function()
        if live() and candidate() then return "SPACE", "hold to claim apartment" end
        return UNDER.prompt()
    end,
    toggle = function()
        if live() and not UNDER.isOpen() and candidate() then return end
        UNDER.toggle()
    end,
    move = function(...) if UNDER.move then return UNDER.move(...) end end,
    choose = function(...) if UNDER.choose then return UNDER.choose(...) end end,
}
Look.takeover = KKeys.takeover

---------------------------------------------------------------- keeping it in order

Core.every(2, function()
    if not live() then return end
    local player = World.player()
    if not player then return end
    local S = Kowloon.state()
    if not S.made then return end
    if rooms.stamp ~= S.world then
        local out = readRooms()
        out.stamp = S.world
        rooms = out
        log("Kowloon keys: %d rooms can be claimed", rooms.n)
    end
    KKeys.ensureItems()
    local ok, e = pcall(build)
    if not ok then log("Kowloon keys: %s", tostring(e)) end
    tellAddon()
    if pending and os.clock() - pending.at > 20 then
        -- (the host never answered: the key comes back)
        giveBack(pending.item)
        pending = nil
    end
end)

function KKeys.state() return rooms, built, pending end

return KKeys
