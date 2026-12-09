-- CARDS IN THE KOWLOON DENS: the keepers of some dens and gang rooms deal blackjack or play
-- Texas hold'em (coop/kshop.lua gives a place the trade and its stakes, and calls KDen.open
-- when the player says "Deal" in the keeper's talk).
--
-- The cards are played standing at a table with a green felt top, put between the players and
-- the keeper: on the den's counter or the boss's desk where one stands there, on legs of its
-- own otherwise. The table has three places across from the keeper: the middle one, where the
-- player who started the game stands, and one on either side of it (where no wall or furniture
-- is in the way). Every player in the world sees the table; another player who says "Deal" to
-- the same keeper takes the free side nearer to them. When the last player gets up, it goes.
--
-- The host's game runs every table (in single player the own game does): who stands where, the
-- blackjack round (the keeper's cards and whose turn it is, as at the club's card room,
-- coop/casino.lua: he draws to 17 and stands on every 17, a blackjack pays 3 to 2, double,
-- split up to four hands) and the hold'em table (coop/holdem.lua's, the keeper on seat 1 and
-- the three places on seats 2 to 4, as at La Ballena's table, coop/poker.lua). Money stays in
-- every player's own game: a blackjack player draws their own cards and settles their own bets
-- against the keeper's cards; a hold'em player buys chips with their own cash and gets the
-- chips back as cash when they get up.
--
-- A hold'em keeper puts as much on the table as the player with the most chips has, from what
-- he has for the day (so many big blinds); when that is gone he plays no more that day.
--
-- Messages: kdt (host to all: a table's state), kda (a player's move, to the host), kdr (the
-- host's answer to one player), kdh (a hold'em player's own two cards).

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Hud = require("coop.hud")
local Screen = require("coop.screen")
local Casino = require("coop.casino")
local Holdem = require("coop.holdem")
local KShop = require("coop.kshop")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KDEN_GEN") or 0) + 1
_G.DDSMP_KDEN_GEN = GEN
local function live() return rawget(_G, "DDSMP_KDEN_GEN") == GEN end

local KDen = { stats = { hands = 0, won = 0, lost = 0 } }

KDen.BUYINS_BB = { 10, 20, 50, 100 }     -- the hold'em buy-ins, in big blinds
KDen.PURSE_BB = 150                      -- what a hold'em keeper has for a day, in big blinds
KDen.PITCH = -12                         -- the view held on the keeper (when it cannot be worked out)
-- The keeper's head: this far above his place (which is 90 over the floor), standing or
-- sitting; the view is held so that it is this far down the screen (0 top, 1 bottom).
KDen.HEAD_STAND, KDen.HEAD_SIT = 72, 38
KDen.HEAD_AT = 0.28
KDen.SEAT_TURN = 50                      -- a sitting keeper turns no further than this from how he sat
KDen.TURN_SPEED = 240                    -- degrees a second the keeper turns to the table
KDen.TURN_SECONDS = 45                   -- a player's time for a move, while two or more play
KDen.BET_SECONDS = 8                     -- blackjack: after the first bet, the others' time to bet
KDen.ASK_SECONDS = 6                     -- how long "Deal" waits for the host's answer

local NPC = "/Game/Skeletal/NPC/baseNPC.baseNPC_C"
local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = { "\226\153\160", "\226\153\165", "\226\153\166", "\226\153\163" }   -- spade heart diamond club
local INK = { R = 0.03, G = 0.03, B = 0.03, A = 1 }
local CARD_RED = { R = 0.72, G = 0.03, B = 0.03, A = 1 }
local PAPER = { R = 0.93, G = 0.92, B = 0.88, A = 1 }
local AMBER = { R = 1, G = 0.78, B = 0.25, A = 1 }

-- The three places at a table, seen from the players' side: right, middle, left. A place is
-- so far across from the middle one (the table's own sideways direction times OFF); the
-- right one plays first at blackjack, and they are hold'em seats 2, 3 and 4.
local SIDES = 3
local OFF = { 1, 0, -1 }
local MIDDLE = 2
local HOUSE = 1
local HSEAT = { 2, 3, 4 }

local function me() return Net.S.me or "me" end
local function authority() return not World.shared() or World.role == "host" end

local H = {}             -- the tables this game runs (host or single player): place -> table
local seen = {}          -- the tables this game knows: place -> { k, v (the last state), actors, geoKey, keeper }
local game = nil         -- our own place at a table: { k, side, kind, pl, name, offer, owner, spot, yaw, pitch, hud, tableTop, tableAt }
local pending = nil      -- "Deal" said, the host has not answered: { k, pl, o, at }
local due = nil          -- hold'em: we got up and wait for our chips: { k, asked }
local purses = {}        -- "place:day" -> what that keeper has left of the day's money (the host's)
local owed = {}          -- player -> chips of a table they were taken from (the host's)
local scr, shown = nil, {}
local render, onState, quit, toHost
local LMB, looking = nil, false     -- the left mouse button: held, the player looks around
KDen.purses, KDen.H, KDen.seen, KDen.owed = purses, H, seen, owed

---------------------------------------------------------------- money

local function cash()
    local out = {}
    local ok = pcall(function() World.player():countAllMoney(out) end)
    if ok and type(out.allMoneyCount) == "number" then return out.allMoneyCount end
    return 0
end

-- Takes a stake out of the pockets. True only if the cash really went down by it.
local function take(amount)
    local before = cash()
    if before < amount then return false end
    local player = World.player()
    pcall(function() player:chargeMoney(amount, true) end)
    if cash() > before - amount then
        pcall(function() player.InventoryComponent:DrawInventoryMoney(amount, {}) end)
    end
    return cash() <= before - amount
end

-- Pays into the pockets; what does not fit goes to the bank account.
local function pay(amount)
    if amount <= 0 then return end
    local before = cash()
    pcall(function() World.player():addMoney(amount, true, {}) end)
    local missing = amount - (cash() - before)
    if missing > 0 then
        local banked = Hud.bankTransfer(true, missing, "Cards in Kowloon", "KOWLOON")
        if banked then Hud.toast(string.format("$%d went to your bank account: your pockets are full", missing), 6) end
    end
end

local function today()
    local d = 0
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) or 0 end)
    return d
end

local function nameOf(id)
    if id == "K" then return game and game.name or "DEALER" end
    if id == me() then return "YOU" end
    return tostring(Net.name(id)):upper()
end

---------------------------------------------------------------- the screen's pieces

local function card(code, width, faceDown)
    local face
    if faceDown or not code or code == 0 then
        face = scr.box({ R = 0.05, G = 0.1, B = 0.42, A = 1 }, scr.box({ R = 0.1, G = 0.2, B = 0.62, A = 1 }), math.max(3, width / 14))
    else
        local rank, suit = code // 10, code % 10
        local ink = (suit == 2 or suit == 3) and CARD_RED or INK
        local column = scr.new("VerticalBox")
        column:AddChildToVerticalBox(scr.text(RANKS[rank], "hud", width * 0.25, ink))
        column:AddChildToVerticalBox(scr.text(SUITS[suit], "hud", width * 0.2, ink))
        local big = column:AddChildToVerticalBox(scr.text(SUITS[suit], "hud", width * 0.4, ink))
        big:SetHorizontalAlignment(2)
        face = scr.box(PAPER, column)
        local pad = width / 12
        face:SetPadding({ Left = pad, Top = 2, Right = pad, Bottom = 2 })
    end
    return scr.sized(scr.box({ R = 0.04, G = 0.04, B = 0.04, A = 1 }, face, 2), width, width * 1.4)
end

local function put(widget, ax, ay, x, y, alignX)
    scr.place(widget, ax, ay, x, y, alignX)
    shown[#shown + 1] = widget
    return widget
end

local function button(label, scale, ax, ay, x, y, fn)
    local b = scr.button(label, scale, fn)
    put(b.widget, ax, ay, x, y)
    return b
end

local function clearScreen()
    scr.removeAll(shown)
    shown = {}
end

-- A row of the top left corner: a name with what was done beside it, a smaller line under it.
local function nameRow(y, name, color, did, didColor, second, secondColor)
    local row = scr.new("HorizontalBox")
    row:AddChildToHorizontalBox(scr.text(name, "button", 20, color))
    if did then
        local slot = row:AddChildToHorizontalBox(scr.text(did, "button", 20, didColor or AMBER))
        pcall(function() slot:SetPadding({ Left = 26, Top = 0, Right = 0, Bottom = 0 }) end)
    end
    row:SetVisibility(3)
    put(row, 0.03, 0, 0, y - 15, 0)
    if second then put(scr.text(second, "button", 15, secondColor or Screen.WHITE), 0.03, 0, 0, y + 12, 0) end
end

---------------------------------------------------------------- cards

-- (cards as at the club's card table: rank * 10 + suit, from a deck without end)
local function draw() return math.random(1, 13) * 10 + math.random(1, 4) end
local function cardsOf(codes)
    local out = {}
    for i, c in ipairs(codes) do out[i] = { rank = c // 10, suit = c % 10 } end
    return out
end
local function total(codes) return Casino.total(cardsOf(codes)) end
local function natural(codes) return Casino.natural(cardsOf(codes)) end

---------------------------------------------------------------- the table in the world

-- The felt table: as deep as T.deep, as wide as T.wide (enough for three players standing
-- side by side; T.narrow where a side has no room), its middle T.reach in front of the middle
-- place. A place on a side is T.side from the middle one.
KDen.TABLE = { reach = 112, deep = 80, wide = 250, narrow = 128, top = 80, counter = 45, lamp = 140, side = 82 }
local BAR = "/Game/ModularBarInterior/"
local asset = Core.asset

-- A line from a to b: where it hits something first (nil when it hits nothing), with the
-- actor and its mesh's name. `ignore`: actors it passes through. (Something the line starts
-- inside is passed through too: the map's old ground blocks the city's lower floors stand in.)
local function trace(player, a, b, ignore)
    local hit, got
    local skip = {}
    for i, x in ipairs(ignore or {}) do skip[i] = x end
    for _ = 1, 3 do
        hit = {}
        local ok, g = pcall(function()
            return Core.system():LineTraceSingle(player, a, b, 0, false, skip, 0, hit, true, {}, {}, 0)
        end)
        got = ok and g
        if not got then return nil end
        local inside, who = false, nil
        pcall(function() inside = hit.bStartPenetrating == true and hit.Distance <= 0.01 end)
        if not inside then break end
        pcall(function() who = hit.Component:Get():GetOwner() end)
        if not who then break end
        skip[#skip + 1] = who
        got = nil
    end
    if not got then return nil end
    local p = nil
    pcall(function() p = { X = hit.ImpactPoint.X, Y = hit.ImpactPoint.Y, Z = hit.ImpactPoint.Z } end)
    if not p then pcall(function() p = { X = hit.Location.X, Y = hit.Location.Y, Z = hit.Location.Z } end) end
    p = p or { X = b.X, Y = b.Y, Z = b.Z }
    pcall(function()
        local c = hit.Component:Get()
        p.mesh = c.StaticMesh:GetFName():ToString()
        p.actor = c:GetOwner()
    end)
    return p
end

-- Loose furniture of a den (chairs, sofas, small tables, cabinets...) that stands where a
-- player would stand at the table is put aside while the table stands; walls, counters,
-- desks and doors never are, nor anything at the keeper's own place.
KDen.LOOSE = { "chair", "sofa", "stool", "armchair", "cabinet", "tvstand", "table", "plant", "box", "crate", "bin", "bucket", "pouf", "bench", "lamp" }
KDen.FIXED = { "counter", "bar", "desk", "wall", "cube", "door", "window", "stair", "floor", "frame", "plane" }
local function loose(p, pl)
    if not p or not p.mesh or not p.actor then return false end
    local m = p.mesh:lower()
    for _, w in ipairs(KDen.FIXED) do if m:find(w, 1, true) then return false end end
    local any = false
    for _, w in ipairs(KDen.LOOSE) do if m:find(w, 1, true) then any = true end end
    if not any then return false end
    local far = true
    pcall(function()
        local l = p.actor:K2_GetActorLocation()
        far = (l.X - pl.x) ^ 2 + (l.Y - pl.y) ^ 2 > 110 * 110
    end)
    return far
end

local function round1(x) return math.floor(x * 10 + 0.5) / 10 end

-- Where a place at the table is.
local function spotOf(geo, side)
    local r = math.rad(geo.yw)
    local rx, ry = -math.sin(r), math.cos(r)
    local off = OFF[side] * KDen.TABLE.side
    return geo.cx + rx * off, geo.cy + ry * off
end
KDen.spotOf = spotOf

-- The table for a game started by a player standing at `spot`, looking at the keeper of
-- place `pl`: where it goes, how high its top is (on what stands there, or on its own legs),
-- which of the side places have room for a player (and for the table's end in front of them),
-- how far the table reaches to each side (to a closed side no further than for one player),
-- and which corners need a leg. The three places may move sideways together (the middle one
-- no more than KDen.SHIFTS allows) where that gives a side room.
KDen.SHIFTS = { 0, 20, -20, 40, -40, 60, -60 }
local function measureAt(player, pl, spot, groundZ)
    local T = KDen.TABLE
    local floor = pl.z - 90            -- (the keeper's place is 90 over the room's floor)
    local dx, dy = pl.x - spot.X, pl.y - spot.Y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 1 then return nil end
    dx, dy = dx / d, dy / d
    local rx, ry = -dy, dx
    -- (no nearer to the keeper than 55: he stands behind it)
    local reach = math.max(70, math.min(T.reach, d - 55 - T.deep / 2))
    local x, y = spot.X + dx * reach, spot.Y + dy * reach
    local function at(a, b) return x + dx * a * T.deep + rx * b, y + dy * a * T.deep + ry * b end
    local held = {}
    local function under(px, py)
        local p = trace(player, { X = px, Y = py, Z = floor + 135 }, { X = px, Y = py, Z = floor - 20 })
        if p and p.Z < floor + 130 then
            pcall(function() held[p.actor:GetAddress()] = true end)
            return p.Z
        end
        return floor
    end
    -- what stands under the middle of it decides the height (the highest of five points)
    local top = floor
    for _, o in ipairs({ { 0, 0 }, { -0.3, -25 }, { -0.3, 25 }, { 0.3, -25 }, { 0.3, 25 } }) do
        local z = under(at(o[1], o[2]))
        if z > top then top = z end
    end
    local onCounter = top > floor + T.counter
    local h = onCounter and (top + 2.5) or (floor + T.top)
    local keep = held          -- (what the felt lies on stays)
    -- the side places: open where a player standing there touches nothing and stands on the
    -- same floor, and the table's end in front of them touches nothing either (loose
    -- furniture in the way is put aside: the points where these lines meet it are kept)
    local open, half, count, why = {}, {}, 0, {}
    local aside = {}
    local function clear(a, b, list)
        local ignore = {}
        for _ = 1, 5 do
            local p = trace(player, a, b, ignore)
            if not p then return true end
            if not loose(p, pl) or keep[p.actor:GetAddress()] then return false, p end
            local dx2, dy2, dz2 = b.X - a.X, b.Y - a.Y, b.Z - a.Z
            local n = math.sqrt(dx2 * dx2 + dy2 * dy2 + dz2 * dz2)
            list[#list + 1] = { round1(p.X), round1(p.Y), round1(p.Z), round1(dx2 / n), round1(dy2 / n), round1(dz2 / n) }
            ignore[#ignore + 1] = p.actor
        end
        return false
    end
    for side = 1, SIDES do
        local off = OFF[side]
        if off == 0 then
            open[side] = 1
        else
            local sx, sy = spot.X + rx * off * T.side, spot.Y + ry * off * T.side
            local free, list = true, {}
            for _, up in ipairs({ -45, 0, 50 }) do
                local z = spot.Z + up
                if free then
                    local fine, p = clear({ X = spot.X, Y = spot.Y, Z = z }, { X = sx + rx * off * 34, Y = sy + ry * off * 34, Z = z }, list)
                    if not fine then free, why[side] = false, "body " .. up .. " " .. tostring(p and p.mesh) end
                end
            end
            if free then
                local fine, g = clear({ X = sx, Y = sy, Z = spot.Z }, { X = sx, Y = sy, Z = spot.Z - 200 }, list)
                if fine or not g or math.abs(g.Z - groundZ) > 25 then free, why[side] = false, "floor " .. tostring(g and math.floor(g.Z - groundZ)) end
            end
            -- (on a counter only above it: the counter itself goes on under the felt)
            for _, up in ipairs(onCounter and { 8, 30 } or { -12, 8 }) do
                for _, a in ipairs({ -0.4, 0.4 }) do
                    local ax, ay = at(a, 0)
                    local ex, ey = at(a, off * (T.wide / 2 + 4))
                    if free then
                        local fine, p = clear({ X = ax, Y = ay, Z = h + up }, { X = ex, Y = ey, Z = h + up }, list)
                        if not fine then free, why[side] = false, string.format("end %d %.1f %s", up, a, tostring(p and p.mesh)) end
                    end
                end
            end
            if free then for _, e in ipairs(list) do aside[#aside + 1] = e end end
            open[side] = free and 1 or 0
            half[side] = free and T.wide / 2 or T.narrow / 2
            if free then count = count + 1 end
        end
    end
    -- a leg at every corner with nothing under it up to the top
    local legs = {}
    for i, o in ipairs({ { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }) do
        local reachSide = o[2] > 0 and half[1] or half[3]
        local z = under(at(o[1] * 0.42, o[2] * (reachSide - 10)))
        legs[i] = (not onCounter or z < h - 20) and 1 or 0
    end
    return { x = round1(x), y = round1(y), h = round1(h), yw = round1(math.deg(math.atan(dy, dx))), fl = round1(floor), oc = onCounter and 1 or 0,
        lg = legs, cx = round1(spot.X), cy = round1(spot.Y), cz = round1(spot.Z), op = open, wr = half[1], wl = half[3], aw = aside }, count, why
end

local function measure(player, pl, spot)
    local ground = trace(player, { X = spot.X, Y = spot.Y, Z = spot.Z }, { X = spot.X, Y = spot.Y, Z = spot.Z - 200 })
    local groundZ = ground and ground.Z or (pl.z - 90)
    local dx, dy = pl.x - spot.X, pl.y - spot.Y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 1 then return nil end
    local rx, ry = -dy / d, dx / d
    local best, bestCount = nil, -1
    for _, shift in ipairs(KDen.SHIFTS) do
        local at = { X = spot.X + rx * shift, Y = spot.Y + ry * shift, Z = spot.Z }
        -- (the middle place itself must be free and on the same floor)
        local fits = shift == 0
        if not fits then
            fits = true
            for _, up in ipairs({ -45, 0, 50 }) do
                if fits and trace(player, { X = spot.X, Y = spot.Y, Z = spot.Z + up }, { X = at.X + rx * 34 * (shift > 0 and 1 or -1), Y = at.Y + ry * 34 * (shift > 0 and 1 or -1), Z = spot.Z + up }) then fits = false end
            end
            local g = fits and trace(player, { X = at.X, Y = at.Y, Z = spot.Z }, { X = at.X, Y = at.Y, Z = spot.Z - 200 })
            if not g or math.abs(g.Z - groundZ) > 25 then fits = false end
        end
        if fits then
            local geo, count, why = measureAt(player, pl, at, groundZ)
            if geo and count > bestCount then best, bestCount = geo, count end
            if KDen.debug then log("Kowloon cards: shift %d: R %s, L %s", shift, tostring(why and why[1] or "open"), tostring(why and why[3] or "open")) end
            if bestCount == 2 then break end
        end
    end
    return best
end
KDen.measure = measure

-- A table's state as it came over the network, checked.
local function cleanGeo(g)
    if type(g) ~= "table" then return nil end
    local out = {}
    for _, f in ipairs({ "x", "y", "h", "yw", "fl", "cx", "cy", "cz" }) do
        out[f] = tonumber(g[f])
        if not out[f] then return nil end
    end
    out.oc = tonumber(g.oc) == 1 and 1 or 0
    out.lg, out.op = {}, {}
    for i = 1, 4 do out.lg[i] = (type(g.lg) == "table" and tonumber(g.lg[i]) == 1) and 1 or 0 end
    for i = 1, SIDES do out.op[i] = (i == MIDDLE or (type(g.op) == "table" and tonumber(g.op[i]) == 1)) and 1 or 0 end
    local T = KDen.TABLE
    out.wr = math.max(20, math.min(T.wide / 2, tonumber(g.wr) or T.narrow / 2))
    out.wl = math.max(20, math.min(T.wide / 2, tonumber(g.wl) or T.narrow / 2))
    out.aw = {}
    for i = 1, math.min(16, type(g.aw) == "table" and #g.aw or 0) do
        local e = g.aw[i]
        if type(e) == "table" then
            local n = {}
            for j = 1, 6 do n[j] = tonumber(e[j]) or 0 end
            out.aw[#out.aw + 1] = n
        end
    end
    return out
end

local function geoKey(g) return string.format("%.0f %.0f %.0f %.0f %.0f %.0f", g.x, g.y, g.h, g.yw, g.wl, g.wr) end

-- The table's pieces, in this game.
local function build(geo)
    local player = World.player()
    if not player then return nil end
    local T = KDen.TABLE
    local world = player:GetWorld()
    local list = {}
    local r = math.rad(geo.yw)
    local dx, dy = math.cos(r), math.sin(r)
    local rx, ry = -dy, dx
    -- (the board's middle: shifted to the side that reaches further)
    local shift = (geo.wr - geo.wl) / 2
    local wide = geo.wr + geo.wl
    local x, y, h = geo.x + rx * shift, geo.y + ry * shift, geo.h
    local function spawn(class, px, py, pz, yaw)
        local a = world:SpawnActor(StaticFindObject(class), { X = px, Y = py, Z = pz }, { Pitch = 0, Yaw = yaw or 0, Roll = 0 })
        list[#list + 1] = a
        return a
    end
    local function dyed(parent, params)
        local base = asset(BAR .. "Materials/" .. parent .. "." .. parent:match("[^/]+$"))
        if not base then return nil end
        local m = Core.dynMaterial(player, base)
        for name, v in pairs(params) do
            if type(v) == "table" then m:SetVectorParameterValue(FName(name), v) else m:SetScalarParameterValue(FName(name), v) end
        end
        return m
    end
    local function col(cr, cg, cb) return { R = cr, G = cg, B = cb, A = 1 } end
    local felt = dyed("Fabric/MI_Velvet_Blue", { ["Color 1"] = col(0.012, 0.2, 0.06), ["Color 2"] = col(0.018, 0.27, 0.085),
        ["Specular"] = 0, ["Metallic"] = 0, ["Roughness Intensity"] = 6, ["Use Wear"] = 0, ["Use Dirt"] = 0 })
    local wood = dyed("Wood/MI_Wood_4", {})
    local function shape(kind, px, py, pz, sx, sy, sz, mat)
        local a = spawn("/Script/Engine.StaticMeshActor", px, py, pz, geo.yw)
        a:SetMobility(2)
        a.StaticMeshComponent:SetStaticMesh(asset("/Engine/BasicShapes/" .. kind .. "." .. kind))
        a:SetActorScale3D({ X = sx, Y = sy, Z = sz })
        if mat then a.StaticMeshComponent:SetMaterial(0, mat) end
        a:SetActorEnableCollision(false)
        return a
    end
    -- (a board with a wooden edge and the felt in it; the shapes are 100 wide)
    shape("Cube", x, y, h - 2, T.deep / 100, wide / 100, 0.04, wood)
    shape("Cube", x, y, h + 0.3, (T.deep - 8) / 100, (wide - 8) / 100, 0.012, felt)
    for i, o in ipairs({ { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }) do
        if geo.lg[i] == 1 then
            local ox, oy = o[1] * (T.deep / 2 - 6), o[2] * (wide / 2 - 6)
            local tall = h - 4 - geo.fl
            if tall > 4 then
                shape("Cube", x + dx * ox + rx * oy, y + dy * ox + ry * oy, geo.fl + tall / 2, 0.06, 0.06, tall / 100, wood)
            end
        end
    end
    -- the deck, at the keeper's right hand
    local plastic = dyed("Plastic/MI_Plastic_White", { ["Base Color"] = col(0.02, 0.06, 0.4), ["Noise Color"] = col(0.02, 0.06, 0.4), ["Color Intensity"] = 1, ["Dirt Intensity"] = 0 })
    shape("Cube", geo.x + dx * (T.deep / 2 - 16) - rx * 42, geo.y + dy * (T.deep / 2 - 16) - ry * 42, h + 1.8, 0.063, 0.088, 0.016, plastic)
    local lamp = spawn("/Script/Engine.PointLight", x, y, h + T.lamp)
    local c = lamp.LightComponent
    c:SetMobility(2)
    c:SetIntensity(1100)
    c:SetAttenuationRadius(400)
    c:SetLightColor({ R = 1, G = 0.8, B = 0.5, A = 1 }, true)
    c:SetCastShadows(false)
    return list
end

-- The loose furniture where the table's places are: each game finds it again by the points
-- where the measuring lines met it, and puts it out of sight and out of the way; it comes
-- back when the table goes (when the room is still there: the addon may have taken it away
-- and made it anew, then it is only forgotten).
local function asideAll(s)
    local player = World.player()
    local pl = KShop.place(s.k)
    local geo = s.v and s.v.geo
    if not player or not pl or not geo or not geo.aw then return end
    s.aside = s.aside or { done = {}, hidden = {} }
    local ignore = {}
    for _, h in ipairs(s.aside.hidden) do ignore[#ignore + 1] = h.a end
    for i, e in ipairs(geo.aw) do
        if not s.aside.done[i] then
            local p = trace(player, { X = e[1] - e[4] * 8, Y = e[2] - e[5] * 8, Z = e[3] - e[6] * 8 }, { X = e[1] + e[4] * 8, Y = e[2] + e[5] * 8, Z = e[3] + e[6] * 8 }, ignore)
            if p and loose(p, pl) then
                local a = p.actor
                local ok = pcall(function()
                    local name = a:GetFName():ToString()
                    a:SetActorHiddenInGame(true)
                    a:SetActorEnableCollision(false)
                    s.aside.hidden[#s.aside.hidden + 1] = { a = a, name = name }
                    ignore[#ignore + 1] = a
                end)
                if ok then
                    s.aside.done[i] = true
                    log("Kowloon cards: %s put aside for the table at place %d", p.mesh, s.k)
                end
            end
        end
    end
end

local function asideBack(s)
    local list = s.aside and s.aside.hidden or {}
    s.aside = nil
    if World.gone or #list == 0 then return end
    local player = World.player()
    local near, ours = false, false
    pcall(function()
        local l = player:K2_GetActorLocation()
        near = math.abs(l.X - s.v.geo.x) < 2500 and math.abs(l.Y - s.v.geo.y) < 2500
        ours = player:GetAddress() == s.owner
    end)
    if not (near and ours) then return end
    for _, h in ipairs(list) do
        pcall(function()
            if not h.a:IsValid() or h.a:GetFName():ToString() ~= h.name then return end
            h.a:SetActorHiddenInGame(false)
            h.a:SetActorEnableCollision(true)
        end)
    end
end

-- (pieces made for another player's world, one that is gone, are only forgotten)
local function unbuild(s)
    asideBack(s)
    local player = World.player()
    local ours = false
    pcall(function() ours = player ~= nil and player:GetAddress() == s.owner end)
    if ours and not World.gone then
        for _, a in ipairs(s.actors or {}) do pcall(function() if valid(a) then a:K2_DestroyActor() end end) end
    end
    s.actors, s.geoKey, s.owner = nil, nil, nil
end

-- The keeper of a table's place turns to the table while it stands, and back after.
local function keeperOf(s)
    local now = os.clock()
    if now - (s.keeperSeen or 0) > 0.5 then
        s.keeperSeen = now
        local n = nil
        pcall(function() n = KShop.keeperOf(s.k) end)
        local at = nil
        pcall(function() if n then at = n:GetAddress() end end)
        if at ~= s.keeperAt then
            s.keeper, s.keeperAt, s.keeperYaw = n, at, nil
            pcall(function() if n then s.keeperYaw = n:K2_GetActorRotation().Yaw end end)
        end
    end
    return s.keeper
end

local function turnKeeper(s, yaw, step)
    pcall(function()
        local cur = s.keeper:K2_GetActorRotation().Yaw
        local off = (yaw - cur + 180) % 360 - 180
        if math.abs(off) < 1 then return end
        if step then off = math.max(-step, math.min(step, off)) end
        s.keeper:K2_SetActorRotation({ Pitch = 0, Yaw = cur + off, Roll = 0 }, false)
    end)
end

local function forgetTable(s)
    if s.keeper and s.keeperYaw and not World.gone then
        -- (looked up once more: an actor the addon has taken away is never touched)
        s.keeperSeen = nil
        if keeperOf(s) and s.keeperYaw then turnKeeper(s, s.keeperYaw, nil) end
    end
    unbuild(s)
end

---------------------------------------------------------------- the host: the tables

local function sideOf(tbl, id)
    for side = 1, SIDES do if tbl.seat[side] == id then return side end end
    return nil
end

local function players(tbl)
    local n = 0
    for side = 1, SIDES do if tbl.seat[side] ~= "" then n = n + 1 end end
    return n
end

local function purseKeyOf(k) return k .. ":" .. today() end
local function purseOf(k, bb)
    local key = purseKeyOf(k)
    if purses[key] == nil then purses[key] = KDen.PURSE_BB * bb end
    return purses[key]
end

-- The hold'em table as the screens show it (the shape of coop/poker.lua's public state).
local function pkView(tbl)
    local t = tbl.t
    local v = { n = t.hand, ph = t.phase, bt = t.button, u = t.turn or 0, bd = t.board, pt = t:pot(), cu = t.current, sb = t.sb, bb = t.bb, s = {} }
    if t.phase == "showdown" then v.pt = 0 end
    local showing = t.open or (t.phase == "showdown" and t.result and t.result.showdown)
    for i, s in ipairs(t.seats) do
        local e = { i = s.id or "", k = s.stack, b = s.bet or 0, f = s.folded and 1 or 0, a = s.allin and 1 or 0, h = s.inHand and 1 or 0, l = s.last }
        if showing and s.inHand and not s.folded and s.cards then e.c = { s.cards[1], s.cards[2] } end
        if t.phase == "showdown" then e.w, e.nm = s.won, s.name end
        v.s[i] = e
    end
    if t.turn then
        local legal = t:legal(t.turn)
        v.lg = { c = legal.call, k = legal.check and 1 or 0, r = legal.raise and 1 or 0, lo = legal.minTo, hi = legal.maxTo }
    end
    if t.result and t.phase == "showdown" then v.sd = t.result.showdown and 1 or 0 end
    return v
end

local function stateOf(tbl)
    local v = { k = tbl.k, g = tbl.kind, nm = tbl.name, geo = tbl.geo, st = { tbl.seat[1], tbl.seat[2], tbl.seat[3] } }
    if tbl.kind == "blackjack" then
        local r = tbl.round
        local into = {}
        for id in pairs(r.into) do into[#into + 1] = id end
        local hands = {}
        for side = 1, SIDES do hands[side] = (tbl.seat[side] ~= "" and tbl.hands[tbl.seat[side]]) or false end
        v.bj = { r = r.n, ph = r.phase, d = r.dealer, i = into, u = r.turn or "", h = hands,
            c = tbl.startAt and math.max(0, math.ceil(tbl.startAt - os.clock())) or -1 }
    else
        v.pk = pkView(tbl)
    end
    return v
end

local function publish(tbl)
    local v = stateOf(tbl)
    tbl.sentAt = os.clock()
    if World.shared() then
        for _, id in ipairs(World.targets()) do Net.send("kdt", v, id) end
    end
    onState(v)
end

-- The table goes (nobody is at it any more).
local function drop(tbl)
    if H[tbl.k] == tbl then H[tbl.k] = nil end
    local v = { k = tbl.k, gone = 1 }
    if World.shared() then
        for _, id in ipairs(World.targets()) do Net.send("kdt", v, id) end
    end
    log("Kowloon cards: the table at place %d goes", tbl.k)
    onState(v)
end

local reply
local function answer(id, data)
    if id == me() then
        reply(data)
    elseif World.shared() then
        Net.send("kdr", data, id)
    end
end

---------------------------------------------------------------- the host: blackjack

local function everybodyBet(tbl)
    local n = 0
    for side = 1, SIDES do
        local id = tbl.seat[side]
        if id ~= "" then
            n = n + 1
            if not tbl.bets[id] then return false end
        end
    end
    return n > 0
end

-- Gives the turn to the next player who has not finished. False when nobody is left.
local function passTurn(tbl)
    for _, id in ipairs(tbl.order or {}) do
        if not tbl.done[id] then
            tbl.round.turn = id
            tbl.turnUntil = os.clock() + KDen.TURN_SECONDS
            return true
        end
    end
    tbl.round.turn = nil
    return false
end

local reveal
local function startRound(tbl)
    tbl.startAt = nil
    local r = tbl.round
    r.n = r.n + 1
    r.phase = "play"
    r.dealer = { draw(), draw() }
    r.into = tbl.bets
    tbl.bets, tbl.done, tbl.alive = {}, {}, false
    -- (the players act one after the other, the right place first)
    tbl.order = {}
    for side = 1, SIDES do
        local id = tbl.seat[side]
        if id ~= "" and r.into[id] then tbl.order[#tbl.order + 1] = id end
    end
    passTurn(tbl)
    publish(tbl)
    if natural(r.dealer) then reveal(tbl) end      -- the keeper has blackjack: the round is over
end

-- The keeper turns his hidden card and draws to 17 (not when every hand is bust); a moment
-- later the next round can be bet on.
reveal = function(tbl)
    local r = tbl.round
    if r.phase ~= "play" then return end
    r.phase, r.turn = "dealer", nil
    while tbl.alive and total(r.dealer) < 17 do r.dealer[#r.dealer + 1] = draw() end
    publish(tbl)
    local n = r.n
    Core.after(1.2 + #r.dealer * 0.7, function()
        if not live() or H[tbl.k] ~= tbl or r.n ~= n or r.phase ~= "dealer" then return end
        r.phase, r.into = "bet", {}
        if everybodyBet(tbl) then return startRound(tbl) end
        if next(tbl.bets) then tbl.startAt = os.clock() + KDen.BET_SECONDS end
        publish(tbl)
    end)
end

local function hostBet(tbl, id)
    tbl.bets[id] = true
    if tbl.round.phase ~= "bet" then return publish(tbl) end
    if everybodyBet(tbl) then return startRound(tbl) end
    tbl.startAt = tbl.startAt or (os.clock() + KDen.BET_SECONDS)
    publish(tbl)
end

local function hostDone(tbl, id, alive)
    local r = tbl.round
    if r.phase ~= "play" or not r.into[id] or tbl.done[id] then return end
    tbl.done[id] = true
    if alive then tbl.alive = true end
    if r.turn == id or r.turn == nil or tbl.done[r.turn] then
        if not passTurn(tbl) then return reveal(tbl) end
    end
    publish(tbl)
end

local function hostGone(tbl, id)
    tbl.bets[id] = nil
    if tbl.round.phase == "play" and tbl.round.into[id] then hostDone(tbl, id, false) end
end

-- A player's hands as the others see them, checked: { s (state), b (staked), h = { { codes } },
-- a (the hand played), l (the last move), w (won or lost when settled) }.
local function cleanHand(v)
    if type(v) ~= "table" then return false end
    local out = { s = tostring(v.s or ""):sub(1, 10), b = math.floor(tonumber(v.b) or 0), a = math.floor(tonumber(v.a) or 1), h = {} }
    if type(v.l) == "string" then out.l = v.l:sub(1, 12) end
    if tonumber(v.w) then out.w = math.floor(tonumber(v.w)) end
    if type(v.h) == "table" then
        for i = 1, math.min(4, #v.h) do
            local hand = {}
            if type(v.h[i]) == "table" then
                for j = 1, math.min(11, #v.h[i]) do hand[j] = math.floor(tonumber(v.h[i][j]) or 0) end
            end
            out.h[i] = hand
        end
    end
    return out
end

---------------------------------------------------------------- the host: hold'em

-- The keeper puts as much on the table as the player with the most chips has (no more than he
-- has left today). Between two hands. True when it changed.
local function matchHouse(tbl)
    local t = tbl.t
    if t.phase ~= "idle" then return false end
    local top = 0
    for i, s in ipairs(t.seats) do
        if i ~= HOUSE and s.id ~= nil and not s.leaving then top = math.max(top, s.stack) end
    end
    if top == 0 then return false end
    local want = math.min(purseOf(tbl.k, t.bb), top)
    if t.seats[HOUSE].stack == want then return false end
    t.seats[HOUSE].stack = want
    return true
end

-- What the last hand made or cost the keeper.
local function bookHand(tbl)
    local t, ctl = tbl.t, tbl.ctl
    if not ctl.houseBefore then return end
    local change = t.seats[HOUSE].stack - ctl.houseBefore
    ctl.houseBefore = nil
    local key = purseKeyOf(tbl.k)
    purses[key] = math.max(0, purseOf(tbl.k, t.bb) + change)
    KDen.stats.hands = KDen.stats.hands + 1
    if change < 0 then KDen.stats.won = KDen.stats.won - change else KDen.stats.lost = KDen.stats.lost + change end
    log("Kowloon cards: hold'em at place %d: hand %d, the keeper %s $%d (has $%d left today)", tbl.k, t.hand, change >= 0 and "won" or "lost",
        math.abs(change), purses[key])
end

-- The cards of a new hand: each player is told their own.
local function tellCards(tbl)
    local t = tbl.t
    for i, s in ipairs(t.seats) do
        if i ~= HOUSE and s.inHand and s.cards and s.id then
            local data = { k = tbl.k, n = t.hand, c = { s.cards[1], s.cards[2] } }
            if s.id == me() then
                if game and game.k == tbl.k and game.P then game.P.mine = data end
            elseif World.shared() and World.inWorld[s.id] then
                Net.send("kdh", data, s.id)
            end
        end
    end
end

local function hostSit(tbl, id, amount)
    amount = math.floor(tonumber(amount) or 0)
    local side = sideOf(tbl, id)
    local ok = side ~= nil and amount > 0 and amount <= 1000000 and purseOf(tbl.k, tbl.t.bb) > 0
    if ok then ok = tbl.t:sit(HSEAT[side], id, amount) end
    if not ok then return answer(id, { k = tbl.k, r = "seat", v = amount }) end
    log("Kowloon cards: hold'em at place %d: %s buys $%d in chips", tbl.k, tostring(Net.name(id)), amount)
    publish(tbl)
end

local function hostAdd(tbl, id, amount)
    amount = math.floor(tonumber(amount) or 0)
    local side = sideOf(tbl, id)
    local s = side and tbl.t.seats[HSEAT[side]]
    local ok = s ~= nil and s.id == id and amount > 0 and amount <= 1000000 and s.stack == 0 and (not s.inHand or tbl.t.phase == "idle")
    if ok then ok = tbl.t:add(HSEAT[side], amount) end
    if not ok then return answer(id, { k = tbl.k, r = "add", v = amount }) end
    publish(tbl)
end

local function hostAct(tbl, id, kind, amount)
    local side = sideOf(tbl, id)
    if not side or tbl.t.turn ~= HSEAT[side] then return end
    if kind ~= "fold" and kind ~= "check" and kind ~= "call" and kind ~= "raise" then return end
    if tbl.t:act(HSEAT[side], kind, tonumber(amount)) then
        tbl.ctl.serial = tbl.ctl.serial + 1
        publish(tbl)
    end
end

-- The keeper has lost what he had for the day: every player gets up with their chips.
local function keeperOut(tbl)
    log("Kowloon cards: hold'em at place %d: the keeper has nothing left today", tbl.k)
    for side = 1, SIDES do
        local id = tbl.seat[side]
        if id ~= "" then
            local chips = tbl.t:leave(HSEAT[side])
            tbl.seat[side] = ""
            answer(id, { k = tbl.k, r = "out", v = chips })
        end
    end
    drop(tbl)
end

-- The table's clock: dealing, the next cards, the keeper's moves, a player's time.
local function holdemClock(tbl, now)
    local t, ctl = tbl.t, tbl.ctl
    if t.phase == "idle" then
        if purseOf(tbl.k, t.bb) <= 0 then return keeperOut(tbl) end
        if matchHouse(tbl) then return publish(tbl) end
        local ready, people = t:ready(), 0
        for _, i in ipairs(ready) do if i ~= HOUSE then people = people + 1 end end
        if people >= 1 and #ready >= 2 then
            ctl.startAt = ctl.startAt or (now + (t.hand == 0 and 1.5 or 3))
            if now >= ctl.startAt then
                ctl.startAt = nil
                ctl.houseBefore = t.seats[HOUSE].stack
                if t:start() then
                    ctl.serial = ctl.serial + 1
                    tellCards(tbl)
                    publish(tbl)
                end
            end
        else
            ctl.startAt = nil
        end
    elseif t.phase == "showdown" then
        ctl.clearAt = ctl.clearAt or (now + (t.result and t.result.showdown and 7 or 3.5))
        if now >= ctl.clearAt then
            ctl.clearAt = nil
            bookHand(tbl)
            t:clear()
            publish(tbl)
        end
    elseif t.pending then
        ctl.stepAt = ctl.stepAt or (now + (t.open and 2.2 or 1.0))
        if now >= ctl.stepAt then
            ctl.stepAt = nil
            t:proceed()
            ctl.serial = ctl.serial + 1
            publish(tbl)
        end
    elseif t.turn then
        local mark = t.hand * 1000000 + ctl.serial
        if ctl.turnMark ~= mark then
            ctl.turnMark = mark
            ctl.thinkAt = now + 1.3 + math.random() * 2.2
            ctl.turnUntil = now + KDen.TURN_SECONDS
        end
        if t.turn == HOUSE then
            if now >= ctl.thinkAt then
                local kind, amount = Holdem.decide(t, HOUSE)
                if not (kind and t:act(HOUSE, kind, amount)) then
                    local legal = t:legal(HOUSE)
                    t:act(HOUSE, (legal and legal.check) and "check" or "fold")
                end
                ctl.serial = ctl.serial + 1
                publish(tbl)
            end
        elseif players(tbl) >= 2 and now > ctl.turnUntil then
            -- took too long: a check where that is free, otherwise the hand is given up
            local legal = t:legal(t.turn)
            t:act(t.turn, (legal and legal.check) and "check" or "fold")
            ctl.serial = ctl.serial + 1
            publish(tbl)
        end
    end
end

---------------------------------------------------------------- the host: who stands where

local function newTable(k, kind, geo, name, offer)
    local tbl = { k = k, kind = kind, geo = geo, name = name, offer = offer, seat = { "", "", "" } }
    if kind == "blackjack" then
        tbl.round = { n = 0, phase = "bet", dealer = {}, into = {} }
        tbl.bets, tbl.done, tbl.alive, tbl.hands = {}, {}, false, {}
    else
        local t = Holdem.new({ seats = 4, sb = offer.blinds[1], bb = offer.blinds[2], random = math.random })
        t:sit(HOUSE, "K", 0)
        tbl.t, tbl.ctl = t, { serial = 0 }
    end
    H[k] = tbl
    return tbl
end

local hostLeave

-- "Deal": a new table for the place (the player takes the middle), or the free side of the
-- one standing there nearer to where the player is.
local function hostOpen(id, data)
    local k = math.floor(tonumber(data.k) or -1)
    local kind = data.g
    local pl = KShop.place(k)
    if not pl or (kind ~= "blackjack" and kind ~= "holdem") or KShop.tradeOf(pl) ~= kind then
        return answer(id, { k = k, r = "no" })
    end
    for other, t in pairs(H) do
        if other ~= k and sideOf(t, id) then hostLeave(id, other) end
    end
    local tbl = H[k]
    local offer = KShop.offerOf(pl, today())
    if kind == "holdem" and purseOf(k, offer.blinds[2]) <= 0 then
        return answer(id, { k = k, r = "no", why = "purse" })
    end
    if not tbl then
        local geo = cleanGeo(data.geo)
        if not geo then return answer(id, { k = k, r = "no", why = "gone" }) end
        tbl = newTable(k, kind, geo, tostring(data.nm or "DEALER"):sub(1, 24), offer)
        tbl.seat[MIDDLE] = id
        log("Kowloon cards: %s at place %d, started by %s (sides open: %d %d)", kind, k, tostring(Net.name(id)), geo.op[1], geo.op[3])
    elseif not sideOf(tbl, id) then
        local at = type(data.at) == "table" and data.at or {}
        local ax, ay = tonumber(at.x), tonumber(at.y)
        local best, bestD = nil, nil
        for side = 1, SIDES do
            if tbl.seat[side] == "" and tbl.geo.op[side] == 1 then
                local sx, sy = spotOf(tbl.geo, side)
                local d = (ax and ay) and ((sx - ax) ^ 2 + (sy - ay) ^ 2) or side
                if not bestD or d < bestD then best, bestD = side, d end
            end
        end
        if not best then return answer(id, { k = k, r = "no", why = "full" }) end
        tbl.seat[best] = id
        log("Kowloon cards: %s at place %d: %s takes place %d", kind, k, tostring(Net.name(id)), best)
    end
    publish(tbl)
end

hostLeave = function(id, k)
    local tbl = H[k]
    local side = tbl and sideOf(tbl, id)
    if not side then
        if tbl == nil or tbl.kind == "holdem" then answer(id, { k = k, r = "left", v = 0 }) end
        return
    end
    tbl.seat[side] = ""
    if tbl.kind == "blackjack" then
        tbl.hands[id] = nil
        hostGone(tbl, id)
    else
        local chips = tbl.t:leave(HSEAT[side])
        tbl.ctl.serial = tbl.ctl.serial + 1
        answer(id, { k = k, r = "left", v = chips })
        log("Kowloon cards: hold'em at place %d: %s gets up with $%d", k, tostring(Net.name(id)), chips)
    end
    if H[k] ~= tbl then return end
    if players(tbl) == 0 then
        if tbl.kind == "holdem" and tbl.t.phase == "showdown" then bookHand(tbl) end
        drop(tbl)
    else
        publish(tbl)
    end
end

local function hostAction(id, data)
    if type(data) ~= "table" then return end
    local a = data.a
    if a == "open" then return hostOpen(id, data) end
    local k = math.floor(tonumber(data.k) or -1)
    if a == "leave" then return hostLeave(id, k) end
    local tbl = H[k]
    if not tbl or not sideOf(tbl, id) then return end
    if tbl.kind == "blackjack" then
        if a == "bet" then hostBet(tbl, id)
        elseif a == "done" then hostDone(tbl, id, data.alive == true or data.alive == 1)
        elseif a == "hand" then
            tbl.hands[id] = cleanHand(data.v)
            publish(tbl)
        end
    else
        if a == "sit" then hostSit(tbl, id, data.v)
        elseif a == "add" then hostAdd(tbl, id, data.v)
        else hostAct(tbl, id, a, data.v) end
    end
end

toHost = function(data)
    if authority() then
        hostAction(me(), data)
    else
        Net.send("kda", data, World.host or Net.S.owner)
    end
end

Net.on("kda", function(sender, data)
    if not live() or World.role ~= "host" or not World.inWorld[sender] then return end
    local ok, e = pcall(hostAction, sender, data)
    if not ok then log("Kowloon cards: a move from %s: %s", tostring(Net.name(sender)), tostring(e)) end
end)

-- The host's clock for every table.
Core.every(0.25, function()
    if not live() or not authority() or not World.player() then return end
    local now = os.clock()
    for k, tbl in pairs(H) do
        local ok, e = pcall(function()
            -- players who are gone (left the world, or our own game no longer at the table)
            local changed = false
            for side = 1, SIDES do
                local id = tbl.seat[side]
                if id ~= "" then
                    local gone
                    if id == me() then
                        gone = not (game and game.k == k) and not (pending and pending.k == k)
                    else
                        gone = not World.inWorld[id]
                    end
                    if gone then
                        tbl.seat[side] = ""
                        changed = true
                        if tbl.kind == "holdem" then
                            local chips = tbl.t:leave(HSEAT[side])
                            tbl.ctl.serial = tbl.ctl.serial + 1
                            if chips > 0 then
                                if id == me() then pay(chips) else owed[id] = (owed[id] or 0) + chips end
                            end
                        else
                            tbl.hands[id] = nil
                            hostGone(tbl, id)
                        end
                        log("Kowloon cards: place %d: %s is gone from the table", k, tostring(Net.name(id)))
                    end
                end
            end
            if H[k] ~= tbl then return end
            if players(tbl) == 0 then
                if tbl.kind == "holdem" and tbl.t.phase == "showdown" then bookHand(tbl) end
                return drop(tbl)
            end
            if changed then publish(tbl) end
            if tbl.kind == "blackjack" then
                local r = tbl.round
                if r.phase == "bet" and tbl.startAt then
                    if not next(tbl.bets) then
                        tbl.startAt = nil
                        publish(tbl)
                    elseif now >= tbl.startAt or everybodyBet(tbl) then
                        startRound(tbl)
                    elseif math.ceil(tbl.startAt - now) ~= tbl.shownLeft then
                        tbl.shownLeft = math.ceil(tbl.startAt - now)
                        publish(tbl)        -- (the countdown)
                    end
                elseif r.phase == "play" and r.turn and players(tbl) >= 2 and now > (tbl.turnUntil or now) then
                    hostDone(tbl, r.turn, true)         -- took too long: the hand stands as it is
                end
            else
                holdemClock(tbl, now)
            end
            -- now and then again, for players who came in later
            if H[k] == tbl and World.shared() and now - (tbl.sentAt or 0) > 4 then publish(tbl) end
        end)
        if not ok then log("Kowloon cards: the table at place %d: %s", k, tostring(e)) end
    end
end)

World.listen("peer", function(id)
    if not live() or World.role ~= "host" then return end
    for _, tbl in pairs(H) do pcall(function() Net.send("kdt", stateOf(tbl), id) end) end
    if owed[id] then
        Core.after(10, function()
            if not live() or World.role ~= "host" or not World.inWorld[id] or not owed[id] then return end
            local chips = owed[id]
            owed[id] = nil
            Net.send("kdr", { k = 0, r = "owed", v = chips }, id)
            log("Kowloon cards: $%d in chips back to %s", chips, tostring(Net.name(id)))
        end)
    end
end)

---------------------------------------------------------------- blackjack at our place

local B = nil            -- { state, bet, base, round, hands, active, shown, note, good, last, lastGood, wasSplit, final, did, net }
local round = { n = 0, phase = "bet", dealer = {}, into = {} }     -- the table's round, as last heard
local MAX_HANDS = 4
local sentHand = nil

local function staked()
    local sum = 0
    for _, hand in ipairs(B.hands or {}) do sum = sum + hand.bet end
    if sum == 0 and B.state == "ready" then sum = B.bet or 0 end
    return sum
end

-- Our hands as the others see them (sent when they change).
local function tellHand()
    if not B or not game then return end
    local v = { s = B.state, b = (B.state ~= "bet") and staked() or 0, a = B.active or 1, h = {}, l = B.did, w = B.net }
    for h, hand in ipairs(B.hands or {}) do
        v.h[h] = {}
        for i, c in ipairs(hand.cards) do v.h[h][i] = c end
    end
    local parts = { v.s, v.b, v.a, tostring(v.l), tostring(v.w) }
    for _, hand in ipairs(v.h) do parts[#parts + 1] = table.concat(hand, ".") end
    local key = table.concat(parts, "|")
    if key == sentHand then return end
    sentHand = key
    toHost({ a = "hand", k = game.k, v = v })
end

local function clearHand()
    B.last, B.lastGood = B.note, B.good
    B.state, B.hands, B.final, B.did, B.net = "bet", nil, nil, nil, nil
end

local function finish(note, paid, good)
    pay(paid)
    B.state, B.note, B.good = "done", note, good
    render()
    local mine, n = B, B.round
    Core.after(5, function()
        if B ~= mine or not live() or B.state ~= "done" or B.round ~= n then return end
        clearHand()
        render()
    end)
end

-- Every hand of ours against the keeper's cards.
local function settleNow(dealer)
    local house, houseNatural = total(dealer), natural(dealer)
    local paid, notes = 0, {}
    for h, hand in ipairs(B.hands) do
        local mine = total(hand.cards)
        local mineNatural = #B.hands == 1 and not B.wasSplit and natural(hand.cards)
        local name = #B.hands > 1 and ("HAND " .. h .. ":  ") or ""
        if mine > 21 then
            notes[#notes + 1] = name .. string.format("BUST, YOU LOSE $%d", hand.bet)
        elseif mineNatural and not houseNatural then
            local win = math.floor(hand.bet * 1.5)
            paid = paid + hand.bet + win
            notes[#notes + 1] = string.format("BLACKJACK!  YOU WIN $%d", win)
        elseif houseNatural and not mineNatural then
            notes[#notes + 1] = name .. string.format("DEALER HAS BLACKJACK, YOU LOSE $%d", hand.bet)
        elseif house > 21 or mine > house then
            paid = paid + hand.bet * 2
            notes[#notes + 1] = name .. (house > 21 and "DEALER BUSTS, " or "") .. string.format("YOU WIN $%d", hand.bet)
        elseif mine == house then
            paid = paid + hand.bet
            notes[#notes + 1] = name .. "PUSH"
        else
            notes[#notes + 1] = name .. string.format("DEALER WINS, YOU LOSE $%d", hand.bet)
        end
    end
    local net = paid - staked()
    local good = nil
    if net > 0 then good = true elseif net < 0 then good = false end
    KDen.stats.hands = KDen.stats.hands + 1
    if net > 0 then KDen.stats.won = KDen.stats.won + net else KDen.stats.lost = KDen.stats.lost - net end
    log("Kowloon cards: blackjack at place %d: staked $%d, paid $%d (%s against %s)", game and game.k or 0, staked(), paid,
        table.concat(notes, "; "), table.concat(dealer, " "))
    B.final, B.net = dealer, net
    finish(table.concat(notes, "      "), paid, good)
end

-- The keeper's cards are turned one at a time, then our hands are settled.
local function showdown()
    B.state, B.shown = "showdown", 1
    local mine, n = B, round.n
    local final = {}
    for i, c in ipairs(round.dealer) do final[i] = c end
    local function step()
        if B ~= mine or not live() or B.state ~= "showdown" then return end
        if B.shown < #final then
            B.shown = B.shown + 1
            render()
            Core.after(0.7, step)
        else
            settleNow(final)
        end
    end
    render()
    Core.after(0.8, step)
end

local function handsDone()
    B.state = "waiting"
    local alive = false
    for _, hand in ipairs(B.hands) do if total(hand.cards) <= 21 then alive = true end end
    render()
    toHost({ a = "done", k = game.k, alive = alive })
end

-- On to the next hand (after a split), or we are finished and wait for the keeper.
local function advance()
    B.active = B.active + 1
    local hand = B.hands[B.active]
    if not hand then
        B.active = #B.hands
        return handsDone()
    end
    if total(hand.cards) >= 21 then return advance() end
    render()
end

local function placeBet(bet)
    if not B or not game or (B.state ~= "bet" and B.state ~= "done") then return end
    if not take(bet) then
        Hud.toast(string.format("You need $%d in cash for this bet", bet), 3)
        B.state = "bet"
        render()
        return
    end
    B.state, B.bet, B.base, B.note, B.hands, B.final, B.last, B.did, B.net = "ready", bet, bet, nil, nil, nil, nil, nil, nil
    render()
    toHost({ a = "bet", k = game.k })
end

local function dealMine()
    B.round, B.state, B.active, B.wasSplit, B.did = round.n, "play", 1, false, nil
    B.hands = { { cards = { draw(), draw() }, bet = B.bet } }
    if natural(B.hands[1].cards) then
        B.did = "BLACKJACK"
        handsDone()
    else
        render()
    end
end

local function myTurn() return round.phase == "play" and round.turn == me() end

local function hit()
    if not B or B.state ~= "play" or not myTurn() then return end
    local hand = B.hands[B.active]
    hand.cards[#hand.cards + 1] = draw()
    B.did = total(hand.cards) > 21 and "BUST" or "HIT"
    if total(hand.cards) >= 21 then advance() else render() end
end

local function stand()
    if B and B.state == "play" and myTurn() then
        B.did = "STAND"
        advance()
    end
end

local function double()
    if not B or B.state ~= "play" or not myTurn() then return end
    local hand = B.hands[B.active]
    if #hand.cards ~= 2 then return end
    if not take(hand.bet) then
        Hud.toast("Not enough cash to double", 3)
        return
    end
    hand.bet = hand.bet * 2
    hand.cards[#hand.cards + 1] = draw()
    B.did = total(hand.cards) > 21 and "BUST" or "DOUBLE"
    advance()
end

local function canSplit()
    if not B or B.state ~= "play" or not B.hands or #B.hands >= MAX_HANDS then return false end
    local c = B.hands[B.active].cards
    return #c == 2 and math.min(c[1] // 10, 10) == math.min(c[2] // 10, 10)
end

local function split()
    if not canSplit() or not myTurn() then return end
    local hand = B.hands[B.active]
    if not take(hand.bet) then
        Hud.toast("Not enough cash to split", 3)
        return
    end
    B.hands[B.active] = { cards = { hand.cards[1], draw() }, bet = hand.bet }
    table.insert(B.hands, B.active + 1, { cards = { hand.cards[2], draw() }, bet = hand.bet })
    B.wasSplit, B.did = true, "SPLIT"
    B.active = B.active - 1
    advance()
end

-- News of the round (from the host's game, or our own when we are the host).
local function onRound(bj)
    if type(bj) ~= "table" then return end
    local into = {}
    for _, id in ipairs(type(bj.i) == "table" and bj.i or {}) do into[id] = true end
    local dealer = {}
    for i, c in ipairs(type(bj.d) == "table" and bj.d or {}) do dealer[i] = math.floor(tonumber(c) or 0) end
    local left = tonumber(bj.c) or -1
    round = { n = tonumber(bj.r) or 0, phase = tostring(bj.ph), dealer = dealer, into = into,
        turn = (bj.u ~= nil and bj.u ~= "") and bj.u or nil, left = left >= 0 and left or nil }
    if not B then return end
    if round.phase == "play" and round.into[me()] and B.state == "ready" then
        dealMine()
    elseif round.phase == "dealer" and B.round == round.n and (B.state == "play" or B.state == "waiting") then
        showdown()
    elseif round.phase == "play" and B.state == "done" and B.round ~= round.n then
        clearHand()
        render()
    else
        render()
    end
end

-- The others at the table, in the top left corner: name (green while it is their turn), their
-- last move or how their hand ended, their bet under it, their cards and total beside it.
local function renderOthers()
    local s = seen[game.k]
    local v = s and s.v
    if not v or type(v.bj) ~= "table" then return end
    local y = 62
    for side = 1, SIDES do
        local id = v.st[side]
        if id and id ~= "" and id ~= me() then
            local hv = type(v.bj.h) == "table" and v.bj.h[side] or nil
            if type(hv) ~= "table" then hv = { b = 0, h = {} } end
            local color = (round.phase == "play" and round.turn == id) and Screen.GREEN or Screen.WHITE
            local did, didColor = hv.l, AMBER
            if hv.s == "done" and hv.w then
                if hv.w > 0 then did, didColor = string.format("WINS $%d", hv.w), Screen.GREEN
                elseif hv.w < 0 then did, didColor = string.format("LOSES $%d", -hv.w), Screen.RED
                else did, didColor = "PUSH", Screen.WHITE end
            end
            nameRow(y, nameOf(id), color, did, didColor, (hv.b or 0) > 0 and string.format("$%d", hv.b) or nil)
            local x = 300
            for _, codes in ipairs(hv.h or {}) do
                if #codes > 0 then
                    for _, c in ipairs(codes) do
                        put(card(c, 46), 0.03, 0, x, y, 0)
                        x = x + 52
                    end
                    put(scr.text(tostring(total(codes)), "button", 22, color), 0.03, 0, x + 8, y, 0)
                    x = x + 76
                end
            end
            y = y + 96
        end
    end
end

-- The club card room's screen, with the keeper as the dealer.
local function renderBlackjack()
    clearScreen()
    local money = cash()
    put(scr.text(string.format("CASH  $%d", money), "button", 18), 0.86, 0.47)
    if B.state ~= "bet" then put(scr.text(string.format("BET  $%d", staked()), "price", 24, Screen.GREEN), 0.86, 0.52) end
    renderOthers()
    -- the keeper's cards: the round's, or the ones our last hand was settled against
    local dealer, hide, upTo = nil, false, nil
    if B.state == "done" and B.final then
        dealer = B.final
    elseif B.hands and B.round == round.n and #round.dealer > 0 then
        dealer = round.dealer
        if B.state == "showdown" then upTo = B.shown else hide = true end
    elseif round.phase ~= "bet" and #round.dealer > 0 then
        dealer = round.dealer       -- a round we are not in
        hide = round.phase == "play"
    end
    if dealer then
        local count = upTo and math.max(upTo, 2) or #dealer
        local known = {}
        for i = 1, count do
            local down = (hide and i == 2) or (upTo ~= nil and i > upTo)
            put(card(dealer[i], 84, down), 0.5, 0.55, (i - (count + 1) / 2) * 96, 0)
            if not down then known[#known + 1] = dealer[i] end
        end
        put(scr.text(string.format("%s  %d", game.name, total(known)), "button", 18), 0.5, 0.435)
    end
    if B.state == "bet" then
        local waiting = round.phase ~= "bet"
        put(scr.text(waiting and "PLACE YOUR BET FOR THE NEXT ROUND" or "PLACE YOUR BET", "button", waiting and 24 or 30), 0.5, 0.66)
        if B.last then
            local color = B.lastGood == true and Screen.GREEN or (B.lastGood == false and Screen.RED or Screen.WHITE)
            put(scr.text(B.last, "button", 17, color), 0.5, 0.33)
        end
        if not waiting and round.left then
            put(scr.text(string.format("THE ROUND STARTS IN %d", round.left), "button", 26, Screen.RED), 0.5, 0.585)
        end
        local list = game.offer.bets
        for i, b in ipairs(list) do
            local btn = button(string.format("$%d", b), 1.7, 0.5, 0.76, (i - (#list + 1) / 2) * 150, 0, function() placeBet(b) end)
            if money < b then scr.enable(btn, false) end
        end
    elseif B.state == "ready" then
        local line = "WAITING FOR THE DEAL"
        if round.phase ~= "bet" then line = "ROUND IN PROGRESS.  YOU ARE IN THE NEXT ONE"
        elseif round.left then line = string.format("THE ROUND STARTS IN %d", round.left) end
        put(scr.text(line, "button", 26), 0.5, 0.7)
    elseif B.hands then
        local n = #B.hands
        local two = n > 1
        local spacing = ({ 0, 460, 330, 250 })[n] or 250
        local width = ({ 120, 96, 80, 66 })[n] or 66
        for h, hand in ipairs(B.hands) do
            local centre = (h - (n + 1) / 2) * spacing
            local step = width + 12
            if two and #hand.cards > 1 then step = math.min(width + 10, (spacing - 16 - width) / (#hand.cards - 1)) end
            for i, c in ipairs(hand.cards) do
                put(card(c, width), 0.5, 0.82, centre + (i - (#hand.cards + 1) / 2) * step, 0)
            end
            local mine = B.state == "play" and h == B.active
            local label = (two and ("HAND " .. h .. "   ") or "YOU   ") .. total(hand.cards)
            put(scr.text(label, "button", two and 18 or 22, (two and mine) and Screen.GREEN or Screen.WHITE), 0.5, 0.665, centre, 0)
        end
    end
    local function turnName()
        if not round.turn then return game.name end
        return nameOf(round.turn)
    end
    if B.state == "play" and not myTurn() then
        put(scr.text("WAITING FOR " .. turnName(), "button", 46), 0.5, 0.325)
    elseif B.state == "play" then
        local hand = B.hands[B.active]
        put(scr.text("YOUR TURN", "button", 46, Screen.GREEN), 0.5, 0.325)
        button("HIT", 1.7, 0.86, 0.6, 0, 0, hit)
        button("STAND", 1.7, 0.86, 0.675, 0, 0, stand)
        local d = button(string.format("DOUBLE  ($%d)", hand.bet), 1.7, 0.86, 0.75, 0, 0, double)
        if #hand.cards ~= 2 or money < hand.bet then scr.enable(d, false) end
        local s = button(string.format("SPLIT  ($%d)", hand.bet), 1.7, 0.86, 0.825, 0, 0, split)
        if not canSplit() or money < hand.bet then scr.enable(s, false) end
    elseif B.state == "waiting" then
        put(scr.text("WAITING FOR " .. turnName(), "button", 46), 0.5, 0.325)
    elseif B.state == "done" then
        local color = B.good == true and Screen.GREEN or (B.good == false and Screen.RED or Screen.WHITE)
        put(scr.text(B.note or "", "button", ({ 30, 22, 17, 14 })[#B.hands] or 14, color), 0.5, 0.33)
        if round.phase == "bet" and round.left then
            put(scr.text(string.format("THE ROUND STARTS IN %d", round.left), "button", 26, Screen.RED), 0.5, 0.4)
        end
        local again = button(string.format("BET AGAIN  ($%d)", B.base), 1.7, 0.86, 0.62, 0, 0, function() placeBet(B.base) end)
        if money < B.base then scr.enable(again, false) end
        button("CHANGE BET", 1.7, 0.86, 0.7, 0, 0, function()
            clearHand()
            render()
        end)
    end
    if B.state ~= "showdown" then button("LEAVE TABLE", 1.4, 0.86, 0.93, 0, 0, function() KDen.leave() end) end
    tellHand()
end

-- Getting up: a bet that was not dealt comes back; a hand in play is stood on and settled
-- against the keeper's cards and whatever our own game draws for him.
local function blackjackOut()
    if not B then return end
    if B.state == "ready" then
        pay(B.bet or 0)
    elseif B.state == "play" or B.state == "waiting" or B.state == "showdown" then
        local dealer = {}
        for i, c in ipairs(round.dealer) do dealer[i] = c end
        if #dealer < 2 then dealer = { draw(), draw() } end
        local alive = false
        for _, hand in ipairs(B.hands) do if total(hand.cards) <= 21 then alive = true end end
        if round.phase == "play" then
            while alive and total(dealer) < 17 do dealer[#dealer + 1] = draw() end
        end
        local ok, e = pcall(settleNow, dealer)
        if not ok then log("Kowloon cards: settling on leaving: %s", tostring(e)) end
        if B.note then Hud.toast(B.note, 5) end
    end
end

---------------------------------------------------------------- hold'em at our place

local function ourSeat() return HSEAT[game.side] end

local function act(kind, amount)
    local P = game and game.P
    if not P or P.state ~= "in" or not P.v or P.v.u ~= ourSeat() then return end
    P.raising = false
    toHost({ a = kind, k = game.k, v = amount })
end

local function buy(amount)
    local P = game and game.P
    if not P or (P.state ~= "buyin" and P.state ~= "in") then return end
    if not take(amount) then
        Hud.toast(string.format("You need $%d in cash for these chips", amount), 3)
        return render()
    end
    if P.state == "buyin" then
        P.state, P.asked = "asked", amount
        toHost({ a = "sit", k = game.k, v = amount })
    else
        P.added = amount
        toHost({ a = "add", k = game.k, v = amount })
    end
    log("Kowloon cards: hold'em at place %d: $%d in chips bought", game.k, amount)
    render()
end

local function onHoldem(v)
    local P = game.P
    if type(v) ~= "table" or type(v.s) ~= "table" or #v.s ~= 4 then return end
    for _, s in ipairs(v.s) do
        if type(s) ~= "table" then return end
        s.i, s.k, s.b = tostring(s.i or ""), tonumber(s.k) or 0, tonumber(s.b) or 0
    end
    if type(v.bd) ~= "table" then v.bd = {} end
    P.v = v
    local s = v.s[ourSeat()]
    local own = s.i == me()
    if P.state == "asked" and own then P.state, P.asked = "in", nil end
    if P.state == "in" and own then
        P.stack = s.k
        if s.k > 0 then P.added = nil end
    end
    render()
end

-- One line for a seat, in the top left corner (as at La Ballena's table).
local function seatLine(v, i, y)
    local s = v.s[i]
    if s.i == "" then return end
    local grey = s.f == 1 or (v.ph ~= "idle" and s.h ~= 1)
    local color = grey and Screen.GREY or Screen.WHITE
    if v.u == i then color = Screen.GREEN end
    local name = nameOf(s.i)
    if v.bt == i and v.ph ~= "idle" then name = name .. "   (D)" end
    local did, didColor = nil, AMBER
    if v.ph == "showdown" and (s.w or 0) > 0 then
        did, didColor = string.format("WINS $%d", s.w), Screen.GREEN
    elseif s.l then
        did = s.l .. ((s.b > 0 and s.l ~= "CHECK" and s.l ~= "FOLD") and string.format(" $%d", s.b) or "")
        if s.l == "FOLD" then didColor = Screen.GREY end
    end
    nameRow(y, name, color, did, didColor, string.format("$%d", s.k), grey and Screen.GREY or Screen.WHITE)
    if s.h == 1 and s.f ~= 1 and v.ph ~= "idle" and i ~= ourSeat() then
        local codes = (type(s.c) == "table" and #s.c == 2) and s.c or { 0, 0 }
        local w = codes[1] ~= 0 and 54 or 34
        put(card(codes[1], w), 0.03, 0, 470, y, 0)
        put(card(codes[2], w), 0.03, 0, 476 + w, y, 0)
    end
end

local function renderHoldem()
    local P = game.P
    local v = P.v
    local ME = ourSeat()
    if not v then
        clearScreen()
        button("LEAVE TABLE", 1.4, 0.86, 0.93, 0, 0, function() KDen.leave() end)
        return
    end
    -- the slider is being used and nothing it depends on has changed: it stays as it is
    if P.raising and P.slider and P.wager and v.u == ME and v.n == P.wager.n and v.ph == P.wager.ph and v.lg
        and v.lg.lo == P.wager.lo and v.lg.hi == P.wager.hi and v.lg.r == 1 then
        return
    end
    P.slider = nil
    if P.typing then P.typing, Core.typing = false, nil end
    clearScreen()
    local money = cash()
    local s = v.s[ME]
    local inSeat = P.state == "in" and s.i == me()
    put(scr.text(string.format("CASH  $%d", money), "button", 18), 0.86, 0.47)
    if inSeat then put(scr.text(string.format("CHIPS  $%d", s.k), "price", 24, Screen.GREEN), 0.86, 0.52) end
    local rows = {}
    for i = 1, #v.s do if v.s[i].i ~= "" then rows[#rows + 1] = i end end
    for n, i in ipairs(rows) do seatLine(v, i, 62 + (n - 1) * 96) end

    local board = v.bd or {}
    for i, c in ipairs(board) do put(card(c, 84), 0.5, 0.55, (i - (#board + 1) / 2) * 96, 0) end
    if (v.pt or 0) > 0 then put(scr.text(string.format("POT  $%d", v.pt), "button", 18), 0.5, 0.435) end

    local dealtIn = inSeat and s.h == 1 and v.ph ~= "idle"
    local needChips = P.state == "buyin" or (inSeat and s.k == 0 and not dealtIn)
    if needChips then
        put(scr.text(P.state == "buyin" and "BUY IN" or "BUY MORE CHIPS", "button", 30), 0.5, 0.66)
        put(scr.text(string.format("BLINDS  $%d / $%d", v.sb or 0, v.bb or 0), "button", 18), 0.5, 0.71)
        local list = {}
        for i, n in ipairs(KDen.BUYINS_BB) do list[i] = n * v.bb end
        for i, b in ipairs(list) do
            local btn = button(string.format("$%d", b), 1.7, 0.5, 0.78, (i - (#list + 1) / 2) * 170, 0, function() buy(b) end)
            if money < b then scr.enable(btn, false) end
        end
    elseif dealtIn then
        if s.f == 1 then
            put(scr.text("YOU FOLDED", "button", 22, Screen.GREY), 0.5, 0.8)
        else
            local mine = (P.mine and P.mine.n == v.n) and P.mine.c or { 0, 0 }
            put(card(mine[1], 120), 0.5, 0.82, -66, 0)
            put(card(mine[2], 120), 0.5, 0.82, 66, 0)
            local label = "YOU"
            if #board >= 3 and mine[1] ~= 0 then
                local all = { mine[1], mine[2] }
                for _, c in ipairs(board) do all[#all + 1] = c end
                label = "YOU   " .. Holdem.name(all)
            end
            if s.a == 1 then label = label .. "   (ALL IN)" end
            put(scr.text(label, "button", 22), 0.5, 0.665)
        end
    elseif inSeat then
        put(scr.text("THE NEXT HAND IS DEALT IN A MOMENT", "button", 24), 0.5, 0.7)
    end

    if v.ph == "showdown" then
        local parts, iWon, iLost = {}, false, false
        for i = 1, #v.s do
            local e = v.s[i]
            if (e.w or 0) > 0 then
                local who = nameOf(e.i ~= "" and e.i or "?")
                parts[#parts + 1] = string.format("%s %s $%d", who, who == "YOU" and "WIN" or "WINS", e.w) .. ((v.sd == 1 and e.nm) and (" WITH " .. e.nm) or "")
                if i == ME and inSeat then iWon = true end
            end
        end
        if inSeat and s.h == 1 and not iWon then iLost = true end
        local color = iWon and Screen.GREEN or (iLost and Screen.RED or Screen.WHITE)
        put(scr.text(table.concat(parts, "      "), "button", ({ 30, 20, 16 })[#parts] or 16, color), 0.5, 0.33)
    elseif v.u ~= 0 and v.s[v.u] then
        if v.u == ME and inSeat then
            put(scr.text("YOUR TURN", "button", 46, Screen.GREEN), 0.5, 0.325)
            local lg = v.lg or { c = 0, k = 1, r = 0, lo = 0, hi = 0 }
            if P.raising and lg.r == 1 then
                local lo, hi = lg.lo, lg.hi
                local step = math.max(1, v.sb or 25)
                local word = v.cu > 0 and "RAISE" or "BET"
                local w = P.wager
                if not w or w.n ~= v.n or w.ph ~= v.ph or w.lo ~= lo or w.hi ~= hi then
                    w = { n = v.n, ph = v.ph, lo = lo, hi = hi, to = lo }
                    P.wager = w
                end
                local function label(to) return to >= hi and "ALL IN" or word end
                local bar, value = nil, 0
                if hi > lo then
                    bar = scr.new("Slider")
                    value = (w.to - lo) / (hi - lo)
                    pcall(function() bar:SetStepSize(math.min(1, step / (hi - lo))) end)
                    pcall(function() bar:SetSliderBarColor({ R = 0.75, G = 0.75, B = 0.72, A = 1 }) end)
                    pcall(function() bar:SetSliderHandleColor(Screen.GREEN) end)
                    pcall(function() bar.WidgetStyle.BarThickness = 6 end)
                    pcall(function() bar.WidgetStyle.NormalThumbImage.ImageSize = { X = 16, Y = 34 } end)
                    pcall(function() bar.WidgetStyle.HoveredThumbImage.ImageSize = { X = 16, Y = 34 } end)
                    bar:SetValue(value)
                    put(scr.sized(bar, 300, 40), 0.86, 0.6)
                end
                local edit = scr.new("EditableText")
                pcall(function()
                    local style = edit.WidgetStyle
                    style.Font = scr.text("0", "button", 30).Font
                    style.ColorAndOpacity = { SpecifiedColor = Screen.GREEN, ColorUseRule = 0 }
                end)
                pcall(function() edit.SelectAllTextWhenFocused = true end)
                pcall(function() edit.Justification = 1 end)
                edit:SetText(FText(string.format("$%d", w.to)))
                put(scr.sized(edit, 300, 44), 0.86, 0.655)
                local confirm = button(label(w.to), 1.7, 0.86, 0.73, 0, 0, function() act("raise", P.wager.to) end)
                P.slider = { widget = bar, edit = edit, confirm = confirm, value = value, label = label, step = step }
                button("BACK", 1.4, 0.86, 0.8, 0, 0, function() P.raising = false render() end)
            else
                local fold = button("FOLD", 1.7, 0.86, 0.6, 0, 0, function() act("fold") end)
                if lg.k == 1 then
                    scr.enable(fold, false)
                    button("CHECK", 1.7, 0.86, 0.675, 0, 0, function() act("check") end)
                else
                    button(string.format(lg.c >= s.k and "CALL ALL IN  ($%d)" or "CALL  ($%d)", lg.c), 1.7, 0.86, 0.675, 0, 0, function() act("call") end)
                end
                local r = button(v.cu > 0 and "RAISE" or "BET", 1.7, 0.86, 0.75, 0, 0, function() P.raising = true render() end)
                if lg.r ~= 1 then scr.enable(r, false) end
            end
        else
            put(scr.text("WAITING FOR " .. nameOf(v.s[v.u].i), "button", 46), 0.5, 0.325)
        end
    end
    button("LEAVE TABLE", 1.4, 0.86, 0.93, 0, 0, function() KDen.leave() end)
end

-- The slider and the number under it, read while they are on the screen (as at La Ballena's table).
local function showWager(P, to, keepText)
    local w, sl = P.wager, P.slider
    w.to = to
    if sl.widget and w.hi > w.lo then
        sl.value = (to - w.lo) / (w.hi - w.lo)
        pcall(function() sl.widget:SetValue(sl.value) end)
    end
    if not keepText then pcall(function() sl.edit:SetText(FText(string.format("$%d", to))) end) end
    scr.label(sl.confirm, sl.label(to))
end

Core.onTick(function()
    if not live() then return end
    local P = game and game.P
    if not P or not P.slider or not P.raising or not P.wager or not scr or not scr.open then
        if P and P.typing then P.typing, Core.typing = false, nil end
        return
    end
    pcall(function()
        local w, sl = P.wager, P.slider
        local lo, hi = w.lo, w.hi
        if sl.edit:HasKeyboardFocus() == true then
            if not P.typing then P.typing, Core.typing = true, true end
            local n = tonumber((sl.edit:GetText():ToString():gsub("%D", "")))
            if n and n ~= sl.typed then
                sl.typed = n
                if n >= lo and n <= hi then showWager(P, math.floor(n), true) end
            end
            return
        end
        if P.typing then
            P.typing, Core.typing = false, nil
            local n = sl.typed or w.to
            sl.typed = nil
            showWager(P, math.max(lo, math.min(hi, math.floor(n))))
            return
        end
        if not sl.widget then return end
        local value = sl.widget:GetValue()
        if math.abs(value - sl.value) < 0.0005 then return end
        sl.value = value
        local to = hi
        if value < 0.999 then
            to = math.floor((lo + (hi - lo) * value) / sl.step + 0.5) * sl.step
            to = math.max(lo, math.min(hi, to))
        end
        if to ~= w.to then
            w.to = to
            pcall(function() sl.edit:SetText(FText(string.format("$%d", to))) end)
            scr.label(sl.confirm, sl.label(to))
        end
    end)
end)

---------------------------------------------------------------- the answers of the host

reply = function(data)
    if type(data) ~= "table" then return end
    local k = tonumber(data.k)
    local amount = math.max(0, math.floor(tonumber(data.v) or 0))
    local P = game and game.k == k and game.P or nil
    if data.r == "no" then
        if pending and pending.k == k then
            local p = pending
            local name = p.o.name or "Dealer"
            pending = nil
            if data.why == "gone" and seen[k] then
                -- (the table we wanted to join is no longer there: a new one)
                forgetTable(seen[k])
                seen[k] = nil
                return KDen.open(p.pl, p.o)
            end
            if data.why == "full" then Hud.toast(name .. ": No room at the table.", 4)
            elseif data.why == "purse" then Hud.toast(name .. ": No more cards today. Come back tomorrow.", 5) end
        end
    elseif data.r == "seat" then
        -- (the chips could not be had: the cash comes back)
        if P and P.state == "asked" then
            pay(P.asked or amount)
            P.state, P.asked = "buyin", nil
            render()
        elseif due and due.k == k and due.asked then
            pay(due.asked)
            due.asked = nil
        end
    elseif data.r == "add" then
        if P and P.added then
            pay(P.added)
            P.added = nil
            render()
        end
    elseif data.r == "left" then
        if due and due.k == k then
            due = nil
            if amount > 0 then
                pay(amount)
                Hud.toast(string.format("You take $%d from the table", amount), 4)
            end
        end
    elseif data.r == "out" then
        local name = game and game.k == k and game.name or "Dealer"
        if game and game.k == k then quit(false) end
        if amount > 0 then pay(amount) end
        Hud.toast(name .. ": That's all I have today. No more cards.", 5)
    elseif data.r == "owed" then
        if amount > 0 then
            pay(amount)
            Hud.toast(string.format("You get the $%d you left at the cards in Kowloon", amount), 6)
        end
    end
end

Net.on("kdr", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    reply(data)
end)

Net.on("kdh", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    if type(data.c) ~= "table" or #data.c ~= 2 then return end
    local k = tonumber(data.k)
    if not game or game.k ~= k or not game.P then return end
    game.P.mine = { n = tonumber(data.n) or 0, c = { tonumber(data.c[1]) or 0, tonumber(data.c[2]) or 0 } }
    render()
end)

Net.on("kdt", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    if not tonumber(data.k) then return end
    if not data.gone then
        data.geo = cleanGeo(data.geo)
        if not data.geo or type(data.st) ~= "table" then return end
        for side = 1, SIDES do data.st[side] = type(data.st[side]) == "string" and data.st[side] or "" end
        if data.g ~= "blackjack" and data.g ~= "holdem" then return end
    end
    local ok, e = pcall(onState, data)
    if not ok then log("Kowloon cards: a table's news: %s", tostring(e)) end
end)

---------------------------------------------------------------- playing and getting up

render = function()
    if not scr or not scr.open or not game then return end
    local ok, e = xpcall(game.kind == "blackjack" and renderBlackjack or renderHoldem, debug.traceback)
    if not ok then log("Kowloon cards: the screen: %s", tostring(e)) end
end

-- At the table: the screen opens, the player stands at their place looking at the keeper.
local function enter(p, side, v)
    local player = World.player()
    if not player then return toHost({ a = "leave", k = p.k }) end
    scr = Screen.open()
    if not scr then
        Hud.toast("The cards could not be shown", 3)
        return toHost({ a = "leave", k = p.k })
    end
    local geo, pl = v.geo, p.pl
    local l = player:K2_GetActorLocation()
    local sx, sy = spotOf(geo, side)
    local z = l.Z
    if (l.X - sx) ^ 2 + (l.Y - sy) ^ 2 > 40 * 40 then z = geo.cz end
    -- (where the eye will be, at the place)
    local eyeUp = 65
    pcall(function() eyeUp = player:GetController().PlayerCameraManager:GetCameraLocation().Z - l.Z end)
    game = { k = p.k, side = side, kind = v.g, pl = pl, name = string.upper(p.o.name or v.nm or "DEALER"), offer = p.o.offer,
        owner = player:GetAddress(), spot = { X = sx, Y = sy, Z = z }, yaw = math.deg(math.atan(pl.y - sy, pl.x - sx)), pitch = KDen.PITCH,
        tableTop = geo.h, tableAt = { x = geo.x, y = geo.y } }
    pcall(function() player:K2_SetActorLocation(game.spot, false, {}, true) end)
    local eye = { X = sx, Y = sy, Z = z + eyeUp }
    -- (the view is held so that the keeper's head is in the upper middle of the screen, his
    -- chest under it, both above the cards in the middle)
    pcall(function()
        local cm = player:GetController().PlayerCameraManager
        local d = math.sqrt((pl.x - eye.X) ^ 2 + (pl.y - eye.Y) ^ 2)
        if d <= 20 then return end
        local head = pl.z + (pl.sit and KDen.HEAD_SIT or KDen.HEAD_STAND)
        local fov = tonumber(cm:GetFOVAngle()) or 90
        local w, h = scr.units()
        local half = math.atan(math.tan(math.rad(fov / 2)) * h / w)
        local above = math.deg(math.atan((0.5 - KDen.HEAD_AT) * 2 * math.tan(half)))
        game.pitch = math.max(-45, math.min(10, math.deg(math.atan(head - eye.Z, d)) - above))
        -- (the lowest the view may go: the keeper's head stays a tenth of the screen under its top edge)
        game.lowest = math.deg(math.atan(head - eye.Z, d)) - math.deg(math.atan((0.5 - 0.1) * 2 * math.tan(half)))
        -- (and low enough that the felt is on the screen: its middle no lower than a seventh
        -- of the screen above the bottom edge)
        local dt = math.sqrt((geo.x - eye.X) ^ 2 + (geo.y - eye.Y) ^ 2)
        local down = math.deg(math.atan(eye.Z - geo.h, dt))
        local below = math.deg(math.atan((0.86 - 0.5) * 2 * math.tan(half)))
        game.pitch = math.max(game.lowest or -30, math.min(game.pitch, -(down - below)))
    end)
    pcall(function() game.hud = player.HUD.Visibility end)
    pcall(function() player.HUD:SetVisibility(1) end)
    pcall(function()
        local pc = player:GetController()
        pc:SetIgnoreMoveInput(true)
        -- (the mouse does not move the view until the left button is held)
        pc:SetIgnoreLookInput(true)
        looking = false
        pc:SetControlRotation({ Pitch = game.pitch, Yaw = game.yaw, Roll = 0 })
    end)
    shown = {}
    sentHand = nil
    if game.kind == "blackjack" then
        B = { state = "bet" }
        onRound(v.bj)
    else
        B = nil
        game.P = { state = "buyin", stack = 0, raising = false }
        local P = game.P
        local s = type(v.pk) == "table" and type(v.pk.s) == "table" and v.pk.s[ourSeat()]
        if s and s.i == me() then P.state = "in" end      -- (seated again by the host, e.g. after a reload)
        onHoldem(v.pk)
    end
    scr.onClose = function() if game then KDen.leave() end end
    log("Kowloon cards: %s at place %d with %s, at place %d of the table", game.kind, game.k, game.name, side)
    render()
end

-- Off the table: our hand is settled (blackjack) or the chips are asked back (hold'em, when
-- `tell`), the view and the keys are ours again.
quit = function(tell)
    local g = game
    if not g then return end
    if g.kind == "blackjack" then pcall(blackjackOut) end
    if g.kind == "holdem" and tell and g.P and (g.P.state == "in" or g.P.state == "asked") then
        due = { k = g.k, asked = g.P.state == "asked" and g.P.asked or nil }
    end
    if g.P and g.P.typing then Core.typing = nil end
    game, B = nil, nil
    local s = scr
    scr, shown = nil, {}
    if s then
        s.onClose = nil
        pcall(s.close)
    end
    local player = World.player()
    if player and player:GetAddress() == g.owner then
        pcall(function()
            local pc = player:GetController()
            pc:ResetIgnoreMoveInput()
            pc:ResetIgnoreLookInput()
        end)
        looking = false
        pcall(function() player.HUD:SetVisibility(g.hud or 4) end)
    end
    if tell then toHost({ a = "leave", k = g.k }) end
end

function KDen.leave() quit(true) end

-- News of a table: its pieces in the world, our place at it, the game on our screen.
onState = function(v)
    local k = tonumber(v.k)
    if not k then return end
    local s = seen[k]
    if v.gone then
        if s then forgetTable(s) end
        seen[k] = nil
        if game and game.k == k then quit(false) end
        if pending and pending.k == k then pending = nil end
        return
    end
    if not s then
        s = { k = k }
        seen[k] = s
    end
    s.v = v
    local key = geoKey(v.geo)
    if s.geoKey ~= key and World.player() and KShop.place(k) then
        unbuild(s)
        local ok, list = pcall(build, v.geo)
        if ok and list then
            s.actors, s.geoKey, s.owner = list, key, World.player():GetAddress()
            pcall(asideAll, s)
        else
            log("Kowloon cards: the table at place %d: %s", k, tostring(list))
        end
    end
    local mine = nil
    for side = 1, SIDES do if v.st[side] == me() then mine = side end end
    if pending and pending.k == k and mine then
        local p = pending
        pending = nil
        if game then quit(true) end
        return enter(p, mine, v)
    end
    if game and game.k == k then
        if mine ~= game.side then return quit(false) end      -- (the table no longer has us)
        if game.kind == "blackjack" then onRound(v.bj) else onHoldem(v.pk) end
    end
end

-- "Deal" in the keeper's talk: a game at his table (a new one, or a free side of the one there).
function KDen.open(pl, o)
    if not live() then return false end
    local player = World.player()
    if not player or not pl or not o or not o.offer then return false end
    local kind = o.offer.trade
    if kind ~= "blackjack" and kind ~= "holdem" then return false end
    if game then
        if game.k == pl.key then return true end
        KDen.leave()
    end
    local l = player:K2_GetActorLocation()
    local data = { a = "open", k = pl.key, g = kind, nm = string.upper(o.name or "DEALER"), at = { x = math.floor(l.X), y = math.floor(l.Y) } }
    if not (seen[pl.key] and seen[pl.key].v) then
        local ok, geo = pcall(measure, player, pl, l)
        if not ok or not geo then
            log("Kowloon cards: no table at place %d: %s", pl.key, tostring(geo))
            return false
        end
        data.geo = geo
    end
    pending = { k = pl.key, pl = pl, o = o, at = os.clock() }
    log("Kowloon cards: %s at place %d asked for", kind, pl.key)
    toHost(data)
    return true
end

---------------------------------------------------------------- every frame

-- The player stays where they stand and looks at the keeper; holding the left mouse button
-- lets them look around, letting go turns the view back. The keepers face their tables.
local function turn(from, to, k) return from + (((to - from + 180) % 360) - 180) * k end

local function forget()
    game, B, pending = nil, nil, nil
    local s = scr
    scr, shown = nil, {}
    if s then
        s.onClose = nil
        pcall(s.close)
    end
end

Core.onTick(function()
    if not live() then return end
    if pending and os.clock() - pending.at > KDen.ASK_SECONDS then
        log("Kowloon cards: no answer for the table at place %d", pending.k)
        pending = nil
    end
    local player = World.player()
    -- the keepers turn to their tables
    if player and next(seen) then
        local now = os.clock()
        local dt = math.min(0.1, now - (KDen.turnedAt or now))
        KDen.turnedAt = now
        local here = nil
        pcall(function() here = player:K2_GetActorLocation() end)
        local again = now - (KDen.asideAt or 0) > 2
        if again then KDen.asideAt = now end
        for _, s in pairs(seen) do
            local v = s.v
            local pl = KShop.place(s.k)
            if again and s.actors and s.aside and v and v.geo and here and math.abs(here.X - v.geo.x) < 2500 and math.abs(here.Y - v.geo.y) < 2500 then
                pcall(asideAll, s)
            end
            if v and v.geo and pl and here and math.abs(here.X - pl.x) < 4000 and math.abs(here.Y - pl.y) < 4000 and keeperOf(s) then
                local to = math.deg(math.atan(v.geo.cy - pl.y, v.geo.cx - pl.x))
                if pl.sit and s.keeperYaw then
                    local off = (to - s.keeperYaw + 180) % 360 - 180
                    to = s.keeperYaw + math.max(-KDen.SEAT_TURN, math.min(KDen.SEAT_TURN, off))
                end
                turnKeeper(s, to, math.max(1, KDen.TURN_SPEED * dt))
            end
        end
    end
    if not game then return end
    if not player or player:GetAddress() ~= game.owner then return forget() end
    -- (taken away from the table by the game itself, a teleport or an arrest: up from the game)
    local far = false
    pcall(function()
        local l = player:K2_GetActorLocation()
        far = math.abs(l.X - game.spot.X) > 300 or math.abs(l.Y - game.spot.Y) > 300 or math.abs(l.Z - game.spot.Z) > 300
    end)
    if far then return KDen.leave() end
    pcall(function()
        local l = player:K2_GetActorLocation()
        if math.abs(l.X - game.spot.X) > 4 or math.abs(l.Y - game.spot.Y) > 4 then
            player:K2_SetActorLocation({ X = game.spot.X, Y = game.spot.Y, Z = l.Z }, false, {}, true)
        end
        local pc = player:GetController()
        LMB = LMB or { KeyName = FName("LeftMouseButton") }
        local held = false
        pcall(function() held = pc:IsInputKeyDown(LMB) == true end)
        if held ~= looking then
            looking = held
            pc:SetIgnoreLookInput(not held)
        end
        if not held then
            local r = pc:GetControlRotation()
            local pitch = r.Pitch > 180 and r.Pitch - 360 or r.Pitch
            pc:SetControlRotation({ Pitch = turn(pitch, game.pitch, 0.25), Yaw = turn(r.Yaw, game.yaw, 0.25), Roll = 0 })
        end
    end)
end)

-- A world that is gone or loaded anew: everything of it is only forgotten (or taken away
-- where it still stands).
local function forgetAll()
    forget()
    for k, s in pairs(seen) do
        unbuild(s)
        seen[k] = nil
    end
    for k in pairs(H) do H[k] = nil end
    due = nil
end

World.listen("loading", function() if live() then forgetAll() end end)
-- The shared world ends and this game plays on in it (the last guest left the host): the chips
-- at the hold'em tables go back to their players, ours now, a guest's when they come back.
local function chipsBack()
    for k, tbl in pairs(H) do
        if tbl.kind == "holdem" then
            for side = 1, SIDES do
                local id = tbl.seat[side]
                local chips = 0
                if id ~= "" then pcall(function() chips = tbl.t:leave(HSEAT[side]) end) end
                if chips > 0 then
                    if id == me() then pay(chips) else owed[id] = (owed[id] or 0) + chips end
                    log("Kowloon cards: place %d: $%d in chips back to %s", k, chips, tostring(Net.name(id)))
                end
            end
        end
    end
end

World.listen("stop", function(role)
    if not live() then return end
    if role == "host" and not World.gone then pcall(chipsBack) end
    if game then pcall(quit, false) end
    forgetAll()
end)

function KDen.state() return game, B, game and game.P end
-- (the moves a player makes with the buttons, for tests)
KDen.moves = { bet = function(b) placeBet(b) end, hit = function() hit() end, stand = function() stand() end, double = function() double() end,
    split = function() split() end, buy = function(n) buy(n) end, act = function(kind, n) act(kind, n) end }
function KDen.round() return round end
function KDen.shutdown()
    if game then pcall(KDen.leave) end
    forgetAll()
end

return KDen
