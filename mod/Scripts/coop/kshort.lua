-- KOWLOON ROOF SHORTCUTS.
--
-- The Bends' layout (assets/bends/layout.json) holds, near Mike's three top floors, sewer wells
-- in the street floor's ceiling (tunelExitWell) and hatches on the roofs (tunnelExitTopWell). Each well goes with
-- the hatch nearest above it. Standing by one, the mod's prompt offers the way and the use key
-- (F, or the mod's own key) takes the player to the other: beside it, on a spot with ground under
-- it and nothing between, looking where there is the most room (away from the nearest walls).
-- Free for everybody; each player goes alone (where a player stands reaches the others as always).

local Core = require("core")
local World = require("coop.world")
local Hud = require("coop.hud")
local Look = require("coop.look")
local Layout = require("coop.layout")
local Kowloon = require("coop.kowloon")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KSHORT_GEN") or 0) + 1
_G.DDSMP_KSHORT_GEN = GEN
local function live() return rawget(_G, "DDSMP_KSHORT_GEN") == GEN end

local KShort = { stats = { used = 0, refused = 0 } }
KShort.NEAR = 230               -- how near the player stands to a well or hatch to use it (cm, flat)
KShort.TALL = 150               -- and how far the player's middle is from standing on its floor (its foot + 110)
KShort.PAIR = 2000              -- a hatch farther than this (flat) from a well is not its way up
KShort.GROUND = "tunelExitWell"
KShort.ROOF = "tunnelExitTopWell"
KShort.DOWN = 280               -- a well sits in the ceiling of the street floor: its way starts this far below it

local pairs_ = nil              -- { { ground = { x, y, z }, roof = { x, y, z } }, ... } from the layout

local function nameOf(p) return type(p.mesh) == "string" and p.mesh:match("([%w_]+)$") or nil end

-- The wells and hatches of the layout, each well with the nearest hatch above it.
local function ways()
    if pairs_ then return pairs_ end
    local grounds, roofs = {}, {}
    for _, p in ipairs(Layout.pieces()) do
        local n = nameOf(p)
        if n == KShort.GROUND then grounds[#grounds + 1] = p
        elseif n == KShort.ROOF then roofs[#roofs + 1] = p end
    end
    local out, taken = {}, {}
    for _, g in ipairs(grounds) do
        local best, bd = nil, KShort.PAIR
        for i, r in ipairs(roofs) do
            local d = math.sqrt((r.x - g.x) ^ 2 + (r.y - g.y) ^ 2)
            if not taken[i] and r.z > g.z + 500 and d < bd then best, bd = i, d end
        end
        if best then
            taken[best] = true
            local r = roofs[best]
            out[#out + 1] = { ground = { x = g.x, y = g.y, z = g.z - KShort.DOWN }, roof = { x = r.x, y = r.y, z = r.z } }
        end
    end
    log("Kowloon shortcuts: %d ways between the ground and the roofs", #out)
    pairs_ = out
    return out
end

local function on()
    if not World.player() then return false end
    if not (Layout.shown() or (Layout.scoutShows and Layout.scoutShows())) then return false end
    return Kowloon.inWorld() == true
end

-- The way and the end the player stands at ("ground" or "roof"), or nil.
local function standing()
    local player = World.player()
    if not player or not on() then return nil end
    local ok, l = pcall(function() return player:K2_GetActorLocation() end)
    if not ok or not l then return nil end
    for _, w in ipairs(ways()) do
        for _, at in ipairs({ "ground", "roof" }) do
            local e = w[at]
            if (l.X - e.x) ^ 2 + (l.Y - e.y) ^ 2 <= KShort.NEAR ^ 2 and math.abs(l.Z - (e.z + 110)) <= KShort.TALL then
                return w, at
            end
        end
    end
    return nil
end
KShort.standing = standing

---------------------------------------------------------------- where the player comes out

local KSL = nil
local function trace(player, a, b)
    KSL = (KSL and valid(KSL)) and KSL or StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local hit = {}
    local ok = KSL:LineTraceSingle(player, a, b, 0, false, {}, 0, hit, true, {}, {}, 0)
    if not ok then return nil end
    local p = nil
    pcall(function() p = { X = hit.ImpactPoint.X, Y = hit.ImpactPoint.Y, Z = hit.ImpactPoint.Z } end)
    return p or { X = b.X, Y = b.Y, Z = b.Z }
end

-- A spot beside the end `e` with ground under it near its foot and nothing between it and the end;
-- the nearest such ring first (in reach of the end, so the way back is right there). Returns the ground point or nil.
local function spotBeside(player, e)
    for _, r in ipairs({ 110, 140, 180, 220, 280, 340 }) do
        for i = 0, 15 do
            local a = math.rad(i * 22.5)
            local x, y = e.x + r * math.cos(a), e.y + r * math.sin(a)
            local g = trace(player, { X = x, Y = y, Z = e.z + 250 }, { X = x, Y = y, Z = e.z - 400 })
            if g and g.Z > e.z - 300 and g.Z < e.z + 200 then
                local chest = g.Z + 90
                -- nothing in the way from the end to there, nor over the spot
                if not trace(player, { X = e.x, Y = e.y, Z = chest }, { X = x, Y = y, Z = chest })
                    and not trace(player, { X = x, Y = y, Z = g.Z + 20 }, { X = x, Y = y, Z = g.Z + 190 }) then
                    local room = true
                    for j = 0, 3 do
                        local b = math.rad(j * 90)
                        if trace(player, { X = x, Y = y, Z = chest }, { X = x + 45 * math.cos(b), Y = y + 45 * math.sin(b), Z = chest }) then
                            room = false
                            break
                        end
                    end
                    if room then return g end
                end
            end
        end
    end
    return nil
end

-- The way with the most room from a spot (yaw in degrees): the direction a trace at chest
-- height goes farthest in, i.e. away from the walls nearest to it.
local function openYaw(player, g, e)
    local best, far = math.deg(math.atan(g.Y - e.y, g.X - e.x)), -1
    local chest = g.Z + 120
    for i = 0, 23 do
        local yaw = i * 15
        local a = math.rad(yaw)
        local tx, ty = g.X + 1500 * math.cos(a), g.Y + 1500 * math.sin(a)
        local h = trace(player, { X = g.X, Y = g.Y, Z = chest }, { X = tx, Y = ty, Z = chest })
        local d = h and math.sqrt((h.X - g.X) ^ 2 + (h.Y - g.Y) ^ 2) or 1500
        if d > far + 1 then best, far = yaw, d end
    end
    return best
end

-- (the city builds its floors only near the player: the far end is looked at once the player
-- is held there for a moment, out of sight behind a fade)
local busy = false
local function fade(player, from, to, secs)
    pcall(function()
        player:GetController().PlayerCameraManager:StartCameraFade(from, to, secs, { R = 0, G = 0, B = 0, A = 1 }, false, to > 0)
    end)
end

local function go()
    local player = World.player()
    local w, at = standing()
    if busy or not player or not w then return end
    local e = at == "ground" and w.roof or w.ground
    local owner = player:GetAddress()
    busy = true
    fade(player, 0, 1, 0.15)
    pcall(function()
        player:SetActorEnableCollision(false)
        player.CharacterMovement:SetMovementMode(5, 0)
        player:K2_SetActorLocation({ X = e.x, Y = e.y, Z = e.z + 150 }, false, {}, true)
    end)
    local tries = 0
    local function land()
        local p = World.player()
        if not p or p:GetAddress() ~= owner then busy = false return end
        tries = tries + 1
        local g = spotBeside(p, e)
        if not g and tries < 6 then Core.after(0.4, land) return end
        local ok, err = pcall(function()
            p:SetActorEnableCollision(true)
            p.CharacterMovement:SetMovementMode(1, 0)
            if g then
                local yaw = openYaw(p, g, e)
                p:K2_SetActorLocation({ X = g.X, Y = g.Y, Z = g.Z + 100 }, false, {}, true)
                p:GetController():SetControlRotation({ Pitch = 0, Yaw = yaw, Roll = 0 })
                KShort.stats.used = KShort.stats.used + 1
                log("Kowloon shortcuts: to the %s at %.0f %.0f %.0f, looking %d", at == "ground" and "roof" or "ground", g.X, g.Y, g.Z, yaw)
            else
                -- no room there: back where the player stood
                p:K2_SetActorLocation({ X = (at == "ground" and w.ground or w.roof).x, Y = (at == "ground" and w.ground or w.roof).y,
                    Z = (at == "ground" and w.ground or w.roof).z + 150 }, false, {}, true)
                KShort.stats.refused = KShort.stats.refused + 1
                log("Kowloon shortcuts: no room beside the %s end at %.0f %.0f %.0f", at == "ground" and "roof" or "ground", e.x, e.y, e.z)
            end
        end)
        if not ok then log("Kowloon shortcuts: the move failed: %s", tostring(err)) end
        fade(p, 1, 0, 0.3)
        busy = false
    end
    Core.after(0.5, land)
end
KShort.go = go

---------------------------------------------------------------- the prompt and the key

local UNDER = rawget(_G, "DDSMP_KSHORT_UNDER") or Look.takeover
_G.DDSMP_KSHORT_UNDER = UNDER
local function mine()
    if not live() or UNDER.isOpen() then return nil end
    local w, at = standing()
    return w and at or nil
end
KShort.takeover = {
    isOpen = function() return UNDER.isOpen() end,
    near = function() return mine() ~= nil or UNDER.near() end,
    prompt = function()
        local at = mine()
        if at then return Hud.USE_KEY, at == "ground" and "climb up" or "climb down" end
        return UNDER.prompt()
    end,
    toggle = function()
        if mine() then
            local ok, e = pcall(go)
            if not ok then log("Kowloon shortcuts: %s", tostring(e)) end
            return
        end
        UNDER.toggle()
    end,
    move = function(...) if UNDER.move then return UNDER.move(...) end end,
    choose = function(...) if UNDER.choose then return UNDER.choose(...) end end,
}
Look.takeover = KShort.takeover

-- F (the game's use key) also when the experimental use-with-F is off: the prompt says F.
if Core.bindKey then
    Core.bindKey(Hud.USE_KEY, function()
        if not live() or Core.experimental("UseWithF") then return end
        if Hud.gameHintShown() then return end
        if mine() then
            local ok, e = pcall(go)
            if not ok then log("Kowloon shortcuts: %s", tostring(e)) end
        end
    end)
end

-- Another world pairs its ways again (the layout file is read anew).
local worldOf = nil
Core.every(5, function()
    if not live() then return end
    local p = World.player()
    local a = p and p:GetAddress() or nil
    if a ~= worldOf then worldOf, pairs_ = a, nil end
end)

return KShort
