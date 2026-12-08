-- DDS Scout, build mode: put the game's own meshes (and lamps) into the world, move them
-- about, and keep the result in a layout file.
--
-- How it works: every piece is a plain static-mesh actor spawned by this script. The piece
-- "in hand" follows the middle of the view: it rests on whatever the view meets (floor,
-- wall, another piece), or floats at a fixed distance when surface mode is off. A click
-- sets it down. A piece that is set down can be selected, nudged, turned, sized, copied
-- and deleted. Nothing is written into a save: the pieces are spawned again from the layout
-- file whenever a world is loaded.
--
-- Which piece the view points at is worked out here from the pieces' boxes, not asked of
-- the engine: many decoration meshes have no collision and no line trace finds them.
--
-- Keys are read from the player's own input, once a frame (S.keyDown, S.wheel: replaced by
-- tests). The catalog (catalog.lua) is the only part with a mouse pointer.

return function(S)

local U = S.util
local valid, alive = U.valid, U.alive

local B = { on = false, grid = 25, angle = 15, surface = true, axis = "yaw", shown = false }
B.config = {
    Reach = 3000,          -- how far the view looks for a surface to put the piece on
    Distance = 400,        -- how far in front a piece floats when nothing is met (or surface mode is off)
    RepeatDelay = 0.45,    -- a held key acts again after this long,
    RepeatEvery = 0.07,    -- and then this often
    MaxUndo = 60,
    SpawnBudget = 0.008,   -- seconds a frame given to putting a layout's pieces into a new world
    Nav = true,            -- the game's people can walk on what a layout adds (see "Navigation" below)
    NavSettle = 30,        -- seconds the navmesh keeps building after the last piece went in or out
    ShowHidden = false,    -- build mode shows a layout's collision-only pieces and lets the view pick them
    SaveAfter = 1.0,       -- seconds after the last change
    -- engine key names. Left alone: the game's own keys (W A S D, Q E, F, C, T, B, G, I, M,
    -- Tab, Space, Shift, Ctrl, 1-4), the ones its player Blueprint takes directly (Y H L
    -- F10 Escape) and the co-op mod's (F6-F9, V, U, P, Caps Lock, /).
    Catalog = "R", Place = "LeftMouseButton", PlaceKey = "Enter", Cancel = "RightMouseButton",
    Copy = "MiddleMouseButton", CopyKey = "N", Delete = "X", DeleteKey = "Delete",
    Undo = "Z", Fine = "LeftAlt",              -- Alt + Z: redo
    TurnLeft = "Comma", TurnRight = "Period",
    North = "Up", South = "Down", West = "Left", East = "Right", Raise = "PageUp", Lower = "PageDown",
    Bigger = "Equals", Smaller = "Hyphen", BiggerPad = "Add", SmallerPad = "Subtract",
    RadiusDown = "LeftBracket", RadiusUp = "RightBracket",
    Mark = "K", Group = "J",                   -- Alt + J: the group comes apart
    Lock = "Semicolon",                        -- the piece looked at (its group) can no longer be changed, or can again
    History = 40,                              -- dated copies kept of each layout (layouts/history)
    MaxMarkFrames = 40,
    -- the settings, in a row
    Grid = "Five", Angle = "Six", Axis = "Seven", Surface = "Eight", Solid = "Nine", Colour = "Zero",
}
B.KEYS_SHOWN = { Grid = "5", Angle = "6", Axis = "7", Surface = "8", Solid = "9", Colour = "0", Lock = ";" }
local GRIDS = { 0, 5, 10, 25, 50, 100 }
local ANGLES = { 5, 15, 45, 90 }
local AXES = { "yaw", "pitch", "roll" }
local COLOURS = { { 1, 1, 1, "white" }, { 1, 0.82, 0.6, "warm" }, { 1, 0.55, 0.25, "orange" }, { 1, 0.2, 0.15, "red" },
    { 0.35, 0.6, 1, "blue" }, { 0.4, 1, 0.5, "green" }, { 0.85, 0.4, 1, "purple" } }
local LIGHT_DEFAULT = { intensity = 800, radius = 600, r = 1, g = 0.82, b = 0.6 }
local MARKER = 6           -- half the size of a lamp's marker ball
-- one of the game's own windows has the keys
local BUSY = { "inventoryOpen", "phoneUp", "computerOpen", "mapOpen", "saveScreenOpen", "isTrading", "inDialogue",
    "atWorkStation", "inAppartmentMode", "RenovationMode", "isLockpicking", "equipmentShopOpen", "beenCaught",
    "waiting", "sleepDialogue" }
B.BUSY = BUSY

local json = dofile(S.dir .. "/Scripts/json.lua")

B.layout = { name = "main", pieces = {}, nextId = 1 }
B.sel = nil                -- the selected piece
B.carry = nil              -- { piece, new, before, lift } while a piece is in hand
B.hover = nil              -- the piece the view points at
B.recent = {}              -- mesh paths, newest first
B.marked = {}              -- piece id -> true: the pieces marked to be made a group
B.solo = nil               -- the selected piece was picked alone out of its group (Alt + click): it is moved without the rest
B.single = false           -- every pick is of one piece alone
B.modelStamp = {}          -- model name -> times saved this session (for the catalog's pictures)
local groupName = {}       -- group number -> the model it was saved as this session

local run = {}             -- id -> { actor, light } in the world being played (an actor piece's own actor is its "light")
local linkSoon = false     -- an actor piece came into the world: its references are put in
local linkActors, classOf  -- (below)
local hidden = {}          -- actor name -> { actor, hid, coll }: the world's actors the layout hides
local hideScanAt = nil     -- when the hide list is looked for next
local mids = {}            -- recipe -> the material made for it in this world
local world = nil          -- the world (S.gen) those belong to
local pending = nil        -- pieces still to be put into this world (nearest the player first)
local pendingAt = 1        -- the next of them
local inLayout, inLayoutN = {}, -1   -- the layout's pieces as a set (rebuilt when their number changes)
local frames = nil         -- { sel, hover }: the boxes drawn round pieces
local undo, redo = {}, {}
local dirtyAt = nil
local loaded = false       -- the state file and the layout have been read

---------------------------------------------------------------- small things

-- An object inside a map (its path has a ':', like ".../theCity.theCity:PersistentLevel.a_Walls4.
-- StaticMeshComponent0.MaterialInstanceDynamic_0") belongs to that map's level. The game unloads the city and
-- loads it again when a save is loaded from inside a game (or from the main menu after playing), and the engine
-- then frees everything of the old level while the world goes on: a piece that wears such an object, or a
-- reference kept to one, then points at freed memory, and the renderer crashes on it.
local function inMap(path) return type(path) == "string" and path:find(":", 1, true) ~= nil end

-- (a lookup that misses costs some 25 ms in this engine; every path is looked up once and kept, except an
-- object inside a map, which is never kept)
local assetCache = {}
local function asset(path)
    if type(path) ~= "string" then return nil end
    local o = assetCache[path]
    if o ~= nil then
        if o == false then return nil end
        if valid(o) then return o end
    end
    -- LoadAsset hands back an asset that is already loaded in ~0.05 ms; StaticFindObject takes ~11 ms
    -- for the same (and as long to find nothing)
    o = nil
    pcall(function() o = LoadAsset(path) end)
    if not valid(o) then
        o = nil
        pcall(function() o = StaticFindObject(path) end)
    end
    if inMap(path) then return valid(o) and o or nil end
    if valid(o) then assetCache[path] = o return o end
    assetCache[path] = false
    return nil
end
B.asset = asset

-- A material inside a map is never worn: what it is made of is read once, as plain values (its parent, an asset,
-- and the values set on it), and a piece gets a material of its own made from that, which does not go with the
-- map. A material the map does not have now (its level is out) gives nothing, and is looked for again in the
-- next world.
local recipes = {}          -- path inside a map -> { parent = asset path, s = {}, v = {}, t = {} } or false
local function pathOf(o)
    local full = nil
    pcall(function() full = o:GetFullName() end)
    return type(full) == "string" and full:match("^%S+%s+(.+)$") or nil
end
local function recipe(path)
    local r = recipes[path]
    if r ~= nil then return r or nil end
    local src = asset(path)
    r = false
    if src then
        pcall(function()
            local parent = pathOf(src.Parent)
            if not parent or inMap(parent) then return end
            local got = { parent = parent, s = {}, v = {}, t = {} }
            pcall(function()
                src.ScalarParameterValues:ForEach(function(_, e)
                    local v = e:get()
                    got.s[v.ParameterInfo.Name:ToString()] = v.ParameterValue
                end)
            end)
            pcall(function()
                src.VectorParameterValues:ForEach(function(_, e)
                    local v = e:get()
                    local c = v.ParameterValue
                    got.v[v.ParameterInfo.Name:ToString()] = { c.R, c.G, c.B, c.A }
                end)
            end)
            pcall(function()
                src.TextureParameterValues:ForEach(function(_, e)
                    local v = e:get()
                    local t = pathOf(v.ParameterValue)
                    if t and not inMap(t) then got.t[v.ParameterInfo.Name:ToString()] = t end
                end)
            end)
            r = got
        end)
    end
    recipes[path] = r
    return r or nil
end

-- A material to make other materials from: an asset as it is, a material inside a map by its parent.
local function baseMaterial(path)
    if not inMap(path) then return asset(path) end
    local r = recipe(path)
    return r and asset(r.parent) or nil
end

-- Puts the material at `path` on slot `slot` of a piece's component.
local function wear(c, slot, path)
    if type(path) ~= "string" or path == "" then return end
    if not inMap(path) then
        local m = asset(path)
        if m then pcall(function() c:SetMaterial(slot, m) end) end
        return
    end
    local r = recipe(path)
    local parent = r and asset(r.parent)
    if not parent then return end
    if next(r.s) == nil and next(r.v) == nil and next(r.t) == nil then
        pcall(function() c:SetMaterial(slot, parent) end)
        return
    end
    pcall(function()
        local m = c:CreateDynamicMaterialInstance(slot, parent, FName("ScoutMID"))
        for k, v in pairs(r.s) do m:SetScalarParameterValue(FName(k), v) end
        for k, v in pairs(r.v) do m:SetVectorParameterValue(FName(k), { R = v[1], G = v[2], B = v[3], A = v[4] }) end
        for k, v in pairs(r.t) do
            local t = asset(v)
            if t then m:SetTextureParameterValue(FName(k), t) end
        end
    end)
end

local function round(v, step)
    if not step or step <= 0 then return v end
    return math.floor(v / step + 0.5) * step
end

local function copy(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end

-- lamps and blueprint actors are held by a small ball (their marker), not a mesh. A spot is a
-- place somebody stands at ({ kind = "spot", name = "store" }): a post of a person's size
-- with a bar at head height on the side he looks to, seen in build mode only. Nothing of it
-- is in the world when the game is played: whoever wants to know where his man stands reads
-- the layout file (the co-op mod's people of the Bends do).
local function isMarker(p) return p.kind == "light" or p.kind == "actor" or p.kind == "spot" end
B.isMarker = isMarker
local SPOT = { ox = 0, oy = 0, oz = 0, ex = 22, ey = 22, ez = 88 }

local function shortName(p)
    if p.kind == "light" then return "Lamp" end
    if p.kind == "spot" then return "Spot " .. tostring(p.name or "?") end
    if p.kind == "actor" then return (p.name and (p.name .. " ") or "") .. ((p.cls or "?"):match("([^%./]+)$") or "?") end
    return (p.mesh or "?"):match("([^%./]+)$") or "?"
end
B.shortName = shortName

-- The piece's own axes in the world (the engine's rotation matrix).
local function axesOf(p)
    local P, Y, R = math.rad(p.pitch or 0), math.rad(p.yaw or 0), math.rad(p.roll or 0)
    local CP, SP, CY, SY, CR, SR = math.cos(P), math.sin(P), math.cos(Y), math.sin(Y), math.cos(R), math.sin(R)
    return {
        { CP * CY, CP * SY, SP },
        { SR * SP * CY - CR * SY, SR * SP * SY + CR * CY, -SR * CP },
        { -(CR * SP * CY + SR * SY), CY * SR - CR * SP * SY, CR * CP },
    }
end

local boundsOf = {}        -- mesh path -> { ox, oy, oz, ex, ey, ez }, unscaled
local function localBounds(p)
    if p.kind == "spot" then return SPOT end
    if isMarker(p) then return { ox = 0, oy = 0, oz = 0, ex = MARKER, ey = MARKER, ez = MARKER } end
    local b = boundsOf[p.mesh]
    if b then return b end
    b = { ox = 0, oy = 0, oz = 0, ex = 25, ey = 25, ez = 25 }
    local mesh = asset(p.mesh)
    if mesh then
        pcall(function()
            local got = mesh:GetBounds()
            local o, e = got.Origin, got.BoxExtent
            b = { ox = o.X, oy = o.Y, oz = o.Z, ex = e.X, ey = e.Y, ez = e.Z }
        end)
        boundsOf[p.mesh] = b
    end
    return b
end
B.localBounds = localBounds

-- An actor piece (a door, a trash can) is held by a small ball; its box is measured on the
-- actor itself, square to the map, and kept until the piece is turned.
local IDENTITY = { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } }
local actorBox = {}        -- piece id -> { key, actor, ok, ox, oy, oz, ex, ey, ez }
local actorOf              -- (below) the actor of an actor piece in this world
local function measured(p)
    local a = actorOf and actorOf(p)
    if not a then return nil end
    local key = string.format("%.1f|%.1f|%.1f", p.pitch or 0, p.yaw or 0, p.roll or 0)
    local c = actorBox[p.id]
    local address = a:GetAddress()
    if c and c.key == key and c.actor == address then return c.ok and c or nil end
    c = { key = key, actor = address, ok = false }
    pcall(function()
        local o, e = {}, {}
        a:GetActorBounds(false, o, e)
        o, e = o.Origin or o, e.BoxExtent or e
        local l = a:K2_GetActorLocation()
        if e.X and math.max(e.X, e.Y, e.Z) > 8 and math.max(e.X, e.Y, e.Z) < 1500 then
            c.ox, c.oy, c.oz, c.ex, c.ey, c.ez, c.ok = o.X - l.X, o.Y - l.Y, o.Z - l.Z, e.X, e.Y, e.Z, true
        end
    end)
    actorBox[p.id] = c
    return c.ok and c or nil
end

-- The piece's box in the world: centre, how far the centre is from the pivot, half sizes
-- along its own axes, and those axes.
local function boxOf(p)
    if p.kind == "actor" then
        local c = measured(p)
        if c then
            return { cx = p.x + c.ox, cy = p.y + c.oy, cz = p.z + c.oz, ox = c.ox, oy = c.oy, oz = c.oz, hx = c.ex, hy = c.ey, hz = c.ez, A = IDENTITY, world = true }
        end
    end
    local b, A = localBounds(p), axesOf(p)
    local sx, sy, sz = p.sx or 1, p.sy or 1, p.sz or 1
    if isMarker(p) then sx, sy, sz = 1, 1, 1 end
    local lx, ly, lz = b.ox * sx, b.oy * sy, b.oz * sz
    local ox = lx * A[1][1] + ly * A[2][1] + lz * A[3][1]
    local oy = lx * A[1][2] + ly * A[2][2] + lz * A[3][2]
    local oz = lx * A[1][3] + ly * A[2][3] + lz * A[3][3]
    return { cx = p.x + ox, cy = p.y + oy, cz = p.z + oz, ox = ox, oy = oy, oz = oz,
        hx = math.abs(b.ex * sx), hy = math.abs(b.ey * sy), hz = math.abs(b.ez * sz), A = A }
end
B.boxOf = boxOf

-- The pieces that move as one with p: its group, or p alone (also when it was picked alone
-- out of its group).
local function crew(p)
    if not p then return {} end
    if not p.grp or B.solo == p then return { p } end
    local out = {}
    for _, q in ipairs(B.layout.pieces) do if q.grp == p.grp then out[#out + 1] = q end end
    if #out == 0 then out[1] = p end
    return out
end
B.crew = crew

-- A dead drop's place on the map (its marker actor) names the container it belongs to: it
-- goes where the container goes when that is moved without it. `moved`: pieces moved already.
local function followers(p, moved)
    local out = {}
    if p.kind ~= "actor" or not p.name then return out end
    for _, q in ipairs(B.layout.pieces) do
        if q ~= p and not (moved and moved[q]) and q.kind == "actor" and type(q.props) == "table" and tostring(q.cls):find("smug_DeadDrop", 1, true) then
            local d = q.props.dropContainer
            if type(d) == "table" and d.ref == p.name then out[#out + 1] = q end
        end
    end
    return out
end

local function locked(list)
    for _, q in ipairs(list) do if q.lock then return true end end
    return false
end
local function refuse()
    S.say("Locked: unlock it first (" .. B.KEYS_SHOWN.Lock .. ").", 2)
    return false
end
B.locked = locked

-- The box round some pieces, square to the map: its middle and half sizes.
local function hull(list)
    local x0, y0, z0, x1, y1, z1 = 1e18, 1e18, 1e18, -1e18, -1e18, -1e18
    for _, p in ipairs(list) do
        local bx = boxOf(p)
        local A = bx.A
        for sx = -1, 1, 2 do
            for sy = -1, 1, 2 do
                for sz = -1, 1, 2 do
                    local a, b, c = sx * bx.hx, sy * bx.hy, sz * bx.hz
                    local x = bx.cx + a * A[1][1] + b * A[2][1] + c * A[3][1]
                    local y = bx.cy + a * A[1][2] + b * A[2][2] + c * A[3][2]
                    local z = bx.cz + a * A[1][3] + b * A[2][3] + c * A[3][3]
                    if x < x0 then x0 = x end
                    if x > x1 then x1 = x end
                    if y < y0 then y0 = y end
                    if y > y1 then y1 = y end
                    if z < z0 then z0 = z end
                    if z > z1 then z1 = z end
                end
            end
        end
    end
    return { cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, cz = (z0 + z1) / 2, hx = (x1 - x0) / 2, hy = (y1 - y0) / 2, hz = (z1 - z0) / 2, A = IDENTITY }
end
B.hull = hull

local pointsDirty = false
local function changed()
    dirtyAt = os.clock() + B.config.SaveAfter
    pointsDirty = true
end

---------------------------------------------------------------- actors

local function context() return S.player() end

-- The character, once the actors kept here are known to belong to its world (a new world is
-- taken up first), or nil when none of ours is controlled. Whatever touches actors from
-- outside the frame (keys, console, the catalog) asks this first: an actor of a world that
-- is gone must never be called.
local newWorld            -- (made further down)
local function ready()
    local p = S.player()
    if not p then return nil end
    S.noteWorld(p)
    if world ~= S.gen then newWorld() end
    return p
end
B.ready = ready

local tints = {}
-- A material that shows one flat colour whatever the light. Kept for the world when
-- something that lives as long as the world wears it (the frames, the studio walls); `fresh`
-- for things that come and go (a lamp's ball): a kept one could be collected with the last
-- of them and then be handed out again.
local function tint(player, key, r, g, b, fresh)
    local m = not fresh and tints[key]
    if m and valid(m.material) then return m.material end
    local KRL = U.object("/Script/Engine.Default__KismetRenderingLibrary")
    local KML = U.object("/Script/Engine.Default__KismetMaterialLibrary")
    local base = asset("/Paper2D/OpaqueUnlitSpriteMaterial.OpaqueUnlitSpriteMaterial")
    if not KRL or not KML or not base then return nil end
    local rt = KRL:CreateRenderTarget2D(player, 4, 4, 2)
    KRL:ClearRenderTarget2D(player, rt, { R = r, G = g, B = b, A = 1 })
    local material = KML:CreateDynamicMaterialInstance(player, base, FName("None"))
    material:SetTextureParameterValue(FName("SpriteTexture"), rt)
    if not fresh then tints[key] = { material = material, rt = rt } end
    return material
end
B.tint = tint

local function spawnMesh(player, path, x, y, z)
    local mesh = asset(path)
    if not mesh then return nil end
    local a = player:GetWorld():SpawnActor(StaticFindObject("/Script/Engine.StaticMeshActor"), { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then return nil end
    a:SetMobility(2)
    a.StaticMeshComponent:SetStaticMesh(mesh)
    return a
end
B.spawnMesh = spawnMesh

-- What a model's surface counts as for the game. The game looks at the physical material of what
-- the view line hits: a wall can be sprayed where it is "outerWall"; furniture of a rented hideout is
-- put on "floor", against "wall", under "ceiling". Most models a layout builds with have none of
-- these (the engine's default), so a house made of them could not be sprayed and a yard could not
-- be furnished. A piece's `phys` says what it is ("outerWall", "wall", "floor", "ceiling",
-- "tableTop", or "none" for as the model is). Without one it is worked out:
--   * inside the box of a hideout of the layout: a flat piece is floor (the yard's street as
--     much as a room's boards), an upright one wall, whatever the model has of its own;
--   * anywhere else, for models that have none of the game's own: an upright piece at least
--     2 m high and 2 m long is outer wall, unless its name says it is something else (plants,
--     fences of wire or bars, cars, lamps, signs ...).
-- The game's view line goes by a model's simple shape: a model without one cannot be given a
-- surface this way (the line goes through it).
local PHYS = { outerWall = "/Game/PhysicalMaterials/outerWallPhysMat.outerWallPhysMat", wall = "/Game/PhysicalMaterials/wallPhysMat.wallPhysMat",
    floor = "/Game/PhysicalMaterials/floorPhysMat.floorPhysMat", ceiling = "/Game/PhysicalMaterials/ceilingPhysMat.ceilingPhysMat",
    tableTop = "/Game/PhysicalMaterials/tableTopPhysMat.tableTopPhysMat" }
local NOT_WALLS = { "tree", "bush", "plant", "foliage", "grass", "ivy", "hedge", "juniper", "_das_", "lilac", "rosebush", "sage", "cotoneaster", "pine",
    "conifer", "tule", "cactus", "rock", "boulder", "cliff", "flatland", "landscape", "terrain", "hill", "mound", "car_", "_car", "vehicle", "truck",
    "caravan", "busstop", "van_", "wicket", "chain", "fenceindustrial", "fence_a", "construction_fence", "fence_d_wall", "parkfence", "bars", "grill",
    "railing", "lamp", "lantern", "lightgenerator", "traffic", "pole", "sign", "billboard", "bulletin", "poster", "antenna", "wire", "cable", "crane",
    "ladder", "stair", "scaffold", "tent", "tarp", "flag", "cloth", "curtain", "window", "door", "gates", "stationgate", "glass", "water", "sidewalk",
    "street", "road", "curb", "floor", "roof", "pipe", "barrel", "crate", "pallet", "dumpster", "trash", "bench", "table", "chair", "sofa", "tire",
    "tank", "silo", "slide", "swing" }
local ownPhys = {}          -- mesh path -> the name of the physical material its first cloth has
local function modelPhys(path)
    local have = ownPhys[path]
    if have then return have end
    have = "?"
    pcall(function()
        local mesh = asset(path)
        local m = mesh and mesh:GetMaterial(0)
        if m and m:IsValid() then have = m:GetPhysicalMaterial():GetFName():ToString() end
    end)
    ownPhys[path] = have
    return have
end
local hideBoxes = nil       -- the layout's hideout boxes: { x, y, z, hx, hy, hz }
local function hideouts()
    if hideBoxes then return hideBoxes end
    hideBoxes = {}
    for _, q in ipairs(B.layout.pieces) do
        if q.kind == "actor" and tostring(q.cls):find("rentAppartmentArea", 1, true) then
            local s = type(q.imp) == "table" and tostring(q.imp.areaSize or "") or ""
            local hx, hy, hz = s:match("X=([%d%.]+),Y=([%d%.]+),Z=([%d%.]+)")
            if hx then hideBoxes[#hideBoxes + 1] = { q.x, q.y, q.z, tonumber(hx), tonumber(hy), tonumber(hz) } end
        end
    end
    return hideBoxes
end
local function physOf(p)
    if p.kind ~= "mesh" or type(p.mesh) ~= "string" then return nil end
    if p.phys ~= nil then return PHYS[p.phys] and p.phys or nil end
    if p.solid == false then return nil end
    local own = modelPhys(p.mesh)
    local b = localBounds(p)
    local high = 2 * b.ez * (p.sz or 1)
    local long = math.max(2 * b.ex * (p.sx or 1), 2 * b.ey * (p.sy or 1))
    local level = math.abs(p.pitch or 0) < 20 and math.abs(p.roll or 0) < 20
    for _, h in ipairs(hideouts()) do
        if math.abs(p.x - h[1]) <= h[4] and math.abs(p.y - h[2]) <= h[5] and math.abs(p.z - h[3]) <= h[6] + 60 then
            if level and high < 60 and long >= 150 then
                if own ~= "floorPhysMat" and own ~= "ceilingPhysMat" and own ~= "tableTopPhysMat" then return "floor" end
            elseif level and high >= 150 and long >= 100 then
                if own == "DefaultPhysicalMaterial" or own == "outerWallPhysMat" then return "wall" end
            end
            return nil
        end
    end
    if own ~= "DefaultPhysicalMaterial" then return nil end
    -- (what is not drawn is no wall to spray on)
    if p.hidden then return nil end
    if not level or high < 200 or long < 200 then return nil end
    local name = p.mesh:lower()
    for _, word in ipairs(NOT_WALLS) do
        if name:find(word, 1, true) then return nil end
    end
    return "outerWall"
end
B.physOf = physOf
-- A piece that is not drawn (a border's unseen wall, a blocker) is never a wall to spray on, whatever its
-- model's own surface is: it gets the engine's plain kind, unless it was given a kind by hand or by the rules.
local PLAIN_PHYS = "/Engine/EngineMaterials/DefaultPhysicalMaterial.DefaultPhysicalMaterial"
local function applyPhys(p, a)
    local kind = physOf(p)
    pcall(function()
        local m = kind and asset(PHYS[kind]) or nil
        if not m and p.hidden and p.kind == "mesh" and p.phys == nil then m = asset(PLAIN_PHYS) end
        if m then
            a.StaticMeshComponent:SetPhysMaterialOverride(m)
        end
    end)
end

-- How far a model is drawn and whether it throws a shadow, by its size: a layout of thousands of
-- small things, each drawn from any distance and into every shadow pass, is what a sector costs
-- (measured: a frame in the Bends 18 to 22 ms, 12 to 13 with these). While building everything is
-- drawn from anywhere. DrawFar = { { up to this size, drawn to this distance }, ... } in cm (a model's
-- size is its longest side); models under ShadowFrom throw no shadow.
B.config.DrawFar = B.config.DrawFar or { { 100, 5000 }, { 300, 9000 }, { 600, 16000 } }
B.config.ShadowFrom = B.config.ShadowFrom or 150
B.config.LampFar = B.config.LampFar or 9000         -- a lamp of the layout shines for a viewer up to here
local function drawFar(p)
    if p.kind ~= "mesh" then return 0, 1e9 end
    local b = localBounds(p)
    local size = 2 * math.max(b.ex * (p.sx or 1), b.ey * (p.sy or 1), b.ez * (p.sz or 1))
    for _, tier in ipairs(B.config.DrawFar) do
        if size < tier[1] then return tier[2], size end
    end
    return 0, size
end
local function applyDraw(p, a)
    local far, size = drawFar(p)
    pcall(function()
        local c = a.StaticMeshComponent
        c:SetCullDistance(B.on and 0 or far)
        if size < B.config.ShadowFrom then c:SetCastShadow(false) end
    end)
end

local function applyLight(p, r)
    -- (an actor piece keeps its actor where a lamp keeps its light: it has nothing to set here)
    if not r or not valid(r.light) or (p and (p.kind == "actor" or p.kind == "spot")) then return end
    local c = r.light.LightComponent
    c:SetIntensity(p.intensity or LIGHT_DEFAULT.intensity)
    c:SetAttenuationRadius(p.radius or LIGHT_DEFAULT.radius)
    c:SetLightColor({ R = p.r or 1, G = p.g or 1, B = p.b or 1, A = 1 }, true)
end

-- Puts the piece's actor where its record says.
local function apply(p)
    local r = run[p.id]
    if not r or not alive(r.actor) then return false end
    local at, rot = { X = p.x, Y = p.y, Z = p.z }, { Pitch = p.pitch or 0, Yaw = p.yaw or 0, Roll = p.roll or 0 }
    r.actor:K2_SetActorLocationAndRotation(at, rot, false, {}, true)
    if p.kind == "spot" then
        -- (the bar: at chest height, out to the side he looks to)
        if alive(r.light) then
            local a = math.rad(p.yaw or 0)
            r.light:K2_SetActorLocationAndRotation({ X = p.x + math.cos(a) * 30, Y = p.y + math.sin(a) * 30, Z = p.z + 40 }, { Pitch = 0, Yaw = p.yaw or 0, Roll = 0 }, false, {}, true)
        end
    elseif isMarker(p) then
        if valid(r.light) then
            if p.spot or p.kind == "actor" then r.light:K2_SetActorLocationAndRotation(at, rot, false, {}, true)
            else r.light:K2_SetActorLocation(at, false, {}, true) end
        end
    else
        r.actor:SetActorScale3D({ X = p.sx or 1, Y = p.sy or 1, Z = p.sz or 1 })
    end
    return true
end

local function solidNow(p, on)
    local r = run[p.id]
    if not r or not alive(r.actor) then return end
    if isMarker(p) then on = false end
    pcall(function() r.actor:SetActorEnableCollision(on) end)
end

local leaveArrays           -- (below) an actor piece taken out of the world's arrays it was added to
-- (an actor the game's save keeps stays in the world unless its piece is taken out of the layout:
-- what it holds is not the layout's to throw away)
local function unspawn(p, forGood)
    local r = run[p.id]
    run[p.id] = nil
    if not r then return end
    if r.joined then pcall(leaveArrays, r) end
    pcall(function() if alive(r.actor) then r.actor:K2_DestroyActor() end end)
    if type(p.keep) == "table" and not forGood then return end
    pcall(function() if alive(r.light) then r.light:K2_DestroyActor() end end)
end

actorOf = function(p)
    local r = run[p.id]
    if r and p.kind == "actor" and valid(r.light) then return r.light end
    return nil
end

-- a Blueprint class by its path ("/Game/X/Y.Y_C"), loaded when it is not yet
classOf = function(path)
    if type(path) ~= "string" then return nil end
    local c = StaticFindObject(path)
    if valid(c) then return c end
    pcall(function() LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    c = StaticFindObject(path)
    if valid(c) then return c end
    return nil
end

-- A property of an object set from text, the way the engine reads a default (texts, vectors, arrays of objects).
local function importText(o, name, text)
    local done = false
    local c = o:GetClass()
    for _ = 1, 12 do
        if done or not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                if not done and p:GetFName():ToString() == name then
                    done = pcall(function() p:ImportText(text, p:ContainerPtrToValuePtr(o), 0, o) end)
                end
            end)
        end)
        local ok, super = pcall(function() return c:GetSuperStruct() end)
        if not ok then break end
        c = super
    end
    return done
end
local function pathOf(o)
    -- (class'path': a bare path is only looked for inside the importing object's own level)
    local full = o:GetFullName()
    local cls, path = full:match("^(%S+) (.+)$")
    return cls and (cls .. "'" .. path .. "'") or full
end
-- the objects an array property holds now
local function arrayObjects(o, name)
    local out = {}
    pcall(function()
        o[name]:ForEach(function(_, el)
            local a = el:get()
            if valid(a) then out[#out + 1] = a end
        end)
    end)
    return out
end
-- An array property made to hold these objects. (Imported as paths, objects of another level than the
-- holder's come out empty: the array is imported at its new length and every place set by hand.)
local function setArray(o, name, objects)
    local none = {}
    for i = 1, #objects do none[i] = "None" end
    if not importText(o, name, "(" .. table.concat(none, ",") .. ")") then return false end
    local ok = true
    for i, a in ipairs(objects) do
        if not pcall(function() o[name][i] = a end) then ok = false end
    end
    return ok
end
-- the world's own actor of a class whose properties are as `where` says (none: the first)
local function worldActor(cls, where)
    for _, a in ipairs(FindAllOf(cls) or {}) do
        local ok = false
        pcall(function()
            if a:IsValid() and not a:GetFullName():find("Default__", 1, true) then
                ok = true
                for k, v in pairs(where or {}) do
                    local have = a[k]
                    if type(have) == "userdata" then have = have:ToString() end
                    if have ~= v then ok = false end
                end
            end
        end)
        if ok then return a end
    end
    return nil
end

-- An actor piece the game's save keeps (keep = { property = value }): the actor of its class with
-- those values that is in the world already (the save brought it back, or it was left standing).
-- Of several, the one that holds something stays and the others go.
local function keptActor(p)
    local found = {}
    for _, a in ipairs(FindAllOf((p.cls or ""):match("([^%.]+)$") or "") or {}) do
        pcall(function()
            if a:IsValid() and not a:GetFullName():find("Default__", 1, true) then
                for k, v in pairs(p.keep) do
                    if a[k] ~= v then return end
                end
                found[#found + 1] = a
            end
        end)
    end
    local best = found[1]
    for _, a in ipairs(found) do
        local busy = false
        pcall(function() busy = a.retrieveTaskID > 0 end)
        if busy then best = a break end
    end
    for _, a in ipairs(found) do
        if a ~= best then pcall(function() a:K2_DestroyActor() end) end
    end
    return best
end

-- (looking through the world's objects for an actor is slow: each one is looked for once per world)
local hosts = {}
local function hostActor(cls, where)
    local key = cls
    for k, v in pairs(where or {}) do key = key .. "|" .. tostring(k) .. "=" .. tostring(v) end
    local a = hosts[key]
    if a and valid(a) then return a end
    a = worldActor(cls, where)
    hosts[key] = a
    return a
end

leaveArrays = function(r)
    if not valid(r.light) then return end
    local mine = r.light:GetAddress()
    for _, j in ipairs(r.joined) do
        if valid(j.host) then
            local keep = {}
            for _, x in ipairs(arrayObjects(j.host, j.prop)) do
                if x:GetAddress() ~= mine then keep[#keep + 1] = x end
            end
            setArray(j.host, j.prop, keep)
        end
    end
end

-- An actor piece's props may name another actor piece ({ ref = "name" }): that one's
-- actor is put into the property once both are in the world. Further, once those are in:
--   refs = { property = { "name", ... } }   an array property filled with those pieces' actors
--   join = { { cls =, prop =, where = } }   the actor added to an array of one of the world's own actors
--   call = { "function", ... }              the actor's own functions called (no arguments)
--   poke = { { cls =, fn = } }              that function called on every actor of a class in the world
linkActors = function()
    linkSoon = false
    local byName, known = {}, {}
    for _, q in ipairs(B.layout.pieces) do
        local r = run[q.id]
        if q.kind == "actor" and q.name then known[q.name] = true end
        if q.kind == "actor" and q.name and r and valid(r.light) then byName[q.name] = r.light end
    end
    for _, q in ipairs(B.layout.pieces) do
        local r = run[q.id]
        if q.kind == "actor" and r and valid(r.light) and not r.linked then
            local all = true
            for k, v in pairs(type(q.props) == "table" and q.props or {}) do
                if type(v) == "table" then
                    local o = byName[v.ref]
                    if o then pcall(function() r.light[k] = o end) else all = false end
                end
            end
            if all and type(q.refs) == "table" then
                for k, names in pairs(q.refs) do
                    local list = {}
                    -- (a name no piece of the layout has any more is left out; one whose actor is
                    -- not in the world yet is waited for)
                    for _, n in ipairs(names) do
                        local o = byName[n]
                        if o then list[#list + 1] = o elseif known[n] then all = false end
                    end
                    if all then setArray(r.light, k, list) end
                end
            end
            if all and type(q.join) == "table" then
                for _, j in ipairs(q.join) do
                    local host = hostActor(j.cls, j.where)
                    if host then
                        local list = arrayObjects(host, j.prop)
                        local mine, have = r.light:GetAddress(), false
                        for _, x in ipairs(list) do if x:GetAddress() == mine then have = true end end
                        r.joined = r.joined or {}
                        r.joined[#r.joined + 1] = { host = host, prop = j.prop }
                        if not have then
                            list[#list + 1] = r.light
                            if not setArray(host, j.prop, list) then
                                S.log("build: %s not added to %s.%s", tostring(q.name or q.cls), tostring(j.cls), tostring(j.prop))
                            end
                        end
                    else
                        all = false
                    end
                end
            end
            if all and type(q.call) == "table" then
                for _, f in ipairs(q.call) do pcall(function() r.light[f](r.light) end) end
            end
            -- listed = { cls =, prop =, prune = }: the actor's own name put into a list of names one of the world's
            -- actors keeps (what the game then takes as known already); names matching `prune` that belong to no
            -- actor of the layout now (the names this piece had in earlier sessions) are taken out
            if all and type(q.listed) == "table" then
                local host = hostActor(q.listed.cls)
                if host then
                    local mine = {}
                    for _, r2 in pairs(run) do
                        if valid(r2.light) then pcall(function() mine[r2.light:GetFName():ToString()] = true end) end
                    end
                    local me, names, have = r.light:GetFName():ToString(), {}, false
                    pcall(function()
                        host[q.listed.prop]:ForEach(function(_, el)
                            local s = el:get():ToString()
                            if s == me then have = true end
                            if not (q.listed.prune and s:match(q.listed.prune) and not mine[s]) then names[#names + 1] = s end
                        end)
                    end)
                    if not have then names[#names + 1] = me end
                    for i, s in ipairs(names) do names[i] = '"' .. s .. '"' end
                    if not importText(host, q.listed.prop, "(" .. table.concat(names, ",") .. ")") then
                        S.log("build: %s not listed in %s.%s", me, tostring(q.listed.cls), tostring(q.listed.prop))
                    end
                else
                    all = false
                end
            end
            if all and type(q.poke) == "table" then
                for _, k in ipairs(q.poke) do
                    for _, a in ipairs(FindAllOf(k.cls) or {}) do
                        pcall(function() if a:IsValid() then a[k.fn](a) end end)
                    end
                end
            end
            r.linked = all
            if not all then linkSoon = true end
        end
    end
end

local function spawn(p)
    local player = context()
    if not player then return false end
    if run[p.id] then unspawn(p) end
    local r = {}
    if p.kind == "light" then
        local a = spawnMesh(player, "/Engine/BasicShapes/Sphere.Sphere", p.x, p.y, p.z)
        if not a then return false end
        a:SetActorScale3D({ X = MARKER / 50, Y = MARKER / 50, Z = MARKER / 50 })
        a:SetActorEnableCollision(false)
        pcall(function()
            a.StaticMeshComponent:SetCastShadow(false)
            local m = tint(player, "lamp", 1, 0.85, 0.2, true)
            if m then a.StaticMeshComponent:SetMaterial(0, m) end
        end)
        if not B.on then a:SetActorHiddenInGame(true) end
        r.actor = a
        -- a spot lamp (p.spot) shines along its pitch/yaw/roll, like the game's street lanterns
        local cls = p.spot and "/Script/Engine.SpotLight" or "/Script/Engine.PointLight"
        local l = player:GetWorld():SpawnActor(StaticFindObject(cls), { X = p.x, Y = p.y, Z = p.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if valid(l) then
            local c = l.LightComponent
            c:SetMobility(2)
            c:SetCastShadows(false)
            if p.spot then
                pcall(function() c:SetInnerConeAngle(tonumber(p.inner) or 58) end)
                pcall(function() c:SetOuterConeAngle(tonumber(p.outer) or 80) end)
            end
            r.light = l
            applyLight(p, r)
            -- (not lit for a viewer far away: set on the component, which takes it when it is shown anew)
            pcall(function()
                local c = l.LightComponent
                c.MaxDrawDistance = B.config.LampFar
                c.MaxDistanceFadeRange = B.config.LampFar * 0.15
                c:SetVisibility(false, false)
                c:SetVisibility(true, false)
            end)
        end
    elseif p.kind == "spot" then
        -- (a thin post, so that whoever stands there is still seen; the bar comes out of his chest)
        local a = spawnMesh(player, "/Engine/BasicShapes/Cube.Cube", p.x, p.y, p.z)
        if not a then return false end
        a:SetActorScale3D({ X = 0.12, Y = 0.12, Z = SPOT.ez / 50 })
        a:SetActorEnableCollision(false)
        local nose = spawnMesh(player, "/Engine/BasicShapes/Cube.Cube", p.x, p.y, p.z)
        if nose then
            nose:SetActorScale3D({ X = 0.5, Y = 0.08, Z = 0.08 })
            nose:SetActorEnableCollision(false)
        end
        pcall(function()
            local m = tint(player, "spot", 1, 0.45, 0.05, true)
            for _, x in ipairs({ a, nose }) do
                x.StaticMeshComponent:SetCastShadow(false)
                if m then x.StaticMeshComponent:SetMaterial(0, m) end
            end
        end)
        if not B.on then
            a:SetActorHiddenInGame(true)
            if nose then nose:SetActorHiddenInGame(true) end
        end
        r.actor, r.light = a, nose
    elseif p.kind == "actor" then
        local a = spawnMesh(player, "/Engine/BasicShapes/Sphere.Sphere", p.x, p.y, p.z)
        if not a then return false end
        a:SetActorScale3D({ X = MARKER / 50, Y = MARKER / 50, Z = MARKER / 50 })
        a:SetActorEnableCollision(false)
        pcall(function()
            a.StaticMeshComponent:SetCastShadow(false)
            local m = tint(player, "actor", 0.3, 0.9, 1, true)
            if m then a.StaticMeshComponent:SetMaterial(0, m) end
        end)
        if not B.on then a:SetActorHiddenInGame(true) end
        r.actor = a
        local cls = classOf(p.cls)
        local o = nil
        local kept = type(p.keep) == "table"
        if cls and kept then
            pcall(function() o = keptActor(p) end)
            if valid(o) then
                pcall(function() o:K2_SetActorLocationAndRotation({ X = p.x, Y = p.y, Z = p.z }, { Pitch = p.pitch or 0, Yaw = p.yaw or 0, Roll = p.roll or 0 }, false, {}, true) end)
            end
        end
        if cls and not valid(o) then
            pcall(function() o = player:GetWorld():SpawnActor(cls, { X = p.x, Y = p.y, Z = p.z }, { Pitch = p.pitch or 0, Yaw = p.yaw or 0, Roll = p.roll or 0 }) end)
        end
        if valid(o) then
            -- a person (one of the game's characters) stands where the piece is put: left to the
            -- game he would fall, out of the world while the piece is in hand far below the map
            pcall(function()
                local mv = o.CharacterMovement
                if valid(mv) then
                    mv.GravityScale = 0
                    mv:SetMovementMode(0, 0)
                    r.person = true
                end
            end)
            -- nothing of it may go into the game's save (but a piece with `keep`: what it holds is saved with the game)
            if not kept then
                for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
                    pcall(function() local c = o[k] if valid(c) then c:K2_DestroyComponent(o) end end)
                end
            end
            if type(p.props) == "table" then
                for k, v in pairs(p.props) do
                    if type(v) ~= "table" then pcall(function() o[k] = v end) end
                end
            end
            if type(p.imp) == "table" then
                for k, v in pairs(p.imp) do
                    if not importText(o, k, tostring(v)) then S.log("build: %s.%s not set", tostring(p.cls), tostring(k)) end
                end
            end
            -- box = { "component", x, y, z }: a box component of the actor given these half extents (what the
            -- actor's own construction did with the values it had before the layout's were set)
            if type(p.box) == "table" then
                pcall(function() o[p.box[1]]:SetBoxExtent({ X = p.box[2], Y = p.box[3], Z = p.box[4] }, true) end)
            end
            -- boxes = { { "component", x, y, z, up }, ... }: several of them, each also set `up` over the actor's
            -- origin (the game's jump spots: both of their boxes are sized by a construction that has run already).
            -- They are seen while building.
            if type(p.boxes) == "table" then
                for _, b in ipairs(p.boxes) do
                    pcall(function()
                        local c = o[b[1]]
                        c:SetBoxExtent({ X = b[2], Y = b[3], Z = b[4] }, true)
                        if b[5] then c:K2_SetRelativeLocation({ X = 0, Y = 0, Z = b[5] }, false, {}, true) end
                        c:SetHiddenInGame(not B.on, false)
                    end)
                end
            end
            -- parts = { component = { mesh = path, scale = n, mat = path } }: a mesh component of the actor with
            -- another model, size or cloth (a searchable bin that looks like another container). With another
            -- model and no cloth named, the model's own cloth.
            if type(p.parts) == "table" then
                for name, part in pairs(p.parts) do
                    if type(part) == "table" then
                        pcall(function()
                            local c = o[name]
                            if type(part.mesh) == "string" then
                                local m = asset(part.mesh)
                                if m then
                                    c:SetStaticMesh(m)
                                    if type(part.mat) ~= "string" then
                                        for i = 0, 3 do pcall(function() c:SetMaterial(i, nil) end) end
                                    end
                                end
                            end
                            if tonumber(part.scale) then c:SetRelativeScale3D({ X = part.scale, Y = part.scale, Z = part.scale }) end
                            if type(part.mat) == "string" then wear(c, 0, part.mat) end
                        end)
                    end
                end
            end
            -- a spline road piece (the game's splineRoad Blueprints): its one spline mesh bent to the layout's curve
            -- (start, start tangent, end, end tangent in the actor's own space); walked on through the layout's
            -- own collision pieces
            if type(p.spline) == "table" and #p.spline == 12 then
                pcall(function()
                    local q = p.spline
                    o.BlueprintCreatedComponents:ForEach(function(_, el)
                        local c = el:get()
                        if valid(c) and c:GetClass():GetFName():ToString() == "SplineMeshComponent" then
                            c:SetCollisionEnabled(0)
                            c:SetStartAndEnd({ X = q[1], Y = q[2], Z = q[3] }, { X = q[4], Y = q[5], Z = q[6] },
                                { X = q[7], Y = q[8], Z = q[9] }, { X = q[10], Y = q[11], Z = q[12] }, true)
                        end
                    end)
                end)
            end
            r.light = o
            -- (a piece that is there without being seen: shown while building only)
            if p.ghost and not B.on then pcall(function() o:SetActorHiddenInGame(true) end) end
        elseif not p.missing then
            p.missing = true
            S.log("build: class not found: %s", tostring(p.cls))
        end
        linkSoon = true
    else
        local a = spawnMesh(player, p.mesh, p.x, p.y, p.z)
        if not a then
            if not p.missing then S.log("build: mesh not found: %s", tostring(p.mesh)) end
            p.missing = true
            return false
        end
        r.actor = a
        applyPhys(p, a)
        applyDraw(p, a)
        -- materials other than the mesh's own, by slot ("" keeps the mesh's own)
        if type(p.mats) == "table" then
            for i, path in ipairs(p.mats) do wear(a.StaticMeshComponent, i - 1, path) end
        end
        -- or a material made here from a base one with other textures, colours and numbers
        -- (mid = { base = path, tex = { Param = path }, vec = { Param = { r, g, b } }, num = { Param = n } }), on every slot
        if type(p.mid) == "table" and type(p.mid.base) == "string" then
            -- one material made per world and recipe, shared by every piece that asks for the same
            local key = json.encode(p.mid)
            local m = mids[key]
            if not valid(m) then
                m = nil
                local base = baseMaterial(p.mid.base)
                if base then
                    pcall(function()
                        m = a.StaticMeshComponent:CreateDynamicMaterialInstance(0, base, FName("ScoutMID"))
                        for k, v in pairs(p.mid.tex or {}) do
                            local t = asset(v)
                            if t then m:SetTextureParameterValue(FName(k), t) end
                        end
                        for k, v in pairs(p.mid.vec or {}) do
                            m:SetVectorParameterValue(FName(k), { R = v[1] or 1, G = v[2] or 1, B = v[3] or 1, A = v[4] or 1 })
                        end
                        for k, v in pairs(p.mid.num or {}) do m:SetScalarParameterValue(FName(k), v) end
                    end)
                    mids[key] = m
                end
            end
            if valid(m) then
                local n = 1
                pcall(function() n = a.StaticMeshComponent:GetNumMaterials() end)
                for slot = 0, math.max(0, n - 1) do
                    pcall(function() a.StaticMeshComponent:SetMaterial(slot, m) end)
                end
            end
        end
    end
    run[p.id] = r
    apply(p)
    solidNow(p, p.solid ~= false)
    -- an invisible piece: only its collision counts (a wall's real shape where the mesh's own is too coarse)
    if p.hidden and r.actor and p.kind ~= "light" and p.kind ~= "actor" then
        pcall(function() r.actor:SetActorHiddenInGame(not (B.on and B.config.ShowHidden == true)) end)
    end
    return true
end

---------------------------------------------------------------- the boxes round pieces

local function newFrame(player, key, r, g, b)
    local f = { bars = {}, shown = false, last = nil }
    local material = tint(player, key, r, g, b)
    for i = 1, 12 do
        local a = spawnMesh(player, "/Engine/BasicShapes/Cube.Cube", 0, 0, -90000)
        if not a then return nil end
        a:SetActorEnableCollision(false)
        pcall(function()
            a.StaticMeshComponent:SetCastShadow(false)
            if material then a.StaticMeshComponent:SetMaterial(0, material) end
        end)
        a:SetActorHiddenInGame(true)
        f.bars[i] = a
    end
    return f
end

local function hideFrame(f)
    if not f or not f.shown then return end
    f.shown, f.last = false, nil
    for _, a in ipairs(f.bars) do pcall(function() if alive(a) then a:SetActorHiddenInGame(true) end end) end
end

-- Draws the frame round a piece (round its whole group, unless `single`): twelve thin bars
-- along the edges of its box.
local function fitFrame(f, p, single)
    if not f then return end
    local list = single and { p } or ((B.carry and B.carry.group and B.carry.group[p]) and B.carry.list or crew(p))
    local bx, rot
    if #list > 1 then
        bx = hull(list)
        rot = { Pitch = 0, Yaw = 0, Roll = 0 }
    else
        bx = boxOf(p)
        rot = bx.world and { Pitch = 0, Yaw = 0, Roll = 0 } or { Pitch = p.pitch or 0, Yaw = p.yaw or 0, Roll = p.roll or 0 }
    end
    local key = string.format("%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f", bx.cx, bx.cy, bx.cz, bx.hx, bx.hy, bx.hz, rot.Pitch, rot.Yaw, rot.Roll)
    if f.shown and f.last == key then return end
    local A, h = bx.A, { bx.hx, bx.hy, bx.hz }
    local thick = math.max(0.5, math.min(5, 0.012 * math.max(h[1], h[2], h[3]) * 2))
    local n = 0
    for i = 1, 3 do
        local j, k = i % 3 + 1, (i + 1) % 3 + 1
        for sj = -1, 1, 2 do
            for sk = -1, 1, 2 do
                n = n + 1
                local a = f.bars[n]
                local x = bx.cx + sj * h[j] * A[j][1] + sk * h[k] * A[k][1]
                local y = bx.cy + sj * h[j] * A[j][2] + sk * h[k] * A[k][2]
                local z = bx.cz + sj * h[j] * A[j][3] + sk * h[k] * A[k][3]
                local s = { thick / 100, thick / 100, thick / 100 }
                s[i] = (2 * h[i] + thick) / 100
                if alive(a) then
                    a:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z }, rot, false, {}, true)
                    a:SetActorScale3D({ X = s[1], Y = s[2], Z = s[3] })
                    if not f.shown then a:SetActorHiddenInGame(false) end
                end
            end
        end
    end
    f.shown, f.last = true, key
end

local function ensureFrames(player)
    if frames then return end
    frames = {}
    local ok, e = pcall(function()
        frames.sel = newFrame(player, "sel", 0.15, 1, 0.25)
        frames.hover = newFrame(player, "hover", 1, 1, 1)
        frames.marks = {}
    end)
    if not ok then S.log("build: the frames could not be made: %s", tostring(e)) end
end

---------------------------------------------------------------- the layout file

local function layoutsDir() return S.dir .. "/layouts" end
local function layoutPath(name) return layoutsDir() .. "/" .. name .. ".json" end
local function statePath() return S.dir .. "/build_state.json" end

local FIELDS = { "id", "kind", "mesh", "x", "y", "z", "pitch", "yaw", "roll", "sx", "sy", "sz", "solid", "intensity", "radius", "r", "g", "b", "grp", "mats", "spot", "inner", "outer", "cls", "props", "name", "mid", "hidden", "spline", "imp", "refs", "join", "call", "keep", "poke", "hold", "listed", "box", "lock", "ghost", "boxes", "parts", "phys" }
local function record(p)
    local t = {}
    for _, f in ipairs(FIELDS) do t[f] = p[f] end
    for _, f in ipairs({ "x", "y", "z", "pitch", "yaw", "roll" }) do
        if t[f] then t[f] = math.floor(t[f] * 100 + 0.5) / 100 end
    end
    return t
end

local function writeFile(path, text)
    local f = io.open(path, "w")
    if not f then
        -- the folder is not there yet
        local dir = path:match("^(.*)/[^/]+$") or layoutsDir()
        pcall(function() os.execute('mkdir "' .. dir:gsub("/", "\\") .. '"') end)
        f = io.open(path, "w")
    end
    if not f then return false end
    f:write(text)
    f:close()
    return true
end

local function readFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("a")
    f:close()
    return text
end
B.writeFile, B.readFile, B.json = writeFile, readFile, json

function B.saveState()
    local recent = {}
    for i = 1, math.min(#B.recent, 24) do recent[i] = B.recent[i] end
    local f = io.open(statePath(), "w")
    if not f then return end
    f:write(json.encode({ layout = B.layout.name, shown = B.shown or B.heldOff == true, grid = B.grid, angle = B.angle, surface = B.surface, single = B.single == true, recent = recent }))
    f:close()
end

-- Dated copies of a layout: layouts/history/NAME_DATE_TIME_LABEL.json. One is written of the
-- file every session begins with, and before anything that changes the layout wholesale
-- (clearing it, loading an earlier copy), and by SAVE on the tool screen. The newest
-- B.config.History of a layout are kept.
local function historyDir() return layoutsDir() .. "/history" end
function B.history(name)
    name = name or B.layout.name
    local out = {}
    pcall(function()
        local pipe = io.popen('dir /b /o:-n "' .. historyDir():gsub("/", "\\") .. '\\' .. name .. '_*.json" 2>nul')
        if not pipe then return end
        for line in pipe:lines() do
            local file = line:match("^(.-)%.json$")
            local rest = file and file:sub(1, #name + 1) == name .. "_" and file:sub(#name + 2) or nil
            local date, time, label = (rest or ""):match("^(%d%d%d%d%-%d%d%-%d%d)_(%d%d%d%d%d%d)_?(.*)$")
            if date then out[#out + 1] = { file = file, date = date, time = time:sub(1, 2) .. ":" .. time:sub(3, 4), label = label } end
        end
        pipe:close()
    end)
    return out
end
local function keepHistory(name, label, text)
    if not text or #text == 0 then return false end
    local file = string.format("%s_%s_%s", name, os.date("%Y-%m-%d_%H%M%S"), label)
    if not writeFile(historyDir() .. "/" .. file .. ".json", text) then
        S.log("build: no copy could be written to %s", historyDir())
        return false
    end
    local all = B.history(name)
    for i = (tonumber(B.config.History) or 40) + 1, #all do os.remove(historyDir() .. "/" .. all[i].file .. ".json") end
    return file
end

local backedUp = {}
local function layoutText()
    local name = B.layout.name
    -- pieces in hand are written where they stood (new ones not at all)
    local lines = {}
    local c = B.carry
    for _, p in ipairs(B.layout.pieces) do
        local before = c and c.befores and c.befores[p.id]
        if c and c.group and c.group[p] then
            if not c.new and before then lines[#lines + 1] = json.encode(before) end
        else
            lines[#lines + 1] = json.encode(record(p))
        end
    end
    local hide = {}
    for _, h in ipairs(B.layout.hide or {}) do hide[#hide + 1] = json.encode({ name = h.name, cls = h.cls, level = h.level, at = h.at }) end
    return string.format('{"version":1,"name":%s,%s"pieces":[\n%s\n]}\n', json.encode(name),
        #hide > 0 and ('"hide":[' .. table.concat(hide, ",") .. '],\n') or "", table.concat(lines, ",\n"))
end

-- A dated copy of the layout as it is now.
function B.snapshotFile(label)
    label = tostring(label or "copy"):gsub("[^%w%-]", "")
    return keepHistory(B.layout.name, label, layoutText())
end

function B.save()
    dirtyAt = nil
    local name = B.layout.name
    local path = layoutPath(name)
    -- the file as it was when this session first touched it is kept beside it, and by date
    if not backedUp[name] then
        backedUp[name] = true
        local old = readFile(path)
        if old and #old > 0 then
            writeFile(layoutsDir() .. "/" .. name .. ".bak.json", old)
            keepHistory(name, "start", old)
        end
    end
    local text = layoutText()
    if not writeFile(path, text) then
        S.say("The layout could not be written to " .. path, 6)
        return false
    end
    B.saved = (B.saved or 0) + 1
    return true
end

local function readLayout(name)
    local text = readFile(layoutPath(name))
    local layout = { name = name, pieces = {}, nextId = 1, hide = {} }
    if not text or text == "" then return layout, false end
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" or type(data.pieces) ~= "table" then
        S.log("build: %s could not be read: %s", layoutPath(name), tostring(data))
        return layout, false
    end
    -- the world's own actors this layout hides: "Name" or { name = "Name", cls = "Class" }
    if type(data.hide) == "table" then
        for _, h in ipairs(data.hide) do
            if type(h) == "string" then h = { name = h } end
            if type(h) == "table" and type(h.name) == "string" then
                layout.hide[#layout.hide + 1] = { name = h.name, cls = type(h.cls) == "string" and h.cls or "Actor",
                    level = type(h.level) == "string" and h.level:match("^[%w_]+$") and h.level or nil,
                    at = type(h.at) == "table" and tonumber(h.at[1]) and tonumber(h.at[2]) and { tonumber(h.at[1]), tonumber(h.at[2]) } or nil }
            end
        end
    end
    for _, t in ipairs(data.pieces) do
        if type(t) == "table" and tonumber(t.x) and tonumber(t.y) and tonumber(t.z) and (t.kind == "light" or t.kind == "spot" or (t.kind == "actor" and type(t.cls) == "string") or type(t.mesh) == "string") then
            local p = record(t)
            p.kind = p.kind or "mesh"
            -- (a file written by hand may leave things out)
            p.pitch, p.yaw, p.roll = tonumber(p.pitch) or 0, tonumber(p.yaw) or 0, tonumber(p.roll) or 0
            p.sx, p.sy, p.sz = tonumber(p.sx) or 1, tonumber(p.sy) or 1, tonumber(p.sz) or 1
            if p.solid == nil then p.solid = true end
            p.grp = tonumber(p.grp)
            p.lock = p.lock == true or nil
            p.id = layout.nextId
            layout.nextId = layout.nextId + 1
            layout.pieces[#layout.pieces + 1] = p
        end
    end
    return layout, true
end

-- Changes to a layout that wait in a file beside it (layouts/NAME.edits.json) are made when the layout is
-- read, once: the layout is then saved (the file as it was goes to layouts/history first, as with every
-- first save of a session) and the edits file is moved to layouts/history with what became of each.
-- An edit names its piece by what it is and where it stands (`find` = { is = part of its model's or
-- class's path, x, y, z } or { name = its name }), never by its number: numbers change from load to load.
--   { op = "delete", find = ... }                      the piece goes
--   { op = "set", find = ..., set = { field = value }, props = { name = value } }   fields of it, properties of its actor
--   { op = "become", find = ..., piece = { ... } }     another piece in its place (its group and lock stay)
--   { op = "add", piece = { ... } }                    a new piece (not when one of that name is there)
-- An edit whose piece is not found, or found more than once, is left out and said so.
local function applyEdits(layout)
    local path = layoutsDir() .. "/" .. layout.name .. ".edits.json"
    local text = readFile(path)
    if not text or #text == 0 then return false end
    local ok, data = pcall(json.decode, text)
    local done, notes = 0, {}
    local function found(f)
        local got = {}
        if type(f) ~= "table" then return got end
        for i, p in ipairs(layout.pieces) do
            local same = true
            if f.name ~= nil and p.name ~= f.name then same = false end
            if same and f.is ~= nil and not tostring(p.mesh or p.cls or p.kind):find(tostring(f.is), 1, true) then same = false end
            if same and tonumber(f.x) and (math.abs(p.x - f.x) > 2 or math.abs(p.y - f.y) > 2 or math.abs(p.z - (tonumber(f.z) or p.z)) > 2) then same = false end
            if same then got[#got + 1] = i end
        end
        return got
    end
    local function fresh(t, like)
        local p = record(t)
        p.kind = p.kind or "mesh"
        p.pitch, p.yaw, p.roll = tonumber(p.pitch) or 0, tonumber(p.yaw) or 0, tonumber(p.roll) or 0
        p.sx, p.sy, p.sz = tonumber(p.sx) or 1, tonumber(p.sy) or 1, tonumber(p.sz) or 1
        if p.solid == nil then p.solid = true end
        if like then p.grp, p.lock = like.grp, like.lock end
        p.grp = tonumber(p.grp)
        p.id = layout.nextId
        layout.nextId = layout.nextId + 1
        return p
    end
    if ok and type(data) == "table" and type(data.edits) == "table" then
        for n, e in ipairs(data.edits) do
            local what = tostring(e.op) .. " " .. tostring(e.note or n)
            if e.op == "add" then
                if type(e.piece) ~= "table" or not tonumber(e.piece.x) then
                    notes[#notes + 1] = what .. ": no piece"
                elseif e.piece.name and #found({ name = e.piece.name }) > 0 then
                    notes[#notes + 1] = what .. ": there already"
                else
                    layout.pieces[#layout.pieces + 1] = fresh(e.piece)
                    done = done + 1
                    notes[#notes + 1] = what .. ": done"
                end
            else
                local got = found(e.find)
                if #got ~= 1 then
                    notes[#notes + 1] = string.format("%s: left out (%d pieces fit)", what, #got)
                elseif e.op == "delete" then
                    table.remove(layout.pieces, got[1])
                    done = done + 1
                    notes[#notes + 1] = what .. ": done"
                elseif e.op == "set" then
                    local p = layout.pieces[got[1]]
                    for k, v in pairs(type(e.set) == "table" and e.set or {}) do p[k] = v end
                    if type(e.props) == "table" then
                        local props = copy(type(p.props) == "table" and p.props or {})
                        for k, v in pairs(e.props) do props[k] = v end
                        p.props = props
                    end
                    done = done + 1
                    notes[#notes + 1] = what .. ": done"
                elseif e.op == "become" and type(e.piece) == "table" and tonumber(e.piece.x) then
                    layout.pieces[got[1]] = fresh(e.piece, layout.pieces[got[1]])
                    done = done + 1
                    notes[#notes + 1] = what .. ": done"
                else
                    notes[#notes + 1] = what .. ": not understood"
                end
            end
        end
    else
        notes[#notes + 1] = "the file could not be read as edits"
    end
    writeFile(string.format("%s/%s_%s_edits-made.txt", historyDir(), layout.name, os.date("%Y-%m-%d_%H%M%S")), table.concat(notes, "\n") .. "\n\n" .. text)
    os.remove(path)
    S.log("build: %d waiting changes made to the layout \"%s\" (%d could not be)", done, layout.name, #notes - done)
    for _, line in ipairs(notes) do if not line:find(": done", 1, true) then S.log("build:    %s", line) end end
    return done > 0
end

local function load()
    if loaded then return end
    loaded = true
    local text = readFile(statePath())
    local ok, st = pcall(json.decode, text or "")
    if ok and type(st) == "table" then
        if type(st.layout) == "string" and st.layout:match("^[%w_%-]+$") then B.layout.name = st.layout end
        B.shown = st.shown == true
        if tonumber(st.grid) then B.grid = tonumber(st.grid) end
        if tonumber(st.angle) then B.angle = tonumber(st.angle) end
        if st.surface == false then B.surface = false end
        B.single = st.single == true
        if type(st.recent) == "table" then
            for _, path in ipairs(st.recent) do if type(path) == "string" then B.recent[#B.recent + 1] = path end end
        end
    end
    B.layout = readLayout(B.layout.name)
    hideBoxes = nil
    if applyEdits(B.layout) then B.save() end
end

---------------------------------------------------------------- undo

local function snapshot()
    local s = { nextId = B.layout.nextId, pieces = {} }
    for i, p in ipairs(B.layout.pieces) do s.pieces[i] = record(p) end
    return s
end

local lastMark = { label = nil, at = 0 }
-- Call before changing anything. Changes of one kind made in quick succession (a held
-- key) are undone together.
local function mark(label)
    local now = os.clock()
    if label and label == lastMark.label and now - lastMark.at < 0.8 then
        lastMark.at = now
        return
    end
    lastMark.label, lastMark.at = label, now
    undo[#undo + 1] = snapshot()
    while #undo > B.config.MaxUndo do table.remove(undo, 1) end
    local old = redo
    redo = {}
    return old
end

-- Makes the world match a snapshot.
local function restore(s)
    local have = {}
    for _, p in ipairs(B.layout.pieces) do have[p.id] = p end
    local pieces = {}
    for i, t in ipairs(s.pieces) do
        local p = have[t.id]
        have[t.id] = nil
        if p then
            local same = p.mesh == t.mesh and p.kind == t.kind
            for _, f in ipairs(FIELDS) do p[f] = t[f] end
            if run[p.id] and same then
                apply(p)
                applyLight(p, run[p.id])
                solidNow(p, p.solid ~= false)
            elseif B.shown and world == S.gen then
                spawn(p)
            end
        else
            p = copy(t)
            if B.shown and world == S.gen then spawn(p) end
        end
        pieces[i] = p
    end
    for _, p in pairs(have) do unspawn(p) end
    B.layout.pieces, B.layout.nextId = pieces, s.nextId
    B.sel, B.hover, B.carry = nil, nil, nil
    B.marked = {}
    lastMark.label = nil
    changed()
end

function B.undo()
    if not ready() then return false end
    B.solo = nil
    if B.carry then B.cancel() return true end
    local s = table.remove(undo)
    if not s then S.say("Nothing to undo.", 2) return false end
    redo[#redo + 1] = snapshot()
    restore(s)
    S.say("Undone.", 2)
    return true
end

function B.redo()
    if not ready() or B.carry then return false end
    local s = table.remove(redo)
    if not s then S.say("Nothing to redo.", 2) return false end
    undo[#undo + 1] = snapshot()
    restore(s)
    S.say("Redone.", 2)
    return true
end

---------------------------------------------------------------- pieces

local function indexOf(p)
    for i, q in ipairs(B.layout.pieces) do if q == p then return i end end
    return nil
end

local function remember(path)
    for i = #B.recent, 1, -1 do if B.recent[i] == path then table.remove(B.recent, i) end end
    table.insert(B.recent, 1, path)
    while #B.recent > 24 do table.remove(B.recent) end
end

-- Where the view is and where it points.
local function aim(player, pc)
    local at, rot = U.eye(player, pc)
    local dx, dy, dz = U.direction(rot)
    return at, dx, dy, dz, rot
end

-- Where the piece in hand belongs right now (the first of a group in hand: the rest keep
-- their places beside it).
local function carryTarget(player, pc)
    local c = B.carry
    local p = c.piece
    local at, dx, dy, dz = aim(player, pc)
    local bx
    if #c.list > 1 then
        local h = hull(c.list)
        bx = { ox = h.cx - p.x, oy = h.cy - p.y, oz = h.cz - p.z, hx = h.hx, hy = h.hy, hz = h.hz, A = IDENTITY }
    else
        bx = boxOf(p)
    end
    local grid = S.keyDown(pc, B.config.Fine) and 0 or B.grid
    local hit = nil
    if B.surface then
        local reach = B.config.Reach
        hit = U.trace(player, at, { X = at.X + dx * reach, Y = at.Y + dy * reach, Z = at.Z + dz * reach }, true)
    end
    local ix, iy, iz, nx, ny, nz = nil, nil, nil, nil, nil, nil
    if hit then
        pcall(function()
            ix, iy, iz = hit.ImpactPoint.X, hit.ImpactPoint.Y, hit.ImpactPoint.Z
            nx, ny, nz = hit.ImpactNormal.X, hit.ImpactNormal.Y, hit.ImpactNormal.Z
        end)
    end
    if ix and nz then
        local A = bx.A
        local half = math.abs(nx * A[1][1] + ny * A[1][2] + nz * A[1][3]) * bx.hx
            + math.abs(nx * A[2][1] + ny * A[2][2] + nz * A[2][3]) * bx.hy
            + math.abs(nx * A[3][1] + ny * A[3][2] + nz * A[3][3]) * bx.hz
        local x, y, z = ix + nx * half - bx.ox, iy + ny * half - bx.oy, iz + nz * half - bx.oz
        -- the grid holds along the surface, never into or out of it (on a slope what the
        -- rounding moved toward or away from the surface is taken back)
        local ax, ay, az = math.abs(nx), math.abs(ny), math.abs(nz)
        if grid > 0 then
            local x0, y0, z0 = x, y, z
            if not (ax >= ay and ax >= az) then x = round(x, grid) end
            if not (ay > ax and ay >= az) then y = round(y, grid) end
            if not (az > ax and az > ay) then z = round(z, grid) end
            local off = (x - x0) * nx + (y - y0) * ny + (z - z0) * nz
            x, y, z = x - off * nx, y - off * ny, z - off * nz
        end
        c.onSurface = true
        -- (PgUp / PgDn: straight up or down from where it rests)
        return x, y, z + (c.lift or 0)
    end
    local d = B.config.Distance
    local x, y, z = at.X + dx * d - bx.ox, at.Y + dy * d - bx.oy, at.Z + dz * d - bx.oz
    c.onSurface = false
    return round(x, grid), round(y, grid), round(z, grid) + (c.lift or 0)
end

-- Pieces into the hand. `new`: they were made just now (put back = thrown away).
local function holdAll(list, new, oldRedo)
    local c = { piece = list[1], list = list, group = {}, befores = {}, new = new, lift = 0, redo = oldRedo }
    for _, q in ipairs(list) do
        c.group[q] = true
        if not new then c.befores[q.id] = record(q) end
        solidNow(q, false)
    end
    B.carry = c
    B.sel = c.piece
    for _, q in ipairs(list) do B.marked[q.id] = nil end
    return c
end

local function nextGroup()
    local n = 0
    for _, q in ipairs(B.layout.pieces) do if q.grp and q.grp > n then n = q.grp end end
    return n + 1
end

-- New pieces into the hand, as one. `specs` are records (kind, mesh, place, turn, size,
-- lamp settings); a spec without a place is put under the character until the next frame.
local function takeSet(specs, grp)
    local player = ready()
    if not player then return false end
    if not B.on then B.start() end
    if B.carry then B.cancel() end
    local at = player:K2_GetActorLocation()
    local oldRedo = mark(nil)
    local list = {}
    for _, spec in ipairs(specs) do
        local p = record(spec)
        p.kind = p.kind or "mesh"
        local ok = true
        if p.kind == "light" then
            for k, v in pairs(LIGHT_DEFAULT) do if p[k] == nil then p[k] = v end end
        elseif p.kind == "actor" then
            ok = type(p.cls) == "string"
        elseif p.kind == "spot" then
            ok = true
        elseif not asset(p.mesh or "") then
            ok = false
            if #specs == 1 then S.say("No such mesh: " .. tostring(p.mesh), 5) end
        end
        if ok then
            if not tonumber(spec.x) then p.x, p.y, p.z = at.X, at.Y, at.Z - 50000 end
            p.pitch, p.yaw, p.roll = p.pitch or 0, p.yaw or 0, p.roll or 0
            p.sx, p.sy, p.sz = p.sx or 1, p.sy or 1, p.sz or 1
            if p.solid == nil then p.solid = true end
            p.grp = grp
            p.id = B.layout.nextId
            B.layout.nextId = p.id + 1
            B.layout.pieces[#B.layout.pieces + 1] = p
            if spawn(p) then
                list[#list + 1] = p
                if not isMarker(p) then remember(p.mesh) end
            else
                table.remove(B.layout.pieces)
            end
        end
    end
    if #list == 0 then
        table.remove(undo)
        if oldRedo then redo = oldRedo end
        S.say("That could not be made.", 4)
        return false
    end
    -- (a group of one is no group)
    if #list == 1 then list[1].grp = nil end
    -- (pieces put back keep the redo list as it was)
    holdAll(list, true, oldRedo)
    return true
end

-- A new piece into the hand. `spec` is { kind = "mesh", mesh = path } or { kind = "light" };
-- other fields (turn, size, lamp settings) are kept.
function B.take(spec)
    local s = copy(spec)
    s.x, s.y, s.z, s.id, s.grp = nil, nil, nil, nil, nil
    return takeSet({ s }, nil)
end

-- What is in hand is set down where it is.
function B.place()
    local c = B.carry
    if not c then return false end
    B.carry = nil
    for _, q in ipairs(c.list) do solidNow(q, q.solid ~= false) end
    if #c.list == 1 and c.onSurface then
        local q = c.list[1]
        local _, d = B.pointKind(q)
        -- (a person: his middle is half his height over the ground)
        local up = d and d.up or nil
        local r = run[q.id]
        if not up and r and r.person and valid(r.light) then
            pcall(function() up = r.light.CapsuleComponent:GetScaledCapsuleHalfHeight() + 2 end)
        end
        local player = up and ready()
        if player then
            local hit = U.trace(player, { X = q.x, Y = q.y, Z = q.z + 60 }, { X = q.x, Y = q.y, Z = q.z - 600 }, true)
            local ground = nil
            if hit then pcall(function() ground = hit.ImpactPoint.Z end) end
            if ground then
                q.z = math.floor(ground + up + 0.5)
                apply(q)
            end
        end
    end
    if not c.new then
        for _, q in ipairs(c.list) do
            local before = c.befores[q.id]
            for _, f in ipairs(before and followers(q, c.group) or {}) do
                f.x, f.y, f.z = f.x + q.x - before.x, f.y + q.y - before.y, f.z + q.z - before.z
                apply(f)
            end
        end
    end
    B.sel = c.piece
    lastMark.label = nil
    changed()
    return true
end

-- What is in hand goes back where it was (new pieces are thrown away).
function B.cancel()
    local c = B.carry
    if not c then return false end
    B.carry = nil
    for _, p in ipairs(c.list) do
        if c.new then
            unspawn(p)
            local i = indexOf(p)
            if i then table.remove(B.layout.pieces, i) end
            if B.sel == p then B.sel = nil end
        else
            local before = c.befores[p.id]
            if before then for _, f in ipairs(FIELDS) do p[f] = before[f] end end
            apply(p)
            applyLight(p, run[p.id])
            solidNow(p, p.solid ~= false)
        end
    end
    table.remove(undo)
    if c.redo then redo = c.redo end
    lastMark.label = nil
    return true
end

-- A piece that stands somewhere is picked up, with the rest of its group.
function B.grab(p)
    if B.carry or not p or not indexOf(p) then return false end
    if locked(crew(p)) then return refuse() end
    local oldRedo = mark(nil)
    holdAll(crew(p), false, oldRedo)
    B.sel = p
    B.carry.piece = p
    return true
end

-- A copy of a piece (of its whole group) into the hand.
function B.copyOf(p)
    if not p then return false end
    local list = crew(p)
    local specs = {}
    -- (the piece copied from leads, so the copy sits on the view as the piece did)
    table.sort(list, function(a, b) return (a == p and 0 or 1) < (b == p and 0 or 1) end)
    for i, q in ipairs(list) do
        local s = record(q)
        s.id, s.grp = nil, nil
        specs[i] = s
    end
    if #specs == 1 then specs[1].x, specs[1].y, specs[1].z = nil, nil, nil end
    return takeSet(specs, #specs > 1 and nextGroup() or nil)
end

function B.delete(p)
    if not p then return false end
    local c = B.carry
    local list
    if c and c.group[p] then
        if c.new then return B.cancel() end
        -- (pieces in hand: the pick-up and the delete are one step to undo)
        list = c.list
        B.carry = nil
    else
        list = crew(p)
        if locked(list) then return refuse() end
        mark(nil)
    end
    for _, q in ipairs(list) do
        unspawn(q, true)
        local i = indexOf(q)
        if i then table.remove(B.layout.pieces, i) end
        if B.sel == q then B.sel = nil end
        if B.hover == q then B.hover = nil end
        B.marked[q.id] = nil
    end
    changed()
    return true
end

local function carried(p) return B.carry ~= nil and B.carry.group[p] == true end

-- Moves a piece that stands somewhere, with its group (what is in hand is moved by its
-- lift instead).
function B.nudge(p, dx, dy, dz)
    if not p then return false end
    if carried(p) then
        B.carry.lift = (B.carry.lift or 0) + dz
        return true
    end
    local list = crew(p)
    if locked(list) then return refuse() end
    mark("nudge" .. p.id)
    local moved = {}
    for _, q in ipairs(list) do moved[q] = true end
    for _, q in ipairs(list) do
        q.x, q.y, q.z = q.x + dx, q.y + dy, q.z + dz
        apply(q)
        for _, f in ipairs(followers(q, moved)) do
            moved[f] = true
            f.x, f.y, f.z = f.x + dx, f.y + dy, f.z + dz
            apply(f)
        end
    end
    changed()
    return true
end

-- A group turns flat only, about the middle of its box.
function B.turn(p, degrees, axis)
    if not p then return false end
    axis = axis or B.axis
    local held = carried(p)
    local list = held and B.carry.list or crew(p)
    if #list > 1 and axis ~= "yaw" then
        S.say("A group turns flat only (" .. B.KEYS_SHOWN.Axis .. ": about yaw).", 3)
        return false
    end
    if not held and locked(list) then return refuse() end
    if not held then mark("turn" .. p.id) end
    local function spin(q)
        local v = ((q[axis] or 0) + degrees) % 360
        if math.abs(v - 360) < 0.001 then v = 0 end
        q[axis] = v
    end
    if #list == 1 then
        spin(p)
        if not held then apply(p) end
    else
        local h = hull(list)
        local cs, sn = math.cos(math.rad(degrees)), math.sin(math.rad(degrees))
        for _, q in ipairs(list) do
            local ox, oy = q.x - h.cx, q.y - h.cy
            q.x, q.y = h.cx + ox * cs - oy * sn, h.cy + ox * sn + oy * cs
            spin(q)
            apply(q)
        end
    end
    if not held then changed() end
    return true
end

-- A group is sized about the middle of the bottom of its box (it stays standing where it stood).
function B.resize(p, factor)
    if not p then return false end
    local held = carried(p)
    local list = held and B.carry.list or crew(p)
    if #list == 1 and isMarker(p) then return false end
    if not held and locked(list) then return refuse() end
    if not held then mark("size" .. p.id) end
    local function f(v) return math.max(0.01, math.min(200, (v or 1) * factor)) end
    if #list == 1 then
        p.sx, p.sy, p.sz = f(p.sx), f(p.sy), f(p.sz)
        apply(p)
    else
        local h = hull(list)
        local ax, ay, az = h.cx, h.cy, h.cz - h.hz
        for _, q in ipairs(list) do
            q.x, q.y, q.z = ax + (q.x - ax) * factor, ay + (q.y - ay) * factor, az + (q.z - az) * factor
            if not isMarker(q) then q.sx, q.sy, q.sz = f(q.sx), f(q.sy), f(q.sz) end
            apply(q)
        end
    end
    if not held then changed() end
    return true
end

-- Sets fields of a piece outright (console: move, rot, scale, light).
function B.set(p, fields)
    if not p or not ready() then return false end
    local held = carried(p)
    if not held and p.lock then return refuse() end
    if not held then mark(nil) end
    for k, v in pairs(fields) do p[k] = v end
    apply(p)
    applyLight(p, run[p.id])
    if not held then changed() end
    return true
end

function B.lamp(p, what, step)
    if not p or p.kind ~= "light" then return false end
    local held = carried(p)
    if not held and p.lock then return refuse() end
    if not held then mark("lamp" .. p.id) end
    if what == "intensity" then
        p.intensity = math.max(10, math.min(200000, math.floor((p.intensity or LIGHT_DEFAULT.intensity) * step + 0.5)))
    elseif what == "radius" then
        p.radius = math.max(50, math.min(20000, math.floor((p.radius or LIGHT_DEFAULT.radius) * step + 0.5)))
    elseif what == "colour" then
        local at = 0
        for i, c in ipairs(COLOURS) do
            if math.abs(c[1] - (p.r or 1)) < 0.01 and math.abs(c[2] - (p.g or 1)) < 0.01 and math.abs(c[3] - (p.b or 1)) < 0.01 then at = i end
        end
        local c = COLOURS[at % #COLOURS + 1]
        p.r, p.g, p.b = c[1], c[2], c[3]
    end
    applyLight(p, run[p.id])
    if not held then changed() end
    return true
end

function B.toggleSolid(p)
    if not p then return false end
    local held = carried(p)
    local list = held and B.carry.list or crew(p)
    if #list == 1 and isMarker(p) then return false end
    if not held and locked(list) then return refuse() end
    if not held then mark(nil) end
    local on = p.solid == false
    for _, q in ipairs(list) do
        if not isMarker(q) then
            q.solid = on
            if not held then solidNow(q, on) end
        end
    end
    if not held then changed() end
    S.say(on and "Solid: you bump into it." or "Not solid: you walk through it.", 3)
    return true
end

---------------------------------------------------------------- the game's points

-- Points the game sends people to are actor pieces with a keeper: another actor piece that
-- holds the list of them (by name).
--   sale     where a client waits for the player           kept by the sale area
--   patrol   where the police walk                         kept by the patrol area
--   home     where passers-by come out and go back in      kept by the area's spray box (and the game's
--                                                          list of all of them, which each joins itself)
-- `up`: how high above the ground the game's own stand. After every change the lists are
-- made to fit the pieces there are: a new point goes to the nearest keeper, one taken away
-- leaves its list.
local POINTS = {
    sale = { cls = "DrugSalePoint_C", owner = "DrugSaleArea_C", prop = "salePoints", prefix = "mxSale", up = 47 },
    patrol = { cls = "policePatrolPoint_C", owner = "policePatrolArea_C", prop = "patrolPoints", prefix = "mxPatrolPoint", up = 8 },
    home = { cls = "goHomePoint_C", owner = "sprayAreaGizmo_C", prop = "OverlappedGoHomePoints", prefix = "mxHome", up = 135 },
}
local function classIs(p, cls) return p.kind == "actor" and tostring(p.cls):sub(-#cls - 1) == "." .. cls end
function B.pointKind(p)
    if not p or p.kind ~= "actor" then return nil end
    for k, d in pairs(POINTS) do if classIs(p, d.cls) then return k, d end end
    return nil
end

local function syncPoints()
    pointsDirty = false
    for _, d in pairs(POINTS) do
        local owners, points, there = {}, {}, {}
        for _, q in ipairs(B.layout.pieces) do
            if q.kind == "actor" then
                if classIs(q, d.owner) and type(q.refs) == "table" and type(q.refs[d.prop]) == "table" then owners[#owners + 1] = q
                elseif classIs(q, d.cls) and q.name then
                    points[#points + 1] = q
                    there[q.name] = q
                end
            end
        end
        if #owners > 0 then
            local lists, kept, dirty = {}, {}, {}
            for i, o in ipairs(owners) do
                lists[i] = {}
                for _, n in ipairs(o.refs[d.prop]) do
                    if there[n] and not kept[n] then
                        kept[n] = true
                        lists[i][#lists[i] + 1] = n
                    else
                        dirty[i] = true
                    end
                end
            end
            for _, q in ipairs(points) do
                if not kept[q.name] then
                    local best, bd = 1, nil
                    for i, o in ipairs(owners) do
                        local dd = (o.x - q.x) ^ 2 + (o.y - q.y) ^ 2
                        if not bd or dd < bd then best, bd = i, dd end
                    end
                    kept[q.name] = true
                    lists[best][#lists[best] + 1] = q.name
                    dirty[best] = true
                end
            end
            for i, o in ipairs(owners) do
                if dirty[i] then
                    local refs = copy(o.refs)
                    refs[d.prop] = lists[i]
                    o.refs = refs
                    -- the keeper's actor gets its list anew
                    local r = run[o.id]
                    if r then r.linked = false end
                    linkSoon = true
                    S.log("build: %s now keeps %d %s", tostring(o.name), #lists[i], d.prop)
                end
            end
        end
    end
end
B.syncPoints = syncPoints

-- A new point of a kind into the hand, made after one the layout has (its class, what it joins).
function B.takePoint(kind, night)
    local d = POINTS[kind]
    if not d then return false end
    local model, n = nil, 0
    for _, q in ipairs(B.layout.pieces) do
        if classIs(q, d.cls) then
            model = model or q
            local m = q.name and tostring(q.name):match("^" .. d.prefix .. "(%d+)$")
            if m and tonumber(m) > n then n = tonumber(m) end
        end
    end
    if not model then
        S.say("This layout has no point of that kind to make another after.", 4)
        return false
    end
    local spec = { kind = "actor", cls = model.cls, props = copy(type(model.props) == "table" and model.props or {}), join = model.join, solid = false,
        name = d.prefix .. (n + 1) }
    if kind == "sale" then spec.props.nightTime = night == true end
    return B.take(spec)
end

-- A piece with a name into the hand: the one of that kind and name the layout has already
-- is picked up, else it is made (`spec` as for B.take).
function B.takeNamed(spec)
    for _, q in ipairs(B.layout.pieces) do
        if q.kind == spec.kind and q.name == spec.name then
            if not ready() then return false end
            if not B.on and not B.start() then return false end
            if B.carry then B.cancel() end
            B.solo = q.grp and q or nil
            return B.grab(q)
        end
    end
    return B.take(spec)
end

-- Several pieces that belong together (a person and the actor that holds his talk) into
-- the hand as one group; when the first of them is in the layout already, its group is picked up.
function B.takeNamedSet(specs)
    for _, q in ipairs(B.layout.pieces) do
        if q.kind == specs[1].kind and q.name == specs[1].name then
            if not ready() then return false end
            if not B.on and not B.start() then return false end
            if B.carry then B.cancel() end
            B.solo = nil
            return B.grab(q)
        end
    end
    local player = ready()
    if not player then return false end
    local at = player:K2_GetActorLocation()
    local list = {}
    for i, s in ipairs(specs) do
        local c = copy(s)
        c.id, c.grp = nil, nil
        -- (dx, dy, dz: where it is beside the first of them)
        c.x, c.y, c.z = at.X + (tonumber(s.dx) or 0), at.Y + (tonumber(s.dy) or 0), at.Z - 50000 + (tonumber(s.dz) or 0)
        c.dx, c.dy, c.dz = nil, nil, nil
        list[i] = c
    end
    return takeSet(list, #list > 1 and nextGroup() or nil)
end

-- A new piece of one of the game's own things into the hand (every press another one).
function B.takeNew(spec)
    if not ready() then return false end
    if not B.on and not B.start() then return false end
    if B.carry then B.cancel() end
    B.solo = nil
    return B.take(spec)
end

-- A lamp of the game's hideouts and its switch, as one group: the lamp over the character's head, the
-- switch beside him. Each such pair has names of its own (the switch finds its lamp by name).
function B.takeLight()
    local n, used = 1, {}
    for _, q in ipairs(B.layout.pieces) do if q.name then used[q.name] = true end end
    while used["mxLamp" .. n] or used["mxSwitch" .. n] do n = n + 1 end
    return B.takeNamedSet({
        { kind = "actor", cls = "/Game/StaticMeshes/BuildingsModular/Interior/wallSwitchLightBP.wallSwitchLightBP_C", name = "mxSwitch" .. n, solid = false,
            props = { lightRef = { ref = "mxLamp" .. n }, double = true }, call = { "resetMe" } },
        { kind = "actor", cls = "/Game/Interactive/appartmentLight.appartmentLight_C", name = "mxLamp" .. n, solid = false, dx = 0, dy = 0, dz = 150 },
    })
end

-- A spot for somebody into the hand; one of that name that is there already is picked up instead.
function B.takeSpot(name)
    name = tostring(name or ""):gsub("[^%w_%-]", "")
    if name == "" then return false end
    return B.takeNamed({ kind = "spot", name = name, solid = false })
end

function B.spot(name)
    for _, q in ipairs(B.layout.pieces) do if q.kind == "spot" and q.name == name then return q end end
    return nil
end

---------------------------------------------------------------- locks

-- A locked piece can be looked at and selected, and nothing else: not picked up, moved,
-- turned, sized or deleted until it is unlocked. `alone`: this piece only, not its group.
function B.lockPiece(p, on, alone)
    if not p or carried(p) then return false end
    local list = alone and { p } or crew(p)
    if on == nil then on = not p.lock end
    mark(nil)
    for _, q in ipairs(list) do q.lock = on or nil end
    changed()
    S.say(on and (#list > 1 and string.format("Locked (%d pieces).", #list) or "Locked.") or "Unlocked.", 2)
    return true
end

function B.lockAll(on)
    if B.carry then B.cancel() end
    mark(nil)
    local n = 0
    for _, q in ipairs(B.layout.pieces) do
        if (q.lock == true) ~= (on == true) then
            q.lock = on or nil
            n = n + 1
        end
    end
    if n > 0 then changed() end
    return n
end

-- A door of the game's (an actor piece): can it be opened? The door is put into the world
-- anew with what it is set to.
function B.isDoor(p) return p ~= nil and p.kind == "actor" and tostring(p.cls):find("/Interactive/Doors/", 1, true) ~= nil end
function B.isDrop(p) return p ~= nil and p.kind == "actor" and tostring(p.cls):find("/DeadDrops/", 1, true) ~= nil end
function B.doorShut(p) return type(p.props) == "table" and p.props.doorLocked == true end
-- "opens": anybody opens it; "shut": nobody does; "pick": locked, and opened with bobby pins (the game
-- locks such a door again by itself now and then, as it does its own).
function B.doorState(p)
    if not B.doorShut(p) then return "opens" end
    return p.props.canLockpick == true and "pick" or "shut"
end
function B.setDoorState(p, state)
    if not B.isDoor(p) or carried(p) or not ready() then return false end
    if p.lock then return refuse() end
    mark(nil)
    local props = copy(type(p.props) == "table" and p.props or {})
    props.doorLocked = state ~= "opens"
    props.neverLock = state == "opens"
    props.canLockpick = state == "pick"
    props.resetLockpick = state == "pick" or nil
    if state ~= "opens" then props.canBreach = false end
    p.props = props
    if run[p.id] then spawn(p) end
    changed()
    return true
end
-- Can the piece be sprayed (is its surface the game's outer wall)? Set by hand it stays as set.
function B.tagged(p) return physOf(p) == "outerWall" end
function B.setTagged(p, on)
    if not p or p.kind ~= "mesh" or carried(p) or not ready() then return false end
    if p.lock then return refuse() end
    mark(nil)
    p.phys = on and "outerWall" or "none"
    local r = run[p.id]
    if r and alive(r.actor) then
        pcall(function() r.actor.StaticMeshComponent:SetPhysMaterialOverride(on and asset(PHYS.outerWall) or nil) end)
    end
    changed()
    return true
end

-- A piece alone made solid or not (the 9 key does it for what is looked at, with its group).
function B.setSolid(p, on)
    if not p or isMarker(p) or carried(p) or not ready() then return false end
    if p.lock then return refuse() end
    mark(nil)
    p.solid = on == true
    solidNow(p, p.solid)
    changed()
    return true
end
function B.setDoorShut(p, shut)
    if not B.isDoor(p) or carried(p) or not ready() then return false end
    if p.lock then return refuse() end
    mark(nil)
    local props = copy(type(p.props) == "table" and p.props or {})
    props.doorLocked = shut == true
    props.neverLock = not shut
    if shut then
        if props.canLockpick == nil then props.canLockpick = false end
        if props.canBreach == nil then props.canBreach = false end
    end
    p.props = props
    if run[p.id] then spawn(p) end
    changed()
    return true
end

-- One of the game's keyed gate doors (an actor piece): is its own door model seen in play?
-- Unseen, it is still there to be used (in front of a door some building has already), and
-- it is shown while building.
function B.isGate(p) return p ~= nil and p.kind == "actor" and tostring(p.cls):find("FactoryGateDoor", 1, true) ~= nil end
function B.gateSeen(p) return p.ghost ~= true end
function B.setGateSeen(p, seen)
    if not B.isGate(p) or carried(p) or not ready() then return false end
    if p.lock then return refuse() end
    mark(nil)
    p.ghost = (not seen) and true or nil
    local r = run[p.id]
    if r and alive(r.light) then pcall(function() r.light:SetActorHiddenInGame(p.ghost == true and not B.on) end) end
    changed()
    return true
end

---------------------------------------------------------------- groups and models

local function noChar()
    S.say("Not now: build mode works while you control your character.", 4)
    return false
end
local function modelsDir() return S.dir .. "/models" end
local function modelPath(name) return modelsDir() .. "/" .. name .. ".json" end

local function markedList()
    local out = {}
    for _, q in ipairs(B.layout.pieces) do if B.marked[q.id] then out[#out + 1] = q end end
    return out
end
B.markedList = markedList

-- Marks a piece (its whole group) to be made a group, or takes the mark away.
function B.markPiece(p)
    if not p or carried(p) then return false end
    local on = not B.marked[p.id]
    for _, q in ipairs(crew(p)) do B.marked[q.id] = on or nil end
    local n = #markedList()
    S.say(string.format("%d marked. %s makes them one.", n, B.config.Group), 2)
    return true
end

-- Marks every piece that sits inside the box round the marked ones (Alt + K): the small
-- parts hidden inside or behind the bigger ones.
function B.markInside()
    local list = markedList()
    if #list == 0 and (B.hover or B.sel) then list = crew(B.hover or B.sel) end
    if #list == 0 then return false end
    local h = hull(list)
    local m = 2
    for _, q in ipairs(B.layout.pieces) do
        if not carried(q) then
            local bx = boxOf(q)
            if math.abs(bx.cx - h.cx) <= h.hx + m and math.abs(bx.cy - h.cy) <= h.hy + m and math.abs(bx.cz - h.cz) <= h.hz + m then
                for _, r in ipairs(crew(q)) do B.marked[r.id] = true end
            end
        end
    end
    S.say(string.format("%d marked. %s makes them one.", #markedList(), B.config.Group), 2)
    return true
end

-- Writes pieces to models/NAME.json, their places measured from the middle of the bottom of
-- their box.
local function writeModel(name, list)
    local h = hull(list)
    local ax, ay, az = h.cx, h.cy, h.cz - h.hz
    local lines = {}
    for _, q in ipairs(list) do
        local t = record(q)
        t.x, t.y, t.z = t.x - ax, t.y - ay, t.z - az
        t.id, t.grp = nil, nil
        lines[#lines + 1] = json.encode(record(t))
    end
    local text = string.format('{"version":1,"name":%s,"pieces":[\n%s\n]}\n', json.encode(name), table.concat(lines, ",\n"))
    if not writeFile(modelPath(name), text) then
        S.say("The model could not be written to " .. modelPath(name), 6)
        return false
    end
    B.modelStamp[name] = (B.modelStamp[name] or 0) + 1
    return true
end

function B.readModel(name)
    local text = readFile(modelPath(name))
    if not text or text == "" then return nil end
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" or type(data.pieces) ~= "table" then
        S.log("build: %s could not be read: %s", modelPath(name), tostring(data))
        return nil
    end
    local out = {}
    for _, t in ipairs(data.pieces) do
        if type(t) == "table" and tonumber(t.x) and tonumber(t.y) and tonumber(t.z) and (t.kind == "light" or type(t.mesh) == "string") then
            local p = record(t)
            p.kind = p.kind or "mesh"
            p.pitch, p.yaw, p.roll = tonumber(p.pitch) or 0, tonumber(p.yaw) or 0, tonumber(p.roll) or 0
            p.sx, p.sy, p.sz = tonumber(p.sx) or 1, tonumber(p.sy) or 1, tonumber(p.sz) or 1
            if p.solid == nil then p.solid = true end
            p.id, p.grp = nil, nil
            out[#out + 1] = p
        end
    end
    return out
end

function B.models()
    local names = {}
    pcall(function()
        local pipe = io.popen('dir /b /o:d "' .. modelsDir():gsub("/", "\\") .. '\\*.json" 2>nul')
        if not pipe then return end
        for line in pipe:lines() do
            local n = line:match("^(.-)%.json$")
            if n then names[#names + 1] = n end
        end
        pipe:close()
    end)
    return names
end

local function freeName()
    local have = {}
    for _, n in ipairs(B.models()) do have[n:lower()] = true end
    local i = 1
    while have["model" .. i] do i = i + 1 end
    return "model" .. i
end

-- The marked pieces become one group (J), saved as a model for the catalog. With nothing
-- marked, the selected group is saved again.
function B.group(name)
    if not ready() then return noChar() end
    if B.carry then S.say("Set it down first.", 2) return false end
    local list = markedList()
    if #list == 0 and B.sel and B.sel.grp then list = crew(B.sel) end
    if #list < 2 then
        S.say(string.format("Mark two pieces or more first (%s on each).", B.config.Mark), 3)
        return false
    end
    if name and not name:match("^[%w_%-]+$") then
        S.say("A model's name is letters, digits, - and _.", 5)
        return false
    end
    mark(nil)
    local g = list[1].grp
    for _, q in ipairs(list) do if q.grp ~= g then g = nil break end end
    g = g or nextGroup()
    for _, q in ipairs(list) do q.grp = g end
    B.marked = {}
    B.sel = list[1]
    changed()
    name = name or groupName[g] or freeName()
    if not writeModel(name, list) then return false end
    groupName[g] = name
    S.say(string.format('One group of %d pieces, saved as model "%s".', #list, name), 4)
    return true
end

-- The selected group saved under a name (console). A name it was saved under before in this
-- session is given up.
function B.saveModel(p, name)
    if not ready() then return noChar() end
    if not p then S.say("Select a group first.", 3) return false end
    if not tostring(name or ""):match("^[%w_%-]+$") then
        S.say("A model's name is letters, digits, - and _.", 5)
        return false
    end
    local list = crew(p)
    if #list < 2 then return B.group(name) end
    local old = groupName[p.grp]
    if not writeModel(name, list) then return false end
    if old and old ~= name then os.remove(modelPath(old)) end
    groupName[p.grp] = name
    S.say(string.format('Saved as model "%s" (%d pieces).', name, #list), 4)
    return true
end

-- A group comes apart (Alt + J). The model file stays.
function B.ungroup(p)
    if not p or not p.grp or carried(p) then return false end
    local list = crew(p)
    mark(nil)
    for _, q in ipairs(list) do q.grp = nil end
    changed()
    S.say(string.format("The group of %d came apart.", #list), 3)
    return true
end

-- A model into the hand.
function B.takeModel(name)
    local recs = B.readModel(name)
    if not recs or #recs == 0 then
        S.say('No model "' .. tostring(name) .. '".', 4)
        return false
    end
    local player = ready()
    if not player then return noChar() end
    local at = player:K2_GetActorLocation()
    for _, t in ipairs(recs) do t.x, t.y, t.z = at.X + t.x, at.Y + t.y, at.Z - 50000 + t.z end
    return takeSet(recs, #recs > 1 and nextGroup() or nil)
end

-- The piece the view points at (nil: none), and how far it is.
local function pick(player, pc)
    local at, dx, dy, dz = aim(player, pc)
    -- what the view meets first: a solid piece of the layout is that piece
    local hit = U.trace(player, at, { X = at.X + dx * 50000, Y = at.Y + dy * 50000, Z = at.Z + dz * 50000 }, true)
    local far, address = nil, nil
    if hit then
        pcall(function() far = hit.Distance end)
        pcall(function()
            local actor = hit.Actor:Get()
            if valid(actor) then address = actor:GetAddress() end
        end)
        if address then
            for _, p in ipairs(B.layout.pieces) do
                local r = run[p.id]
                -- (an actor piece is met by its own actor: a gate, a door, a container)
                if r and alive(r.actor) and not (B.carry and B.carry.piece == p) and (r.actor:GetAddress() == address or (p.kind == "actor" and valid(r.light) and r.light:GetAddress() == address)) then
                    if p.hidden and B.config.ShowHidden ~= true then far = nil break end      -- looked through
                    return p, far
                end
            end
        end
    end
    -- otherwise the boxes (a piece without collision: a lamp, a picture, one made not solid).
    -- A box the eye is in is left out (a room built around you); of two boxes the ray
    -- enters, the one lying inside the other's stretch is the smaller thing in front.
    local best, bestT, bestT1, bestV = nil, nil, nil, nil
    for _, p in ipairs(B.layout.pieces) do
        if run[p.id] and not (B.carry and B.carry.piece == p) and not (p.hidden and B.config.ShowHidden ~= true) then
            local bx = boxOf(p)
            local A = bx.A
            local rx, ry, rz = at.X - bx.cx, at.Y - bx.cy, at.Z - bx.cz
            local h = { math.max(bx.hx, 1.5), math.max(bx.hy, 1.5), math.max(bx.hz, 1.5) }
            local t0, t1, ok, inside = -1e9, 1e9, true, true
            for i = 1, 3 do
                local o = rx * A[i][1] + ry * A[i][2] + rz * A[i][3]
                local d = dx * A[i][1] + dy * A[i][2] + dz * A[i][3]
                if math.abs(o) > h[i] then inside = false end
                if math.abs(d) < 1e-6 then
                    if math.abs(o) > h[i] then ok = false break end
                else
                    local a, b = (-h[i] - o) / d, (h[i] - o) / d
                    if a > b then a, b = b, a end
                    if a > t0 then t0 = a end
                    if b < t1 then t1 = b end
                    if t0 > t1 then ok = false break end
                end
            end
            if ok and not inside and t0 > 0 then
                local v = h[1] * h[2] * h[3]
                local better = not bestT or t0 < bestT
                if bestT and t0 >= bestT and t1 <= bestT1 and v < bestV then better = true end      -- inside the best's stretch
                if bestT and t0 < bestT and bestT1 <= t1 and bestV < v then better = false end      -- the best lies inside this one's
                if better then best, bestT, bestT1, bestV = p, t0, t1, v end
            end
        end
    end
    if not best then return nil end
    -- something of the world in front of it hides it
    if far and far < bestT - 2 then return nil end
    return best, bestT
end
B.pick = pick

---------------------------------------------------------------- layouts and worlds

-- The world's own actors named in the layout's hide list are hidden and walked through
-- while the layout is shown, and put back as they were when it is not.
-- The list is gone through again every HideEvery seconds for as long as the layout is shown:
-- a level that streams out and in again brings its actors back as new ones, the game shows
-- some of its things again by itself, and an actor it makes anew when a save is loaded gets
-- another name (and its old name may then be another actor's, somewhere else: an entry with
-- a place, `at`, is that actor only where it stands there).
local HIDE_EVERY = 2
local function standsAt(a, at)
    if type(at) ~= "table" then return true end
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    return ok and l ~= nil and math.abs(l.X - at[1]) < 40 and math.abs(l.Y - at[2]) < 40
end
local hideTries = {}        -- actor name -> times it was looked for in vain
local hideClassAt = 0      -- when the slow look (every actor of a class) may run next
local function hideOne(n, a)
    local h = { actor = a, hid = false, coll = true }
    pcall(function() h.hid = a.bHidden == true end)
    pcall(function() h.coll = a:GetActorEnableCollision() end)
    pcall(function() a:SetActorHiddenInGame(true) end)
    pcall(function() a:SetActorEnableCollision(false) end)
    hidden[n] = h
end
local levelOf = nil         -- level name -> its streaming object in this world (the persistent level has none)
-- whether a level is in, and which load of it (a level that streams out and in again is a new object)
local levelPath = {}        -- level name -> its package path
local function levelIn(name)
    if not levelOf then
        levelOf = {}
        pcall(function()
            context():GetWorld().StreamingLevels:ForEach(function(_, el)
                local ls = el:get()
                local pk = ls:GetWorldAssetPackageFName():ToString()
                levelOf[pk:match("[^/]+$") or pk] = ls
                levelPath[pk:match("[^/]+$") or pk] = pk       -- (a streamed level is in a folder of its own)
            end)
        end)
    end
    local ls = levelOf[name]
    if not ls then return true, name end
    local lvl, key = nil, nil
    pcall(function()
        lvl = ls.LoadedLevel
        if lvl and lvl:IsValid() then
            key = "in"
            pcall(function() key = tostring(lvl:GetAddress()) end)
        end
    end)
    return key ~= nil, key
end
local function hideScan()
    hideScanAt = nil
    local want, missing, slow, looks = {}, 0, false, 0
    for _, h in ipairs(B.layout.hide or {}) do
        local got = hidden[h.name]
        -- (hidden in an earlier load of its level: that actor went with the level and is never asked anything again)
        if got and got.key ~= nil and h.level then
            local _, key = levelIn(h.level)
            if key ~= got.key then hidden[h.name], got = nil, nil end
        end
        if got and alive(got.actor) and not standsAt(got.actor, h.at) then
            -- (the name is another actor's now: that one is put back as it was)
            pcall(function() got.actor:SetActorHiddenInGame(got.hid) end)
            pcall(function() got.actor:SetActorEnableCollision(got.coll) end)
            hidden[h.name], got = nil, nil
        end
        if got and alive(got.actor) then
            -- (shown again by the game: hidden again)
            pcall(function()
                if got.actor.bHidden ~= true then
                    got.actor:SetActorHiddenInGame(true)
                    got.actor:SetActorEnableCollision(false)
                end
            end)
        else
            missing = missing + 1
            if h.level then
                -- looked up by its path only while its level is in (a path that finds nothing costs ~25 ms),
                -- two a frame, and once per load of its level
                -- (a level that has just come in may not have its actors yet: looked for again after 3, 10 and 30 s)
                local isIn, key = levelIn(h.level)
                local t = hideTries[h.name]
                if type(t) ~= "table" or t.key ~= key then
                    t = { key = key, n = 0, at = 0 }
                    hideTries[h.name] = t
                end
                local found = nil
                if isIn and t.n < 4 and os.clock() >= t.at then
                    if looks < 2 then
                        looks = looks + 1
                        pcall(function()
                            local a = StaticFindObject((levelPath[h.level] or ("/Game/Levels/" .. h.level)) .. "." .. h.level .. ":PersistentLevel." .. h.name)
                            if a and a:IsValid() and standsAt(a, h.at) then found = a end
                        end)
                        if found then
                            hideOne(h.name, found)
                            hidden[h.name].key = key
                            missing = missing - 1
                        else
                            t.n = t.n + 1
                            t.at = os.clock() + (({ 3, 10, 30 })[t.n] or 1e9)
                        end
                    else
                        hideScanAt = os.clock()          -- the rest next frame
                    end
                end
                -- an actor the game makes anew when a save is loaded has another name then: found by its
                -- class and place (at = { x, y })
                if not found and type(h.at) == "table" and isIn and t.n > 0 then
                    want[h.cls] = want[h.cls] or {}
                    want[h.cls][h.name] = h
                    slow = true
                end
            else
                want[h.cls] = want[h.cls] or {}
                want[h.cls][h.name] = true
                slow = true
            end
        end
    end
    if not hideScanAt then hideScanAt = os.clock() + HIDE_EVERY end
    if missing == 0 then return end
    if slow and os.clock() >= hideClassAt then
        hideClassAt = os.clock() + 15
        for cls, names in pairs(want) do
            local list = {}
            pcall(function() list = FindAllOf(cls) or {} end)
            for _, a in ipairs(list) do
                local n = nil
                pcall(function() n = a:GetFName():ToString() end)
                if n and names[n] and alive(a) and (names[n] == true or standsAt(a, names[n].at)) then
                    hideOne(n, a)
                    if type(names[n]) == "table" and names[n].level then hidden[n].key = select(2, levelIn(names[n].level)) end
                    names[n] = nil
                    missing = missing - 1
                elseif n and alive(a) and not n:find("Default__", 1, true) then
                    local l = nil
                    pcall(function() l = a:K2_GetActorLocation() end)
                    for name, e in pairs(names) do
                        if l and type(e) == "table" and e.at and math.abs(l.X - e.at[1]) < 40 and math.abs(l.Y - e.at[2]) < 40 then
                            -- (not one of the layout's own pieces standing at the same place)
                            local mine = false
                            for _, r in pairs(run) do
                                if valid(r.light) and r.light:GetAddress() == a:GetAddress() then mine = true break end
                            end
                            if not mine then
                                hideOne(name, a)
                                if e.level then hidden[name].key = select(2, levelIn(e.level)) end
                                names[name] = nil
                                missing = missing - 1
                                break
                            end
                        end
                    end
                end
            end
        end
    end
end
B.hidden = function() return hidden end

local function unhideAll()
    for _, h in pairs(hidden) do
        if alive(h.actor) then
            pcall(function() h.actor:SetActorHiddenInGame(h.hid) end)
            pcall(function() h.actor:SetActorEnableCollision(h.coll) end)
        end
    end
    hidden, hideScanAt, hideTries = {}, nil, {}
end

-- Navigation. The game's navmesh is the cooked one and is told to change only for modifiers, and then the
-- navigation system keeps no level geometry: nothing a layout adds is walkable for the game's people, and
-- a rebuild asked for later builds from nothing (it empties the city's tiles). What works:
--  * when a world's navigation system is created (its level is loaded, navigation not yet set up) the
--    level's navmesh is set to full runtime generation: the navigation system then keeps geometry;
--  * as soon as the world plays (the player's ClientRestart, else the first frame) it is set back, so levels
--    streaming in do not rebuild the city (checked on a 5 m grid in 12 height slabs: the same navmesh);
--  * while a layout's pieces go into the world or out of it, and NavSettle seconds after, runtime
--    generation is on again: the tiles under the pieces are built from the real geometry there.
-- The state is one table for every copy of this file in the Lua state (the hooks are made once).
local N = rawget(_G, "DDSScoutNav")
if not N then
    N = { store = false, armed = false, open = false, closeAt = nil }
    rawset(_G, "DDSScoutNav", N)
end
local function navSet(mode)
    local n = 0
    for _, nav in ipairs(FindAllOf("RecastNavMesh") or {}) do
        pcall(function()
            if nav:IsValid() and not nav:GetFullName():find("Default__", 1, true) then
                nav.RuntimeGeneration = mode
                n = n + 1
            end
        end)
    end
    return n
end
local function navBack()
    if not N.armed then return end
    N.armed = false
    navSet(1)
end
if not N.hooked then
    N.hooked = true
    pcall(NotifyOnNewObject, "/Script/NavigationSystem.NavigationSystemV1", function()
        if B.config.Nav == false then return end
        N.open, N.closeAt = false, nil
        N.store = navSet(2) > 0
        N.armed = N.store
    end)
    pcall(RegisterHook, "/Script/Engine.PlayerController:ClientRestart", function() navBack() end)
end
-- pieces are going in or out: the navmesh builds until NavSettle seconds after the last of them
local function navTouch()
    if not N.store or B.config.Nav == false then return end
    if not N.open then
        N.open = true
        navSet(2)
    end
    N.closeAt = os.clock() + (tonumber(B.config.NavSettle) or 30)
end
local function navFrame()
    navBack()
    if N.open and not pending and N.closeAt and os.clock() >= N.closeAt then
        N.open, N.closeAt = false, nil
        navSet(1)
    end
end
B.nav = function() return N end

local function unspawnAll()
    local had = next(run) ~= nil
    for _, p in ipairs(B.layout.pieces) do unspawn(p) end
    -- (the shared materials went with the pieces that wore them: made again for the next ones)
    run, pending, mids = {}, nil, {}
    unhideAll()
    if had then navTouch() end
end

local function spawnAll()
    if B.layout.hide and #B.layout.hide > 0 then hideScanAt = os.clock() + 1 end
    local list = {}
    for _, p in ipairs(B.layout.pieces) do
        if not run[p.id] then list[#list + 1] = p end
    end
    -- nearest the player first: what is in view comes up before the far side
    local at = nil
    pcall(function() at = context():K2_GetActorLocation() end)
    if at then
        local d = {}
        for _, p in ipairs(list) do d[p] = ((p.x or 0) - at.X) ^ 2 + ((p.y or 0) - at.Y) ^ 2 end
        -- (but first what the world's own actors wait for)
        for _, p in ipairs(list) do if p.keep or p.hold then d[p] = -1 end end
        table.sort(list, function(a, b) return d[a] < d[b] end)
    end
    pending, pendingAt, inLayoutN = list, 1, -1
end

-- Shows or hides the whole layout in the world.
local function noCharacter()
    S.say("Not now: build mode works while you control your character.", 4)
    return false
end

function B.show(on)
    if not ready() then return noCharacter() end
    load()
    B.shown = on
    if on then spawnAll() else
        if B.carry then B.cancel() end
        unspawnAll()
        B.sel, B.hover = nil, nil
    end
    B.saveState()
end

-- Another layout (made when there is none of that name).
function B.open(name)
    name = tostring(name or ""):gsub("%.json$", "")
    if not name:match("^[%w_%-]+$") then
        S.say("A layout's name is letters, digits, - and _.", 5)
        return false
    end
    if not ready() then return noCharacter() end
    load()
    if B.carry then B.cancel() end
    if dirtyAt then B.save() end
    unspawnAll()
    local found
    B.layout, found = readLayout(name)
    hideBoxes = nil
    if found and applyEdits(B.layout) then B.save() end
    B.sel, B.hover, undo, redo = nil, nil, {}, {}
    B.marked = {}
    if B.shown or B.on then
        B.shown = true
        spawnAll()
    end
    B.saveState()
    S.say(string.format('Layout "%s": %s', name, found and (#B.layout.pieces .. " pieces") or "new"), 4)
    return true
end

-- The layout under another name (the file of that name is written over; what it held is
-- kept in layouts/history). Work goes on in the new one.
function B.saveAs(name)
    name = tostring(name or ""):gsub("%.json$", "")
    if not name:match("^[%w_%-]+$") then
        S.say("A layout's name is letters, digits, - and _.", 5)
        return false
    end
    if not ready() then return noCharacter() end
    load()
    if B.carry then B.cancel() end
    if dirtyAt then B.save() end
    B.layout.name = name
    local ok = B.save()
    B.saveState()
    return ok
end

-- An earlier copy (a file of layouts/history) becomes the layout. What the layout was is
-- kept as a copy first.
function B.restoreHistory(file)
    file = tostring(file or "")
    if not file:match("^[%w_%-]+$") then return false end
    if not ready() then return noCharacter() end
    load()
    if B.carry then B.cancel() end
    local name = B.layout.name
    local got, found = readLayout("history/" .. file)
    if not found then return false end
    B.snapshotFile("before-restore")
    unspawnAll()
    got.name = name
    B.layout = got
    B.sel, B.hover, B.solo, undo, redo = nil, nil, nil, {}, {}
    B.marked = {}
    if B.shown or B.on then
        B.shown = true
        spawnAll()
    end
    changed()
    return true
end

-- The view is taken to a piece (flying), and the piece is selected. `alone`: without its group.
function B.goTo(p, alone)
    local player = ready()
    if not player or not p or not indexOf(p) then return false end
    if not B.on and not B.start() then return false end
    if B.carry then B.cancel() end
    B.solo = (alone and p.grp) and p or nil
    local h = hull(crew(p))
    local size = math.max(h.hx, h.hy, h.hz, 30)
    local back = math.min(3000, size * 2.2 + 250)
    local pc = U.controller(player)
    local yaw = 0
    pcall(function() yaw = pc:GetControlRotation().Yaw end)
    -- from where it can be seen: the way the view points now first, then round it, then from higher up
    local EYE = 64
    local best = nil
    for _, down in ipairs({ 25, 45, 70 }) do
        for _, turn in ipairs({ 0, 45, -45, 90, -90, 135, -135, 180 }) do
            if not best then
                local a, d = math.rad(yaw + turn), math.rad(down)
                local eye = { X = h.cx - math.cos(a) * back * math.cos(d), Y = h.cy - math.sin(a) * back * math.cos(d), Z = h.cz + back * math.sin(d) }
                local hit = U.trace(player, eye, { X = h.cx, Y = h.cy, Z = h.cz }, true)
                local far = nil
                if hit then pcall(function() far = hit.Distance end) end
                if not hit or (far and far >= back - size * 1.5 - 40) then best = { eye = eye, yaw = yaw + turn, down = down } end
            end
        end
    end
    if not best then
        local a, d = math.rad(yaw), math.rad(25)
        best = { eye = { X = h.cx - math.cos(a) * back * math.cos(d), Y = h.cy - math.sin(a) * back * math.cos(d), Z = h.cz + back * math.sin(d) }, yaw = yaw, down = 25 }
    end
    if not S.goTo(best.eye.X, best.eye.Y, best.eye.Z - EYE) then return false end
    pcall(function() pc:SetControlRotation({ Pitch = -best.down, Yaw = best.yaw, Roll = 0 }) end)
    B.sel = p
    return true
end

function B.clear()
    if not ready() then return noCharacter() end
    if B.carry then B.cancel() end
    B.snapshotFile("before-clear")
    mark(nil)
    for _, p in ipairs(B.layout.pieces) do unspawn(p) end
    B.layout.pieces = {}
    B.sel, B.hover, B.solo = nil, nil, nil
    B.marked = {}
    changed()
    S.say("Every piece taken away (Z brings them back; a copy is in layouts/history).", 4)
end

local function markers(on)
    for _, p in ipairs(B.layout.pieces) do
        local r = run[p.id]
        if p.kind == "mesh" and r and alive(r.actor) then
            local far = drawFar(p)
            if far > 0 then pcall(function() r.actor.StaticMeshComponent:SetCullDistance(on and 0 or far) end) end
        end
        local show = on
        if p.hidden and not isMarker(p) then show = on and B.config.ShowHidden == true end
        if (isMarker(p) or p.hidden) and r and alive(r.actor) then pcall(function() r.actor:SetActorHiddenInGame(not show) end) end
        if p.kind == "spot" and r and alive(r.light) then pcall(function() r.light:SetActorHiddenInGame(not show) end) end
        if p.kind == "actor" and p.ghost and r and alive(r.light) then pcall(function() r.light:SetActorHiddenInGame(not on) end) end
        if p.kind == "actor" and type(p.boxes) == "table" and r and alive(r.light) then
            for _, b in ipairs(p.boxes) do pcall(function() r.light[b[1]]:SetHiddenInGame(not on, false) end) end
        end
    end
end

function B.start()
    if B.on then return true end
    if not ready() then return noCharacter() end
    load()
    B.on = true
    if not B.shown then B.show(true) end
    markers(true)
    S.say(string.format('Build mode. Layout "%s", %d pieces. %s opens the catalog.', B.layout.name, #B.layout.pieces, B.config.Catalog), 5)
    return true
end

function B.stop()
    if not B.on then return false end
    if not ready() then return noCharacter() end
    if B.catalog and B.catalog.isOpen() then B.catalog.close() end
    if B.carry then B.cancel() end
    B.on = false
    B.sel, B.hover = nil, nil
    if frames then hideFrame(frames.sel) hideFrame(frames.hover) end
    markers(false)
    if dirtyAt then B.save() end
    B.saveState()
    S.say("Build mode off. The pieces stay.", 3)
    return true
end

function B.toggle()
    if B.on then return B.stop() end
    return B.start()
end

function B.shutdown()
    if ready() then
        pcall(function() if B.tools and B.tools.isOpen() then B.tools.close() end end)
        pcall(function() if B.catalog and B.catalog.isOpen() then B.catalog.close() end end)
        pcall(function() if B.carry then B.cancel() end end)
    end
    pcall(function() if dirtyAt then B.save() end end)
end

-- No character is being controlled (main menu, a bench, the card table).
function B.noPlayer()
    if B.catalog then pcall(B.catalog.away) end
    if B.tools then pcall(B.tools.away) end
end

---------------------------------------------------------------- keys

local keys = {}
local function edge(pc, name)
    local k = keys[name]
    if not k then
        k = { down = false }
        keys[name] = k
    end
    local down = S.keyDown(pc, name)
    local was = k.down
    k.down = down
    return down, was, k
end

-- Was the key pressed just now?
local function pressed(pc, name)
    local down, was = edge(pc, name)
    return down and not was
end

-- Pressed just now, or held long enough to act again.
local function repeating(pc, name)
    local down, was, k = edge(pc, name)
    if not down then return false end
    local now = os.clock()
    if not was then
        k.next = now + B.config.RepeatDelay
        return true
    end
    if now >= (k.next or 0) then
        k.next = now + B.config.RepeatEvery
        return true
    end
    return false
end

local UP, DOWN = nil, nil
-- Turns of the mouse wheel since the last frame: 1, -1 or 0. (Replaced by tests.)
function S.wheel(pc)
    UP = UP or { KeyName = FName("MouseScrollUp") }
    DOWN = DOWN or { KeyName = FName("MouseScrollDown") }
    local n = 0
    pcall(function()
        if pc:WasInputKeyJustPressed(UP) == true then n = n + 1 end
        if pc:WasInputKeyJustPressed(DOWN) == true then n = n - 1 end
    end)
    return n
end

B.pressed = pressed

-- After a screen of the mod's own: a mouse button (or key) still held from a click there
-- must be let go before it counts here.
function B.prime()
    local c = B.config
    for _, name in ipairs({ c.Place, c.PlaceKey, c.Cancel, c.Copy, c.Catalog, "BackSpace" }) do
        keys[name] = keys[name] or {}
        keys[name].down = true
    end
end

local function busy(player, pc)
    for _, f in ipairs(BUSY) do
        local on = false
        pcall(function() on = player[f] == true end)
        if on then return true end
    end
    -- another screen has the mouse (one of the co-op mod's, a menu of the game's)
    local cursor = false
    pcall(function() cursor = pc.bShowMouseCursor == true end)
    if cursor then return true end
    return U.paused()
end

B.busy = busy
B.importText = function(o, name, text) return importText(o, name, text) end

local function cycle(list, value)
    for i, v in ipairs(list) do
        if v == value then return list[i % #list + 1] end
    end
    return list[1]
end

local function act(player, pc)
    local c = B.config
    local fine = S.keyDown(pc, c.Fine)

    if pressed(pc, c.Catalog) and B.catalog then
        B.catalog.open()
        return
    end
    if pressed(pc, c.Undo) then
        if fine then B.redo() else B.undo() end
        return
    end

    local target = (B.carry and B.carry.piece) or B.sel

    local placeKey = pressed(pc, c.PlaceKey)
    if pressed(pc, c.Place) or placeKey then
        -- (Alt, or the setting: the piece alone, without its group)
        local alone = B.hover ~= nil and B.hover.grp ~= nil and (fine or B.single)
        if B.carry then
            B.place()
        elseif B.hover and B.hover == B.sel and not (alone and B.solo ~= B.hover) then
            B.grab(B.sel)
        else
            B.sel = B.hover
            B.solo = alone and B.hover or nil
        end
        return
    end
    if pressed(pc, c.Cancel) then
        if B.carry then B.cancel() else B.sel, B.solo = nil, nil end
        return
    end
    if pressed(pc, c.Lock) then
        if B.carry then S.say("Set it down first.", 2) else B.lockPiece(B.hover or B.sel) end
        return
    end
    if pressed(pc, c.Mark) then
        if B.carry then S.say("Set it down first.", 2) elseif fine then B.markInside() else B.markPiece(B.hover or B.sel) end
        return
    end
    if pressed(pc, c.Group) then
        if fine then B.ungroup(B.sel or B.hover) else B.group() end
        return
    end
    local copyNow = pressed(pc, c.Copy)
    if pressed(pc, c.CopyKey) or copyNow then
        local from = (B.carry and B.carry.piece) or B.hover or B.sel
        if from then
            if B.carry then B.place() end
            B.copyOf(from)
        end
        return
    end
    local del = pressed(pc, c.Delete)
    if pressed(pc, c.DeleteKey) or del then
        B.delete(target or B.hover)
        return
    end

    if pressed(pc, c.Axis) then B.axis = cycle(AXES, B.axis) S.say("Turning about: " .. B.axis, 2) end
    if pressed(pc, c.Grid) then
        B.grid = cycle(GRIDS, B.grid)
        S.say(B.grid > 0 and ("Grid " .. B.grid) or "Grid off", 2)
        B.saveState()
    end
    if pressed(pc, c.Angle) then
        B.angle = cycle(ANGLES, B.angle)
        S.say("Turn step " .. B.angle, 2)
        B.saveState()
    end
    if pressed(pc, c.Surface) then
        B.surface = not B.surface
        S.say(B.surface and "Pieces in hand rest on what you look at." or "Pieces in hand float in front of you.", 3)
        B.saveState()
    end
    if not target then return end

    if pressed(pc, c.Solid) then B.toggleSolid(target) end

    local turns = S.wheel(pc)
    if repeating(pc, c.TurnRight) then turns = turns + 1 end
    if repeating(pc, c.TurnLeft) then turns = turns - 1 end
    if turns ~= 0 then B.turn(target, turns * (fine and 1 or B.angle)) end

    local step = fine and 1 or (B.grid > 0 and B.grid or 10)
    local f = (repeating(pc, c.North) and 1 or 0) - (repeating(pc, c.South) and 1 or 0)
    local r = (repeating(pc, c.East) and 1 or 0) - (repeating(pc, c.West) and 1 or 0)
    local u = (repeating(pc, c.Raise) and 1 or 0) - (repeating(pc, c.Lower) and 1 or 0)
    if f ~= 0 or r ~= 0 or u ~= 0 then
        -- "away from you" is the map direction nearest to where you look
        local yaw = 0
        pcall(function() yaw = pc:GetControlRotation().Yaw end)
        local q = math.floor((yaw % 360) / 90 + 0.5) % 4
        local fx, fy = ({ 1, 0, -1, 0 })[q + 1], ({ 0, 1, 0, -1 })[q + 1]
        B.nudge(target, (f * fx - r * fy) * step, (f * fy + r * fx) * step, u * step)
    end

    local grow = ((repeating(pc, c.Bigger) or repeating(pc, c.BiggerPad)) and 1 or 0) - ((repeating(pc, c.Smaller) or repeating(pc, c.SmallerPad)) and 1 or 0)
    if grow ~= 0 then
        if target.kind == "light" then
            B.lamp(target, "intensity", grow > 0 and (fine and 1.05 or 1.25) or (fine and 1 / 1.05 or 0.8))
        else
            B.resize(target, grow > 0 and (fine and 1.01 or 1.1) or (fine and 1 / 1.01 or 1 / 1.1))
        end
    end
    if target.kind == "light" then
        local wider = (repeating(pc, c.RadiusUp) and 1 or 0) - (repeating(pc, c.RadiusDown) and 1 or 0)
        if wider ~= 0 then B.lamp(target, "radius", wider > 0 and 1.15 or 1 / 1.15) end
        if pressed(pc, c.Colour) then B.lamp(target, "colour") end
    end
end

---------------------------------------------------------------- every frame

local function num(v) return string.format("%.0f", v) end

local function describe(tag, p)
    local list = (B.carry and B.carry.group[p]) and B.carry.list or crew(p)
    if locked(list) then tag = tag .. "   LOCKED (" .. B.KEYS_SHOWN.Lock .. ")" end
    if B.solo == p and p.grp then tag = tag .. "   ALONE, of group " .. p.grp end
    if #list > 1 then
        local h = hull(list)
        return string.format("%s   group of %d pieces\nX %s   Y %s   Z %s\nsize %s x %s x %s   Alt+%s: apart   Alt+click: one piece of it", tag, #list, num(h.cx), num(h.cy), num(h.cz - h.hz),
            num(2 * h.hx), num(2 * h.hy), num(2 * h.hz), B.config.Group)
    end
    local out = {}
    local what = shortName(p)
    if p.kind == "light" then
        local colour = "custom"
        for _, c in ipairs(COLOURS) do
            if math.abs(c[1] - (p.r or 1)) < 0.01 and math.abs(c[2] - (p.g or 1)) < 0.01 and math.abs(c[3] - (p.b or 1)) < 0.01 then colour = c[4] end
        end
        out[1] = string.format("%s   %s   brightness %s   reach %s   %s %s", tag, what, num(p.intensity or 0), num(p.radius or 0), B.KEYS_SHOWN.Colour, colour)
        out[2] = string.format("X %s   Y %s   Z %s", num(p.x), num(p.y), num(p.z))
    else
        local b = localBounds(p)
        out[1] = string.format("%s   %s", tag, what)
        out[2] = string.format("X %s   Y %s   Z %s   yaw %s   pitch %s   roll %s", num(p.x), num(p.y), num(p.z), num(p.yaw or 0), num(p.pitch or 0), num(p.roll or 0))
        local scale = (p.sx == p.sy and p.sy == p.sz) and string.format("%.2f", p.sx or 1) or string.format("%.2f %.2f %.2f", p.sx or 1, p.sy or 1, p.sz or 1)
        out[3] = string.format("size %s x %s x %s   scale %s   %s %s", num(2 * b.ex * (p.sx or 1)), num(2 * b.ey * (p.sy or 1)), num(2 * b.ez * (p.sz or 1)), scale,
            B.KEYS_SHOWN.Solid, p.solid == false and "not solid" or "solid")
    end
    return table.concat(out, "\n")
end

local function readout()
    local k = B.KEYS_SHOWN
    local out = {}
    out[#out + 1] = string.format('BUILD   "%s"   %d pieces%s%s   Backspace: tools', B.layout.name, #B.layout.pieces, S.unseen and "   police blind" or "",
        B.single and "   picking single pieces" or "")
    out[#out + 1] = string.format("%s grid %s   %s turn %d   %s about %s   %s %s", k.Grid, B.grid > 0 and tostring(B.grid) or "off",
        k.Angle, B.angle, k.Axis, B.axis, k.Surface, B.surface and "on surfaces" or "floating")
    local marked = #markedList()
    if marked > 0 then out[#out + 1] = string.format("%d MARKED   %s mark   %s make one", marked, B.config.Mark, B.config.Group) end
    if B.carry then
        out[#out + 1] = describe("IN HAND", B.carry.piece)
    elseif B.sel then
        out[#out + 1] = describe("SELECTED", B.sel)
    elseif B.hover then
        out[#out + 1] = describe("LOOKING AT", B.hover)
    end
    return table.concat(out, "\n")
end

local frameTime, lastLines = nil, nil
local hoverAt = 0

-- Called from scout.lua. Returns the lines for the readout (nil: nothing to show).
-- Another world: every actor kept here went with the old one, so nothing of it is touched;
-- what was in hand goes back where it stood, in the data alone.
newWorld = function()
    local c = B.carry
    B.carry = nil
    if c then
        for _, p in ipairs(c.list) do
            if c.new then
                local i = indexOf(p)
                if i then table.remove(B.layout.pieces, i) end
            else
                local before = c.befores[p.id]
                if before then for _, f in ipairs(FIELDS) do p[f] = before[f] end end
            end
        end
        table.remove(undo)
        if c.redo then redo = c.redo end
    end
    world = S.gen
    run, frames, tints, pending = {}, nil, {}, nil
    hidden, hideScanAt, linkSoon, hideTries, mids, levelOf = {}, nil, false, {}, {}, nil
    hosts = {}
    actorBox = {}
    -- (what was looked up belongs to the world before: the engine may have unloaded it since, and an
    -- unloaded model can still answer as valid)
    assetCache, recipes = {}, {}
    B.sel, B.hover, B.solo = nil, nil, nil
    B.marked = {}
    keys = {}
    if B.catalog then pcall(B.catalog.lost) end
    if B.tools then pcall(B.tools.lost) end
    -- (the state file says whether a layout was left showing)
    if not loaded then load() end
    -- (another mod's switch for the layout: while off.txt is in this mod's folder nothing of it is put into
    -- the world; looked at with every new world)
    local off = io.open(S.dir .. "/off.txt", "r")
    if off then off:close() end
    if off and B.shown then B.heldOff, B.shown = true, false
    elseif not off and B.heldOff then B.heldOff, B.shown = nil, true end
    if B.shown then B.spawnAt = os.clock() + 3 end
end

function B.frame(player, pc, dt)
    if world ~= S.gen then newWorld() end
    -- the loop runs several times a frame; all of this is done once a frame
    local now = nil
    pcall(function() now = U.statics():GetRealTimeSeconds(player) end)
    if now ~= nil and now == frameTime then return B.on and lastLines or nil end
    frameTime = now

    if B.spawnAt and os.clock() >= B.spawnAt then
        B.spawnAt = nil
        spawnAll()
    end
    navFrame()
    if pending then
        navTouch()
        if #B.layout.pieces ~= inLayoutN then
            inLayout, inLayoutN = {}, #B.layout.pieces
            for _, q in ipairs(B.layout.pieces) do inLayout[q] = true end
        end
        -- as many as fit in the frame's share of time (a piece whose mesh is already loaded takes ~0.3 ms;
        -- the first one of a mesh not yet loaded takes what loading it takes)
        local t0 = os.clock()
        local budget = tonumber(B.config.SpawnBudget) or 0.008
        repeat
            local p = pending[pendingAt]
            if not p then pending = nil break end
            pendingAt = pendingAt + 1
            if inLayout[p] and not run[p.id] then pcall(spawn, p) end
        until os.clock() - t0 >= budget
    end
    -- one of the world's actors may fill its array anew after a piece was added to it (at its own start)
    if os.clock() >= (B.rejoinAt or 0) then
        B.rejoinAt = os.clock() + 5
        -- (each array read once; written only when one of the pieces is missing from it)
        local lists = {}
        for _, q in ipairs(B.layout.pieces) do
            local r = q.join and run[q.id]
            if r and r.linked and r.joined and valid(r.light) then
                for _, j in ipairs(r.joined) do
                    if valid(j.host) then
                        local key = tostring(j.host:GetAddress()) .. j.prop
                        local l = lists[key]
                        if not l then
                            l = { host = j.host, prop = j.prop, list = arrayObjects(j.host, j.prop), have = {}, dirty = false }
                            for _, x in ipairs(l.list) do l.have[x:GetAddress()] = true end
                            lists[key] = l
                        end
                        local mine = r.light:GetAddress()
                        if not l.have[mine] then
                            l.have[mine] = true
                            l.list[#l.list + 1] = r.light
                            l.dirty = true
                        end
                    else
                        r.linked, r.joined, linkSoon = false, nil, true
                        break
                    end
                end
            end
        end
        for _, l in pairs(lists) do
            if l.dirty then setArray(l.host, l.prop, l.list) end
        end
    end
    -- until a piece with `hold` is in the world and linked, the world's actors that look for it wait:
    -- hold = { cls =, prop =, value =, timer =, least = }: on every actor of the class whose property has
    -- that value, the countdown `timer` does not go under `least` seconds
    if B.shown and os.clock() >= (B.holdAt or 0) then
        B.holdAt = os.clock() + 0.5
        for _, q in ipairs(B.layout.pieces) do
            local h = q.hold
            local r = run[q.id]
            if type(h) == "table" and not (r and r.linked) then
                for _, a in ipairs(FindAllOf(h.cls) or {}) do
                    pcall(function()
                        if a:IsValid() and a[h.prop]:ToString() == h.value and a[h.timer] < (h.least or 10) then a[h.timer] = h.least or 10 end
                    end)
                end
            end
        end
    end
    if linkSoon and os.clock() >= (B.linkAt or 0) then
        B.linkAt = os.clock() + 0.5
        pcall(linkActors)
    end
    if hideScanAt and os.clock() >= hideScanAt and B.shown then pcall(hideScan) end
    if pointsDirty and not B.carry then pcall(syncPoints) end
    if dirtyAt and os.clock() >= dirtyAt then B.save() end
    if B.solo and B.solo ~= B.sel and not (B.carry and B.carry.piece == B.solo) then B.solo = nil end
    -- the tool screen (works with build mode on or off)
    if B.tools then
        local ok, e = xpcall(B.tools.frame, debug.traceback, player, pc)
        if not ok then
            if not B.toolsFailed then S.log("the tool screen failed: %s", tostring(e)) end
            B.toolsFailed = true
            pcall(B.tools.close)
        end
        if B.tools.isOpen() then
            lastLines = nil
            return nil
        end
    end
    if not B.on then
        lastLines = nil
        return nil
    end

    if B.catalog and B.catalog.isOpen() then
        B.catalog.tick(player, pc)
        lastLines = nil
        return nil
    end
    ensureFrames(player)
    if not busy(player, pc) then
        if not B.carry and os.clock() >= hoverAt then
            hoverAt = os.clock() + 0.05
            B.hover = pick(player, pc)
        end
        act(player, pc)
    end
    if B.catalog and B.catalog.isOpen() then
        lastLines = nil
        return nil
    end
    local c = B.carry
    if c then
        local p = c.piece
        local x, y, z = carryTarget(player, pc)
        if x ~= p.x or y ~= p.y or z ~= p.z or c.shown ~= (p.pitch .. "|" .. p.yaw .. "|" .. p.roll) then
            local dx, dy, dz = x - p.x, y - p.y, z - p.z
            for _, q in ipairs(c.list) do
                q.x, q.y, q.z = q.x + dx, q.y + dy, q.z + dz
                apply(q)
            end
            c.shown = p.pitch .. "|" .. p.yaw .. "|" .. p.roll
        end
        B.hover = nil
    end
    if frames then
        local sel = (c and c.piece) or B.sel
        if sel and run[sel.id] then fitFrame(frames.sel, sel) else hideFrame(frames.sel) end
        local same = B.hover and sel and B.hover.grp and B.hover.grp == sel.grp
        if B.hover and B.hover ~= sel and not same and run[B.hover.id] then fitFrame(frames.hover, B.hover) else hideFrame(frames.hover) end
        -- the marked pieces, each in a frame of its own
        local n = 0
        if frames.marks then
            for _, q in ipairs(B.layout.pieces) do
                if B.marked[q.id] and run[q.id] and n < B.config.MaxMarkFrames then
                    n = n + 1
                    local f = frames.marks[n]
                    if not f then
                        local ok, made = pcall(newFrame, player, "mark", 0.2, 0.75, 1)
                        f = ok and made or nil
                        frames.marks[n] = f or false
                    end
                    if f then fitFrame(f, q, true) end
                end
            end
            for i = n + 1, #frames.marks do if frames.marks[i] then hideFrame(frames.marks[i]) end end
        end
    end
    lastLines = readout()
    return lastLines
end

---------------------------------------------------------------- for the console and tests

-- The catalog is open: the scout's flight stands still.
function B.frozen() return (B.catalog ~= nil and B.catalog.isOpen()) or (B.tools ~= nil and B.tools.isOpen()) end

function B.state()
    return { on = B.on, pieces = #B.layout.pieces, carry = B.carry, sel = B.sel, hover = B.hover, undo = #undo, redo = #redo,
        pending = pending and (#pending - pendingAt + 1) or 0, spawned = (function() local n = 0 for _ in pairs(run) do n = n + 1 end return n end)() }
end
function B.actorOf(p) return p and run[p.id] and run[p.id].actor or nil end
function B.target() return (B.carry and B.carry.piece) or B.sel end

function B.layouts()
    -- (Lua cannot list a folder; the names come from the shell)
    local names = {}
    pcall(function()
        local pipe = io.popen('dir /b "' .. layoutsDir():gsub("/", "\\") .. '\\*.json" 2>nul')
        if not pipe then return end
        for line in pipe:lines() do
            local n = line:match("^(.-)%.json$")
            if n and not n:match("%.bak$") then names[#names + 1] = n end
        end
        pipe:close()
    end)
    return names
end

do
    local chunk, err = loadfile(S.dir .. "/Scripts/catalog.lua")
    if chunk then
        local ok, made = xpcall(function() return chunk()(S, B) end, debug.traceback)
        if ok then B.catalog = made else S.log("the catalog could not be loaded: %s", tostring(made)) end
    else
        S.log("the catalog could not be loaded: %s", tostring(err))
    end
end

do
    local chunk, err = loadfile(S.dir .. "/Scripts/tools.lua")
    if chunk then
        local ok, made = xpcall(function() return chunk()(S, B) end, debug.traceback)
        if ok then B.tools = made else S.log("the tool screen could not be loaded: %s", tostring(made)) end
    else
        S.log("the tool screen could not be loaded: %s", tostring(err))
    end
end

return B

end
