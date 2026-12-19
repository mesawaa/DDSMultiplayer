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
--     client icon in the map's green or orange, or, for a client a player has marked
--     (coop/marks.lua), in that player's colour as the map has it; only while they are in front
--     of the player;
--   - the other players in the city (coop/teammap.lua): the person icon in their own colour, at
--     the edge as well.
--   - in the third set (below): the nearest room of each game, poker, dice, blackjack and slot
--     machines, in the colour of its game, at the edge as well. Another room of the same game
--     takes the marker only once it is KEEP nearer than the one marked.
-- Under an icon: a point up or down with how many floors that is (nothing on the player's own
-- floor) and how far it is.
--
-- The key (config KowloonMarkersKey, "L"), in the city: a press goes to the next set of markers,
-- without the stalls and rented rooms -> everything -> everything and the game rooms -> ...; held for half a
-- second it puts the markers away, and a press brings them back as they were. The set and
-- whether they are away are kept (coop/colours.lua's preferences).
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

Locate.MODES = { "people", "all", "games" }
Locate.TITLES = { people = "KOWLOON: CLIENTS AND DEALERS", all = "KOWLOON: ALL", games = "KOWLOON: ALL + GAMBLING", off = "KOWLOON: MARKERS OFF" }
Locate.HOLD = 0.5               -- seconds the key is held to put the markers away
Locate.KEEP = 1500              -- a game room keeps its marker until another is this much nearer (15 m)
Locate.GAME_UP = 40             -- a game's icon above the keeper's place (90 over the floor)
Locate.SLOTS_UP = 130           -- a room of slot machines: its icon this far above its floor
Locate.NOTE_SECONDS = 1.6

Locate.STOREY = 300             -- a storey of the city's rooms, floor to floor (city.zone: 3 m)
Locate.NEAR = 250               -- nearer than this on the player's own floor, no icon
Locate.SCALE = 0.8              -- the size of everything drawn (icons, points, words, spacing)
Locate.ICON = 30 * Locate.SCALE -- the icon's size, in the units the screen is laid out in (1080 high)
Locate.EDGE = 34                -- how far from the screen's side an icon at the edge stands
Locate.TASKS = { x = 560, y = 320 }  -- the corner the game's task lines take (top left), kept free
-- where a client's or dealer's marker stands above the floor they stand on (a little above the
-- middle of the body)
Locate.PERSON_UP = 130
Locate.STALL_UP = 90            -- a store's place (and the safe on its counter) above its floor
Locate.DROP_UP = 0              -- a dead drop's marker stands on the ground
Locate.STAIRS = 3               -- stairs are marked for this many places at most (the nearest)
Locate.STAIR_UP = 120           -- the stairs' icon above the foot (or head) of the flight
Locate.STAIR_NEAR = 180         -- standing on the flight's end, no icon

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
    stall = { R = 1.0, G = 0.78, B = 0.0, A = 1 },
    client = { R = 0.0, G = 0.9271, B = 0.0701, A = 1 },
    dealer = { R = 0.8125, G = 0.3161, B = 0.0, A = 1 },
    drop = { R = 0.1, G = 0.85, B = 0.1, A = 1 },
}
-- the games' colours (sRGB as written, made linear for the widgets)
local function lin(hex)
    local function c(i)
        local v = tonumber(hex:sub(i, i + 1), 16) / 255
        return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    return { R = c(1), G = c(3), B = c(5), A = 1 }
end
COLOURS.poker, COLOURS.dice, COLOURS.blackjack, COLOURS.slots = lin("E2685C"), lin("E0B04A"), lin("5FD068"), lin("6FA8DC")
local GAMES = { "poker", "dice", "blackjack", "slots" }
local GAME_OF = { holdem = "poker", dice = "dice", blackjack = "blackjack" }     -- a keeper's trade -> its game
local ICONS = { stall = "stall", home = ICON_HOME, client = ICON_PERSON, dealer = ICON_PERSON, drop = ICON_DROP, player = ICON_PERSON,
    poker = "file", dice = "file", blackjack = "file", slots = "file", stair = "file" }
local function sc(v) return v * Locate.SCALE end
local CATEGORY_PERSON, CATEGORY_DROP = 3, 5
local WHITE = { R = 0.95, G = 0.95, B = 0.95, A = 1 }
local BLACK = { R = 0.02, G = 0.02, B = 0.02, A = 1 }

local function on()
    return World.extras() and Core.expansion and Core.expansion("Kowloon") and Core.experimental("KowloonLocator")
end

---------------------------------------------------------------- what to show

local targets = {}              -- { kind = stall|home|client|dealer|drop|player|<game>, x, y, z (the icon), floor (z of its floor), edge }
local camHalf = nil

local function kstall() local K = package.loaded["coop.kstall"] return type(K) == "table" and K or nil end

---------------------------------------------------------------- the set of markers

local Colours = require("coop.colours")

function Locate.mode()
    local m = Colours.pref("kowloonMarks")
    for _, known in ipairs(Locate.MODES) do if m == known then return m end end
    return "all"
end
function Locate.away() return Colours.pref("kowloonMarksOff") == true end

-- The game rooms of the city: { poker = { {x, y, floor, key} ... }, ... }, read again now and
-- then (the keepers' trades are known once coop/kshop.lua has the city's places, the slot rooms
-- once the city is built).
local rooms, roomsAt, roomsN = nil, -100, -1
local held = {}                 -- game -> the room marked now

local function gameRooms()
    local now = os.clock()
    if rooms and now - roomsAt < 5 then return rooms end
    roomsAt = now
    local out = { poker = {}, dice = {}, blackjack = {}, slots = {} }
    local KShop = package.loaded["coop.kshop"]
    if type(KShop) == "table" and KShop.places and KShop.tradeOf then
        pcall(function()
            for _, pl in ipairs(KShop.places() or {}) do
                local g = GAME_OF[KShop.tradeOf(pl)]
                if g then
                    local list = out[g]
                    list[#list + 1] = { x = pl.x, y = pl.y, z = pl.z + Locate.GAME_UP, floor = pl.z - 90, key = "p" .. pl.key }
                end
            end
        end)
    end
    pcall(function()
        for _, e in ipairs(Kowloon.venues("slots_") or {}) do
            local v = e.v
            out.slots[#out.slots + 1] = { x = v.x, y = v.y, z = v.floor + Locate.SLOTS_UP, floor = v.floor, key = "s" .. e.n }
        end
    end)
    local n = #out.poker + #out.dice + #out.blackjack + #out.slots
    if n ~= roomsN then
        roomsN = n
        log("Locate: game rooms: poker %d, dice %d, blackjack %d, slots %d", #out.poker, #out.dice, #out.blackjack, #out.slots)
    end
    rooms = out
    return out
end

-- The room of each game to mark: the nearest, but the one marked stays while it is no more than
-- KEEP further than the nearest.
local function nearestRooms(here, out)
    local all = gameRooms()
    for _, g in ipairs(GAMES) do
        local best, bestD, keep, keepD = nil, math.huge, nil, nil
        for _, r in ipairs(all[g]) do
            local d = math.sqrt((r.x - here.X) ^ 2 + (r.y - here.Y) ^ 2 + (r.z - here.Z) ^ 2)
            if d < bestD then best, bestD = r, d end
            if held[g] == r.key then keep, keepD = r, d end
        end
        local pick = best
        if keep and keepD <= bestD + Locate.KEEP then pick = keep end
        held[g] = pick and pick.key or nil
        if pick then
            out[#out + 1] = { kind = g, x = pick.x, y = pick.y, z = pick.z, floor = pick.floor, edge = true }
        end
    end
end

local function gather()
    local out = {}
    local player = Core.player()
    if not player or not Kowloon.inWorld() then return out end
    local here = player:K2_GetActorLocation()
    if not Kowloon.holds(here.X, here.Y) then return out end
    local mode = Locate.mode()
    local people = mode == "people"
    -- the stalls
    local K = kstall()
    if not people and K and K.stalls then
        local all = {}
        pcall(function() all = K.stalls() or {} end)
        for id, s in pairs(all) do
            if type(s) == "table" then
                local x, y, z = s.sx or s.x, s.sy or s.y, s.sz or s.z
                if tonumber(x) and tonumber(y) and tonumber(z) then
                    -- (in a shared world: in its owner's colour)
                    local colour = nil
                    pcall(function() colour = K.colourOf(id, s) end)
                    out[#out + 1] = { kind = "stall", x = x, y = y, z = z + 40, floor = z - Locate.STALL_UP, edge = true, colour = colour }
                end
            end
        end
    end
    -- the rented rooms
    for _, r in ipairs(people and {} or Kowloon.rented()) do
        -- (in the colour the player gave the hideout; not the ones they put away: coop/hideouts.lua)
        local H = package.loaded["coop.hideouts"]
        if not (type(H) == "table" and r.id and H.hidden(r.id)) then
            out[#out + 1] = { kind = "home", x = r.x, y = r.y, z = r.z, floor = r.floor, edge = true,
                colour = type(H) == "table" and r.id and H.colour(r.id) or nil }
        end
    end
    -- dead drops, clients and dealers in the city (one icon for markers at the same place)
    local marked = nil
    local Marks = package.loaded["coop.marks"]
    if type(Marks) == "table" and Marks.colourByName then pcall(function() marked = Marks.colourByName() end) end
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
                local name = a.MarkerName:ToString()
                if name:sub(-#DEALER_WORDS) == DEALER_WORDS then name = name:sub(1, -#DEALER_WORDS - 1) end
                local colour = marked and marked[name] or nil
                out[#out + 1] = { kind = kind, x = l.X, y = l.Y, z = l.Z + 70, floor = l.Z - Locate.PERSON_UP, colour = colour }
            end
        end)
    end
    -- the other players
    local Team = package.loaded["coop.teammap"]
    if type(Team) == "table" and type(Team.markers) == "table" and Team.colourOf then
        for id, a in pairs(Team.markers) do
            pcall(function()
                if not Core.alive(a) then return end
                local l = a:K2_GetActorLocation()
                if not Kowloon.zoneAt(l.X, l.Y) then return end
                local colour = Team.colourOf(id)
                out[#out + 1] = { kind = "player", x = l.X, y = l.Y, z = l.Z + 70, floor = l.Z - Locate.PERSON_UP, edge = true, colour = colour }
            end)
        end
    end
    -- the nearest room of each game
    if mode == "games" then nearestRooms(here, out) else held = {} end
    return out
end

---------------------------------------------------------------- the widgets

local W = { hud = nil, pool = {}, tex = {}, note = nil }
local gameIcon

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

-- The games' icons: the mod's own pictures (assets/kowloon/game_<game>.png), white, tinted.
gameIcon = function(player, game)
    local t = W.tex[game]
    if t and valid(t) then return t end
    local ok, made = pcall(function()
        local KRL = rendering()
        return KRL:ImportFileAsTexture2D(player, Core.MOD_DIR .. "/assets/kowloon/game_" .. game .. ".png")
    end)
    if ok and valid(made) then
        W.tex[game] = made
        return made
    end
    log("Locate: the icon of %s could not be read: %s", game, tostring(made))
    return asset(ICON_HOME)
end

local function new(tree, kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end

local function image(tree, layer, texture, size, colour)
    local i = new(tree, "Image")
    if texture then
        Core.setPicture(i, texture)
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
    m.up, m.upSlot = image(tree, layer, tri, sc(16))
    m.side, m.sideSlot = image(tree, layer, tri, sc(24))
    m.floors, m.floorsSlot = label(tree, layer, font, math.floor(sc(17) + 0.5), 0)
    m.dist, m.distSlot = label(tree, layer, font, math.floor(sc(13) + 0.5), 0.5)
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

-- (a slot that stays within a quarter of a pixel is not moved)
local lastAt = setmetatable({}, { __mode = "k" })
local function at(slot, x, y)
    local p = lastAt[slot]
    if p then
        if math.abs(p[1] - x) < 0.25 and math.abs(p[2] - y) < 0.25 then return end
        p[1], p[2] = x, y
    else
        lastAt[slot] = { x, y }
    end
    slot:SetPosition({ X = x, Y = y })
end

-- (the engine has no SetRenderTransformAngle: the whole transform is set)
local function turn(w, angle)
    w:SetRenderTransform({ Translation = { X = 0, Y = 0 }, Scale = { X = 1, Y = 1 }, Shear = { X = 0, Y = 0 }, Angle = angle })
end

local function show(w, yes, m)
    m.vis = m.vis or {}
    if m.vis[w] ~= yes then
        m.vis[w] = yes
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

-- The set just picked with the key, a moment at the top of the screen.
local note = nil                -- { text, till }
local function drawNote(st)
    local n = W.note
    if n and (not valid(n.w) or n.hud ~= W.hud) then n, W.note = nil, nil end
    if not note then
        if n and n.shown then
            pcall(function() n.w:SetVisibility(COLLAPSED) end)
            n.shown = false
        end
        return
    end
    if os.clock() > note.till then
        note = nil
        return drawNote(st)
    end
    if not n then
        local tb, slot = label(st.tree, st.layer, st.font, math.floor(sc(20) + 0.5), 0.5)
        slot:SetAnchors({ Minimum = { X = 0.5, Y = 0 }, Maximum = { X = 0.5, Y = 0 } })
        slot:SetPosition({ X = 0, Y = 120 })
        n = { w = tb, hud = W.hud }
        W.note = n
    end
    if n.text ~= note.text then
        n.text = note.text
        n.w:SetText(FText(note.text))
    end
    if not n.shown then
        n.w:SetVisibility(HIT_NOTHING)
        n.shown = true
    end
end

local view = { at = 0 }         -- the size of the picture, looked at twice a second
local function frame()
    if note or W.note then
        local st = Hud.state()
        if st and valid(st.layer) then
            if W.hud ~= st.address then W.hud, W.pool, W.tri, W.note = st.address, {}, nil, nil end
            pcall(drawNote, st)
        end
    end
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
    if W.hud ~= st.address then W.hud, W.pool, W.tri, W.note = st.address, {}, nil, nil end
    local pc = player:GetController()
    if not valid(pc) then return end
    local clock = os.clock()
    if clock >= view.at then
        view.at = clock + 0.5
        local w, h = {}, {}
        pc:GetViewportSize(w, h)
        local scale = 1
        pcall(function() scale = Core.object("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportScale(player) end)
        if type(scale) ~= "number" or scale <= 0 then scale = 1 end
        view.scale = scale
        view.uw, view.uh = (tonumber(w.SizeX) or 1920) / scale, (tonumber(h.SizeY) or 1080) / scale
    end
    local scale, uw, uh = view.scale, view.uw, view.uh
    local cam, fwd, right, up = cameraBasis(pc)
    local me = player:K2_GetActorLocation()
    if not camHalf then pcall(function() camHalf = player.CapsuleComponent:GetScaledCapsuleHalfHeight() end) end
    local feet = me.Z - (camHalf or 90)
    local n = 0
    local placed = {}            -- where the icons held at the edge are, so that two do not lie on each other
    for _, t in ipairs(targets) do
        local d = { t.x - cam.x, t.y - cam.y, t.z - cam.z }
        local far = math.sqrt((t.x - me.X) ^ 2 + (t.y - me.Y) ^ 2 + (t.z - me.Z) ^ 2)
        -- (near by on another floor it is still shown: it is not in sight)
        local otherFloor = math.floor((t.floor - feet) / Locate.STOREY + 0.5) ~= 0
        if (t.kind == "stair" and far >= Locate.STAIR_NEAR) or (t.kind ~= "stair" and (far >= Locate.NEAR or otherFloor)) then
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
                    local left, top = Locate.EDGE + sc(22), 70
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
                            if math.abs(q[1] - sx) < sc(64) and math.abs(q[2] - sy) < sc(70) then hit = true break end
                        end
                        if not hit then break end
                        if onSide then sy = sy + sc(72) else sx = sx + (sx < uw / 2 and sc(66) or -sc(66)) end
                    end
                    placed[#placed + 1] = { sx, sy }
                elseif sy then
                    sy = math.max(20, math.min(uh - 90, sy))
                end
                -- the icon
                -- (any colour: a player's, a marked client's; else the map's for its kind)
                local colour = t.colour or COLOURS[t.kind] or WHITE
                local look = string.format("%s %.3f %.3f %.3f %.3f", t.kind, colour.R, colour.G, colour.B, colour.A or 1)
                if m.look ~= look then
                    if m.kind ~= t.kind then
                        m.kind = t.kind
                        -- (the stalls' icon is the mod's own picture)
                        local tex = nil
                        if t.kind == "stall" then
                            local K = kstall()
                            pcall(function() tex = K.icon() end)
                        elseif ICONS[t.kind] == "file" then
                            tex = gameIcon(player, t.kind)
                        else
                            tex = asset(ICONS[t.kind])
                        end
                        pcall(function() m.icon:SetBrushFromTexture(tex, false) end)
                    end
                    m.look = look
                    m.icon:SetColorAndOpacity(colour)
                end
                at(m.iconSlot, sx, sy)
                show(m.icon, true, m)
                -- the point towards it (one pointing down goes beside the icon, clear of the
                -- words under it)
                if pointAngle then
                    local r = math.rad(pointAngle)
                    local px, py = sx + math.cos(r) * sc(30), sy + math.sin(r) * sc(30)
                    if pointAngle > 45 and pointAngle < 135 then px, py = sx + (math.cos(r) >= 0 and sc(30) or -sc(30)), sy + sc(8) end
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
                    local textW = #s * sc(9)
                    local x0 = sx - (sc(17) + textW) / 2
                    at(m.upSlot, x0 + sc(7), below + sc(10))
                    at(m.floorsSlot, x0 + sc(17), below)
                    local angle = floors > 0 and -90 or 90
                    if m.upAngle ~= angle then
                        m.upAngle = angle
                        turn(m.up, angle)
                    end
                    below = below + sc(20)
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

-- The stairs to take: a place on another part of the floors (most levels do not join the
-- towers) gets a second icon, in its colour, on the flight that is the first of the way there.
-- For the nearest few places; two places with the same first flight share the icon.
local KWalk = require("coop.kwalk")
local function stairs(list)
    if KWalk.step() ~= true then return end
    local player = Core.player()
    if not player then return end
    local here = player:K2_GetActorLocation()
    local feet = here.Z - (camHalf or 90)
    local byFar = {}
    for _, t in ipairs(list) do
        if t.kind ~= "stair" then
            byFar[#byFar + 1] = { t = t, d = (t.x - here.X) ^ 2 + (t.y - here.Y) ^ 2 + (t.floor - feet) ^ 2 }
        end
    end
    table.sort(byFar, function(a, b) return a.d < b.d end)
    KWalk.asked = 0
    local seen, made = {}, 0
    for _, e in ipairs(byFar) do
        if made >= Locate.STAIRS then break end
        local t = e.t
        local fl = KWalk.first(here.X, here.Y, feet, t.x, t.y, t.floor)
        if fl then
            made = made + 1
            if not seen[fl.id] then
                seen[fl.id] = true
                list[#list + 1] = { kind = "stair", x = fl.x, y = fl.y, z = fl.z + Locate.STAIR_UP, floor = t.floor, edge = true,
                    colour = t.colour or COLOURS[t.kind] }
            end
        end
    end
end
Locate.stairs = stairs

Core.every(0.5, function()
    if not live() then return end
    if not on() or Locate.away() then
        targets, held = {}, {}
        return
    end
    local ok, list = pcall(gather)
    if ok and #list > 0 then
        local fine, e = pcall(stairs, list)
        if not fine then log("Locate: stairs: %s", tostring(e)) end
    end
    targets = ok and list or {}
    if not ok then log("Locate: %s", tostring(list)) end
end)

if LoopInGameThreadWithDelay then
    local failed = 0
    LoopInGameThreadWithDelay(1, function()
        if not live() then return true end
        local a = Core.profile and os.clock()
        local ok, e = pcall(frame)
        if a then Core.mark("frame locate", os.clock() - a) end
        if not ok then
            failed = failed + 1
            if failed <= 3 then log("Locate: %s", tostring(e)) end
            pcall(hideAll)
        end
        return false
    end)
end

---------------------------------------------------------------- the key

local function KEY() return tostring(Core.config.KowloonMarkersKey or "L"):upper() end
local press = nil               -- { at } while the key is down and nothing has been done with it
local spent = false             -- the hold has done its work: nothing until the key is up

local function say(text) note = { text = text, till = os.clock() + Locate.NOTE_SECONDS } end

-- (a letter typed into the computer, a talk, the chat or one of the mod's screens is not the key)
local function typing(player)
    if Core.typing then return true end
    local busyNow = false
    pcall(function() busyNow = player.computerOpen == true or player.inDialogue == true or player.isTrading == true end)
    local Screen = package.loaded["coop.screen"]
    return busyNow or (type(Screen) == "table" and Screen.current ~= nil)
end

local function keyDown(player)
    if KEY() == "NONE" then return false end
    local down = false
    pcall(function()
        local Keys = require("coop.keys")
        down = player:GetController():IsInputKeyDown({ KeyName = FName(Keys.ue(KEY())) }) == true
    end)
    return down
end

function Locate.next()
    if Locate.away() then
        Colours.setPref("kowloonMarksOff", false)
        say(Locate.TITLES[Locate.mode()])
        return
    end
    local now, mode = Locate.mode(), nil
    for i, m in ipairs(Locate.MODES) do
        if m == now then mode = Locate.MODES[i % #Locate.MODES + 1] end
    end
    Colours.setPref("kowloonMarks", mode)
    held = {}
    say(Locate.TITLES[mode])
end

function Locate.putAway()
    Colours.setPref("kowloonMarksOff", true)
    targets, held = {}, {}
    say(Locate.TITLES.off)
end

-- A press: the mod's key events (none is missed however slow the frames are), or the key seen
-- going down between two frames (keys the events do not get). Only in the city: elsewhere the
-- key is left alone.
local function inTheCity(player)
    local inCity = false
    pcall(function()
        local l = player:K2_GetActorLocation()
        inCity = Kowloon.holds(l.X, l.Y) and Kowloon.inWorld()
    end)
    return inCity
end
local function pressed(name)
    if not live() or not on() or press or spent or KEY() ~= name then return end
    local player = World.player()
    if not player or World.joining or typing(player) then return end
    if inTheCity(player) then press = { at = os.clock() } end
end

-- (the key in config.lua, bound when the mod starts and again when MOD OPTIONS changes it)
local bound = {}
local function bindOwn()
    local name = KEY()
    if name == "NONE" or bound[name] or not Core.bindKey then return end
    bound[name] = true
    Core.bindKey(name, function() pressed(name) end)
end
pcall(bindOwn)

-- (let go before HOLD: the next set; held that long: away)
local wasDown = false
local lookAt, inCity = 0, false
Core.onTick(function()
    if not live() then return end
    -- (the key does nothing outside the city: whether the player is in it is looked at twice a second)
    if os.clock() >= lookAt then
        lookAt = os.clock() + 0.5
        pcall(bindOwn)
        local p = World.player()
        inCity = p ~= nil and inTheCity(p)
    end
    if not inCity and not press and not spent then wasDown = false return end
    local player = World.player()
    if not player or not on() then
        press, spent, wasDown = nil, false, false
        return
    end
    local down = keyDown(player)
    local rising = down and not wasDown
    wasDown = down
    if rising then pressed(KEY()) end
    if not press and not spent then return end
    if spent then
        if not down then spent = false end
        return
    end
    if not down then
        press = nil
        Locate.next()
    elseif os.clock() - press.at >= Locate.HOLD then
        press, spent = nil, true
        Locate.putAway()
    end
end)

World.listen("stop", function()
    targets = {}
    -- (a world that is gone took the icons with it: nothing of them is touched)
    if World.gone then W.pool, W.hud, W.tri, W.note = {}, nil, nil, nil return end
    pcall(hideAll)
end)
World.listen("start", function() targets, camHalf, W.pool, W.hud, W.tri = {}, nil, {}, nil, nil end)

function Locate.targets() return targets end
-- The rooms of the games marked for a player at `here` (the marked ones held as in play).
function Locate.pick(here)
    local out = {}
    nearestRooms(here, out)
    return out
end

return Locate
