-- The Bends' streets, houses and props in the world. The sector is built with DDS Scout, a
-- dev tool; the mod never uses Scout. tools/freeze_bends.py copies Scout's layout into
-- assets/bends/layout.json, and this file puts that copy into the world:
--
--   - a mesh piece is a plain static-mesh actor (model, place, size, materials, collision);
--   - a lamp is a point or spot light;
--   - an actor piece is one of the game's Blueprints (doors, sale points, bins, hideouts ...)
--     with the values the layout gives it, linked to the other pieces and to the world's own
--     actors once they are all in;
--   - the world's own actors the layout names in its hide list are hidden and walked through.
--
-- Nothing of it goes into a save (but an actor piece with `keep`: the game's save keeps what
-- it holds). Everything is made again in every new world, a little each tick, nearest the
-- player first. Materials are assets only: an object that belongs to a map level goes when the
-- game reloads the city (a save loaded from inside a game) and must never be worn or kept.
--
-- Whether it is shown is decided with each new world: the Bends switch (Core.expansion). While
-- DDS Scout is installed as a dev tool and shows this same layout itself, this file stands down
-- so that nothing stands twice.

local Core = require("core")
local json = require("json")

local log, valid, alive = Core.log, Core.valid, Core.alive

local GEN = (rawget(_G, "DDSMP_LAYOUT_GEN") or 0) + 1
_G.DDSMP_LAYOUT_GEN = GEN
local function live() return rawget(_G, "DDSMP_LAYOUT_GEN") == GEN end

local Layout = {}
Layout.FILE = Core.MOD_DIR .. "/assets/bends/layout.json"
Layout.SCOUT = Core.MOD_DIR .. "/../DDSScout"
Layout.SCOUT_LAYOUT = "expansion"
Layout.config = {
    SpawnBudget = 0.008,   -- seconds a tick given to putting pieces into a new world
    Nav = true,            -- the game's people walk on what the layout adds (see "Navigation" below)
    NavSettle = 30,        -- seconds the navmesh keeps building after the last piece went in or out
    HideEvery = 2,         -- seconds between looks through the hide list
    -- how far a model is drawn, by its size (its longest side): { up to this size, to this distance } in cm;
    -- models under ShadowFrom throw no shadow
    DrawFar = { { 100, 5000 }, { 300, 9000 }, { 600, 16000 } },
    ShadowFrom = 150,
    LampFar = 9000,        -- a lamp shines for a viewer up to here
}
local LIGHT_DEFAULT = { intensity = 800, radius = 600 }

local layout = nil          -- { hide = {}, pieces = {} } once read (false: the file could not be read)
local run = {}              -- piece id -> { actor = mesh actor, light = light or Blueprint actor }
local linkSince = 0         -- since when there is something to link (what is not there after a minute is asked for seldom)
local linkSoon = false      -- an actor piece came into the world: its references are put in
local hidden = {}           -- actor name -> { actor, hid, coll, key }: the world's actors the layout hides
local hideScanAt = nil
local mids = {}             -- recipe -> the material made for it in this world
local pending, pendingAt = nil, 1
local shown = false         -- the layout is in this world (or going in)
local wanted = false        -- the switch, as it was when this world began
local spawnAt = nil
local hosts = {}
local rejoinAt, holdAt, linkAt, scoutAt = 0, 0, 0, 0
local scoutHas = false

local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

---------------------------------------------------------------- the file

local function readLayout()
    local f = io.open(Layout.FILE, "r")
    if not f then
        log("Layout: %s not found", Layout.FILE)
        return false
    end
    local text = f:read("a")
    f:close()
    local t0 = os.clock()
    local ok, data = pcall(json.decodeOwn, text)
    if not ok or type(data) ~= "table" or type(data.pieces) ~= "table" then
        log("Layout: %s could not be read: %s", Layout.FILE, tostring(data))
        return false
    end
    local out = { hide = {}, pieces = {} }
    for _, h in ipairs(type(data.hide) == "table" and data.hide or {}) do
        if type(h) == "string" then h = { name = h } end
        if type(h) == "table" and type(h.name) == "string" then
            out.hide[#out.hide + 1] = { name = h.name, cls = type(h.cls) == "string" and h.cls or "Actor",
                level = type(h.level) == "string" and h.level:match("^[%w_]+$") and h.level or nil,
                at = type(h.at) == "table" and tonumber(h.at[1]) and tonumber(h.at[2]) and { tonumber(h.at[1]), tonumber(h.at[2]) } or nil }
        end
    end
    for _, p in ipairs(data.pieces) do
        if type(p) == "table" and tonumber(p.x) and tonumber(p.y) and tonumber(p.z)
            and (p.kind == "light" or (p.kind == "actor" and type(p.cls) == "string") or type(p.mesh) == "string") then
            p.kind = p.kind or "mesh"
            p.pitch, p.yaw, p.roll = tonumber(p.pitch) or 0, tonumber(p.yaw) or 0, tonumber(p.roll) or 0
            p.sx, p.sy, p.sz = tonumber(p.sx) or 1, tonumber(p.sy) or 1, tonumber(p.sz) or 1
            if p.solid == nil then p.solid = true end
            p.id = #out.pieces + 1
            out.pieces[#out.pieces + 1] = p
        end
    end
    log("Layout: The Bends read, %d pieces, %d hidden actors (%.0f ms)", #out.pieces, #out.hide, (os.clock() - t0) * 1000)
    return out
end

local function pieces()
    if layout == nil then layout = readLayout() end
    return layout and layout.pieces or {}
end
-- the few pieces with a value under `key` ("hold", "join"), looked for often
local withKey = {}
local function piecesWith(key)
    local list = withKey[key]
    if list and withKey.of == layout then return list end
    if withKey.of ~= layout then withKey = { of = layout } end
    list = {}
    for _, p in ipairs(pieces()) do if p[key] then list[#list + 1] = p end end
    withKey[key] = list
    return list
end

---------------------------------------------------------------- assets and materials

-- (an asset is kept only while pieces wear it: once they are gone the engine may free it)
local assetCache = {}
local function asset(path)
    if type(path) ~= "string" or path == "" or path:find(":", 1, true) then return nil end
    local o = assetCache[path]
    if o ~= nil then
        if o == false then return nil end
        if valid(o) then return o end
    end
    o = nil
    pcall(function() o = LoadAsset(path) end)
    if not valid(o) then
        o = nil
        pcall(function() o = StaticFindObject(path) end)
    end
    if valid(o) then assetCache[path] = o return o end
    assetCache[path] = false
    return nil
end

-- A material of its own made from a recipe: { base = asset path, num = { P = n }, vec = { P = { r, g, b, a } },
-- tex = { P = path } }.
local function made(c, slot, rec)
    local base = asset(rec.base)
    if not base then return nil end
    local m = nil
    pcall(function()
        m = c:CreateDynamicMaterialInstance(slot, base, FName("DDSMP_LayoutMID"))
        for k, v in pairs(rec.num or {}) do m:SetScalarParameterValue(FName(k), v) end
        for k, v in pairs(rec.vec or {}) do
            m:SetVectorParameterValue(FName(k), { R = v[1] or 1, G = v[2] or 1, B = v[3] or 1, A = v[4] or 1 })
        end
        for k, v in pairs(rec.tex or {}) do
            local t = asset(v)
            if t then m:SetTextureParameterValue(FName(k), t) end
        end
    end)
    return m
end

-- A material on slot `slot`: an asset path, or a recipe ("" keeps the model's own).
local function wear(c, slot, what)
    if type(what) == "string" then
        local m = asset(what)
        if m then pcall(function() c:SetMaterial(slot, m) end) end
    elseif type(what) == "table" and type(what.base) == "string" then
        made(c, slot, what)
    end
end

-- Pictures of the mod's own on pieces of the layout: a piece of model `mesh` standing within `r` of x, y wears
-- the file (in assets/bends) as texture `param` of a material made from the one on its slot `slot`.
Layout.PICTURES = {
    -- the V billboard at the east end: both panels
    { mesh = "SM_BulletinPanelLg", x = 29858, y = 22058, r = 300, slot = 1, param = "Texture", file = "ad_nightclub.png" },
}

local function pictureFor(p)
    local name = p.mesh:match("([%w_]+)$")
    for _, w in ipairs(Layout.PICTURES) do
        if w.mesh == name and (p.x - w.x) ^ 2 + (p.y - w.y) ^ 2 <= w.r ^ 2 then return w end
    end
    return nil
end

-- (the texture is loaded for every piece and held only by the piece's material: nothing keeps a pointer to it)
local function putPicture(c, w)
    local ok, e = pcall(function()
        local KRL = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        local t = KRL:ImportFileAsTexture2D(c, Core.MOD_DIR .. "/assets/bends/" .. w.file)
        if not valid(t) then error("the file could not be read") end
        local m = c:CreateDynamicMaterialInstance(w.slot, c:GetMaterial(w.slot), FName("DDSMP_LayoutPicture"))
        if not valid(m) then error("no material") end
        m:SetTextureParameterValue(FName(w.param), t)
    end)
    if not ok then log("Layout: the picture %s could not be put up: %s", w.file, tostring(e)) end
end

---------------------------------------------------------------- sizes, surfaces, drawing

local boundsOf = {}         -- mesh path -> { ex, ey, ez }, unscaled
local function localBounds(p)
    if p.kind ~= "mesh" then return { ex = 6, ey = 6, ez = 6 } end
    local b = boundsOf[p.mesh]
    if b then return b end
    b = { ex = 25, ey = 25, ez = 25 }
    local mesh = asset(p.mesh)
    if mesh then
        pcall(function()
            local e = mesh:GetBounds().BoxExtent
            b = { ex = e.X, ey = e.Y, ez = e.Z }
        end)
        boundsOf[p.mesh] = b
    end
    return b
end

-- What a model's surface counts as for the game (spraying on outer walls, furnishing a hideout's floor,
-- walls and ceiling). A piece's `phys` says it; without one it is worked out as DDS Scout does.
local PHYS = { outerWall = "/Game/PhysicalMaterials/outerWallPhysMat.outerWallPhysMat", wall = "/Game/PhysicalMaterials/wallPhysMat.wallPhysMat",
    floor = "/Game/PhysicalMaterials/floorPhysMat.floorPhysMat", ceiling = "/Game/PhysicalMaterials/ceilingPhysMat.ceilingPhysMat",
    tableTop = "/Game/PhysicalMaterials/tableTopPhysMat.tableTopPhysMat" }
local PLAIN_PHYS = "/Engine/EngineMaterials/DefaultPhysicalMaterial.DefaultPhysicalMaterial"
local NOT_WALLS = { "tree", "bush", "plant", "foliage", "grass", "ivy", "hedge", "juniper", "_das_", "lilac", "rosebush", "sage", "cotoneaster", "pine",
    "conifer", "tule", "cactus", "rock", "boulder", "cliff", "flatland", "landscape", "terrain", "hill", "mound", "car_", "_car", "vehicle", "truck",
    "caravan", "busstop", "van_", "wicket", "chain", "fenceindustrial", "fence_a", "construction_fence", "fence_d_wall", "parkfence", "bars", "grill",
    "railing", "lamp", "lantern", "lightgenerator", "traffic", "pole", "sign", "billboard", "bulletin", "poster", "antenna", "wire", "cable", "crane",
    "ladder", "stair", "scaffold", "tent", "tarp", "flag", "cloth", "curtain", "window", "door", "gates", "stationgate", "glass", "water", "sidewalk",
    "street", "road", "curb", "floor", "roof", "pipe", "barrel", "crate", "pallet", "dumpster", "trash", "bench", "table", "chair", "sofa", "tire",
    "tank", "silo", "slide", "swing" }
local ownPhys = {}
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
local hideBoxes = nil
local function hideouts()
    if hideBoxes then return hideBoxes end
    hideBoxes = {}
    for _, q in ipairs(pieces()) do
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
                -- (a flat piece over the box's middle is its roof: what hangs from a ceiling goes on it)
                if p.z > h[3] then return own ~= "ceilingPhysMat" and "ceiling" or nil end
                if own ~= "floorPhysMat" and own ~= "ceilingPhysMat" and own ~= "tableTopPhysMat" then return "floor" end
            elseif level and high >= 150 and long >= 100 then
                if own == "DefaultPhysicalMaterial" or own == "outerWallPhysMat" then return "wall" end
            end
            return nil
        end
    end
    if own ~= "DefaultPhysicalMaterial" then return nil end
    if p.hidden then return nil end
    if not level or high < 200 or long < 200 then return nil end
    local name = p.mesh:lower()
    for _, word in ipairs(NOT_WALLS) do
        if name:find(word, 1, true) then return nil end
    end
    return "outerWall"
end
local function applyPhys(p, a)
    local kind = physOf(p)
    pcall(function()
        local m = kind and asset(PHYS[kind]) or nil
        if not m and p.hidden and p.phys == nil then m = asset(PLAIN_PHYS) end
        if m then a.StaticMeshComponent:SetPhysMaterialOverride(m) end
    end)
end
local function applyDraw(p, a)
    local b = localBounds(p)
    local size = 2 * math.max(b.ex * (p.sx or 1), b.ey * (p.sy or 1), b.ez * (p.sz or 1))
    local far = 0
    for _, tier in ipairs(Layout.config.DrawFar) do
        if size < tier[1] then far = tier[2] break end
    end
    pcall(function()
        local c = a.StaticMeshComponent
        if not valid(c) then c = a.BushMesh end      -- (a live bush)
        c:SetCullDistance(far)
        -- (the flat slabs of ground lie on the ground: their shadow falls on nothing, save over the sewer)
        local slab = p.mesh == "/Engine/BasicShapes/Plane.Plane" and not p.solid and (p.pitch or 0) == 0 and (p.roll or 0) == 0
            and not (p.x > 17900 and p.x < 18800 and p.y > 6400 and p.y < 15800)
        if slab or size < Layout.config.ShadowFrom then c:SetCastShadow(false) end
    end)
end

---------------------------------------------------------------- actors and their links

local function classOf(path)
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
-- (imported as paths, objects of another level than the holder's come out empty: the array is imported at its
-- new length and every place set by hand)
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
-- An actor piece the game's save keeps (keep = { property = value }): the actor of its class with those values
-- that is in the world already. Of several, the one that holds something stays and the others go.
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
local noHost = {}
local function hostActor(cls, where)
    local key = cls
    for k, v in pairs(where or {}) do key = key .. "|" .. tostring(k) .. "=" .. tostring(v) end
    local a = hosts[key]
    if a and valid(a) then return a end
    if noHost[key] then return nil end      -- (not there a moment ago, in this same pass)
    a = worldActor(cls, where)
    hosts[key] = a
    if not a then noHost[key] = true end
    return a
end
local function leaveArrays(r)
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

-- An actor piece's props may name another actor piece ({ ref = "name" }): that one's actor is put into the
-- property once both are in the world. Further, once those are in:
--   refs = { property = { "name", ... } }   an array property filled with those pieces' actors
--   join = { { cls =, prop =, where = } }   the actor added to an array of one of the world's own actors
--   call = { "function", ... }              the actor's own functions called (no arguments)
--   listed = { cls =, prop =, prune = }     its name put into a list of names one of the world's actors keeps
--   poke = { { cls =, fn = } }              that function called on every actor of a class in the world
local function linkActors()
    linkSoon, noHost = false, {}
    local byName, known = {}, {}
    for _, q in ipairs(pieces()) do
        local r = run[q.id]
        if q.kind == "actor" and q.name then known[q.name] = true end
        if q.kind == "actor" and q.name and r and valid(r.light) then byName[q.name] = r.light end
    end
    for _, q in ipairs(pieces()) do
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
                                log("Layout: %s not added to %s.%s", tostring(q.name or q.cls), tostring(j.cls), tostring(j.prop))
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
                        log("Layout: %s not listed in %s.%s", me, tostring(q.listed.cls), tostring(q.listed.prop))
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

---------------------------------------------------------------- pieces in and out

local MESH_ACTOR = "/Script/Engine.StaticMeshActor"

local function spawnLight(world, p)
    local cls = p.spot and "/Script/Engine.SpotLight" or "/Script/Engine.PointLight"
    local rot = p.spot and { Pitch = p.pitch, Yaw = p.yaw, Roll = p.roll } or { Pitch = 0, Yaw = 0, Roll = 0 }
    local l = world:SpawnActor(StaticFindObject(cls), { X = p.x, Y = p.y, Z = p.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(l) then return nil end
    pcall(function() l:K2_SetActorLocationAndRotation({ X = p.x, Y = p.y, Z = p.z }, rot, false, {}, true) end)
    local c = l.LightComponent
    c:SetMobility(2)
    c:SetCastShadows(false)
    if p.spot then
        pcall(function() c:SetInnerConeAngle(tonumber(p.inner) or 58) end)
        pcall(function() c:SetOuterConeAngle(tonumber(p.outer) or 80) end)
    end
    c:SetIntensity(p.intensity or LIGHT_DEFAULT.intensity)
    c:SetAttenuationRadius(p.radius or LIGHT_DEFAULT.radius)
    c:SetLightColor({ R = p.r or 1, G = p.g or 1, B = p.b or 1, A = 1 }, true)
    -- (not lit for a viewer far away: set on the component, which takes it when it is shown anew)
    pcall(function()
        c.MaxDrawDistance = Layout.config.LampFar
        c.MaxDistanceFadeRange = Layout.config.LampFar * 0.15
        c:SetVisibility(false, false)
        c:SetVisibility(true, false)
    end)
    return l
end

local function spawnActorPiece(world, p, r)
    local cls = classOf(p.cls)
    if not cls then
        if not p.missing then log("Layout: class not found: %s", tostring(p.cls)) end
        p.missing = true
        return
    end
    local at, rot = { X = p.x, Y = p.y, Z = p.z }, { Pitch = p.pitch, Yaw = p.yaw, Roll = p.roll }
    local o = nil
    local kept = type(p.keep) == "table"
    if kept then
        pcall(function() o = keptActor(p) end)
        if valid(o) then pcall(function() o:K2_SetActorLocationAndRotation(at, rot, false, {}, true) end) end
    end
    if not valid(o) then
        o = nil
        pcall(function() o = world:SpawnActor(cls, at, rot) end)
    end
    if not valid(o) then return end
    -- (turned again once it is in, as DDS Scout does)
    pcall(function() o:K2_SetActorLocationAndRotation(at, rot, false, {}, true) end)
    -- (one of the game's people stands where the piece is put: left to the game he would fall)
    pcall(function()
        local mv = o.CharacterMovement
        if valid(mv) then
            mv.GravityScale = 0
            mv:SetMovementMode(0, 0)
        end
    end)
    -- nothing of it may go into the game's save (but a piece with `keep`)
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
            if not importText(o, k, tostring(v)) then log("Layout: %s.%s not set", tostring(p.cls), tostring(k)) end
        end
    end
    -- box = { "component", x, y, z }: a box component's half extents
    if type(p.box) == "table" then
        pcall(function() o[p.box[1]]:SetBoxExtent({ X = p.box[2], Y = p.box[3], Z = p.box[4] }, true) end)
    end
    -- boxes = { { "component", x, y, z, up }, ... }: several, each also set `up` over the actor's origin; unseen
    if type(p.boxes) == "table" then
        for _, b in ipairs(p.boxes) do
            pcall(function()
                local c = o[b[1]]
                c:SetBoxExtent({ X = b[2], Y = b[3], Z = b[4] }, true)
                if b[5] then c:K2_SetRelativeLocation({ X = 0, Y = 0, Z = b[5] }, false, {}, true) end
                c:SetHiddenInGame(true, false)
            end)
        end
    end
    -- parts = { component = { mesh = path, scale = n, mat = material } }: a mesh component with another model,
    -- size or material (with another model and no material named, the model's own)
    if type(p.parts) == "table" then
        for name, part in pairs(p.parts) do
            if type(part) == "table" then
                pcall(function()
                    local c = o[name]
                    if type(part.mesh) == "string" then
                        local m = asset(part.mesh)
                        if m then
                            c:SetStaticMesh(m)
                            if part.mat == nil then
                                for i = 0, 3 do pcall(function() c:SetMaterial(i, nil) end) end
                            end
                        end
                    end
                    if tonumber(part.scale) then c:SetRelativeScale3D({ X = part.scale, Y = part.scale, Z = part.scale }) end
                    if part.mat ~= nil then wear(c, 0, part.mat) end
                end)
            end
        end
    end
    -- a spline road piece: its one spline mesh bent to the layout's curve (start, start tangent, end, end
    -- tangent in the actor's own space); walked on through the layout's own collision pieces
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
    if p.ghost then pcall(function() o:SetActorHiddenInGame(true) end) end
    r.light = o
    linkSoon = true
end

-- Bushes as the game has them: its ActiveBush rustles, makes a noise the police hear and
-- breaks a sprint while the player is in it (tick on only then; otherwise a still actor).
-- "own": the bush's model has a collision shape of its own and goes into the ActiveBush as
-- its BushMesh. "shape": a model without one stays as it is, and an unseen ActiveBush with
-- the game's own bush model (a sphere of collision, 330 wide) is put in it at its width.
local BUSH_CLASS = "/Game/Interactive/ActiveBushes/ActiveBush.ActiveBush_C"
local BUSH_WIDTH = 330
local BUSHES = {}
for _, m in ipairs({ "/Game/_Remastered_/NaturePackage/Meshes/RescaledFlora/bush02.bush02", "/Game/_Remastered_/NaturePackage/Meshes/RescaledFlora/bush03.bush03",
        "/Game/_Remastered_/NaturePackage/Meshes/RescaledFlora/bush04.bush04", "/Game/_Remastered_/NaturePackage/Meshes/RescaledFlora/bush05.bush05",
        "/Game/AssetPacks/Realistic_Bushes_1/Meshes/Bushes/Small_Flatland/SM_S_Flatland_6.SM_S_Flatland_6" }) do BUSHES[m] = "own" end
for _, n in ipairs({ "Cotoneaster101", "Cotoneaster102", "Cotoneaster103", "EvergreenHedge_4ft", "EvergreenHedge_9ft", "Lilac101", "Lilac102", "Lilac103",
        "PfitzerJuniper101", "PfitzerJuniper102", "PfitzerJuniper103", "RoseBush101", "RoseBush101A", "RoseBush101B", "RoseBush102", "RoseBush102B",
        "RoseBush103", "RoseBush103B", "RussianSage101", "RussianSage102", "SpartanJuniper101", "SpartanJuniper102", "SpartanJuniper103" }) do
    BUSHES["/Game/AssetPacks/RealisticFoliage1_Bushes/Meshes/Bushes/SM_DAS_" .. n .. ".SM_DAS_" .. n] = "own"
end
for _, m in ipairs({ "/Game/TreePack_1/Meshes/Bush_sm_dd.Bush_sm_dd", "/Game/TreePack_1/Meshes/Bush_sm_lv.Bush_sm_lv", "/Game/TreePack_1/Meshes/Bush_bg_dd.Bush_bg_dd",
        "/Game/TreePack_1/Meshes/Bush_bg_lv.Bush_bg_lv", "/Game/ForestSet/Meshes/SM_Bush01.SM_Bush01", "/Game/ForestSet/Meshes/SM_Bush02.SM_Bush02" }) do BUSHES[m] = "shape" end
Layout.BUSHES = BUSHES

local function spawnBush(world, p, mesh, kind)
    local cls = classOf(BUSH_CLASS)
    if not cls then return nil end
    local a = world:SpawnActor(cls, { X = p.x, Y = p.y, Z = p.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then return nil end
    local c = a.BushMesh
    if not valid(c) then pcall(function() a:K2_DestroyActor() end) return nil end
    pcall(function() a:SetActorTickEnabled(false) end)
    if kind == "own" then
        c:SetStaticMesh(mesh)
        a:K2_SetActorLocationAndRotation({ X = p.x, Y = p.y, Z = p.z }, { Pitch = p.pitch, Yaw = p.yaw, Roll = p.roll }, false, {}, true)
        a:SetActorScale3D({ X = p.sx, Y = p.sy, Z = p.sz })
    else
        local b = localBounds(p)
        local w = 2 * math.max(b.ex * p.sx, b.ey * p.sy) / BUSH_WIDTH
        a:SetActorScale3D({ X = w, Y = w, Z = w })
        pcall(function() a:SetActorHiddenInGame(true) end)
    end
    pcall(function() c:SetRelativeScale3D({ X = 1, Y = 1, Z = 1 }) end)
    return a
end

local function spawnMesh(world, p, r)
    local mesh = asset(p.mesh)
    if not mesh then
        if not p.missing then log("Layout: mesh not found: %s", tostring(p.mesh)) end
        p.missing = true
        return
    end
    local bush = BUSHES[p.mesh]
    if bush == "own" and not p.hidden then
        local b = nil
        pcall(function() b = spawnBush(world, p, mesh, "own") end)
        if valid(b) then
            r.actor = b
            applyDraw(p, b)
            if type(p.mats) == "table" then
                for i, m in ipairs(p.mats) do wear(b.BushMesh, i - 1, m) end
            end
            return
        end
    end
    -- (spawned unturned and turned after, as DDS Scout does: SpawnActor drops a pitch of +-90 and gets other pitches wrong)
    local a = world:SpawnActor(StaticFindObject(MESH_ACTOR), { X = p.x, Y = p.y, Z = p.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then return end
    r.actor = a
    -- (what nobody runs into is told so before it has a model: no body is made for it and taken away again)
    if p.solid == false then pcall(function() a:SetActorEnableCollision(false) end) end
    a:SetMobility(2)
    a.StaticMeshComponent:SetStaticMesh(mesh)
    a:K2_SetActorLocationAndRotation({ X = p.x, Y = p.y, Z = p.z }, { Pitch = p.pitch, Yaw = p.yaw, Roll = p.roll }, false, {}, true)
    a:SetActorScale3D({ X = p.sx, Y = p.sy, Z = p.sz })
    applyPhys(p, a)
    applyDraw(p, a)
    if type(p.mats) == "table" then
        for i, m in ipairs(p.mats) do wear(a.StaticMeshComponent, i - 1, m) end
    end
    if p.picture == nil then p.picture = pictureFor(p) or false end
    if p.picture then putPicture(a.StaticMeshComponent, p.picture) end
    -- mid = { base, tex, vec, num }: one material made per world and recipe, on every slot
    if type(p.mid) == "table" and type(p.mid.base) == "string" then
        local key = json.encode(p.mid)
        local m = mids[key]
        if not valid(m) then
            m = made(a.StaticMeshComponent, 0, p.mid)
            mids[key] = m
        end
        if valid(m) then
            local n = 1
            pcall(function() n = a.StaticMeshComponent:GetNumMaterials() end)
            for slot = 0, math.max(0, n - 1) do
                pcall(function() a.StaticMeshComponent:SetMaterial(slot, m) end)
            end
        end
    end
    if p.solid ~= false then pcall(function() a:SetActorEnableCollision(true) end) end
    -- an invisible piece: only its collision counts
    if p.hidden then pcall(function() a:SetActorHiddenInGame(true) end) end
    if bush == "shape" and not p.hidden then pcall(function() r.bush = spawnBush(world, p, nil, "shape") end) end
end

local function spawn(player, p)
    local world = player:GetWorld()
    local r = {}
    if p.kind == "light" then
        r.light = spawnLight(world, p)
    elseif p.kind == "actor" then
        spawnActorPiece(world, p, r)
    else
        spawnMesh(world, p, r)
    end
    if r.actor or r.light then run[p.id] = r end
end

-- (an actor the game's save keeps stays in the world: what it holds is not the layout's to throw away)
local function unspawn(p)
    local r = run[p.id]
    run[p.id] = nil
    if not r then return end
    if r.joined then pcall(leaveArrays, r) end
    pcall(function() if alive(r.actor) then r.actor:K2_DestroyActor() end end)
    pcall(function() if alive(r.bush) then r.bush:K2_DestroyActor() end end)
    if type(p.keep) == "table" then return end
    pcall(function() if alive(r.light) then r.light:K2_DestroyActor() end end)
end

---------------------------------------------------------------- the hide list

-- The world's own actors named in the hide list are hidden and walked through while the layout is shown, and
-- put back as they were when it is not. The list is gone through again every HideEvery seconds: a level that
-- streams out and in again brings its actors back as new ones (the game reloads the city when a save is
-- loaded from inside a game), the game shows some of its things again by itself, and an actor it makes anew
-- when a save is loaded gets another name (an entry with a place, `at`, is that actor only where it stands).
local function standsAt(a, at)
    if type(at) ~= "table" then return true end
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    return ok and l ~= nil and math.abs(l.X - at[1]) < 40 and math.abs(l.Y - at[2]) < 40
end
local hideTries = {}
local hideClassAt, hideWait = 0, 15
local function hideOne(n, a)
    local h = { actor = a, hid = false, coll = true }
    pcall(function() h.hid = a.bHidden == true end)
    pcall(function() h.coll = a:GetActorEnableCollision() end)
    pcall(function() a:SetActorHiddenInGame(true) end)
    pcall(function() a:SetActorEnableCollision(false) end)
    hidden[n] = h
end
local levelOf, levelPath = nil, {}
-- whether a level is in, and which load of it (a level that streams out and in again is a new object)
local function levelIn(player, name)
    if not levelOf then
        levelOf = {}
        pcall(function()
            player:GetWorld().StreamingLevels:ForEach(function(_, el)
                local ls = el:get()
                local pk = ls:GetWorldAssetPackageFName():ToString()
                levelOf[pk:match("[^/]+$") or pk] = ls
                levelPath[pk:match("[^/]+$") or pk] = pk
            end)
        end)
    end
    local ls = levelOf[name]
    if not ls then return true, name end
    local key = nil
    pcall(function()
        local lvl = ls.LoadedLevel
        if lvl and lvl:IsValid() then
            key = "in"
            pcall(function() key = tostring(lvl:GetAddress()) end)
        end
    end)
    return key ~= nil, key
end
local function hideScan(player)
    hideScanAt = nil
    local want, missing, slow, looks = {}, 0, false, 0
    for _, h in ipairs(layout and layout.hide or {}) do
        local got = hidden[h.name]
        -- (hidden in an earlier load of its level: that actor went with the level and is never asked anything again)
        if got and got.key ~= nil and h.level then
            local _, key = levelIn(player, h.level)
            if key ~= got.key then hidden[h.name], got = nil, nil end
        end
        if got and alive(got.actor) and not standsAt(got.actor, h.at) then
            pcall(function() got.actor:SetActorHiddenInGame(got.hid) end)
            pcall(function() got.actor:SetActorEnableCollision(got.coll) end)
            hidden[h.name], got = nil, nil
        end
        if got and alive(got.actor) then
            pcall(function()
                if got.actor.bHidden ~= true then
                    got.actor:SetActorHiddenInGame(true)
                    got.actor:SetActorEnableCollision(false)
                end
            end)
        else
            missing = missing + 1
            if h.level then
                -- looked up by its path only while its level is in, two a tick, after 0, 3, 10 and 30 s of each load
                local isIn, key = levelIn(player, h.level)
                local t = hideTries[h.name]
                if type(t) ~= "table" or t.key ~= key then
                    t = { key = key, n = 0, at = 0 }
                    hideTries[h.name] = t
                    hideWait, hideClassAt = 15, math.min(hideClassAt, os.clock() + 15)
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
                        hideScanAt = os.clock()
                    end
                end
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
    if not hideScanAt then hideScanAt = os.clock() + Layout.config.HideEvery end
    if missing == 0 then return end
    if slow and os.clock() >= hideClassAt then
        -- (not found again and again: asked for ever more seldom, until a level comes or goes)
        local still = missing
        hideClassAt = os.clock() + hideWait
        for cls, names in pairs(want) do
            local list = {}
            pcall(function() list = FindAllOf(cls) or {} end)
            for _, a in ipairs(list) do
                local n = nil
                pcall(function() n = a:GetFName():ToString() end)
                if n and names[n] and alive(a) and (names[n] == true or standsAt(a, names[n].at)) then
                    hideOne(n, a)
                    if type(names[n]) == "table" and names[n].level then hidden[n].key = select(2, levelIn(player, names[n].level)) end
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
                                if e.level then hidden[name].key = select(2, levelIn(player, e.level)) end
                                names[name] = nil
                                missing = missing - 1
                                break
                            end
                        end
                    end
                end
            end
        end
        hideWait = missing < still and 15 or math.min(300, hideWait * 2)
    end
end

local function unhideAll()
    for _, h in pairs(hidden) do
        if alive(h.actor) then
            pcall(function() h.actor:SetActorHiddenInGame(h.hid) end)
            pcall(function() h.actor:SetActorEnableCollision(h.coll) end)
        end
    end
    hidden, hideScanAt, hideTries, hideWait = {}, nil, {}, 15
end

---------------------------------------------------------------- navigation

-- The game's navmesh is the cooked one and is told to change only for modifiers, and then the navigation system
-- keeps no level geometry: nothing a layout adds is walkable for the game's people. What works:
--  * when a world's navigation system is created the level's navmesh is set to full runtime generation: the
--    navigation system then keeps geometry;
--  * as soon as the world plays (the player's ClientRestart, else the first tick) it is set back, so levels
--    streaming in do not rebuild the city;
--  * while the pieces go into the world or out of it, and NavSettle seconds after, runtime generation is on
--    again: the tiles under the pieces are built from the real geometry there.
local N = rawget(_G, "DDSMP_LayoutNav")
if not N then
    N = { store = false, armed = false, open = false, closeAt = nil }
    rawset(_G, "DDSMP_LayoutNav", N)
end
local function navSet(mode, all)
    local n = 0
    -- (`all`: a world that is only coming in has no list of its actors yet)
    local list = not all and Core.actors("/Script/NavigationSystem.RecastNavMesh") or nil
    if not list or #list == 0 then list = FindAllOf("RecastNavMesh") or {} end
    for _, nav in ipairs(list) do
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
        if Layout.config.Nav == false or not Core.expansion("Bends") then return end
        N.open, N.closeAt = false, nil
        N.store = navSet(2, true) > 0
        N.armed = N.store
    end)
    pcall(RegisterHook, "/Script/Engine.PlayerController:ClientRestart", function() navBack() end)
end
local function navTouch()
    if not N.store or Layout.config.Nav == false then return end
    if not N.open then
        N.open = true
        navSet(2)
    end
    N.closeAt = os.clock() + Layout.config.NavSettle
end
local function navFrame()
    navBack()
    if N.open and not pending and N.closeAt and os.clock() >= N.closeAt then
        N.open, N.closeAt = false, nil
        navSet(1)
    end
end

---------------------------------------------------------------- shown or not

local function unspawnAll()
    local had = next(run) ~= nil
    for _, p in ipairs(pieces()) do unspawn(p) end
    run, pending, mids, hosts = {}, nil, {}, {}
    assetCache = {}
    unhideAll()
    shown = false
    if had then navTouch() end
end

local function spawnAll(player)
    shown = true
    if layout and #layout.hide > 0 then hideScanAt = os.clock() + 1 end
    local list = {}
    for _, p in ipairs(pieces()) do
        if not run[p.id] then list[#list + 1] = p end
    end
    -- nearest the player first, but first what the world's own actors wait for
    local at = nil
    pcall(function() at = player:K2_GetActorLocation() end)
    if at then
        local d = {}
        for _, p in ipairs(list) do d[p] = (p.keep or p.hold) and -1 or ((p.x - at.X) ^ 2 + (p.y - at.Y) ^ 2) end
        table.sort(list, function(a, b) return d[a] < d[b] end)
    end
    pending, pendingAt = list, 1
end

-- DDS Scout (the dev tool) showing this same layout itself: its own switch file says so.
local function scoutShows()
    local dir = Layout.SCOUT
    if not exists(dir .. "/enabled.txt") or exists(dir .. "/play.txt") or exists(dir .. "/off.txt") then return false end
    local f = io.open(dir .. "/build_state.json", "r")
    if not f then return false end
    local text = f:read("a") or ""
    f:close()
    return text:find('"shown"%s*:%s*true') ~= nil and text:match('"layout"%s*:%s*"([%w_%-]+)"') == Layout.SCOUT_LAYOUT
end
Layout.scoutShows = scoutShows

-- A world is told from the next by the address of its UWorld and by its clock (real time starts again near 0
-- in every new world): an address alone can come back after a load. A save loaded from inside a game is the
-- same world (the game reloads the city level in it): the pieces stay, the hide list is gone through again.
local seen = { world = nil, real = -1 }

-- While the dev tool shows the layout its bushes are plain models. An unseen bush of the
-- game's goes into each of them then (a few a look), so they rustle there as well.
local scoutBush = nil
local function scoutBushes(player, now)
    if not (wanted and scoutHas) then
        if scoutBush then
            for _, a in ipairs(scoutBush.actors) do pcall(function() if valid(a) then a:K2_DestroyActor() end end) end
            scoutBush = nil
        end
        return
    end
    if not scoutBush then
        local list = {}
        for _, p in ipairs(pieces()) do
            if p.kind == "mesh" and BUSHES[p.mesh] and not p.hidden then list[#list + 1] = p end
        end
        scoutBush = { list = list, at = 1, actors = {}, from = now + 6 }
    end
    local q = scoutBush
    if now < q.from or q.at > #q.list then return end
    local world = player:GetWorld()
    for _ = 1, 25 do
        local piece = q.list[q.at]
        if not piece then break end
        q.at = q.at + 1
        pcall(function()
            local a = spawnBush(world, piece, nil, "shape")
            if valid(a) then q.actors[#q.actors + 1] = a end
        end)
    end
    if q.at > #q.list then log("Layout: %d unseen bushes in the dev tool's copy of the Bends", #q.actors) end
end
local function newWorld()
    -- (every actor kept here went with the old world: nothing of it is touched)
    run, pending, mids, hosts = {}, nil, {}, {}
    hidden, hideScanAt, hideTries, levelOf, levelPath, hideWait = {}, nil, {}, nil, {}, 15
    assetCache = {}
    linkSoon, shown = false, false
    wanted = Core.expansion("Bends")
    scoutHas = scoutShows()
    scoutBush = nil
    spawnAt = (wanted and not scoutHas) and (os.clock() + 3) or nil
    if wanted and scoutHas then log("Layout: DDS Scout shows the Bends' layout itself; the mod's copy stays out") end
end

-- (while nothing is being put in, five looks a second are enough: each asks the engine for
-- the pawn, the world and the time)
local quietUntil = 0
Core.onTick(function()
    if not live() then return end
    local t0 = os.clock()
    if not pending and t0 < quietUntil then return end
    quietUntil = t0 + 0.2
    -- (only while the player's own character is the one controlled, as DDS Scout did: not at the main menu)
    local player = Core.player()
    if not player then return end
    local controlled = false
    pcall(function() controlled = Core.statics():GetPlayerPawn(player, 0):GetAddress() == player:GetAddress() end)
    if not controlled then return end
    local w, rt = nil, nil
    pcall(function() w = player:GetWorld():GetAddress() end)
    pcall(function() rt = Core.statics():GetRealTimeSeconds(player) end)
    if w == nil then return end
    if w ~= seen.world or (rt and rt + 0.5 < seen.real) then
        seen.world = w
        newWorld()
    end
    if rt then seen.real = rt end
    local now = os.clock()
    if spawnAt and now >= spawnAt then
        spawnAt = nil
        if pieces()[1] then spawnAll(player) end
    end
    -- the dev tool taking the layout over, or leaving it
    if wanted and now >= scoutAt then
        scoutAt = now + 2
        local has = scoutShows()
        if has ~= scoutHas then
            scoutHas = has
            if has and (shown or spawnAt) then
                spawnAt = nil
                unspawnAll()
                log("Layout: DDS Scout shows the Bends' layout now; the mod's copy is taken out")
            elseif not has and not shown and not spawnAt then
                spawnAt = now + 1
                log("Layout: DDS Scout no longer shows the Bends' layout; the mod's copy goes in")
            end
        end
    end
    scoutBushes(player, now)
    navFrame()
    if pending then
        navTouch()
        local t0 = os.clock()
        -- (while the hooks are being set anew, the same frames take both)
        local budget = Layout.config.SpawnBudget * (Core.Hooks.busy() and 0.4 or 1)
        repeat
            local p = pending[pendingAt]
            if not p then
                pending = nil
                log("Layout: The Bends are in the world (%d of %d pieces)", (function() local n = 0 for _ in pairs(run) do n = n + 1 end return n end)(), #pieces())
                break
            end
            pendingAt = pendingAt + 1
            if not run[p.id] then
                local ok, e = pcall(spawn, player, p)
                if not ok and not p.failed then
                    p.failed = true
                    log("Layout: piece %d could not be put in: %s", p.id, tostring(e))
                end
            end
        until os.clock() - t0 >= budget
    end
    if not shown then return end
    -- one of the world's actors may fill its array anew after a piece was added to it (at its own start)
    if now >= rejoinAt then
        rejoinAt = now + 5
        local lists = {}
        for _, q in ipairs(piecesWith("join")) do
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
    -- hold = { cls =, prop =, value =, timer =, least = }
    if pending or spawnAt then linkSince = now end
    if now >= holdAt and now - linkSince < 60 then
        holdAt = now + 0.5
        local there = {}
        for _, q in ipairs(piecesWith("hold")) do
            local h = q.hold
            local r = run[q.id]
            if type(h) == "table" and not (r and r.linked) then
                there[h.cls] = there[h.cls] or FindAllOf(h.cls) or {}
                for _, a in ipairs(there[h.cls]) do
                    pcall(function()
                        if a:IsValid() and a[h.prop]:ToString() == h.value and a[h.timer] < (h.least or 10) then a[h.timer] = h.least or 10 end
                    end)
                end
            end
        end
    end
    if linkSoon and now >= linkAt then
        linkAt = now + (now - linkSince < 60 and 0.5 or 10)
        local ok, e = pcall(linkActors)
        if not ok then log("Layout: linking failed: %s", tostring(e)) end
    end
    if hideScanAt and now >= hideScanAt then
        local ok, e = pcall(hideScan, player)
        if not ok then
            hideScanAt = now + Layout.config.HideEvery
            log("Layout: the hide list failed: %s", tostring(e))
        end
    end
end)

---------------------------------------------------------------- for other files and tests

function Layout.shown() return shown end
function Layout.pieces() return pieces() end
function Layout.stats()
    local n, h = 0, 0
    for _ in pairs(run) do n = n + 1 end
    for _ in pairs(hidden) do h = h + 1 end
    return { pieces = #pieces(), spawned = n, pending = pending and (#pending - pendingAt + 1) or 0, hidden = h,
        hideList = layout and #layout.hide or 0, shown = shown, wanted = wanted, scout = scoutHas, nav = N }
end
-- The model actors of the pieces within `r` of a place: { actor, piece } each.
function Layout.actorsAt(x, y, r)
    local out = {}
    for _, p in ipairs(pieces()) do
        if math.abs(p.x - x) <= r and math.abs(p.y - y) <= r then
            local got = run[p.id]
            if got and got.actor then out[#out + 1] = { actor = got.actor, piece = p } end
        end
    end
    return out
end
function Layout.actorOf(name)
    for _, p in ipairs(pieces()) do
        if p.name == name and run[p.id] then return run[p.id].light end
    end
    return nil
end

---------------------------------------------------------------- lamps on one switch

-- A game switch turns one lamp. A lamp listed here goes with another one's: whenever that
-- lamp is switched, it takes the same state a moment later (found by place, so it holds for
-- DDS Scout's copy of the layout too). { x, y of the lamp, x, y of the lamp it goes with }
Layout.LAMP_PAIRS = {
    { 29840, 17131, 29360, 17131 },      -- "Ground floor", the room: the switch by the save station
}
local LAMP = "/Game/Interactive/appartmentLight.appartmentLight_C"

local function lampAt(a, x, y)
    local ok, l = pcall(function() return a:K2_GetActorLocation() end)
    return ok and l ~= nil and math.abs(l.X - x) < 30 and math.abs(l.Y - y) < 30
end

Core.Hooks.add(LAMP .. ":toggleLight", function(self)
    if not live() then return end
    local lamp = self:get()
    if not valid(lamp) then return end
    local pair = nil
    for _, q in ipairs(Layout.LAMP_PAIRS) do
        if lampAt(lamp, q[3], q[4]) then pair = q break end
    end
    if not pair then return end
    Core.after(0.05, function()
        if not valid(lamp) then return end
        local on = nil
        pcall(function() on = lamp.isOn end)
        if type(on) ~= "boolean" then return end
        for _, o in ipairs(FindAllOf("appartmentLight_C") or {}) do
            if valid(o) and lampAt(o, pair[1], pair[2]) then
                pcall(function() if o.isOn ~= on then o:toggleLight() end end)
            end
        end
    end)
end)

return Layout
