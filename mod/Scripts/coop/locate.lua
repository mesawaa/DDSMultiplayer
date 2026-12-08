-- Kowloon on the screen: the places the player looks for in the walled city drawn where they
-- really are, floors and all.
--
-- While the player is in the city, each of these gets its icon on the screen at its place in
-- the world, seen through walls and floors:
--   - the market stalls (coop/kstall.lua) and the rooms rented in the city (Mike's top
--     floors, the rooms had with a key): the map's hideout icon. One that is behind the player
--     or off to a side stays at the left or right edge of the screen, with a point towards it;
--   - the dead drops in the city with a package to pick up or to leave (their marker on the
--     map): the map's delivery icon, at the edge as well;
--   - the clients and dealers that have a marker on the map and stand in the city: the map's
--     client icon in the map's green or orange; only while they are in front of the player.
-- Under an icon: a point up or down with how many floors that is (nothing on the player's own
-- floor) and how far it is.
--
-- The widgets are stock UMG ones on the mod's layer of the player's HUD (coop/hud.lua): they
-- go when the HUD goes. Places are looked up twice a second; the icons move every frame.

local Core = require("core")
local World = require("coop.world")
local Hud = require("coop.hud")
local Kowloon = require("coop.kowloon")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_LOCATE_GEN") or 0) + 1
_G.DDSMP_LOCATE_GEN = GEN
local function live() return rawget(_G, "DDSMP_LOCATE_GEN") == GEN end

local Locate = { stats = { built = 0, shown = 0 } }

Locate.STOREY = 300             -- a storey of the city's rooms, floor to floor (city.zone: 3 m)
Locate.NEAR = 250               -- nearer than this, no icon
Locate.ICON = 30                -- the icon's size, in the units the screen is laid out in (1080 high)
Locate.EDGE = 34                -- how far from the screen's side an icon at the edge stands
Locate.TASKS = { x = 560, y = 320 }  -- the corner the game's task lines take (top left), kept free
-- where a client's or dealer's marker stands above the floor they stand on (a little above the
-- middle of the body)
Locate.PERSON_UP = 130
Locate.STALL_UP = 90            -- a store's place (and the safe on its counter) above its floor
Locate.DROP_UP = 0              -- a dead drop's marker stands on the ground

local MARKER = "/Game/GUI/WorldMap/worldMapMarker.worldMapMarker_C"
local ICON_HOME = "/Game/GUI/MarkerIcons/markerIconHideout.markerIconHideout"
local ICON_PERSON = "/Game/GUI/MarkerIcons/markerIconClient.markerIconClient"
local ICON_DROP = "/Game/GUI/MarkerIcons/markerIconDelivery.markerIconDelivery"
local WHITE_TEX = "/Engine/EngineResources/WhiteSquareTexture.WhiteSquareTexture"
local DEALER_WORDS = " (Dealer)"
local PLAYER_TIP = "Player in your world"      -- coop/teammap.lua's markers of the other players

local COLLAPSED, HIT_NOTHING = 1, 3
-- the map's colours: the hideout's yellow, a client's green, a dealer's orange
local COLOURS = {
    home = { R = 1.0, G = 0.78, B = 0.0, A = 1 },
    client = { R = 0.0, G = 0.9271, B = 0.0701, A = 1 },
    dealer = { R = 0.8125, G = 0.3161, B = 0.0, A = 1 },
    drop = { R = 0.1, G = 0.85, B = 0.1, A = 1 },
}
local ICONS = { home = ICON_HOME, client = ICON_PERSON, dealer = ICON_PERSON, drop = ICON_DROP }
local CATEGORY_PERSON, CATEGORY_DROP = 3, 5
local WHITE = { R = 0.95, G = 0.95, B = 0.95, A = 1 }
local BLACK = { R = 0.02, G = 0.02, B = 0.02, A = 1 }

local function on()
    return World.extras() and Core.expansion and Core.expansion("Kowloon") and Core.experimental("KowloonLocator")
end

---------------------------------------------------------------- what to show

local targets = {}              -- { kind = home|client|dealer, x, y, z (the icon), floor (z of its floor), edge }
local camHalf = nil

local function kstall() local K = package.loaded["coop.kstall"] return type(K) == "table" and K or nil end

local function gather()
    local out = {}
    local player = Core.player()
    if not player or not Kowloon.inWorld() then return out end
    local here = player:K2_GetActorLocation()
    if not Kowloon.holds(here.X, here.Y) then return out end
    -- the stalls
    local K = kstall()
    if K and K.stalls then
        local all = {}
        pcall(function() all = K.stalls() or {} end)
        for _, s in pairs(all) do
            if type(s) == "table" then
                local x, y, z = s.sx or s.x, s.sy or s.y, s.sz or s.z
                if tonumber(x) and tonumber(y) and tonumber(z) then
                    out[#out + 1] = { kind = "home", x = x, y = y, z = z + 40, floor = z - Locate.STALL_UP, edge = true }
                end
            end
        end
    end
    -- the rented rooms
    for _, r in ipairs(Kowloon.rented()) do
        out[#out + 1] = { kind = "home", x = r.x, y = r.y, z = r.z, floor = r.floor, edge = true }
    end
    -- dead drops, clients and dealers in the city (one icon for markers at the same place)
    local seen = {}
    for _, a in ipairs(Core.actors(MARKER) or {}) do
        pcall(function()
            local c = a.markerCategory
            if c ~= CATEGORY_PERSON and c ~= CATEGORY_DROP then return end
            if c == CATEGORY_PERSON and a.MarkerTooltip:ToString() == PLAYER_TIP then return end
            local l = a:K2_GetActorLocation()
            if not Kowloon.zoneAt(l.X, l.Y) then return end
            local kind = "drop"
            if c == CATEGORY_PERSON then
                local name = a.MarkerName:ToString()
                local dealer = a.dealer == true or name:sub(-#DEALER_WORDS) == DEALER_WORDS
                kind = dealer and "dealer" or "client"
            end
            local key = string.format("%s %d %d %d", kind, math.floor(l.X / 50), math.floor(l.Y / 50), math.floor(l.Z / 100))
            if seen[key] then return end
            seen[key] = true
            if kind == "drop" then
                out[#out + 1] = { kind = kind, x = l.X, y = l.Y, z = l.Z + 60, floor = l.Z - Locate.DROP_UP, edge = true }
            else
                out[#out + 1] = { kind = kind, x = l.X, y = l.Y, z = l.Z + 70, floor = l.Z - Locate.PERSON_UP }
            end
        end)
    end
    return out
end

---------------------------------------------------------------- the widgets

local W = { hud = nil, pool = {}, tex = {} }

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset(path) end)
    if valid(o) then return o end
    pcall(function() LoadAsset((path:gsub("%.[^%.]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function rendering() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end

-- A small white arrowhead pointing right (+X), longer than it is wide so that it still says
-- where it points when it is turned; dark round the edge. Drawn once into a picture, line by
-- line, and turned as needed.
local function triangle(player)
    if valid(W.tri) then return W.tri end
    local ok, e = pcall(function()
        local white = asset(WHITE_TEX)
        local rt = Core.renderTarget(player, 64, 64, 2)
        rendering():ClearRenderTarget2D(player, rt, { R = 0, G = 0, B = 0, A = 0 })
        local canvas, size, ctx = {}, {}, {}
        rendering():BeginDrawCanvasToRenderTarget(player, rt, canvas, size, ctx)
        pcall(function()
            local function head(x0, x1, half, colour)
                for x = x0, x1 do
                    local h = half * (x1 - x) / (x1 - x0)
                    canvas.Canvas:K2_DrawLine({ X = x + 0.5, Y = 32 - h }, { X = x + 0.5, Y = 32 + h + 1 }, 1, colour)
                end
            end
            head(6, 60, 21, BLACK)
            head(10, 55, 17, { R = 1, G = 1, B = 1, A = 1 })
        end)
        rendering():EndDrawCanvasToRenderTarget(player, ctx)
        W.tri = rt
    end)
    if not ok then log("Locate: the point could not be drawn: %s", tostring(e)) end
    return W.tri
end

local function new(tree, kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end

local function image(tree, layer, texture, size, colour)
    local i = new(tree, "Image")
    if texture then
        pcall(function() i:SetBrushFromTexture(texture, false) end)
        pcall(function() i.Brush.ResourceObject = texture end)
    end
    pcall(function() i.Brush.ImageSize = { X = size, Y = size } end)
    i:SetColorAndOpacity(colour or WHITE)
    local slot = layer:AddChildToCanvas(i)
    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
    slot:SetAlignment({ X = 0.5, Y = 0.5 })
    slot:SetAutoSize(false)
    slot:SetSize({ X = size, Y = size })
    i:SetVisibility(COLLAPSED)
    return i, slot
end

local function label(tree, layer, font, size, alignX)
    local tb = new(tree, "TextBlock")
    pcall(function()
        local f = font.Font
        f.Size = size
        pcall(function()
            f.OutlineSettings.OutlineSize = 1
            f.OutlineSettings.OutlineColor = BLACK
        end)
        tb:SetFont(f)
    end)
    tb:SetColorAndOpacity({ SpecifiedColor = WHITE, ColorUseRule = 0 })
    local slot = layer:AddChildToCanvas(tb)
    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
    slot:SetAlignment({ X = alignX or 0.5, Y = 0 })
    slot:SetAutoSize(true)
    tb:SetVisibility(COLLAPSED)
    return tb, slot
end

-- One marker's widgets: icon, the point up or down and the floors, the distance, the point to
-- the side for one at the edge.
local function makeOne(player, st)
    local tree, layer, font = st.tree, st.layer, st.font
    local m = {}
    m.icon, m.iconSlot = image(tree, layer, nil, Locate.ICON)
    local tri = triangle(player)
    m.up, m.upSlot = image(tree, layer, tri, 16)
    m.side, m.sideSlot = image(tree, layer, tri, 24)
    m.floors, m.floorsSlot = label(tree, layer, font, 17, 0)
    m.dist, m.distSlot = label(tree, layer, font, 13, 0.5)
    m.all = { m.icon, m.up, m.side, m.floors, m.dist }
    m.shown, m.texts = false, {}
    Locate.stats.built = Locate.stats.built + 1
    return m
end

local function hideOne(m)
    if not m.shown then return end
    for _, w in ipairs(m.all) do pcall(function() w:SetVisibility(COLLAPSED) end) end
    m.shown, m.vis = false, {}
end

local function hideAll()
    for _, m in ipairs(W.pool) do hideOne(m) end
end

local function at(slot, x, y) slot:SetPosition({ X = x, Y = y }) end

-- (the engine has no SetRenderTransformAngle: the whole transform is set)
local function turn(w, angle)
    w:SetRenderTransform({ Translation = { X = 0, Y = 0 }, Scale = { X = 1, Y = 1 }, Shear = { X = 0, Y = 0 }, Angle = angle })
end

local function show(w, yes, m)
    local key = tostring(w:GetAddress())
    m.vis = m.vis or {}
    if m.vis[key] ~= yes then
        m.vis[key] = yes
        w:SetVisibility(yes and HIT_NOTHING or COLLAPSED)
    end
end

local function setText(m, which, s)
    if m.texts[which] ~= s then
        m.texts[which] = s
        m[which]:SetText(FText(s))
    end
end

---------------------------------------------------------------- every frame

local function cameraBasis(pc)
    local cm = pc.PlayerCameraManager
    local loc = cm:GetCameraLocation()
    local rot = cm:GetCameraRotation()
    local p, y = math.rad(rot.Pitch), math.rad(rot.Yaw)
    local cp, sp, cy, sy = math.cos(p), math.sin(p), math.cos(y), math.sin(y)
    return { x = loc.X, y = loc.Y, z = loc.Z },
        { cp * cy, cp * sy, sp },          -- forward
        { -sy, cy, 0 },                    -- right
        { -sp * cy, -sp * sy, cp }         -- up
end

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

-- One of the game's own windows is up (the map, the phone, the computer, a talk...), or the
-- game is paused: nothing is drawn over it. Looked at ten times a second.
local BUSY = { "inventoryOpen", "phoneUp", "computerOpen", "mapOpen", "saveScreenOpen", "isTrading", "inDialogue",
    "atWorkStation", "inAppartmentMode", "RenovationMode", "isLockpicking", "equipmentShopOpen", "beenCaught",
    "waiting", "sleepDialogue" }
local busyAt, busyNow = 0, false
local function busy(player)
    local now = os.clock()
    if now - busyAt < 0.1 then return busyNow end
    busyAt, busyNow = now, false
    for _, f in ipairs(BUSY) do
        local on = false
        pcall(function() on = player[f] == true end)
        if on then busyNow = true return true end
    end
    pcall(function() busyNow = Core.statics():IsGamePaused(player) == true end)
    return busyNow
end

local function frame()
    if #targets == 0 then
        hideAll()
        return
    end
    local player = World.player()
    if not player or not Hud.ready() then return end
    if busy(player) then
        hideAll()
        return
    end
    local st = Hud.state()
    if not st or not valid(st.layer) then return end
    if W.hud ~= st.address then W.hud, W.pool, W.tri = st.address, {}, nil end
    local pc = player:GetController()
    if not valid(pc) then return end
    local w, h = {}, {}
    pc:GetViewportSize(w, h)
    local pw, ph = tonumber(w.SizeX) or 1920, tonumber(h.SizeY) or 1080
    local scale = 1
    pcall(function() scale = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportScale(player) end)
    if type(scale) ~= "number" or scale <= 0 then scale = 1 end
    local uw, uh = pw / scale, ph / scale
    local cam, fwd, right, up = cameraBasis(pc)
    local me = player:K2_GetActorLocation()
    if not camHalf then pcall(function() camHalf = player.CapsuleComponent:GetScaledCapsuleHalfHeight() end) end
    local feet = me.Z - (camHalf or 90)
    local n = 0
    local placed = {}            -- where the icons held at the edge are, so that two do not lie on each other
    for _, t in ipairs(targets) do
        local d = { t.x - cam.x, t.y - cam.y, t.z - cam.z }
        local far = math.sqrt((t.x - me.X) ^ 2 + (t.y - me.Y) ^ 2 + (t.z - me.Z) ^ 2)
        if far >= Locate.NEAR then
            local ahead = dot(d, fwd)
            local sx, sy, onScreen = nil, nil, false
            if ahead > 10 then
                local out = {}
                local ok = pc:ProjectWorldLocationToScreen({ X = t.x, Y = t.y, Z = t.z }, out, false)
                if ok and tonumber(out.X) then
                    sx, sy = out.X / scale, out.Y / scale
                    onScreen = sx >= 0 and sx <= uw and sy >= 0 and sy <= uh
                end
            end
            if onScreen or t.edge then
                n = n + 1
                local m = W.pool[n]
                if not m then
                    m = makeOne(player, st)
                    W.pool[n] = m
                end
                local pointAngle = nil
                if not onScreen then
                    -- held at the screen's edge where it is, a point towards it: in front of the
                    -- player but above, below or beside the picture, where the picture would have
                    -- it; behind, at the side it is on
                    local dx, dy
                    if sx then
                        dx, dy = sx - uw / 2, sy - uh / 2
                    else
                        local across = dot(d, right)
                        local length = math.max(math.sqrt(dot(d, d)), 1)
                        dx = across < 0 and -1 or 1
                        dy = math.max(-0.6, math.min(0.6, -dot(d, up) / length))
                    end
                    local left, top = Locate.EDGE + 22, 70
                    local halfW, halfH = uw / 2 - left, (uh - 150 - top) / 2
                    local cy = top + halfH
                    local k = math.min(halfW / math.max(math.abs(dx), 0.001), halfH / math.max(math.abs(dy), 0.001))
                    sx, sy = uw / 2 + dx * k, cy + dy * k
                    sx = math.max(left, math.min(uw - left, sx))
                    sy = math.max(top, math.min(top + 2 * halfH, sy))
                    -- (clear of the game's task lines at the top left)
                    if sx < Locate.TASKS.x and sy < Locate.TASKS.y then
                        if sy <= top + 1 then sx = Locate.TASKS.x else sy = Locate.TASKS.y end
                    end
                    pointAngle = math.deg(math.atan(dy, dx))
                    -- (along the edge, past the ones already there)
                    local onSide = sx <= left + 1 or sx >= uw - left - 1
                    for _ = 1, 8 do
                        local hit = false
                        for _, q in ipairs(placed) do
                            if math.abs(q[1] - sx) < 64 and math.abs(q[2] - sy) < 70 then hit = true break end
                        end
                        if not hit then break end
                        if onSide then sy = sy + 72 else sx = sx + (sx < uw / 2 and 66 or -66) end
                    end
                    placed[#placed + 1] = { sx, sy }
                elseif sy then
                    sy = math.max(20, math.min(uh - 90, sy))
                end
                -- the icon
                local colour = COLOURS[t.kind]
                if m.kind ~= t.kind then
                    m.kind = t.kind
                    local tex = asset(ICONS[t.kind])
                    pcall(function() m.icon:SetBrushFromTexture(tex, false) end)
                    m.icon:SetColorAndOpacity(colour)
                end
                at(m.iconSlot, sx, sy)
                show(m.icon, true, m)
                -- the point towards it (one pointing down goes beside the icon, clear of the
                -- words under it)
                if pointAngle then
                    local r = math.rad(pointAngle)
                    local px, py = sx + math.cos(r) * 30, sy + math.sin(r) * 30
                    if pointAngle > 45 and pointAngle < 135 then px, py = sx + (math.cos(r) >= 0 and 30 or -30), sy + 8 end
                    at(m.sideSlot, px, py)
                    local rounded = math.floor(pointAngle / 3 + 0.5) * 3
                    if m.sideAngle ~= rounded then
                        m.sideAngle = rounded
                        turn(m.side, rounded)
                    end
                end
                show(m.side, pointAngle ~= nil, m)
                -- floors up or down
                local floors = math.floor((t.floor - feet) / Locate.STOREY + 0.5)
                local below = sy + Locate.ICON / 2 + 2
                if floors ~= 0 then
                    local s = tostring(math.abs(floors))
                    setText(m, "floors", s)
                    local textW = #s * 9
                    local x0 = sx - (17 + textW) / 2
                    at(m.upSlot, x0 + 7, below + 10)
                    at(m.floorsSlot, x0 + 17, below)
                    local angle = floors > 0 and -90 or 90
                    if m.upAngle ~= angle then
                        m.upAngle = angle
                        turn(m.up, angle)
                    end
                    below = below + 20
                end
                show(m.up, floors ~= 0, m)
                show(m.floors, floors ~= 0, m)
                setText(m, "dist", string.format("%dm", math.floor(far / 100 + 0.5)))
                at(m.distSlot, sx, below)
                show(m.dist, true, m)
                m.shown = true
            end
        end
    end
    for i = n + 1, #W.pool do hideOne(W.pool[i]) end
    Locate.stats.shown = n
end

Core.every(0.5, function()
    if not live() then return end
    if not on() then
        targets = {}
        return
    end
    local ok, list = pcall(gather)
    targets = ok and list or {}
    if not ok then log("Locate: %s", tostring(list)) end
end)

if LoopInGameThreadWithDelay then
    local failed = 0
    LoopInGameThreadWithDelay(1, function()
        if not live() then return true end
        local ok, e = pcall(frame)
        if not ok then
            failed = failed + 1
            if failed <= 3 then log("Locate: %s", tostring(e)) end
            pcall(hideAll)
        end
        return false
    end)
end

World.listen("stop", function()
    targets = {}
    pcall(hideAll)
end)
World.listen("start", function() targets, camHalf, W.pool, W.hud, W.tri = {}, nil, {}, nil, nil end)

function Locate.targets() return targets end

return Locate
