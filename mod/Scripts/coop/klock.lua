-- LOCKED ROOMS of the Kowloon city addon: a few bare rooms of the city (lines V "lock_..."
-- in city.zone, two in each area) are kept locked. Every game does this for itself while
-- its player is near one:
--   - the addon keeps the room's door leaf shut (its locked.txt, written here);
--   - one of the game's own doors stands unseen in the doorway, locked, to be picked with
--     bobby pins as any of the game's: it is what stops the player and what the lock
--     picking is done on. Once it is picked it is taken away and the addon's leaf swings
--     again, for as long as this world is in the game;
--   - a save station hangs inside, beside the door, free to use.
-- Nothing of it is saved or sent: a room is locked again in every new game session, and
-- each player picks it for themselves.

local Core = require("core")
local World = require("coop.world")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KLOCK_GEN") or 0) + 1
_G.DDSMP_KLOCK_GEN = GEN
local function live() return rawget(_G, "DDSMP_KLOCK_GEN") == GEN end

local KLock = { stats = { built = 0, picked = 0 } }
KLock.KEYS = { "lock_w1", "lock_w2", "lock_m1", "lock_m2", "lock_e1", "lock_e2" }
local RANGE = 2600
local DOOR = "/Game/Interactive/Doors/doorsExtMetal01.doorsExtMetal01_C"
local STATION = "/Game/Interactive/saveStation.saveStation_C"
local EDGE = 8                    -- from a room's inner face to the middle of its wall

local owner = nil                 -- the world the tables below are of
local rooms = {}                  -- key -> { door, station, v }
local picked = {}                 -- key -> true: picked in this world
local wroteAt, wrote = -100, nil

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

-- One of the game's actors, never in a save.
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

-- The doorway of a room: its middle on the wall's line, whether the wall runs along y, and
-- the place and turn of a save station on the same wall inside.
local function doorway(v)
    local function beside(at, middle, half)
        local to = at + (middle >= at and 115 or -115)
        if math.abs(to - middle) > half - 45 then to = at + (middle >= at and -115 or 115) end
        return to
    end
    local z = v.floor + 160
    if math.abs(v.dx - (v.x + v.hx)) < 60 then return { x = v.x + v.hx + EDGE, y = v.dy, alongY = true, station = { v.x + v.hx - 4, beside(v.dy, v.y, v.hy), z, 180 } } end
    if math.abs(v.dx - (v.x - v.hx)) < 60 then return { x = v.x - v.hx - EDGE, y = v.dy, alongY = true, station = { v.x - v.hx + 4, beside(v.dy, v.y, v.hy), z, 0 } } end
    if math.abs(v.dy - (v.y - v.hy)) < 60 then return { x = v.dx, y = v.y - v.hy - EDGE, alongY = false, station = { beside(v.dx, v.x, v.hx), v.y - v.hy + 4, z, 90 } } end
    return { x = v.dx, y = v.y + v.hy + EDGE, alongY = false, station = { beside(v.dx, v.x, v.hx), v.y + v.hy - 4, z, -90 } }
end

local function bounds(a)
    local o, e = { X = 0, Y = 0, Z = 0 }, { X = 0, Y = 0, Z = 0 }
    a:GetActorBounds(true, o, e)
    return o, e
end

local function clearRoom(key)
    local r = rooms[key]
    rooms[key] = nil
    if not r or World.gone then return end
    for _, a in ipairs({ r.door, r.station }) do
        pcall(function() if a and Core.alive(a) then a:K2_DestroyActor() end end)
    end
end

local function build(player, key, v)
    local world = player:GetWorld()
    local w = doorway(v)
    local r = { v = v, way = w }
    rooms[key] = r
    local st = w.station
    local ok, e = pcall(function() r.station = spawn(world, STATION, st[1], st[2], st[3], st[4]) end)
    if not ok then log("Kowloon locked rooms: no save station in %s: %s", key, tostring(e)) end
    if picked[key] then return end
    ok, e = pcall(function()
        local d = spawn(world, DOOR, w.x, w.y, v.floor, 0)
        r.door = d
        -- (turned so that it is as wide as the doorway, then moved so that its middle is the doorway's)
        local _, ext = bounds(d)
        local yaw = ((ext.X > ext.Y) == w.alongY) and 90 or 0
        d:K2_SetActorLocationAndRotation({ X = w.x, Y = w.y, Z = v.floor }, { Pitch = 0, Yaw = yaw, Roll = 0 }, false, {}, true)
        local o = bounds(d)
        d:K2_SetActorLocationAndRotation({ X = 2 * w.x - o.X, Y = 2 * w.y - o.Y, Z = v.floor }, { Pitch = 0, Yaw = yaw, Roll = 0 }, false, {}, true)
        d.neverLock = false
        d.doorLocked = true
        d.canLockpick = true
        d.canBreach = false
        pcall(function() d.autoClose = false end)
        pcall(function() if d.doorIsOpen == true then d:closeDoor() end end)
        d:SetActorHiddenInGame(true)
    end)
    if not ok then
        log("Kowloon locked rooms: no lock on %s: %s", key, tostring(e))
        pcall(function() if r.door and Core.alive(r.door) then r.door:K2_DestroyActor() end end)
        r.door = nil
        picked[key] = true            -- (never a leaf shut with nothing to pick)
    end
    KLock.stats.built = KLock.stats.built + 1
    log("Kowloon locked rooms: %s is set up (%s)", key, r.door and "locked" or "open")
end

-- The doors the addon is to keep shut: every room not picked yet.
local function tell(K)
    local lines = { tostring(os.time()) }
    for _, key in ipairs(KLock.KEYS) do
        local v = not picked[key] and K.venue(key)
        if v then lines[#lines + 1] = string.format("%.0f %.0f %.0f", v.dx, v.dy, v.floor) end
    end
    local text = table.concat(lines, "\n") .. "\n"
    local now = os.clock()
    if text == wrote and now - wroteAt < 15 then return end
    local f = io.open(K.DIR .. "/locked.txt", "w")
    if not f then return end
    f:write(text)
    f:close()
    wrote, wroteAt = text, now
end

Core.every(1, function()
    if not live() then return end
    local player = World.player()
    if not player then return end
    local me = player:GetAddress()
    if owner ~= me then owner, rooms, picked, wrote = me, {}, {}, nil end      -- another world: its actors went with it
    local K = nil
    pcall(function() K = require("coop.kowloon") end)
    if not K or not World.extras() then return end
    for _, key in ipairs(KLock.KEYS) do
        local v = K.venue(key, RANGE)
        local r = rooms[key]
        if not v then
            if r then clearRoom(key) end
        elseif not r then
            local ok, e = xpcall(function() build(player, key, v) end, debug.traceback)
            if not ok then log("Kowloon locked rooms: %s: %s", key, tostring(e)) end
        elseif r.door then
            -- picked: the game has unlocked its door
            local open = not Core.alive(r.door)
            if not open then pcall(function() open = r.door.doorLocked ~= true end) end
            if open then
                pcall(function() if Core.alive(r.door) then r.door:K2_DestroyActor() end end)
                r.door = nil
                picked[key] = true
                wrote = nil
                KLock.stats.picked = KLock.stats.picked + 1
                log("Kowloon locked rooms: %s was picked", key)
            end
        end
    end
    if K.venue(KLock.KEYS[1]) or K.venue(KLock.KEYS[3]) then tell(K) end
end)

World.listen("loading", function()
    if not live() then return end
    local player = World.player()
    if player and player:GetAddress() == owner then
        for _, key in ipairs(KLock.KEYS) do clearRoom(key) end
    end
    rooms, picked, wrote = {}, {}, nil
end)

function KLock.shutdown() for _, key in ipairs(KLock.KEYS) do clearRoom(key) end end
function KLock.state() return rooms, picked end

return KLock
