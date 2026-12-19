-- DDS Multiplayer (co-op): people who walk in the park of the Kowloon city addon.
--
-- The park west of the city lies outside the part of the map the game's people can find
-- their way in, so nobody of the game ever walks there. Here a few of the game's street
-- people are put on the park's paved paths while the player is near: along the round path,
-- the three cross paths, round the fountain of the square and along the walk at the city's
-- foot. They are steered from here, step by step along a net of points (the paths as the
-- park's plan has them); a stretch is only walked when a line along it is free and there
-- is ground at its end, so whatever has been moved in the park since is walked round or
-- left out.
--
-- Every game makes its own: they are in no save, are not passers-by to share or count
-- (coop/pop.lua asks coop/kowloon.lua, which asks `KPark.holds`), and two players do not
-- see the same people there.

local Core = require("core")
local World = require("coop.world")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KPARK_GEN") or 0) + 1
_G.DDSMP_KPARK_GEN = GEN
local function live() return rawget(_G, "DDSMP_KPARK_GEN") == GEN end

local KPark = { stats = { made = 0, gone = 0, lost = 0, blocked = 0, passes = 0 } }

KPark.BOX = { x0 = -38600, x1 = -31650, y0 = -13000, y1 = 14600 }     -- where they walk
KPark.PEOPLE = { day = 10, evening = 5, night = 2 }                   -- 7 to 19 h, to 23 h, the night
KPark.NEAR = 6000            -- the player this near the park: people are put there
KPark.FAR = 6500             -- somebody this far from the player is taken out
KPark.SPAWN = { 2600, 5600 } -- how far from the player somebody new appears (nearer than 4200 only behind them)
KPark.SPEED = { 85, 135 }
KPark.TURN = 360             -- degrees a second
KPark.LANE = 55              -- how far right of a path's middle they keep
KPark.Z = 103                -- the top of the paths
KPark.STUCK, KPark.GHOST, KPark.GIVE_UP = 2.0, 3.0, 9.0

local CLASSES = {}
for _, n in ipairs({ "Male01BP", "Male03BP", "Male04BP", "Male06BP1", "Male07BP", "Male08BP", "Male10BP", "Male11BP",
                     "Female06BP", "Female08BP", "Female09BP", "Female10BP", "Female11BP1", "Female12BP" }) do
    CLASSES[#CLASSES + 1] = "/Game/Skeletal/NPC/StreetPopulation/streetPerson" .. n .. ".streetPerson" .. n .. "_C"
end

---------------------------------------------------------------- the net of points

local nodes = {}             -- { x, y, to = { index, ... }, rest = true where somebody may stop a while }
local function node(x, y, rest)
    nodes[#nodes + 1] = { x = x, y = y, to = {}, rest = rest }
    return #nodes
end
local function link(a, b)
    table.insert(nodes[a].to, b)
    table.insert(nodes[b].to, a)
end
local function chain(list)
    for i = 2, #list do link(list[i - 1], list[i]) end
end

do
    -- the round path west of the city: it swings as it goes (the park's plan)
    local function roundX(y) return -34700 + 280 * math.sin(2 * math.pi * (y + 10300) / 9000) end
    local CROSS = { -7600, 2500, 9800 }
    local ys = {}
    for y = -10300, 12100, 700 do
        local near = false
        for _, c in ipairs(CROSS) do if math.abs(y - c) < 300 then near = true end end
        if not near then ys[#ys + 1] = y end
    end
    for _, c in ipairs(CROSS) do ys[#ys + 1] = c end
    table.sort(ys)
    local round, at = {}, {}
    for i, y in ipairs(ys) do
        round[i] = node(roundX(y), y)
        at[y] = round[i]
    end
    chain(round)
    for _, c in ipairs(CROSS) do nodes[at[c]].rest = true end
    -- the walk at the city's foot
    local FOOT = -31830
    local foot, footAt = {}, {}
    for _, y in ipairs({ -10700, -9150, -7600, -5900, -4200, -2500, -800, 850, 2500, 4300, 6100, 7950, 9800, 11000 }) do
        foot[#foot + 1] = node(FOOT, y)
        footAt[y] = foot[#foot]
    end
    chain(foot)
    -- the cross paths: from the walk to the round path and on to the playground and the courts
    chain({ footAt[-7600], node(-33250, -7600), at[-7600], node(-36200, -7600), node(-37700, -7600, true) })
    chain({ footAt[9800], node(-33250, 9800), at[9800], node(-36200, 9800), node(-37700, 9800, true) })
    -- the middle one goes round the fountain of the square
    local ring = {}
    for k = 0, 7 do
        local a = math.rad(45 * k)
        ring[k] = node(-33350 + 470 * math.cos(a), 2500 + 470 * math.sin(a), k % 2 == 1)
    end
    for k = 0, 7 do link(ring[k], ring[(k + 1) % 8]) end
    chain({ footAt[2500], ring[0] })
    chain({ ring[4], at[2500], node(-35850, 2500, true) })
    -- the round path's two ends, and from them to the walk
    chain({ round[1], node(-34450, -10300), node(-33500, -11500), node(-31900, -11850), footAt[-10700] })
    chain({ round[#round], node(-34450, 12100), node(-34100, 13300), node(-33300, 13900), node(-31850, 13900), footAt[11000] })
end
KPark.nodes = nodes

---------------------------------------------------------------- what is free to walk

local ways = {}              -- "a:b" -> { ok, until }

local function groundAt(player, x, y)
    local hit = {}
    local ok, got = pcall(function()
        return Core.system():LineTraceSingle(player, { X = x, Y = y, Z = KPark.Z + 250 }, { X = x, Y = y, Z = KPark.Z - 120 }, 0, false, {}, 0, hit, true, {}, {}, 0)
    end)
    if ok and got == true and tonumber(hit.Distance) then return KPark.Z + 250 - hit.Distance end
    return nil
end

-- Whether the stretch from point a to point b can be walked now: ground at b at the paths'
-- height, and nothing in a line at the height of the knees and of the chest.
local function free(player, a, b)
    local key = a .. ":" .. b
    local w = ways[key]
    local now = os.clock()
    if w and now < w.till then return w.ok end
    local A, B = nodes[a], nodes[b]
    local z = groundAt(player, B.x, B.y)
    local good = z ~= nil and math.abs(z - KPark.Z) < 25
    if good then
        for _, h in ipairs({ 45, 120 }) do
            local hit = {}
            local ok, got = pcall(function()
                return Core.system():LineTraceSingle(player, { X = A.x, Y = A.y, Z = KPark.Z + h }, { X = B.x, Y = B.y, Z = KPark.Z + h }, 0, false, {}, 0, hit, true, {}, {}, 0)
            end)
            if not ok or got == true then good = false end
        end
    end
    if not good then KPark.stats.blocked = KPark.stats.blocked + 1 end
    ways[key] = { ok = good, till = now + (good and 240 or 45) }
    return good
end
KPark.free = free

---------------------------------------------------------------- the people

local folk = { list = {}, owner = 0, alive = {}, seenAt = 0, spawnAt = 0, saidAt = 0 }
local aiLib = nil

local function inBox(x, y, pad)
    local b = KPark.BOX
    return x >= b.x0 - pad and x <= b.x1 + pad and y >= b.y0 - pad and y <= b.y1 + pad
end

-- For coop/kowloon.lua: a street person here is this file's, no passer-by of the game.
function KPark.holds(x, y)
    return #folk.list > 0 and inBox(x, y, 300)
end

local function addressOf(a)
    local ok, n = pcall(function() return a:GetAddress() end)
    return ok and n or nil
end

-- Which characters are in the world now, by address: nothing is asked of somebody who is
-- not among them (the game may have taken them out).
local function census()
    local set = {}
    for _, a in ipairs(Core.actors("/Script/Engine.Character") or {}) do
        local n = addressOf(a)
        if n then set[n] = true end
    end
    folk.alive, folk.seenAt = set, os.clock()
end
local function there(w) return w.addr ~= nil and folk.alive[w.addr] == true end

local function remove(w)
    if there(w) then
        local ctl = w.ctl
        pcall(function() w.npc:K2_DestroyActor() end)
        if ctl then pcall(function() ctl:K2_DestroyActor() end) end
        folk.alive[w.addr] = nil
    end
    w.npc, w.cm, w.ctl = nil, nil, nil
    KPark.stats.gone = KPark.stats.gone + 1
end

local function clear()
    if #folk.list == 0 then return end
    if not World.gone then
        pcall(census)
        for _, w in ipairs(folk.list) do remove(w) end
    end
    log("Kowloon park: %d walker(s) taken out (%d made so far, %d lost their way)", #folk.list, KPark.stats.made, KPark.stats.lost)
    folk.list = {}
end

local function wanted()
    local h = 12
    pcall(function() h = tonumber(Core.find("dayTimeControler_C").curHour) or 12 end)
    if h >= 7 and h < 19 then return KPark.PEOPLE.day end
    if h >= 19 and h < 23 then return KPark.PEOPLE.evening end
    return KPark.PEOPLE.night
end

-- The next point for somebody at `at` who came from `from`: any way on that is free, back
-- only when there is no other.
local function nextOf(player, at, from)
    local list, apart = {}, {}
    for _, n in ipairs(nodes[at].to) do
        if n ~= from and free(player, at, n) then
            list[#list + 1] = n
            -- (rather not where somebody else is going to or stands)
            local taken = false
            for _, o in ipairs(folk.list) do
                if o.to == n or (o.at == n and not o.to) then taken = true break end
            end
            if not taken then apart[#apart + 1] = n end
        end
    end
    if #apart > 0 then return apart[math.random(#apart)] end
    if #list > 0 then return list[math.random(#list)] end
    if from and free(player, at, from) then return from end
    return nil
end

local function spawn(player, l, yaw)
    local now = os.clock()
    for _ = 1, 12 do
        local i = math.random(#nodes)
        local n = nodes[i]
        local dx, dy = n.x - l.X, n.y - l.Y
        local d = math.sqrt(dx * dx + dy * dy)
        local ok = d >= KPark.SPAWN[1] and d <= KPark.SPAWN[2]
        if ok and d < 4200 and yaw then
            -- (not before the player's eyes)
            local off = math.abs(((math.deg(math.atan(dy, dx)) - yaw + 180) % 360) - 180)
            ok = off > 75
        end
        if ok then
            for _, o in ipairs(folk.list) do
                if math.abs((o.lx or 0) - n.x) + math.abs((o.ly or 0) - n.y) < 500 then ok = false break end
            end
        end
        local z = ok and groundAt(player, n.x, n.y) or nil
        if z and math.abs(z - KPark.Z) < 25 then
            local to = nextOf(player, i, nil)
            if to then
                local path = CLASSES[math.random(#CLASSES)]
                local class = Core.class(path)
                if not class then return end
                if not valid(aiLib) then aiLib = StaticFindObject("/Script/AIModule.Default__AIBlueprintHelperLibrary") end
                local T = nodes[to]
                local face = math.deg(math.atan(T.y - n.y, T.x - n.x))
                local npc = Core.call(aiLib, "SpawnAIFromClass", table.pack(player, class, nil, { X = n.x, Y = n.y, Z = z + 98 }, { Pitch = 0, Yaw = face, Roll = 0 }, true), table.pack(nil))
                if not valid(npc) then return end
                -- nothing of them goes into a save
                for _, name in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
                    pcall(function() local comp = npc[name] if valid(comp) then comp:K2_DestroyComponent(npc) end end)
                end
                -- they are moved from here: what their own blueprints do every frame is switched off
                -- (the walking and the animation are parts of their own and go on)
                pcall(function() npc:SetActorTickEnabled(false) end)
                local ctl = nil
                pcall(function() ctl = npc:GetController() ctl:SetActorTickEnabled(false) end)
                pcall(function() npc.bUseControllerRotationYaw = false end)
                local cm = npc.CharacterMovement
                pcall(function()
                    cm.bOrientRotationToMovement = false
                    cm.bUseControllerDesiredRotation = false
                    -- (they keep their speed between two frames: nothing brakes them)
                    cm.GroundFriction, cm.BrakingDecelerationWalking, cm.BrakingFrictionFactor = 0, 0, 0
                end)
                local w = { npc = npc, cm = cm, ctl = ctl, addr = addressOf(npc), at = i, to = to, from = nil, lx = n.x, ly = n.y,
                    speed = math.random(KPark.SPEED[1], KPark.SPEED[2]), t = now, mx = n.x, my = n.y, moved = now }
                if w.addr then folk.alive[w.addr] = true end
                folk.list[#folk.list + 1] = w
                KPark.stats.made = KPark.stats.made + 1
                return w
            end
        end
    end
end

local function ghost(player, w, on)
    pcall(function()
        local cap = w.npc.CapsuleComponent
        cap:IgnoreActorWhenMoving(player, on)
        for _, o in ipairs(folk.list) do
            if o ~= w and there(o) then
                cap:IgnoreActorWhenMoving(o.npc, on)
                o.npc.CapsuleComponent:IgnoreActorWhenMoving(w.npc, on)
            end
        end
    end)
end

local function halt(w)
    if w.still then return end
    w.still = true
    w.cm.Velocity = { X = 0, Y = 0, Z = 0 }
end

-- One frame of somebody. False: they are to be taken out.
local function step(player, w, l, now)
    if not there(w) then return false end
    local at = w.npc:K2_GetActorLocation()
    w.lx, w.ly = at.X, at.Y
    local dxp, dyp = at.X - l.X, at.Y - l.Y
    if dxp * dxp + dyp * dyp > KPark.FAR * KPark.FAR then return false end
    if at.Z < KPark.Z - 200 then return false end
    local since = math.max(0.001, math.min(0.2, now - w.t))
    w.t = now
    if w.ghost and now > w.ghost then
        w.ghost = nil
        ghost(player, w, false)
    end
    if w.rest then
        halt(w)
        if now < w.rest then return true end
        w.rest = nil
        w.moved = now
    end
    if not w.to then
        halt(w)
        if now < (w.lookAt or 0) then return true end
        w.lookAt = now + 2
        w.to = nextOf(player, w.at, w.from)
        if not w.to then return (now - w.moved) < 30 end
        w.moved = now
    end
    local A, B = nodes[w.at], nodes[w.to]
    local ex, ey = B.x - A.x, B.y - A.y
    local el = math.sqrt(ex * ex + ey * ey)
    -- (they keep to the right of the path's middle)
    local tx, ty = B.x + ey / el * KPark.LANE, B.y - ex / el * KPark.LANE
    local dx, dy = tx - at.X, ty - at.Y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < math.max(45, w.speed * since * 1.5) then
        w.from, w.at, w.to = w.at, w.to, nil
        local alone = true
        for _, o in ipairs(folk.list) do
            if o ~= w and o.rest and o.at == w.at then alone = false break end
        end
        if nodes[w.at].rest and alone and math.random() < 0.3 then
            w.rest = now + 4 + math.random() * 10
            return true
        end
        w.to = nextOf(player, w.at, w.from)
        w.lookAt = now + 2
        return true
    end
    local yaw = math.deg(math.atan(dy, dx))
    local cur = w.npc:K2_GetActorRotation().Yaw
    local off = (yaw - cur + 180) % 360 - 180
    if math.abs(off) > 2 then
        local most = KPark.TURN * since
        w.npc:K2_SetActorRotation({ Pitch = 0, Yaw = cur + math.max(-most, math.min(most, off)), Roll = 0 }, false)
    end
    w.still = false
    w.cm.Velocity = { X = dx / d * w.speed, Y = dy / d * w.speed, Z = w.cm.Velocity.Z }
    if math.abs(at.X - w.mx) + math.abs(at.Y - w.my) > 30 then w.mx, w.my, w.moved = at.X, at.Y, now end
    local held = now - w.moved
    if held > KPark.STUCK and not w.ghost then
        -- held up: for a moment they pass through who stands in their way
        w.ghost = now + KPark.GHOST
        KPark.stats.passes = KPark.stats.passes + 1
        ghost(player, w, true)
    end
    if held > KPark.GIVE_UP then
        KPark.stats.lost = KPark.stats.lost + 1
        -- (the stretch is left alone for a while)
        ways[w.at .. ":" .. w.to] = { ok = false, till = now + 120 }
        return false
    end
    return true
end

-- Off: people who only walk have no part in the game. The file stays for a park with people to deal with.
KPark.ON = false

local function on()
    if not KPark.ON or Core.config.Kowloon == false or not World.extras() then return false end
    local K = package.loaded["coop.kowloon"]
    return K ~= nil and K.inWorld ~= nil and K.inWorld() == true
end

local state = { on = false, checkAt = 0, l = nil, yaw = nil, near = false }

Core.onTick(function()
    if not KPark.ON and #folk.list == 0 then return end
    if not live() then return end
    local now = os.clock()
    if now >= state.checkAt then
        state.checkAt = now + 0.25
        local player = World.player()
        local ok = player ~= nil and not World.joining and not World.gone
        if ok and folk.owner ~= player:GetAddress() then
            -- another world: what was made is gone with the old one
            folk.list, folk.owner, ways = {}, player:GetAddress(), {}
        end
        state.player = ok and player or nil
        state.near = false
        if ok then
            local l = player:K2_GetActorLocation()
            state.l = { X = l.X, Y = l.Y, Z = l.Z }
            pcall(function() state.yaw = player:GetController():GetControlRotation().Yaw end)
            state.near = inBox(l.X, l.Y, KPark.NEAR) and l.Z < 1500
            if state.near and now >= (state.onAt or 0) then
                state.onAt = now + 2
                state.on = on()
            end
        end
        if not ok or not state.near or not state.on then
            if #folk.list > 0 and ok then clear() end
            return
        end
        pcall(census)
        if #folk.list < wanted() and now - folk.spawnAt > 0.7 then
            folk.spawnAt = now
            local good, e = pcall(spawn, player, state.l, state.yaw)
            if not good and not folk.failed then
                folk.failed = true
                log("Kowloon park: nobody could be put there: %s", tostring(e))
            end
        end
        if now - folk.saidAt > 60 and #folk.list > 0 then
            folk.saidAt = now
            log("Kowloon park: %d walking (%d made, %d gone, %d lost their way, %d passed through somebody, %d stretches found shut)",
                #folk.list, KPark.stats.made, KPark.stats.gone, KPark.stats.lost, KPark.stats.passes, KPark.stats.blocked)
        end
    end
    local player = state.player
    if not player or #folk.list == 0 or not state.near or not state.on then return end
    local i = 1
    while i <= #folk.list do
        local w = folk.list[i]
        local good, stay = pcall(step, player, w, state.l, now)
        if good and stay then
            i = i + 1
        else
            if not good and not folk.stepFailed then
                folk.stepFailed = true
                log("Kowloon park: a walker failed: %s", tostring(stay))
            end
            remove(w)
            table.remove(folk.list, i)
        end
    end
end)

-- A save loaded from inside the game: the level stays, so they are taken out (and put
-- there again for the new player).
World.listen("loading", function()
    if not live() then return end
    clear()
end)

function KPark.shutdown() clear() end
function KPark.list() return folk.list end

return KPark
