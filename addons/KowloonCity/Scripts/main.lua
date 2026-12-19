-- Kowloon city: puts the city of city.kw (this mod's folder) into the world around the player and takes it out
-- again. Nothing is in the world until it is asked for.
--
--   Ctrl + Shift + K   the city in / out
--   Ctrl + Shift + J   to the ground in front of it (puts the city in first)
--   console: kowcity | kowcity gate | kowcity off
--
-- The scene file: a line A (where to stand: x y z yaw), tables of models (M) and materials (T), then groups
-- (G id, middle x y z, reach in m, reach up and down in m), each followed by its copies, one a line: model,
-- x y z, pitch yaw roll, size x y z, draw distance, a material per slot (-1 = the model's own), and its lamps
-- (L x y z r g b power reach). Group 0 is always in the world; any other group only while the player is within
-- its reach, so of the 280,000 pieces only the ones around the player exist at any time. A line B is the ground
-- the city stands on (x from, to, y from, to): on it there are no police, and people walk its ways (city.walk).
-- Before the groups: K a kind of door leaf (model, size x y z, where its hinge is in it x y, its foot z, the turn
-- at which it points north, which of its sides is its width, a material), D a doorway that has one (hinge x y,
-- floor z, the way the shut leaf points, the side it opens to, how far open it rests, kind, the leaf's width).

local KEYS = { Toggle = "K", Gate = "J" }
local BUDGET = 0.004          -- seconds of building per frame
local MAX_LAMPS = 20
local LAMP_POWER = 2500
local PLAYER_CLASS = "playerCharacterBP_C"
local CARRIER = "/Game/StaticMeshes/BuildingsModular/docksPlaneConcreteBP.docksPlaneConcreteBP_C"

local function here()
    local src = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("\\", "/")
    return (src:match("^(.*)/[Ss]cripts/[^/]+$")) or "."
end
local DIR = here()

local function log(fmt, ...)
    print("[KowloonCity] " .. string.format(fmt, ...) .. "\n")
end
local function ok(o) return o ~= nil and pcall(function() return o:IsValid() end) and o:IsValid() end

-- Objects by their full path from the engine's own table of names, a tenth of a millisecond where UE4SS's
-- search takes six to thirty (DDSMultiplayer's quickfind.lua, which says how; this is a copy of it).
do
    local Quick = { state = "checking", asked = 0 }
    local CHECKS, MISSES = 4, 40

    function Quick.wrap(find)
        local helpers, nothing = nil, nil
        local agreed, missed = 0, 0
        local rows = {}         -- path -> what the helpers are asked with

        local function valid(o) return o ~= nil and o:IsValid() end

        local function ask(path)
            if not (helpers and helpers:IsValid()) then
                helpers = find("/Script/AssetRegistry.Default__AssetRegistryHelpers")
                if not valid(helpers) then error("no helpers") end
            end
            local row = rows[path]
            if not row then
                local package = path:match("^[^%.]+")
                row = { ObjectPath = FName(path), PackageName = FName(package), PackagePath = FName(package:match("^(.+)/")),
                        AssetName = FName(path:match("([^%./:]+)$")), AssetClass = FName("Object") }
                rows[path] = row
            end
            if helpers:IsAssetLoaded(row) ~= true then return nil end
            local o = helpers:GetAsset(row)
            return valid(o) and o or nil
        end

        return function(path, ...)
            if Quick.state == "off" or type(path) ~= "string" or select("#", ...) ~= 0
                or not (path:sub(1, 6) == "/Game/" or path:sub(1, 8) == "/Engine/") or not path:find("%.[^%./]+$") then
                return find(path, ...)
            end
            local ok, o = pcall(ask, path)
            if not ok then
                Quick.state, Quick.why = "off", tostring(o)
                return find(path)
            end
            Quick.asked = Quick.asked + 1
            if Quick.state == "checking" then
                local slow = find(path)
                if valid(slow) then
                    if o and o:GetAddress() == slow:GetAddress() then
                        agreed = agreed + 1
                        if agreed >= CHECKS then Quick.state = "on" end
                    elseif o then
                        Quick.state, Quick.why = "off", string.format("%s for %s", o:GetFullName(), path)
                    else
                        -- (the slow search also gives what the engine is still bringing in)
                        missed = missed + 1
                        if missed >= MISSES then Quick.state, Quick.why = "off", "nothing for " .. path end
                    end
                end
                return slow
            end
            if o then return o end
            -- (what the slow search gives for nothing: an object that is not valid)
            if nothing == nil then nothing = find("/Script/CoreUObject.DDSMPNothing") or false end
            return nothing or nil
        end
    end

    StaticFindObject = Quick.wrap(StaticFindObject)
    QUICKFIND = Quick
end

local cache = {}
OBJ_AT = {}           -- when what a search found was found (a global: the main chunk has no room for a local)
local obj
local curWorld = nil
local holder = nil      -- an unseen actor on which painted materials are made

-- A material of the game in another paint: "path|Tint=r,g,b|Brightness=x" is the material at path with the
-- named values set (three numbers: a colour, one: a number, a path: a texture). It draws wherever its parent draws.
local function painted(spec)
    local base, rest = spec:match("^([^|]+)|(.*)$")
    local parent = obj(base)
    if not parent or not ok(curWorld) then return nil end
    if not ok(holder) then
        local class = StaticFindObject("/Script/Engine.StaticMeshActor")
        holder = curWorld:SpawnActor(class, { X = 0, Y = 0, Z = -90500 }, { Pitch = 0, Yaw = 0, Roll = 0 })
        holder:SetMobility(2)
        holder.StaticMeshComponent:SetStaticMesh(obj("/Engine/BasicShapes/Cube.Cube"))
        holder:SetActorHiddenInGame(true)
        holder:SetActorEnableCollision(false)
    end
    local d = holder.StaticMeshComponent:CreateDynamicMaterialInstance(0, parent, FName("None"))
    if not ok(d) then return nil end
    for name, val in rest:gmatch("([^|=]+)=([^|]+)") do
        if val:sub(1, 1) == "/" then
            -- a path: a texture
            local tex = obj(val)
            if tex then d:SetTextureParameterValue(FName(name), tex) end
        else
            local v = {}
            for w in val:gmatch("[^,]+") do v[#v + 1] = tonumber(w) end
            if #v >= 3 then d:SetVectorParameterValue(FName(name), { R = v[1], G = v[2], B = v[3], A = v[4] or 1 })
            elseif #v == 1 then d:SetScalarParameterValue(FName(name), v[1]) end
        end
    end
    return d
end

obj = function(path)
    local o = cache[path]
    if o == false then return nil end
    -- (kept as it was found: a painted material, which the kinds' unseen actors wear, or a part of the engine
    -- itself, which is never freed. What only a search of the engine's objects finds is kept for two seconds:
    -- the search is slow, and a reference kept longer can point at freed memory)
    if o ~= nil and o ~= true and ok(o) then
        if path:find("|", 1, true) or path:sub(1, 8) == "/Script/" then return o end
        if os.clock() - (OBJ_AT[path] or -10) < 2 then return o end
    end
    o = nil
    if path:find("|", 1, true) then
        pcall(function() o = painted(path) end)
        if not ok(o) then return nil end       -- not kept as missing: the world may not be there yet
        cache[path] = o
        return o
    end
    -- An asset is asked for by its name every time and never taken from a kept reference: the engine frees
    -- a material, model, pose or class once nothing in the world uses it (the city left behind, a part of
    -- the map put away), and a kept reference can then pass for good while it points at something else.
    -- (Asking the loader is quick; a search of the engine's objects by name takes many milliseconds.)
    -- (what the loader gave is used again for half a second: in the city a handful of assets are asked for on
    -- every frame, and each asking is a line in the log)
    local k = OBJ_AT[0]
    if not k then k = {} OBJ_AT[0] = k end
    local had = k[path]
    if had and os.clock() - had.at < 0.5 and ok(had.o) then return had.o end
    pcall(function() o = LoadAsset(path) end)
    if ok(o) then
        cache[path] = true
        k[path] = { o = o, at = os.clock() }
        return o
    end
    if cache[path] == true then return nil end
    o = StaticFindObject(path)
    cache[path] = ok(o) and o or false
    OBJ_AT[path] = os.clock()
    return cache[path] or nil
end

-- the player's own character while it is the one being controlled (the lookups are kept: this runs every frame)
local viewport, statics = nil, nil
local function player(any)
    if not ok(viewport) then
        viewport = nil
        local engine = FindFirstOf("GameEngine")
        if not ok(engine) then return nil end
        local good, vp = pcall(function() return engine.GameViewport end)
        if not good or not ok(vp) then return nil end
        viewport = vp
    end
    if not ok(statics) then statics = StaticFindObject("/Script/Engine.Default__GameplayStatics") end
    if not ok(statics) then return nil end
    local good, pawn = pcall(function() return statics:GetPlayerPawn(viewport, 0) end)
    if not good or not ok(pawn) then return nil end
    local okc, name = pcall(function() return pawn:GetClass():GetFName():ToString() end)
    if not okc then return nil end
    -- (any is true: whatever the player's view is in now, a room shown from afar has a pawn of its own)
    if name ~= PLAYER_CLASS and not any then return nil end
    return pawn
end

-- Which of the actors made here are still in the world. A reference kept from an earlier frame cannot say: the
-- game may have destroyed the actor since, the engine may have given its memory to something else, and asking the
-- reference reads that memory. So the engine is asked for the actors of a class that live now; one of ours is
-- there while its address is among them. Nothing is ever called on one that is not.
local census, native = {}, {}
local function living(p, path, age, keep)
    local c = census[path]
    local now = os.clock()
    if c and now - c.at <= (age or 0) then return c.set end
    local set, list = {}, {}
    census[path] = { at = now, set = set, list = list }
    local class = native[path]
    if not class then
        class = StaticFindObject(path)
        if ok(class) and path:sub(1, 8) == "/Script/" then native[path] = class end
    end
    if not ok(class) or not ok(statics) then return set end
    local found = {}
    if not pcall(function() statics:GetAllActorsOfClass(p, class, found) end) then return set end
    local raw = found
    if #raw == 0 and type(found.OutActors) == "table" then raw = found.OutActors end
    for _, a in ipairs(raw) do
        pcall(function()
            local x = a
            if type(a) == "userdata" and a.IsValid == nil and a.get then x = a:get() end
            local addr = x:GetAddress()
            set[addr] = true
            if keep then list[#list + 1] = { addr, x } end
        end)
    end
    return set
end
local function addressOf(a)
    local good, n = pcall(function() return a:GetAddress() end)
    return good and n or nil
end
local CHARACTER = "/Script/Engine.Character"

local function quat(pitch, yaw, roll)
    if pitch == 0 and yaw == 0 and roll == 0 then return { X = 0, Y = 0, Z = 0, W = 1 } end
    local p, y, r = math.rad(pitch) / 2, math.rad(yaw) / 2, math.rad(roll) / 2
    local sp, cp, sy, cy, sr, cr = math.sin(p), math.cos(p), math.sin(y), math.cos(y), math.sin(r), math.cos(r)
    return { X = cr * sp * sy - sr * cp * cy, Y = -cr * sp * cy - sr * cp * sy, Z = cr * cp * sy - sr * sp * cy, W = cr * cp * cy + sr * sp * sy }
end

---------------------------------------------------------------- the scene file

-- The lines of a group stay text until the group is wanted: the file is read in a moment, and only what comes
-- near the player is ever taken apart.
local function numbers(l)
    local v = {}
    for w in l:gmatch("%S+") do v[#v + 1] = tonumber(w) end
    return v
end

local file = nil      -- { meshes, mats, groups = { [id] = { cx, cy, cz, far, zfar, lines } }, order, gate }
local function read()
    if file then return file end
    local f = io.open(DIR .. "/city.kw", "r")
    if not f then log("no city.kw in %s", DIR) return nil end
    local t0 = os.clock()
    local s = { meshes = {}, mats = {}, groups = {}, order = {}, copies = 0, wide = {}, near = {}, dkinds = {}, doorGrid = {}, nDoors = 0 }
    local cur
    for l in f:lines() do
        local c1 = l:sub(1, 1)
        if c1 == "G" then
            local id, cx, cy, cz, far, zfar, soft = l:match("^G\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t(%S+)\t?(%S*)")
            -- (a seventh number: 1 what is in this group can be walked through, 2 it is not drawn, only stood on)
            cur = { id = tonumber(id), cx = tonumber(cx), cy = tonumber(cy), cz = tonumber(cz), far = tonumber(far) * 100, zfar = tonumber(zfar) * 100, soft = soft == "1", unseen = soft == "2", lines = {} }
            s.groups[cur.id] = cur
            if cur.id ~= 0 then
                s.order[#s.order + 1] = cur
                -- what comes first when several are wanted: the floors and walls of the building the player is in,
                -- then the walls of the lanes around them and what stands in the rooms beside them, then the
                -- same further off
                cur.rank = (cur.zfar >= 5000 and 1) or (cur.far == 3400 and 2) or (cur.far == 2600 and 4) or 3
                -- the groups that are seen from far or from every level are few and looked at every time; the
                -- others are found by the 16 m square and the level they are on
                -- (what stands, hangs and is sprayed in the lanes of the street, and the curtains of its doorways:
                -- one sees down the whole length of a lane there, so all of it is in while the player is down there)
                cur.street = cur.cz < 300 and ((cur.far == 3000 and cur.soft) or cur.far == 2600)
                -- (the walls of the lanes from the street to the sky, 32 m squares; without them one looks through the
                -- houses at the far end of a lane)
                cur.lane = cur.far == 7200
                if cur.zfar >= 5000 or cur.far > 4000 or cur.street then
                    s.wide[#s.wide + 1] = cur
                else
                    local k = (math.floor(cur.cx / 1600) + 500) * 1000000 + (math.floor(cur.cy / 1600) + 500) * 1000 + math.floor(cur.cz / 300) + 500
                    s.near[k] = s.near[k] or {}
                    table.insert(s.near[k], cur)
                end
            end
        elseif c1 == "M" then s.meshes[#s.meshes + 1] = l:sub(3)
        elseif c1 == "T" then s.mats[#s.mats + 1] = l:sub(3)
        elseif c1 == "A" then
            local x, y, z, yaw = l:match("^A\t(%S+)\t(%S+)\t(%S+)\t(%S+)")
            s.gate = { X = tonumber(x), Y = tonumber(y), Z = tonumber(z), Yaw = tonumber(yaw) }
        elseif c1 == "B" then
            s.box = numbers(l:sub(3))
        elseif c1 == "X" then
            -- one of the game's actors put in with the city: class, where, its turn, and a mesh part of it with
            -- another material ("-" none) and size (0 its own)
            local cls, x, y, z, yaw, part, mat, size = l:match("^X	(%S+)	(%S+)	(%S+)	(%S+)	(%S+)	(%S+)	(%S+)	(%S+)")
            if cls then
                s.actors = s.actors or {}
                s.actors[#s.actors + 1] = { cls = cls, x = tonumber(x), y = tonumber(y), z = tonumber(z), yaw = tonumber(yaw), part = part,
                                            mat = mat ~= "-" and mat or nil, size = tonumber(size) or 0 }
            end
        elseif c1 == "K" then
            s.dkinds[#s.dkinds + 1] = numbers(l:sub(3))
        elseif c1 == "D" then
            local v = numbers(l:sub(3))
            local a = math.rad(v[4])
            local ux, uy = math.cos(a), math.sin(a)
            -- (wide: the leaf's width as a part of the 88 its kind is sized to; nx, ny: the side the leaf opens to)
            local wide = (v[8] or 88) / 88
            local d = { x = v[1], y = v[2], z = v[3], a = v[4], side = v[5], rest = v[6], kind = v[7], wide = wide, ux = ux, uy = uy,
                        nx = -uy * v[5], ny = ux * v[5], cx = v[1] + ux * 44 * wide, cy = v[2] + uy * 44 * wide, lv = math.floor(v[3] / 300), ang = v[6] }
            local k = (math.floor(d.x / 800) + 500) * 1000000 + (math.floor(d.y / 800) + 500) * 1000 + d.lv + 500
            s.doorGrid[k] = s.doorGrid[k] or {}
            table.insert(s.doorGrid[k], d)
            s.nDoors = s.nDoors + 1
        elseif c1 ~= "#" and cur then
            cur.lines[#cur.lines + 1] = l
            s.copies = s.copies + 1
        end
    end
    f:close()
    file = s
    log("city.kw: %d pieces in %d groups, %d door leaves of %d kinds, read in %.2f s", s.copies, #s.order + 1, s.nDoors, #s.dkinds, os.clock() - t0)
    return s
end

---------------------------------------------------------------- the city in the world

-- The city is in the world from the start. Taken out with the key it stays out, also the next time the game
-- runs, until the key puts it in again (a file "out.txt" in this folder says so).
local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end
local wanted = not exists(DIR .. "/out.txt")
local st = nil        -- what is in the world now

-- Other mods can read whether the city is in the world: state.txt of this folder holds "in" and a number that
-- changes each time it comes in, or "out".
local function tell(word)
    local f = io.open(DIR .. "/state.txt", "w")
    if not f then return end
    f:write(word .. (word == "in" and (" " .. os.time() .. math.random(1000, 9999)) or "") .. "\n")
    f:close()
end
tell("out")
local SMA, PL = nil, nil

-- Every actor made here is known by the name the engine gave it (a name is never given twice). Something kept
-- here can have been taken out of the world by the game, and the engine may then have put another actor where it
-- was: only what still has its own name is taken out by kill().
local nameOf = setmetatable({}, { __mode = "k" })
local function mine(a)
    pcall(function() nameOf[a] = a:GetFName():ToString() end)
    return a
end
local function kill(a)
    local done = false
    pcall(function()
        if not ok(a) then return end
        local n = nameOf[a]
        if n and a:GetFName():ToString() ~= n then return end
        a:K2_DestroyActor()
        done = true
    end)
    return done
end

-- What a group had is taken out a little every frame (a yard is hundreds of pieces): put in a line here, and
-- destroyed by leave() below.
local function unload(live)
    local line = st.leaving
    for _, c in pairs(live.carriers) do line[#line + 1] = c.actor st.carriers = st.carriers - 1 end
    for _, a in ipairs(live.actors) do line[#line + 1] = a end
    st.copies = st.copies - live.copies
    live.carriers, live.actors, live.lamps, live.on, live.at, live.copies, live.hid = {}, {}, {}, false, 1, 0, nil
end

local walkmap = nil    -- the ways people walk (city.walk), read when first wanted
-- (what takes each part out of the world; one table, as the main chunk is at Lua's limit of 200 locals)
local OFF = {}

-- destroys what waits in the line, `seconds` of it (nil: all)
function OFF.leave(s, seconds)
    local line, t0 = s.leaving, os.clock()
    while #line > 0 and (not seconds or os.clock() - t0 < seconds) do
        kill(line[#line])
        line[#line] = nil
    end
end

-- Kinds that throw no shadow: grass and flowers, and all that stands in the rooms and hangs at their windows (the
-- lamps of the city throw none, and the sun comes to the rooms through a window at most).
local LOW = { "grass", "flower", "ground_plant" }
function OFF.noShadow(g, k)
    if g.far == 1900 or g.far == 2600 then return true end
    if k.low == nil then
        local name = (k.path or ""):match("[^.]*$"):lower()
        k.low = false
        for _, w in ipairs(LOW) do if name:find(w, 1, true) then k.low = true end end
    end
    return k.low
end

-- The small aerials on the roofs, 1,300 of them: their own materials are not made for instanced meshes, so each
-- was a piece of its own to draw. They wear the same picture on a material that is.
function OFF.aerial(m)
    local n = m:GetFName():ToString():match("^roofAntenna0(%d)Mat$")
    if not n then return nil end
    local t = "roofAntenna0" .. n .. "Mat_texDiff+Rough"
    return obj("/Game/AssetPacks/AbandonedFactory/BaseMaterials/m_Base_Material_01.m_Base_Material_01|Albedo=/Game/Textures/RoofAntennas/"
        .. t .. "." .. t .. "|NormalMap=/Engine/EngineMaterials/DefaultNormal.DefaultNormal")
end

-- A kind's model is asked for by its name again right before it is set on anything: a kept reference can
-- point at freed memory while it still passes for good, and setting such a model ends the game. Said in
-- the log when the kept one was no longer the game's.
function OFF.fresh(k, where)
    if not k.path then return end
    -- (asked for a moment ago: the model has been on something of the world since. A group is built piece
    -- by piece, thousands of pieces of the same few kinds in a row)
    local t = os.clock()
    if k.freshAt and t - k.freshAt < 0.25 and ok(k.mesh) then return end
    k.freshAt = t
    local now = nil
    pcall(function() now = LoadAsset(k.path) end)
    if not ok(now) then return end
    local a = addressOf(now)
    if k.addr and a ~= k.addr then
        OFF.staleSaid = (OFF.staleSaid or 0) + 1
        if OFF.staleSaid <= 20 then
            log("a kept model was not the game's any more (%s): %s, taken anew (its keeper %s)", where, k.path,
                k.kept and "was made" or "was not made")
        end
        k.kept = false
    end
    k.mesh, k.addr = now, a
end

local function drop()
    local s = st
    OFF.doors()
    OFF.music()
    OFF.port()
    OFF.loot()
    OFF.tags()
    st = nil
    file = nil      -- read again next time: the file may be a newer one
    walkmap = nil
    if not s then return end
    st = s
    for _, live in pairs(s.live) do unload(live) end
    OFF.leave(s)
    for _, a in ipairs(s.keepers) do kill(a) end
    for _, l in ipairs(s.lampActors) do kill(l.actor) end
    kill(holder)
    holder = nil
    st = nil
    tell("out")
    -- nothing in the world wears the models and materials any more, so the engine may free them: look them up
    -- again next time instead of trusting what was found before
    for k in pairs(cache) do cache[k] = nil end
    log("out of the world")
end

---------------------------------------------------------------- rooms and floors that are cleared

-- A room somebody has made their own is empty: what stood in it is left out, nobody of the city walks in, nothing
-- lies about in it. The co-op mod says which rooms (claimed.txt in this folder: the time, then a line
-- "x0 x1 y0 y1 z0 z1" per room, the room's tiles and its floor to the next; a file older than a minute counts for
-- nothing). A whole floor sold as an apartment (lines F of city.zone: its box, then the box of its stairs) is
-- cleared of its inner walls and doors as well; its stairs stay.
local clear = { floors = nil, rooms = {}, at = -10, text = "", gen = 0, tiles = {}, tilesGen = -1 }
local FLOOR_IN = 30          -- this far in from a floor's outer walls its inner walls begin
local STAIR_OUT = 10         -- the walls along a floor's stairs are this near their box
local THIN = 0.15            -- a piece no thicker than this (of a metre-wide cube's width) is a wall, a casing, a lintel

local function clearFloors()
    if clear.floors then return clear.floors end
    clear.floors = {}
    local f = io.open(DIR .. "/city.zone", "r")
    if f then
        for l in f:lines() do
            if l:sub(1, 2) == "F " then
                local v = numbers(l:sub(3))
                if #v >= 10 then
                    clear.floors[#clear.floors + 1] = { x0 = v[1], x1 = v[2], y0 = v[3], y1 = v[4], z0 = v[5], z1 = v[6], sx0 = v[7], sx1 = v[8], sy0 = v[9], sy1 = v[10], floor = true }
                end
            elseif l:sub(1, 2) == "E " then
                -- (a room of the city that is always empty: the co-op mod sets something up in it)
                local v = numbers(l:sub(3))
                if #v >= 6 then
                    clear.floors[#clear.floors + 1] = { x0 = v[1], x1 = v[2], y0 = v[3], y1 = v[4], z0 = v[5], z1 = v[6] }
                end
            end
        end
        f:close()
    end
    return clear.floors
end

-- the boxes that reach into a group (false: none)
local function clearOf(g)
    if g.clearGen == clear.gen then return g.clearList end
    local list = false
    if g.id ~= 0 then
        for _, set in ipairs({ clearFloors(), clear.rooms }) do
            for _, b in ipairs(set) do
                if g.cx > b.x0 - 1700 and g.cx < b.x1 + 1700 and g.cy > b.y0 - 1700 and g.cy < b.y1 + 1700 and g.cz > b.z0 - 700 and g.cz < b.z1 + 700 then
                    list = list or {}
                    list[#list + 1] = b
                end
            end
        end
    end
    g.clearGen, g.clearList = clear.gen, list
    return list
end

-- is this piece of a group one that is left out
local function clearedPiece(g, v, list)
    local x, y, z = v[2], v[3], v[4]
    for _, b in ipairs(list) do
        if x > b.x0 and x < b.x1 and y > b.y0 and y < b.y1 and z > b.z0 - 8 and z < b.z1 - 12 then
            if g.far == 1900 then return true end
            if b.floor and x > b.x0 + FLOOR_IN and x < b.x1 - FLOOR_IN and y > b.y0 + FLOOR_IN and y < b.y1 - FLOOR_IN
                and not (x > b.sx0 - STAIR_OUT and x < b.sx1 + STAIR_OUT and y > b.sy0 - STAIR_OUT and y < b.sy1 + STAIR_OUT) then
                -- (all but the floor and the ceiling themselves: the walls, casings and lintels, and whatever
                -- hangs or stands there)
                if g.soft or g.far ~= 3400 or v[8] <= THIN or v[9] <= THIN then return true end
            end
        end
    end
    return false
end

-- is a door leaf one of a cleared floor's inner doors
local function clearedDoor(d)
    for _, b in ipairs(clearFloors()) do
        if b.floor and d.z > b.z0 - 3 and d.z < b.z1 - 12 and d.cx > b.x0 + FLOOR_IN and d.cx < b.x1 - FLOOR_IN and d.cy > b.y0 + FLOOR_IN and d.cy < b.y1 - FLOOR_IN then return true end
    end
    return false
end

-- the tiles nobody of the city may be on: n * 1000000 + r * 1000 + c
local function clearTiles(w)
    if clear.tilesGen == clear.gen or not w then return clear.tiles end
    local t = {}
    for _, set in ipairs({ clearFloors(), clear.rooms }) do
        for _, b in ipairs(set) do
            local n = math.floor((b.z0 - w.Z0) / w.LH + 0.5)
            for r = math.floor((w.XN - b.x1) / w.T + 0.01), math.ceil((w.XN - b.x0) / w.T - 0.01) - 1 do
                for c = math.floor((b.y0 - w.YW) / w.T + 0.01), math.ceil((b.y1 - w.YW) / w.T - 0.01) - 1 do
                    t[n * 1000000 + r * 1000 + c] = true
                end
            end
        end
    end
    clear.tiles, clear.tilesGen = t, clear.gen
    return t
end

local function clearAt(x, y, z)
    for _, set in ipairs({ clearFloors(), clear.rooms }) do
        for _, b in ipairs(set) do
            if x > b.x0 and x < b.x1 and y > b.y0 and y < b.y1 and z > b.z0 - 3 and z < b.z1 - 12 then return true end
        end
    end
    return false
end

-- claimed.txt, looked at once a second: when the rooms in it change, what is built of the groups round them is
-- taken out and built again without (or with) what stands in them
local function clearRead(now)
    if now - clear.at < 1 then return end
    clear.at = now
    local text, rooms = "", {}
    local f = io.open(DIR .. "/claimed.txt", "r")
    if f then
        local t = tonumber((f:read("*l") or ""):match("%d+"))
        if t ~= nil and math.abs(os.time() - t) < 60 then
            for l in f:lines() do
                local v = numbers(l)
                if #v >= 6 then
                    rooms[#rooms + 1] = { x0 = v[1], x1 = v[2], y0 = v[3], y1 = v[4], z0 = v[5], z1 = v[6] }
                    text = text .. l .. ";"
                end
            end
        end
        f:close()
    end
    if text == clear.text then return end
    local changed = {}
    local function mark(list, other)
        for _, b in ipairs(list) do
            local same = false
            for _, o in ipairs(other) do if o.x0 == b.x0 and o.y0 == b.y0 and o.z0 == b.z0 then same = true end end
            if not same then changed[#changed + 1] = b end
        end
    end
    mark(rooms, clear.rooms)
    mark(clear.rooms, rooms)
    clear.rooms, clear.text, clear.gen = rooms, text, clear.gen + 1
    local n = 0
    if st and file then
        for _, g in ipairs(file.order) do
            local live = st.live[g.id]
            if g.far == 1900 and live and (live.on or live.at > 1) then
                for _, b in ipairs(changed) do
                    if g.cx > b.x0 - 1700 and g.cx < b.x1 + 1700 and g.cy > b.y0 - 1700 and g.cy < b.y1 + 1700 and g.cz > b.z0 - 700 and g.cz < b.z1 + 700 then
                        unload(live)
                        n = n + 1
                        break
                    end
                end
            end
        end
    end
    log("claimed rooms: %d now, %d changed, %d groups built again", #rooms, #changed, n)
end

local function start()
    local s = read()
    if not s then return end
    st = { kinds = {}, keepers = {}, leaving = {}, live = {}, on = {}, stamp = 0, carriers = 0, copies = 0, t0 = os.clock(), work = 0, instanced = {}, lampActors = {}, shellDone = false }
    for id in pairs(s.groups) do st.live[id] = { carriers = {}, actors = {}, lamps = {}, on = false, at = 1, copies = 0 } end
end

-- the model and the materials of a copy, and whether it can be an instance (only materials made for
-- instanced meshes draw on one)
local function kindOf(s, v)
    -- (the eleventh number of a copy: 1 a wall that can be sprayed on)
    local key = tostring(v[1]) .. (v[11] == 1 and "w" or "")
    for i = 12, #v do key = key .. "," .. v[i] end
    local k = st.kinds[key]
    if k then return k end
    k = { key = key, mesh = obj(s.meshes[v[1] + 1]), mats = {}, inst = true, wall = v[11] == 1, path = s.meshes[v[1] + 1] }
    if k.mesh then
        k.addr = addressOf(k.mesh)
        for slot = 0, 7 do
            local want = v[12 + slot]
            local m = nil
            if want and want >= 0 then m = obj(s.mats[want + 1]) if m then k.mats[slot] = m end end
            if not m then pcall(function() m = k.mesh:GetMaterial(slot) end) end
            if not want and ok(m) then
                local other = nil
                pcall(function() other = OFF.aerial(m) end)
                if other then m = other k.mats[slot] = other end
            end
            if ok(m) then
                local n = m:GetFName():ToString()
                if st.instanced[n] == nil then
                    local yes = false
                    pcall(function() yes = m:GetBaseMaterial().bUsedWithInstancedStaticMeshes == true end)
                    st.instanced[n] = yes
                end
                if not st.instanced[n] then k.inst = false end
            elseif not want then
                break
            end
        end
    else
        log("model missing: %s", tostring(s.meshes[v[1] + 1]))
    end
    st.kinds[key] = k
    return k
end

-- The game lets a tag be sprayed only where the wall is of its "outer wall" kind: the city's walls are given it.
local WALL_KIND = "/Game/PhysicalMaterials/outerWallPhysMat.outerWallPhysMat"
local function sprayable(c)
    local m = obj(WALL_KIND)
    if m then c:SetPhysMaterialOverride(m) end
end

local function actor(world, g, v, k)
    local a = mine(world:SpawnActor(SMA, { X = v[2], Y = v[3], Z = v[4] }, { Pitch = v[5], Yaw = v[6], Roll = v[7] }))
    a:SetMobility(2)
    local c = a.StaticMeshComponent
    if OFF.noShadow(g, k) then c:SetCastShadow(false) end
    OFF.fresh(k, "a piece")
    c:SetStaticMesh(k.mesh)
    if k.wall then pcall(sprayable, c) end
    for slot, m in pairs(k.mats) do c:SetMaterial(slot, m) end
    if v[8] ~= 1 or v[9] ~= 1 or v[10] ~= 1 then a:SetActorScale3D({ X = v[8], Y = v[9], Z = v[10] }) end
    a:SetMobility(0)
    return a
end

-- The engine frees a model or a material nothing in the world uses any more, and a kind would then point at
-- freed memory when its group comes back. One unseen actor per kind, far below the map, wears them for as
-- long as the city is in.
local function keep(world, k)
    if not k.mesh then return end
    OFF.fresh(k, "its keeper")
    if k.kept then return end
    k.kept = true
    local a = mine(world:SpawnActor(SMA, { X = 0, Y = 0, Z = -90000 }, { Pitch = 0, Yaw = 0, Roll = 0 }))
    a:SetMobility(2)
    a.StaticMeshComponent:SetStaticMesh(k.mesh)
    for slot, m in pairs(k.mats) do a.StaticMeshComponent:SetMaterial(slot, m) end
    a:SetActorHiddenInGame(true)
    a:SetActorEnableCollision(false)
    st.keepers[#st.keepers + 1] = a
    st.sentinel = st.sentinel or a
end

-- a copy goes into the carrier its group has for its kind (group 0: one per kind and 32 m square, so that the
-- engine can leave out what is not in view; of a kind there are few of, 64 m)
local function instance(world, g, live, v, k, carrierClass)
    local ck, ox, oy = k.key, g.cx, g.cy
    if g.id == 0 then
        local square = (g.count and g.count[k.key] or 1e9) < 400 and 6400 or 3200
        local cx, cy = math.floor(v[2] / square), math.floor(v[3] / square)
        ck, ox, oy = k.key .. "|" .. cx .. "|" .. cy, (cx + 0.5) * square, (cy + 0.5) * square
    end
    local c = live.carriers[ck]
    if not c then
        local a = mine(world:SpawnActor(carrierClass, { X = ox, Y = oy, Z = 0 }, { Pitch = 0, Yaw = 0, Roll = 0 }))
        if g.soft then a:SetActorEnableCollision(false) end
        if g.unseen then a:SetActorHiddenInGame(true) end
        local ism = a.InstancedStaticMesh
        ism:ClearInstances()
        if OFF.noShadow(g, k) then ism:SetCastShadow(false) end
        OFF.fresh(k, "a carrier")
        ism:SetStaticMesh(k.mesh)
        if k.wall then pcall(sprayable, ism) end
        for slot = 0, 7 do
            local m = k.mats[slot]
            if not m then pcall(function() m = k.mesh:GetMaterial(slot) end) end
            if ok(m) then ism:SetMaterial(slot, m) else break end
        end
        c = { actor = a, ism = ism, x = ox, y = oy }
        live.carriers[ck] = c
        st.carriers = st.carriers + 1
    end
    c.ism:AddInstance({ Rotation = quat(v[5], v[6], v[7]), Translation = { X = v[2] - c.x, Y = v[3] - c.y, Z = v[4] }, Scale3D = { X = v[8], Y = v[9], Z = v[10] } })
    live.copies = live.copies + 1
    st.copies = st.copies + 1
end

-- a graffito of the game on a wall: Q x y z, the turn that looks into the wall, half its width, half its height, its
-- material, and for the materials that take any picture the picture
local DA = nil
local function sprayed(world, l, live)
    local x, y, z, yaw, hw, hh, mat, tex = l:match("^Q (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)")
    local m = x and obj(mat)
    if not m then return end
    DA = DA or StaticFindObject("/Script/Engine.DecalActor")
    local a = world:SpawnActor(DA, { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }, { Pitch = 0, Yaw = 0, Roll = 0 })
    local d = a.Decal
    d:K2_SetWorldRotation({ Pitch = 0, Yaw = tonumber(yaw), Roll = 90 }, false, {}, true)
    d.DecalSize = { X = 7, Y = tonumber(hh), Z = tonumber(hw) }
    d:SetDecalMaterial(m)
    if tex ~= "-" then
        local t = obj(tex)
        if t then d:CreateDynamicMaterialInstance():SetTextureParameterValue(FName("Diffuse"), t) end
    end
    live.actors[#live.actors + 1] = a
end

-- Graffiti put on the walls with DDS Scout's graffiti mode: city.tags, a line a tag,
-- Q x y z yaw halfWidth halfHeight material picture pitch roll turn (the later a line, the more on top).
-- While tags_edit.txt is in this folder Scout is changing them and shows them itself: they are left out here.
-- The file is looked at every two seconds and the tags are made again when it has changed.
local tags = { live = {}, text = nil, at = 0, depth = 10 }
OFF.tags = function()
    for _, a in ipairs(tags.live) do kill(a) end
    tags.live, tags.text, tags.at = {}, nil, 0
end
function tags.step(world)
    local now = os.clock()
    if now < tags.at then return end
    tags.at = now + 2
    if exists(DIR .. "/tags_edit.txt") then
        if tags.text then
            OFF.tags()
            tags.at = now + 2
        end
        return
    end
    local f = io.open(DIR .. "/city.tags", "r")
    local text = f and f:read("a") or ""
    if f then f:close() end
    if text == tags.text then return end
    for _, a in ipairs(tags.live) do kill(a) end
    tags.live, tags.text = {}, text
    DA = DA or StaticFindObject("/Script/Engine.DecalActor")
    local n, missing = 0, 0
    for line in text:gmatch("[^\r\n]+") do
        local x, y, z, yaw, hw, hh, mat, tex, rest = line:match("^Q (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+) (%S+)%s*(.*)$")
        if x then
            local m = obj(mat)
            if m then
                local pitch, roll = rest:match("^(%S+) (%S+)")
                local a = mine(world:SpawnActor(DA, { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) }, { Pitch = 0, Yaw = 0, Roll = 0 }))
                tags.live[#tags.live + 1] = a
                local d = a.Decal
                d:K2_SetWorldRotation({ Pitch = tonumber(pitch) or 0, Yaw = tonumber(yaw), Roll = tonumber(roll) or 90 }, false, {}, true)
                d.DecalSize = { X = tags.depth, Y = tonumber(hh), Z = tonumber(hw) }
                d:SetDecalMaterial(m)
                if tex ~= "-" then
                    local t = obj(tex)
                    if t then d:CreateDynamicMaterialInstance():SetTextureParameterValue(FName("Diffuse"), t) end
                end
                n = n + 1
                pcall(function() d:SetSortOrder(n) end)
            else
                missing = missing + 1
            end
        end
    end
    if n + missing > 0 then log("graffiti from city.tags: %d on the walls%s", n, missing > 0 and string.format(", %d of materials not found", missing) or "") end
end

-- builds a group from where it stopped; true when all of it is in
local function build(world, s, g, live, carrierClass, t0, budget)
    live.on = true
    local lines = g.lines
    while live.at <= #lines do
        if os.clock() - t0 > budget then return false end
        local l = lines[live.at]
        live.at = live.at + 1
        local c1 = l:sub(1, 1)
        if c1 == "L" then
            local v = numbers(l:sub(3))
            live.lamps[#live.lamps + 1] = v
            st.lampsDirty = true
        elseif c1 == "Q" then
            local good, e = pcall(sprayed, world, l, live)
            if not good and not st.sprayFail then st.sprayFail = true log("graffiti do not work here: %s", tostring(e)) end
        else
            local v = numbers(l)
            local k = kindOf(s, v)
            local out = clearOf(g)
            if out and clearedPiece(g, v, out) then
                -- (left out: a room somebody has made their own, or a floor sold as an apartment)
            elseif k.mesh then
                keep(world, k)
                if k.inst and carrierClass then
                    instance(world, g, live, v, k, carrierClass)
                else
                    local a = actor(world, g, v, k)
                    if g.soft then a:SetActorEnableCollision(false) end
                    if g.unseen then a:SetActorHiddenInGame(true) end
                    live.actors[#live.actors + 1] = a
                end
            end
        end
    end
    return true
end

-- the lamps: of all the lamps of the groups that are in, the nearest few burn
local function lamps(world, at)
    if not PL then return end
    local near = {}
    local function of(live)
        if live and live.on then
            for _, v in ipairs(live.lamps) do
                local dx, dy, dz = v[1] - at.X, v[2] - at.Y, (v[3] - at.Z) * 3
                near[#near + 1] = { d = dx * dx + dy * dy + dz * dz, v = v }
            end
        end
    end
    of(st.live[0])
    for id in pairs(st.on) do if id ~= 0 then of(st.live[id]) end end
    table.sort(near, function(a, b) return a.d < b.d end)
    local want = {}
    for i = 1, math.min(MAX_LAMPS, #near) do want[near[i].v] = true end
    local keepers = {}
    for _, l in ipairs(st.lampActors) do
        if want[l.v] then want[l.v] = nil keepers[#keepers + 1] = l else kill(l.actor) end
    end
    for v in pairs(want) do
        local good, e = pcall(function()
            local a = world:SpawnActor(PL, { X = v[1], Y = v[2], Z = v[3] }, { Pitch = 0, Yaw = 0, Roll = 0 })
            local c = a.PointLightComponent
            c:SetMobility(2)
            c:SetCastShadows(false)
            c:SetIntensity(LAMP_POWER * v[7])
            c:SetAttenuationRadius(v[8])
            c:SetLightColor({ R = v[4], G = v[5], B = v[6], A = 1 }, true)
            keepers[#keepers + 1] = { actor = a, v = v, light = c }
        end)
        if not good and not st.lampFail then st.lampFail = true log("lamps do not work here: %s", tostring(e)) end
    end
    st.lampActors = keepers
end

-- lamps that do not burn steadily (the ninth number of a lamp: 1 it flickers, 2 it is nearly dead). One that
-- flickers burns calmly for some seconds, a little brighter and darker, then stutters for a second or two; a
-- dying one is nearly dark and flashes up now and then.
local function flicker(now)
    if not st or not st.lampActors then return end
    for _, l in ipairs(st.lampActors) do
        local b = l.v[9] or 0
        if b > 0 and now >= (l.next or 0) then
            local level
            if b == 1 then
                if not l.until_ or now > l.until_ then
                    l.burst = not l.burst
                    l.until_ = now + (l.burst and 0.4 + math.random() * 1.6 or 1.5 + math.random() * 6)
                end
                local dip = math.random() < (l.burst and 0.5 or 0.06)
                level = dip and 0.03 + math.random() * 0.35 or 0.72 + math.random() * 0.28
                l.next = now + (l.burst and 0.03 + math.random() * 0.1 or (dip and 0.04 + math.random() * 0.1 or 0.1 + math.random() * 0.25))
            else
                l.up = not l.up
                level = l.up and 0.45 + math.random() * 0.55 or 0.02 + math.random() * 0.1
                l.next = now + (l.up and 0.04 + math.random() * 0.25 or 0.25 + math.random() * 2.8)
            end
            pcall(function() l.light:SetIntensity(LAMP_POWER * l.v[7] * level) end)
        end
    end
end

---------------------------------------------------------------- no police inside the walls

-- While the player is inside the city's walls the game's own switch that makes officers see and hear nothing is
-- on, and an officer who is after the player is called off the moment the player steps in. Outside the walls
-- all is as the game has it. The switch is taken back before the game writes a save, so no save carries it.
local POLICE = "/Game/Skeletal/NPC/Policeman/PolicemanBaseClass.PolicemanBaseClass_C"
local guard = { on = false, at = 0, callAt = 0, classAt = -100 }

local function inBox(at, margin)
    local b = file and file.box
    return b ~= nil and at.X > b[1] - margin and at.X < b[2] + margin and at.Y > b[3] - margin and at.Y < b[4] + margin
end

local function policeManager()
    if not ok(guard.pm) then guard.pm = FindFirstOf("policeManager_C") end
    return ok(guard.pm) and guard.pm or nil
end

local function callOff(p)
    local caught = false
    pcall(function() caught = p.beenCaught == true end)
    if caught then return end
    local now = os.clock()
    if not ok(guard.class) and now - guard.classAt > 10 then
        guard.classAt = now
        guard.class = StaticFindObject(POLICE)
    end
    if not ok(guard.class) then return end
    local chased, at = false, p:K2_GetActorLocation()
    pcall(function() chased = (p.chasingPolicemen or 0) > 0 end)
    pcall(function()
        local found = {}
        statics:GetAllActorsOfClass(p, guard.class, found)
        local raw = found
        if #raw == 0 and type(found.OutActors) == "table" then raw = found.OutActors end
        for _, a in ipairs(raw) do
            local cop = a
            pcall(function() if type(a) == "userdata" and a.get then cop = a:get() end end)
            if ok(cop) then
                local after = false
                pcall(function() after = cop.suspectMode == true or cop.alerted == true end)
                -- (an officer may be after the player without either: the player's own count says so)
                if not after and chased then
                    pcall(function()
                        local l = cop:K2_GetActorLocation()
                        after = (l.X - at.X) ^ 2 + (l.Y - at.Y) ^ 2 < 8000 ^ 2
                    end)
                end
                if after then pcall(function() cop:EndChase(false, chased) end) end
            end
        end
    end)
    pcall(function() if p.isControled == true then p.isControled = false end end)
end

local function guardStep(p, cityIn)
    local now = os.clock()
    if now - guard.at < 0.15 then return end
    guard.at = now
    local inside = false
    if cityIn then inside = inBox(p:K2_GetActorLocation(), 0) end
    if inside then
        local pm = policeManager()
        if not pm then return end
        if not guard.on then
            guard.on = true
            guard.callAt = 0
            guard.before = false
            pcall(function() guard.before = pm.CheatPoliceBlinded == true end)
            log("inside the walls: no police")
        end
        pcall(function() if pm.CheatPoliceBlinded ~= true then pm.CheatPoliceBlinded = true end end)
        if now - guard.callAt > 1 then
            guard.callAt = now
            callOff(p)
        end
        if not guard.hooked then
            guard.hooked = true
            pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_SaveToFile", function()
                if not guard.on or guard.before then return end
                local m = policeManager()
                if m then pcall(function() m.CheatPoliceBlinded = false end) end
                guard.at = 0
            end, function() end)
        end
    elseif guard.on then
        guard.on = false
        local pm = policeManager()
        if pm and not guard.before then pcall(function() pm.CheatPoliceBlinded = false end) end
        log("outside the walls: police as the game has them")
    end
end

---------------------------------------------------------------- people

-- city.walk (written with city.kw) holds where somebody can walk: lanes, corridors, bridges, roofs, the flights
-- between them and the free floor of the rooms, a character per 1 m tile; and the places somebody has in a room
-- (behind a counter, on a chair). The game's street people are put on it round the player:
--   people who live here are in a room and stay there for minutes, now and then taking a step or two in it;
--     when one leaves, they walk to a room some way off (corridors, flights, lanes) and stay there. Only a few
--     are on their way at any time, so in a corridor somebody comes past now and then. The way is looked for
--     on the map (the game has no walking map here). Nobody is put where there is no roof overhead;
--   people of the rooms: shopkeepers behind their counters, men at the card tables and in the gang rooms.
--   who comes into a room looks for a free chair, sofa or bed there (the men: the game has these animations
--     for them only) and sits or lies until they leave again; the others stand looking into the room, some squat.
-- They exist only near the player, where the floors are in the world, and no save holds them. They bump into one
-- another and into the player; somebody held up on their way for two seconds passes through who is near for a
-- moment (the corridors are a metre wide).
local PEOPLE = 30                     -- people who live here: nearly all are in a room, a few on their way to one
local MOVING = 4                      -- how many of them are on their way at once, at most
local STAY = { 100, 420 }             -- seconds somebody stays in the room they came to
local STAFF = 26                      -- people of the rooms
local WALK_SPEED = { 90, 140 }
local TURN = 540                      -- degrees a second somebody turns to the way they walk
local NEAR, FAR = 2600, 4500          -- how far from the player somebody inside a building / in a lane may be
-- how somebody is at a place: the animation, how far behind the place's middle the body is, how far above the
-- floor's 90, the turn from the way the place looks, what they hold (model, hand, where in it, turned, size)
local AN = "/Game/Animations/"
local BOOK = { mesh = "/Game/BooksSet/Meshes/SM_BookOpen01.SM_BookOpen01", socket = "rightHandSocket", at = { X = 12.52, Y = -17.84, Z = -2.96 },
               rot = { Pitch = 26.95, Yaw = -13.71, Roll = -28.30 }, size = 1.5 }
local SMOKE = { mesh = "/Game/MainMenu/StaticMeshes/cigarette.cigarette", socket = "rightHandSocket", at = { X = 3, Y = -3, Z = 0 },
                rot = { Pitch = 0, Yaw = 0, Roll = 90 }, size = 1.6 }
local POSE = {
    type = { anim = AN .. "NoweMocap/NaCitizen/Dopracowane/shopkeeper_02_desk_laptop.shopkeeper_02_desk_laptop", back = 20, up = 0 },
    desk = { anim = AN .. "NoweMocap/NaCitizen/Dopracowane/shopkeeper_02_desk_hands.shopkeeper_02_desk_hands", back = 20, up = 0 },
    think = { anim = AN .. "NoweMocap/NaCitizen/Sitting_waiting.Sitting_waiting", back = 20, up = 0 },
    read = { anim = AN .. "NoweMocap/NaCitizen/Dopracowane/shopkeeper_04_jay.shopkeeper_04_jay", back = 14, up = -10, hold = BOOK },
    lie = { anim = AN .. "PozyEndgame/Retarget/NPC_PoseExport_Anim_root_DeadDealer01.NPC_PoseExport_Anim_root_DeadDealer01", back = 0, up = 0, turn = 0 },
    squat = { anim = AN .. "Sebiks_MOB1_Crouch_Idle_V2_IPC.Sebiks_MOB1_Crouch_Idle_V2_IPC", back = 0, up = 0, hold = SMOKE },
}
for name, q in pairs(POSE) do q.name = name end
local SOFA_FORWARD = 26
local SEEK = 0.8                      -- how many of the men who come into a room look for a place to sit or lie
local SQUAT = 0.22                    -- how many of those who stand squat down
local STUCK, GHOST, GIVE_UP = 2.0, 3.0, 8.0   -- held up this long somebody passes through others, for this long; then they are taken out
-- how many of the places have somebody of the room: by the kind of place, for chairs by what the room is
local CHANCE = { keeper = 0.85, boss = 1.0, work = 0.4, sofa = 0.06, bed = 0.02,
                 seat = { gang = 1.0, den = 0.4, eatery = 0.45, classroom = 0.2, home = 0.14 } }
local quick = false                   -- (for tests) stays of some seconds

-- which way somebody is at a place: u a number 0..1 of their own
local function poseOf(pl, u)
    if pl.sit == 2 then return POSE.lie end
    if pl.kind == "sofa" then return u < 0.55 and POSE.read or POSE.think end
    if pl.item == "hand" then return POSE.read end
    if pl.item == "laptop" then return POSE.type end
    if pl.item == "book" then return u < 0.7 and POSE.desk or POSE.think end
    if pl.kind == "boss" or pl.kind == "keeper" then return POSE.desk end
    return u < 0.55 and POSE.think or POSE.desk
end
local FOLK, MEN = {}, {}
for _, n in ipairs({ "Male01BP", "Male03BP", "Male04BP", "Male06BP1", "Male07BP", "Male08BP", "Male10BP", "Male11BP",
                     "Female06BP", "Female08BP", "Female09BP", "Female10BP", "Female11BP1", "Female12BP" }) do
    FOLK[#FOLK + 1] = "/Game/Skeletal/NPC/StreetPopulation/streetPerson" .. n .. ".streetPerson" .. n .. "_C"
    if n:sub(1, 4) == "Male" then MEN[#MEN + 1] = FOLK[#FOLK] end
end
local folk = { list = {}, staff = {}, nStaff = 0, moving = 0, spawnAt = 0, lookAt = 0, staffAt = 0, made = 0, gone = 0, lost = 0, visits = 0, madeStaff = 0, plans = 0, memo = {}, set = {} }
local aiLib = nil

local function key(n, r, c) return n * 1000000 + r * 1000 + c end

local function readWalk()
    if walkmap ~= nil then return walkmap or nil end
    local f = io.open(DIR .. "/city.walk", "rb")
    if not f then walkmap = false return nil end
    local w = { rows = {}, up = {}, down = {}, flights = 0, cells = {}, free = {}, places = 0, nPlaces = 0 }
    for l in f:lines() do
        local c1 = l:sub(1, 1)
        if c1 == "R" then
            local n, r, s = l:match("^R (%d+) (%d+) ([^\r\n]+)")
            n, r = tonumber(n), tonumber(r)
            w.rows[n] = w.rows[n] or {}
            w.rows[n][r] = s
        elseif c1 == "F" then
            local v = numbers(l:sub(3))
            local fl = { n = v[1], b = { v[2], v[3] }, e = { v[4], v[5] }, tiles = {} }
            for i = 6, #v - 1, 2 do fl.tiles[#fl.tiles + 1] = { v[i], v[i + 1] } end
            w.up[key(fl.n, fl.b[1], fl.b[2])] = fl
            w.down[key(fl.n + 1, fl.e[1], fl.e[2])] = fl
            w.flights = w.flights + 1
        elseif c1 == "P" and w.T then
            local n, x, y, h, sit, kind, use, item, lift = l:match("^P (%d+) (%-?%d+) (%-?%d+) (%-?%d+) (%d) (%S+) (%S+) ?(%S*) ?(%-?%d*)")
            if n then
                w.nPlaces = w.nPlaces + 1
                local i = w.nPlaces
                local ch = CHANCE[kind]
                if type(ch) == "table" then ch = ch[use] or 0.15 end
                -- (a store always has its keeper: with the co-op mod they sell, coop/kshop.lua)
                if kind == "keeper" and use == "store" then ch = 1 end
                n, x, y = tonumber(n), tonumber(x), tonumber(y)
                local r, c = math.floor((w.XN - x) / w.T), math.floor((y - w.YW) / w.T)
                local ck = n * 10000 + (r // 16) * 100 + c // 16
                local pl = { i = i, n = n, r = r, c = c, x = x, y = y, h = tonumber(h), sit = tonumber(sit), kind = kind, use = use,
                             item = item ~= "" and item or "-", lift = tonumber(lift) or 0 }
                if ((i * 7919) % 1000) / 1000 < (ch or 0.3) then
                    -- somebody of the room is here
                    w.cells[ck] = w.cells[ck] or {}
                    table.insert(w.cells[ck], pl)
                    w.places = w.places + 1
                elseif pl.sit > 0 then
                    -- free for whoever comes into the room
                    w.free[ck] = w.free[ck] or {}
                    table.insert(w.free[ck], pl)
                end
            end
        elseif c1 == "D" then
            local v = numbers(l:sub(3))
            w.H, w.W, w.L, w.XN, w.YW, w.Z0, w.T, w.LH = v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8]
        end
    end
    f:close()
    if not w.T then walkmap = false return nil end
    walkmap = w
    log("city.walk: the ways of %d levels, %d flights, %d of %d places have somebody", w.L, w.flights, w.places, w.nPlaces)
    return w
end

-- a tile of the map: 1 north, 2 south, 4 west, 8 east open, 16 inside a building, 32 a public way, 64 a room;
-- 32 and 64 together: a lane or a bridge with something built over it
local function tile(n, r, c)
    local rows = walkmap.rows[n]
    local s = rows and rows[r]
    if not s or c < 0 then return 0 end
    local b = s:byte(c + 1)
    return b and (b - 48) or 0
end

local function spot(n, r, c, lift)
    local w = walkmap
    return { n = n, r = r, c = c, x = w.XN - r * w.T - w.T / 2, y = w.YW + c * w.T + w.T / 2, z = w.Z0 + n * w.LH + 90 + (lift or 0) }
end

-- is the inside of a building in the world at this tile: the group of its 16 m square on its level is all built
local function built(n, r, c)
    local w = walkmap
    if not st or not file then return false end
    if not file.cells then
        -- the groups of the floors and walls of the 16 m squares (they reach 34 m), and those of the slopes of
        -- their stairs
        file.cells, file.slopes = {}, {}
        for _, g in ipairs(file.order) do
            if g.far == 3400 and not g.soft then
                local cr = math.floor(((w.XN - g.cx) / w.T - 8) / 16 + 0.5)
                local cc = math.floor(((g.cy - w.YW) / w.T - 8) / 16 + 0.5)
                local gn = math.floor((g.cz - w.Z0 - w.LH / 2) / w.LH + 0.5)
                local to = g.unseen and file.slopes or file.cells
                to[gn * 10000 + cr * 100 + cc] = g
            end
        end
    end
    local ck = n * 10000 + (r // 16) * 100 + c // 16
    local g = file.cells[ck]
    if not g then return false end
    local live = st.live[g.id]
    if not (live ~= nil and live.on and live.at > #g.lines) then return false end
    g = file.slopes[ck]
    if not g then return true end
    live = st.live[g.id]
    return live ~= nil and live.on and live.at > #g.lines
end

-- is a tile inside a building near enough to the player to have its floor (what is built is looked up once
-- per look at the player)
local function inWorld(n, r, c, at, pn)
    if math.abs(n - pn) > 1 then return false end
    local w = walkmap
    local dx, dy = w.XN - r * w.T - w.T / 2 - at.X, w.YW + c * w.T + w.T / 2 - at.Y
    if dx * dx + dy * dy >= NEAR * NEAR then return false end
    local ck = n * 10000 + (r // 16) * 100 + c // 16
    local b = folk.memo[ck]
    if b == nil then
        b = built(n, r, c)
        folk.memo[ck] = b
    end
    return b
end

-- may somebody be on this tile now
local function allowed(n, r, c, at, pn)
    local v = tile(n, r, c)
    if v < 32 then return false end
    if clearTiles(walkmap)[n * 1000000 + r * 1000 + c] then return false end
    if v & 16 ~= 0 then return inWorld(n, r, c, at, pn) end
    local w = walkmap
    local dx, dy = w.XN - r * w.T - w.T / 2 - at.X, w.YW + c * w.T + w.T / 2 - at.Y
    return dx * dx + dy * dy < FAR * FAR and math.abs(n - pn) <= 4
end

local function isRoom(v) return (v & 96) == 64 end
local function roofed(v) return (v & 16) ~= 0 or (v & 96) == 96 end

local STEPS = { { 1, -1, 0 }, { 2, 1, 0 }, { 4, 0, -1 }, { 8, 0, 1 } }

local function flightWay(fl, up)
    local way = {}
    local k = #fl.tiles
    if up then
        for i = 1, k do
            way[#way + 1] = spot(fl.n, fl.tiles[i][1], fl.tiles[i][2], (i - 0.5) / k * walkmap.LH)
            way[#way].flight = true
        end
        way[#way + 1] = spot(fl.n + 1, fl.e[1], fl.e[2])
    else
        for i = k, 1, -1 do
            way[#way + 1] = spot(fl.n, fl.tiles[i][1], fl.tiles[i][2], (i - 0.5) / k * walkmap.LH)
            way[#way].flight = true
        end
        way[#way + 1] = spot(fl.n, fl.b[1], fl.b[2])
    end
    return way
end

-- A way for somebody from where they stand, always into a room: "room" one a few doors on, "far" one some way
-- off, "potter" a step or two inside the room they are in. Looked for outward from them over the tiles somebody
-- may be on now; the end is taken at random among those far enough, so that not all go to the same door.
-- -> a list of points to walk to, or nil
local WAYS = { room = { 4, 0.12, 2200 }, far = { 18, 0.05, 2600 }, potter = { 1, 0.45, 14 } }
local function route(w, mode, at, pn)
    local wm = walkmap
    local start = key(w.n, w.r, w.c)
    local qk, qd = { start }, { 0 }
    local from, via = { [start] = 0 }, {}
    local head, found, last = 1, nil, nil
    local least, chance, most = WAYS[mode][1], WAYS[mode][2], WAYS[mode][3]
    local within = mode == "potter"
    while head <= #qk and head <= most do
        local k, d = qk[head], qd[head]
        local n, r, c = k // 1000000, (k // 1000) % 1000, k % 1000
        local v = tile(n, r, c)
        if d >= least and isRoom(v) then
            if math.random() < chance then found = k break end
            last = k
        end
        for _, s in ipairs(STEPS) do
            if v & s[1] ~= 0 then
                local r2, c2 = r + s[2], c + s[3]
                local k2 = key(n, r2, c2)
                if from[k2] == nil and allowed(n, r2, c2, at, pn) and (not within or isRoom(tile(n, r2, c2))) then
                    from[k2] = k
                    qk[#qk + 1], qd[#qd + 1] = k2, d + 1
                end
            end
        end
        local fl = not within and wm.up[k]
        if fl then
            local k2 = key(fl.n + 1, fl.e[1], fl.e[2])
            if from[k2] == nil and allowed(fl.n + 1, fl.e[1], fl.e[2], at, pn) then
                from[k2], via[k2] = k, fl
                qk[#qk + 1], qd[#qd + 1] = k2, d + #fl.tiles + 1
            end
        end
        fl = not within and wm.down[k]
        if fl then
            local k2 = key(fl.n, fl.b[1], fl.b[2])
            if from[k2] == nil and allowed(fl.n, fl.b[1], fl.b[2], at, pn) then
                from[k2], via[k2] = k, fl
                qk[#qk + 1], qd[#qd + 1] = k2, d + #fl.tiles + 1
            end
        end
        head = head + 1
    end
    found = found or last
    if not found then return nil end
    local back = {}
    local k = found
    while k ~= start do
        back[#back + 1] = k
        k = from[k]
    end
    local way = {}
    for i = #back, 1, -1 do
        k = back[i]
        local n, r, c = k // 1000000, (k // 1000) % 1000, k % 1000
        local fl = via[k]
        if fl then
            for _, s in ipairs(flightWay(fl, n == fl.n + 1)) do way[#way + 1] = s end
        else
            -- each keeps a little to their own side of the way
            local s = spot(n, r, c)
            local m = (tile(n, r, c) & 16 ~= 0) and 4 or 14
            s.x, s.y = s.x + w.ox * m, s.y + w.oy * m
            way[#way + 1] = s
        end
    end
    return way
end

-- is somebody made here still in the world (folk.set: the characters that live now)
local function there(w)
    return w.addr ~= nil and folk.set ~= nil and folk.set[w.addr] == true
end

-- somebody goes. One whom the game has taken out already is only forgotten: nothing is asked of them.
local function removeOne(w, p)
    if w.target then w.target.by = nil end
    if w.held then kill(w.held) w.held = nil end
    if not there(w) then w.npc, w.cm, w.ctl = nil, nil, nil return end
    pcall(function() if ok(p) then p.CapsuleComponent:IgnoreActorWhenMoving(w.npc, false) end end)
    local ctl = w.ctl
    pcall(function() w.npc:K2_DestroyActor() end)
    if ctl then pcall(function() ctl:K2_DestroyActor() end) end
    folk.set[w.addr] = nil
    w.npc, w.cm, w.ctl = nil, nil, nil
end

local function clearFolk(p)
    if #folk.list + folk.nStaff > 0 then
        log("people: %d walkers and %d in the rooms taken out (%d and %d made so far, %d lost their way, %d times in a room)",
            #folk.list, folk.nStaff, folk.made, folk.madeStaff, folk.lost, folk.visits)
    end
    folk.set = ok(p) and living(p, CHARACTER, 0) or {}
    for _, w in ipairs(folk.list) do removeOne(w, p) end
    for _, s in pairs(folk.staff) do removeOne(s, p) end
    folk.list, folk.staff, folk.nStaff = {}, {}, 0
end

-- one of the game's street people at a point; nothing of them goes into a save, and they and the others here
-- and the player pass through one another
local function person(p, class, x, y, z, yaw)
    if not ok(aiLib) then aiLib = StaticFindObject("/Script/AIModule.Default__AIBlueprintHelperLibrary") end
    local npc = aiLib:SpawnAIFromClass(p, class, nil, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw, Roll = 0 }, true)
    if not ok(npc) then return nil end
    for _, name in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local comp = npc[name] if ok(comp) then comp:K2_DestroyComponent(npc) end end)
    end
    -- they are moved from here: what their own blueprints do every frame is switched off (the walking and the
    -- animation are parts of their own and go on)
    pcall(function() npc:SetActorTickEnabled(false) end)
    local ctl = nil
    pcall(function() ctl = npc:GetController() ctl:SetActorTickEnabled(false) end)
    -- which way they face is set from here and by nothing else
    pcall(function() npc.bUseControllerRotationYaw = false end)
    pcall(function()
        local cm = npc.CharacterMovement
        cm.bOrientRotationToMovement = false
        cm.bUseControllerDesiredRotation = false
    end)
    local addr = addressOf(npc)
    if folk.set and addr then folk.set[addr] = true end
    return npc, addr, ctl
end

-- Whose pose is worked out: everybody's who walks, always; of those who stand, sit or lie only who can be seen (a
-- pose costs the same behind a wall). Their body is an invisible skeleton which the clothes and the head follow:
-- the engine counts it as never drawn, so what is drawn of the whole person is asked here.
folk.pose = function(o, on)
    if (o.paused or false) == not on then return end
    o.paused = not on
    pcall(function() o.npc.Mesh.VisibilityBasedAnimTickOption = on and 0 or 2 end)
end

folk.poses = function(now)
    if now - (folk.posesAt or 0) < 0.1 then return end
    folk.posesAt = now
    local function seen(o)
        if not there(o) then return end
        -- (a new pose is given time to settle first)
        o.fresh = o.fresh or now + 3
        local on = true
        if now > o.fresh then
            local good, drawn = pcall(function() return o.npc:WasRecentlyRendered(0.3) end)
            on = not good or drawn ~= false
        end
        folk.pose(o, on)
    end
    for _, w in ipairs(folk.list) do
        if w.way[1] or not w.still then folk.pose(w, true) else seen(w) end
    end
    for _, s in pairs(folk.staff) do seen(s) end
end

-- somebody held up passes through whoever is near them and through the player (on = true), or bumps into them again
local function passThrough(p, w, on)
    local npc = w.npc
    if not there(w) then return end
    local cap = npc.CapsuleComponent
    local function both(o)
        if o ~= npc then pcall(function() cap:IgnoreActorWhenMoving(o, on) o.CapsuleComponent:IgnoreActorWhenMoving(npc, on) end) end
    end
    for _, o in ipairs(folk.list) do
        if o ~= w and there(o) and (not on or math.abs((o.lx or 0) - (w.lx or 0)) + math.abs((o.ly or 0) - (w.ly or 0)) < 400) then both(o.npc) end
    end
    for _, o in pairs(folk.staff) do if there(o) then both(o.npc) end end
    if ok(p) then both(p) end
end

-- is anybody (or the player) so near that they would be inside one another
local function crowded(p, w)
    for _, o in ipairs(folk.list) do
        if o ~= w and o.n == w.n and math.abs((o.lx or 0) - w.lx) + math.abs((o.ly or 0) - w.ly) < 75 then return true end
    end
    for _, o in pairs(folk.staff) do
        if o.place.n == w.n and math.abs(o.place.x - w.lx) + math.abs(o.place.y - w.ly) < 75 then return true end
    end
    if ok(p) then
        local l = p:K2_GetActorLocation()
        if math.abs(l.X - w.lx) + math.abs(l.Y - w.ly) < 75 and math.abs(l.Z - w.lz) < 150 then return true end
    end
    return false
end

-- what somebody holds: a model on a hand of theirs
local function hold(world, npc, h)
    local mesh = obj(h.mesh)
    if not mesh or not SMA then return nil end
    local a = mine(world:SpawnActor(SMA, npc:K2_GetActorLocation(), { Pitch = 0, Yaw = 0, Roll = 0 }))
    a:SetMobility(2)
    a:SetActorEnableCollision(false)
    local c = a.StaticMeshComponent
    c:SetStaticMesh(mesh)
    a:K2_AttachToComponent(npc.Mesh, FName(h.socket), 2, 2, 2, false)
    c:K2_SetRelativeLocationAndRotation(h.at, h.rot, false, {}, true)
    c:SetRelativeScale3D({ X = h.size, Y = h.size, Z = h.size })
    return a
end

-- somebody takes a pose where they are put: no walking, the animation instead of their own; -> what they hold
local function posed(npc, pose, x, y, z, yaw, solid)
    pcall(function() npc.CharacterMovement:DisableMovement() end)
    pcall(function() npc.CharacterMovement:SetComponentTickEnabled(false) end)
    if not solid then pcall(function() npc:SetActorEnableCollision(false) end) end
    local anim = obj(pose.anim)
    if anim then pcall(function() npc.Mesh:PlayAnimation(anim, true) end) end
    pcall(function() npc:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw, Roll = 0 }, false, {}, true) end)
    local held = nil
    if pose.hold and curWorld then
        local good, e = pcall(function() held = hold(curWorld, npc, pose.hold) end)
        if not good and not folk.holdFailed then folk.holdFailed = true log("nothing can be put in a hand here: %s", tostring(e)) end
    end
    return held
end

-- where the body is at a place in a pose
local function seatOf(pl, pose)
    local wm = walkmap
    local a = math.rad(pl.h)
    -- (a sofa's seat is deep: who sits on one sits further forward than on a chair)
    local back = pose.back - ((pl.kind == "sofa" and pl.sit ~= 2) and SOFA_FORWARD or 0)
    return pl.x - math.cos(a) * back, pl.y - math.sin(a) * back,
        wm.Z0 + pl.n * wm.LH + 90 + (pl.n == 0 and 3 or 0) + (pl.sit == 2 and pl.lift or 0) + pose.up, pl.h + (pose.turn or 0)
end

local function spawnOne(p, at, pn)
    local wm = walkmap
    local pr, pc = math.floor((wm.XN - at.X) / wm.T), math.floor((at.Y - wm.YW) / wm.T)
    local now = os.clock()
    for _ = 1, 16 do
        local n = math.max(0, pn + ({ -1, 0, 0, 0, 1 })[math.random(5)])
        local r, c = pr + math.random(-42, 42), pc + math.random(-42, 42)
        local v = tile(n, r, c)
        -- only where there is a roof overhead: in a room, or (when few are on their way) in a corridor or a lane
        -- that is built over, from where they walk into a room
        local home = isRoom(v)
        if v >= 32 and v & 15 ~= 0 and roofed(v) and (home or folk.moving < MOVING) and allowed(n, r, c, at, pn) then
            local s = spot(n, r, c)
            local dx, dy = s.x - at.X, s.y - at.Y
            local d = math.sqrt(dx * dx + dy * dy)
            local free = true
            for _, o in ipairs(folk.list) do
                if o.n == n and math.abs((o.lx or 0) - s.x) + math.abs((o.ly or 0) - s.y) < 300 then free = false break end
            end
            if free and ((v & 16 ~= 0 and d > 800 and d < NEAR - 200) or (v & 16 == 0 and d > 1400 and d < FAR - 300)) then
                local path = FOLK[math.random(#FOLK)]
                local class = obj(path)
                if not class then return end
                local npc, addr, ctl = person(p, class, s.x, s.y, s.z + 8, math.random(0, 3) * 90)
                if not npc then return end
                -- they are steered from here and keep their speed in between: nothing brakes them
                pcall(function()
                    local cm = npc.CharacterMovement
                    cm.GroundFriction, cm.BrakingDecelerationWalking, cm.BrakingFrictionFactor = 0, 0, 0
                end)
                local w = { npc = npc, addr = addr, ctl = ctl, cm = npc.CharacterMovement, n = n, r = r, c = c, way = {}, at = now, id = folk.made,
                    ox = math.random() * 2 - 1, oy = math.random() * 2 - 1, lx = s.x, ly = s.y, lz = s.z,
                    speed = math.random(WALK_SPEED[1], WALK_SPEED[2]), mx = s.x, my = s.y, moved = now, still = true,
                    man = path:find("streetPersonMale", 1, true) ~= nil }
                w.pace = w.speed
                if home then
                    -- they have been here a while already: the first ones leave soon, the last in some minutes
                    w.stay = now + 15 + math.random() * (quick and 20 or STAY[2])
                    w.potter = now + 8 + math.random() * 50
                    w.seek = now + 1 + math.random() * 3
                else
                    w.going = true
                    folk.moving = folk.moving + 1
                end
                folk.list[#folk.list + 1] = w
                folk.made = folk.made + 1
                return
            end
        end
    end
end

-- somebody who stands: after a moment the part of them that walks rests too (it costs time every frame)
local function rest(w, now)
    if w.asleep then return end
    w.restAt = w.restAt or now + 1.5
    if now > w.restAt then
        w.asleep = true
        pcall(function() w.cm:SetComponentTickEnabled(false) end)
    end
end

local function wake(w)
    w.restAt = nil
    if w.asleep then
        w.asleep = false
        pcall(function() w.cm:SetComponentTickEnabled(true) end)
    end
end

local function halt(w)
    w.still = true
    w.vx, w.vy = 0, 0
    w.cm.Velocity = { X = 0, Y = 0, Z = 0 }
end

-- the room somebody stands in: its tiles as far as they can walk, each with the tile it was come to from, and its middle
local function roomOf(w)
    local seen, list = {}, { { w.r, w.c } }
    seen[w.r * 1000 + w.c] = 0
    local i, sx, sy = 1, 0, 0
    while i <= #list and #list < 140 do
        local r, c = list[i][1], list[i][2]
        local v = tile(w.n, r, c)
        for _, st_ in ipairs(STEPS) do
            if v & st_[1] ~= 0 then
                local r2, c2 = r + st_[2], c + st_[3]
                if seen[r2 * 1000 + c2] == nil and isRoom(tile(w.n, r2, c2)) then
                    seen[r2 * 1000 + c2] = i
                    list[#list + 1] = { r2, c2 }
                end
            end
        end
        i = i + 1
    end
    for _, t in ipairs(list) do sx, sy = sx + t[1], sy + t[2] end
    local wm = walkmap
    return list, seen, wm.XN - (sx / #list) * wm.T - wm.T / 2, wm.YW + (sy / #list) * wm.T + wm.T / 2
end

-- somebody who has come into a room: a free place to sit or lie that they can walk up to (they go to the tile
-- beside it), or they stay standing and turn to the room
local function settle(w, now)
    w.seek = nil
    local wm = walkmap
    local list, seen, mx, my = roomOf(w)
    if w.man and math.random() < SEEK then
        local best, bestI, n = nil, nil, 0
        for cr = (w.r - 9) // 16, (w.r + 9) // 16 do
            for cc = (w.c - 9) // 16, (w.c + 9) // 16 do
                for _, pl in ipairs(wm.free[w.n * 10000 + cr * 100 + cc] or {}) do
                    if not pl.by and not clearTiles(wm)[pl.n * 1000000 + pl.r * 1000 + pl.c] then
                        -- the tile of the room nearest to it
                        local near, ni = 170 * 170, nil
                        for i, t in ipairs(list) do
                            local dx, dy = wm.XN - t[1] * wm.T - wm.T / 2 - pl.x, wm.YW + t[2] * wm.T + wm.T / 2 - pl.y
                            local d = dx * dx + dy * dy
                            if d < near then near, ni = d, i end
                        end
                        if ni then
                            n = n + 1
                            if math.random(n) == 1 then best, bestI = pl, ni end
                        end
                    end
                end
            end
        end
        if best then
            local way, i = {}, bestI
            while i and i > 1 do
                table.insert(way, 1, spot(w.n, list[i][1], list[i][2]))
                i = seen[list[i][1] * 1000 + list[i][2]]
            end
            best.by = w
            w.target, w.way, w.pace = best, way, 60
            if not way[1] then w.arrived = true end
            return
        end
    end
    -- standing: the face to the middle of the room, or along it when they stand in its middle
    local dx, dy = mx - w.lx, my - w.ly
    if dx * dx + dy * dy > 60 * 60 then w.face = math.deg(math.atan(dy, dx)) + math.random(-35, 35) end
    if w.man and math.random() < SQUAT then w.squat = now + 2 + math.random() * 6 end
end

-- on the place they walked up to
local function sitDown(w)
    local pl = w.target
    local pose = poseOf(pl, math.random())
    local x, y, z, yaw = seatOf(pl, pose)
    w.foot = { x = w.lx, y = w.ly, z = w.lz }
    folk.pose(w, true)
    w.fresh = nil
    w.held = posed(w.npc, pose, x, y, z, yaw, pl.sit == 1)
    w.seated, w.asleep, w.still, w.pose = true, true, true, pose.name
    folk.sat = (folk.sat or 0) + 1
end

local function squatDown(w)
    w.squat = nil
    w.foot = { x = w.lx, y = w.ly, z = w.lz }
    folk.pose(w, true)
    w.fresh = nil
    w.held = posed(w.npc, POSE.squat, w.lx, w.ly, w.lz, w.npc:K2_GetActorRotation().Yaw, true)
    w.seated, w.asleep, w.still, w.pose = true, true, true, "squat"
    folk.squats = (folk.squats or 0) + 1
end

-- up again and back on their feet where they stood before
local function rise(w)
    if w.held then kill(w.held) w.held = nil end
    local npc = w.npc
    folk.pose(w, true)
    w.fresh = nil
    pcall(function() npc.Mesh:SetAnimationMode(0) end)
    -- their own animation starts anew with that, and looks up only when somebody comes into the world whose it is:
    -- without being told it never learns that they walk, and they would slide standing
    pcall(function()
        local inst = npc.Mesh:GetAnimInstance()
        if ok(inst) then inst.owner = npc end
    end)
    pcall(function() npc:SetActorEnableCollision(true) end)
    local f = w.foot
    if f then pcall(function() npc:K2_SetActorLocation({ X = f.x, Y = f.y, Z = f.z + 4 }, false, {}, true) end) end
    pcall(function() w.cm:SetComponentTickEnabled(true) end)
    pcall(function() w.cm:SetMovementMode(1, 0) end)
    if w.target then w.target.by = nil end
    w.target, w.seated, w.foot, w.asleep, w.restAt = nil, nil, nil, false, nil
end

-- one step of one of them; false when they have to go (too far, lost, fallen, the floor under them going)
local function walkOne(w, at, pn, now)
    if not there(w) then return false end
    local l = w.npc:K2_GetActorLocation()
    w.lx, w.ly, w.lz = l.X, l.Y, l.Z
    if w.ghost and now > w.ghost and not crowded(folk.p, w) then
        w.ghost = nil
        passThrough(folk.p, w, false)
    end
    local dxp, dyp = l.X - at.X, l.Y - at.Y
    if dxp * dxp + dyp * dyp > (FAR + 400) * (FAR + 400) then return false end
    local since = now - w.at
    w.at = now
    local t = w.way[1]
    if t and not t.flight and not allowed(t.n, t.r, t.c, at, pn) then
        -- the way ahead is not there any more (the player moved on)
        w.way = {}
        t = nil
    end
    if not t then
        if not allowed(w.n, w.r, w.c, at, pn) then return false end
        w.moved = now
        if not w.still then halt(w) end
        if w.arrived then
            w.arrived = nil
            if w.target then sitDown(w) return true end
        end
        if w.stay then
            -- in a room, staying
            if now < w.stay then
                if w.seated then return true end
                if w.seek and now > w.seek then
                    settle(w, now)
                    if w.way[1] then wake(w) end
                    return true
                end
                if w.squat and now > w.squat then squatDown(w) return true end
                if w.face then
                    -- turning to the room
                    local cur = w.npc:K2_GetActorRotation().Yaw
                    local off = (w.face - cur + 180) % 360 - 180
                    if math.abs(off) < 4 then w.face = nil
                    else w.npc:K2_SetActorRotation({ Pitch = 0, Yaw = cur + math.max(-60, math.min(60, off)), Roll = 0 }, false) end
                    return true
                end
                if now > w.potter and folk.plans < 2 then
                    folk.plans = folk.plans + 1
                    w.potter = now + 20 + math.random() * 60
                    w.way = route(w, "potter", at, pn) or {}
                    w.pace = 55
                end
                t = w.way[1]
                if not t then rest(w, now) return true end
            else
                if folk.moving >= MOVING then w.stay = now + 15 + math.random() * 45 return true end
                if folk.plans >= 2 then return true end
                if w.seated then rise(w) return true end
                if w.target then w.target.by = nil w.target = nil end
                w.seek, w.squat, w.face = nil, nil, nil
                folk.plans = folk.plans + 1
                w.way = route(w, "far", at, pn) or {}
                t = w.way[1]
                if not t then w.stay = now + 30 + math.random() * 60 return true end
                w.stay, w.going, w.pace = nil, true, w.speed
                folk.moving = folk.moving + 1
            end
        else
            -- on a way, with nowhere to go yet: into a room
            if w.dwell and now < w.dwell then return true end
            w.dwell = nil
            if folk.plans >= 2 then return true end
            folk.plans = folk.plans + 1
            w.way = route(w, "room", at, pn) or {}
            t = w.way[1]
            if not t then
                w.wait = w.wait or now
                return now - w.wait < 4
            end
            w.wait = nil
            w.going, w.pace = true, w.speed
        end
        wake(w)
    end
    if l.Z < t.z - 260 then folk.lost = folk.lost + 1 return false end
    local dx, dy = t.x - l.X, t.y - l.Y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < math.max(10, w.pace * since * 0.8) and math.abs(t.z - l.Z) < 130 then
        w.n, w.r, w.c = t.n, t.r, t.c
        table.remove(w.way, 1)
        if not w.way[1] then
            halt(w)
            if w.target then w.arrived = true end
            if isRoom(tile(w.n, w.r, w.c)) then
                if w.going then folk.visits = folk.visits + 1 end
                w.going = false
                if not w.stay then
                    w.stay = now + (quick and 12 + math.random() * 14 or STAY[1] + math.random() * (STAY[2] - STAY[1]))
                    w.potter = now + 15 + math.random() * 45
                    w.seek = now + 0.5 + math.random() * 2
                end
            else
                w.stay = nil
                w.going = true
                w.dwell = now + 1 + math.random() * 3
            end
        end
        return true
    end
    -- they face the way they walk: turned from where they really face now, whatever else has turned them
    local yaw = math.deg(math.atan(dy, dx))
    local cur = w.npc:K2_GetActorRotation().Yaw
    local off = (yaw - cur + 180) % 360 - 180
    if math.abs(off) > 2 then
        local most = TURN * math.max(since, 0.016)
        w.npc:K2_SetActorRotation({ Pitch = 0, Yaw = cur + math.max(-most, math.min(most, off)), Roll = 0 }, false)
    end
    w.still = false
    if w.paused then folk.pose(w, true) end
    w.vx, w.vy = dx / d * w.pace, dy / d * w.pace
    w.cm.Velocity = { X = w.vx, Y = w.vy, Z = w.cm.Velocity.Z }
    if math.abs(l.X - w.mx) + math.abs(l.Y - w.my) > 30 then w.mx, w.my, w.moved = l.X, l.Y, now end
    local held = now - w.moved
    if held > STUCK and not w.ghost then
        -- held up: for a moment they pass through who stands in their way
        w.ghost = now + GHOST
        folk.passes = (folk.passes or 0) + 1
        passThrough(folk.p, w, true)
    end
    if held > GIVE_UP then folk.lost = folk.lost + 1 return false end
    return true
end

local function spawnStaff(p, pl)
    local sits = pl.sit > 0
    local list = sits and MEN or FOLK
    local class = obj(list[(pl.i * 31) % #list + 1])
    if not class then return end
    local wm = walkmap
    local z = wm.Z0 + pl.n * wm.LH + 90 + (pl.n == 0 and 3 or 0)
    local x, y, yaw = pl.x, pl.y, pl.h
    local pose = sits and poseOf(pl, ((pl.i * 2654435761) % 1000) / 1000) or nil
    if pose then x, y, z, yaw = seatOf(pl, pose) end
    local npc, addr, ctl = person(p, class, x, y, z + (sits and 0 or 8), yaw)
    if not npc then return end
    local held = nil
    -- on a chair they can be bumped into, on a bed not
    if pose then held = posed(npc, pose, x, y, z, yaw, pl.sit == 1) end
    folk.staff[pl.i] = { npc = npc, addr = addr, ctl = ctl, place = pl, pose = sits and os.clock() + 0.7 or nil, anim = pose and pose.anim, held = held, name = pose and pose.name }
    folk.nStaff = folk.nStaff + 1
    folk.madeStaff = folk.madeStaff + 1
end

-- the people of the rooms: the nearest places that have somebody, where the floors are in the world
local function staffStep(p, at, pn, now)
    if now - folk.staffAt < 0.2 then return end
    folk.staffAt = now
    local wm = walkmap
    local pr, pc = math.floor((wm.XN - at.X) / wm.T), math.floor((at.Y - wm.YW) / wm.T)
    local cand = {}
    for n = math.max(0, pn - 1), pn + 1 do
        for cr = math.max(0, (pr - 26) // 16), (pr + 26) // 16 do
            for cc = math.max(0, (pc - 26) // 16), (pc + 26) // 16 do
                local list = wm.cells[n * 10000 + cr * 100 + cc]
                if list then
                    for _, pl in ipairs(list) do
                        if inWorld(pl.n, pl.r, pl.c, at, pn) and not clearTiles(wm)[pl.n * 1000000 + pl.r * 1000 + pl.c] then
                            local dx, dy = pl.x - at.X, pl.y - at.Y
                            pl.d = math.sqrt(dx * dx + dy * dy) + math.abs(n - pn) * 900
                            cand[#cand + 1] = pl
                        end
                    end
                end
            end
        end
    end
    table.sort(cand, function(a, b) return a.d < b.d end)
    local want = {}
    for i = 1, math.min(STAFF, #cand) do want[cand[i].i] = true end
    for i, s in pairs(folk.staff) do
        if not want[i] or not there(s) then
            removeOne(s, p)
            folk.staff[i] = nil
            folk.nStaff = folk.nStaff - 1
        elseif s.pose and now > s.pose then
            -- once more when they have settled in: what starts with them can put the standing animation back
            s.pose = nil
            local anim = obj(s.anim)
            if anim then pcall(function() s.npc.Mesh:PlayAnimation(anim, true) end) end
        end
    end
    for i = 1, math.min(STAFF, #cand) do
        local pl = cand[i]
        if not folk.staff[pl.i] and pl.d > 250 then
            spawnStaff(p, pl)
            return
        end
    end
end

local function folkStep(p, cityIn)
    local now = os.clock()
    if not cityIn or not readWalk() then
        if #folk.list + folk.nStaff > 0 then clearFolk(p) end
        return
    end
    -- where the player is: looked up a few times a second, the walkers every frame
    if now - folk.lookAt > 0.2 or not folk.at then
        folk.lookAt = now
        local at = p:K2_GetActorLocation()
        folk.at = { X = at.X, Y = at.Y, Z = at.Z }
        folk.p = p
        folk.pn = math.floor((at.Z - 90 - walkmap.Z0) / walkmap.LH + 0.5)
        folk.near = inBox(folk.at, 6000)
        folk.memo = {}
    end
    if not folk.near then
        if #folk.list + folk.nStaff > 0 then clearFolk(p) end
        return
    end
    local at, pn = folk.at, folk.pn
    folk.plans = 0
    folk.turn = ((folk.turn or 0) + 1) % 8
    folk.moving = 0
    for _, w in ipairs(folk.list) do if w.going then folk.moving = folk.moving + 1 end end
    local i = 1
    while i <= #folk.list do
        local w = folk.list[i]
        -- who walks is steered every frame, who stands is looked at now and then
        local good, stay = true, true
        if w.way[1] or (w.id + folk.turn) % 8 == 0 then good, stay = pcall(walkOne, w, at, pn, now) end
        if good and stay then
            i = i + 1
        else
            if not good and not folk.walkFailed then folk.walkFailed = true log("a walker failed: %s", tostring(stay)) end
            removeOne(w, p)
            table.remove(folk.list, i)
            folk.gone = folk.gone + 1
        end
    end
    folk.poses(now)
    if st and st.shellDone then
        if #folk.list < PEOPLE and now - folk.spawnAt > 0.12 then
            folk.spawnAt = now
            local good, e = pcall(spawnOne, p, at, pn)
            if not good and not folk.failed then folk.failed = true log("people do not work here: %s", tostring(e)) end
        end
        local good, e = pcall(staffStep, p, at, pn, now)
        if not good and not folk.staffFailed then folk.staffFailed = true log("the people of the rooms do not work here: %s", tostring(e)) end
    end
    if now - (folk.saidAt or 0) > 30 then
        folk.saidAt = now
        local rooms = 0
        for _, w in ipairs(folk.list) do if w.stay then rooms = rooms + 1 end end
        local seated = 0
        for _, w in ipairs(folk.list) do if w.seated then seated = seated + 1 end end
        log("people: %d who live here (%d staying in a room, %d of them sitting or lying, %d on their way, %d made, %d gone, %d lost their way, %d arrivals, %d sat down, %d squatted, %d passed through somebody), %d at their places (%d made); %.2f ms a frame",
            #folk.list, rooms, seated, folk.moving or 0, folk.made, folk.gone, folk.lost, folk.visits, folk.sat or 0, folk.squats or 0, folk.passes or 0,
            folk.nStaff, folk.madeStaff, (folk.cost or 0) / math.max(1, folk.frames or 1) * 1000)
        folk.cost, folk.frames = 0, 0
    end
end

---------------------------------------------------------------- doors

-- The leaves of the doorways near the player are in the world, each resting as it was left: ajar, shut or wide
-- open. Nothing is locked: a leaf turns out of the way of whoever walks at it (the player, or somebody who
-- lives here) and goes back a moment after. Nobody bumps into one.
local DOOR_NEAR, DOOR_OTHER = 1500, 900       -- how far from the player a leaf exists: on their level, a level up or down
local DOOR_OPEN, DOOR_HOLD = 90, 2.5          -- how far open it turns (from where it rests), how long it stays so after the last step at it
local DOOR_STOP = 42                          -- how near the middle of a shut leaf the player's middle comes
local doors = { live = {}, lookAt = 0, made = 0, swings = 0 }

OFF.doors = function()
    for _, d in ipairs(doors.live) do kill(d.actor) d.actor = nil d.ang = d.rest end
    doors = { live = {}, lookAt = 0, made = doors.made, swings = doors.swings }
end

local function doorPose(d, k, ang)
    local yaw = k[8] + d.a + ang * d.side
    local r = math.rad(yaw)
    local c, s = math.cos(r), math.sin(r)
    local hx, hy = k[5], k[6]
    if k[9] == 1 then hy = hy * d.wide else hx = hx * d.wide end
    return { X = d.x - (hx * c - hy * s), Y = d.y - (hx * s + hy * c), Z = d.z - k[7] }, { Pitch = 0, Yaw = yaw, Roll = 0 }
end

local function doorMake(world, s, d)
    local k = s.dkinds[d.kind + 1]
    if not k or k.bad then d.bad = true return end
    if not k.mesh or not ok(k.mesh) then
        k.mesh, k.mats, k.kept = obj(s.meshes[k[1] + 1]), {}, false
        k.path, k.addr = s.meshes[k[1] + 1], k.mesh and addressOf(k.mesh) or nil
        if not k.mesh then
            k.bad, d.bad = true, true
            log("door model missing: %s", tostring(s.meshes[k[1] + 1]))
            return
        end
        if k[10] then
            local m = obj(s.mats[k[10] + 1])
            if m then k.mats[0] = m end
        end
    end
    k.path = k.path or s.meshes[k[1] + 1]
    keep(world, k)
    d.ang = d.rest
    local loc, rot = doorPose(d, k, d.ang)
    local a = mine(world:SpawnActor(SMA, loc, rot))
    a:SetMobility(2)
    local c = a.StaticMeshComponent
    c:SetStaticMesh(k.mesh)
    for slot, m in pairs(k.mats) do c:SetMaterial(slot, m) end
    a:SetActorScale3D({ X = k[2] * (k[9] == 1 and 1 or d.wide), Y = k[3] * (k[9] == 1 and d.wide or 1), Z = k[4] })
    a:SetActorEnableCollision(false)
    d.actor = a
    doors.live[#doors.live + 1] = d
    doors.made = doors.made + 1
end

-- which leaves exist: those near the player come, those left behind go
-- (in the street those that open onto a lane are there from further off, as one sees down the lane)
OFF.STREET_DOOR = 4500
function OFF.laneDoor(d)
    if d.lane == nil and walkmap then
        d.lane = false
        for _, t in ipairs({ -110, 110 }) do
            local r, c = math.floor((walkmap.XN - (d.cx + d.nx * t)) / walkmap.T), math.floor((d.cy + d.ny * t - walkmap.YW) / walkmap.T)
            if tile(0, r, c) & 32 ~= 0 then d.lane = true end
        end
    end
    return d.lane == true
end

local function doorLook(world, s, at, whole)
    local lz = math.floor((at.Z - 60) / 300)
    if whole then
        local i = 1
        while i <= #doors.live do
            local d = doors.live[i]
            local dx, dy = d.x - at.X, d.y - at.Y
            local reach = (d.lv == lz and DOOR_NEAR or DOOR_OTHER) + 400
            -- (far down the lane a leaf rests, but for somebody who lives here and is at it)
            d.idle = false
            if lz == 0 and d.lv == 0 and OFF.laneDoor(d) then
                d.idle = dx * dx + dy * dy > reach * reach
                reach = OFF.STREET_DOOR + 400
                if d.idle then
                    for _, w in ipairs(folk.list) do
                        if not w.still and w.lx and math.abs(w.lx - d.cx) < 400 and math.abs(w.ly - d.cy) < 400 then d.idle = false end
                    end
                end
            end
            if math.abs(d.lv - lz) > 1 or dx * dx + dy * dy > reach * reach or not ok(d.actor) then
                kill(d.actor)
                d.actor, d.ang, d.hold = nil, d.rest, nil
                doors.live[i] = doors.live[#doors.live]
                doors.live[#doors.live] = nil
            else
                i = i + 1
            end
        end
    end
    doors.pending = false
    local t0 = os.clock()
    local bx, by = math.floor(at.X / 800) + 500, math.floor(at.Y / 800) + 500
    for z = lz, lz - 1, -1 do
        for _, lv in ipairs(z == lz and { lz } or { lz - 1, lz + 1 }) do
            local reach = lv == lz and DOOR_NEAR or DOOR_OTHER
            for x = bx - 2, bx + 2 do
                for y = by - 2, by + 2 do
                    local list = s.doorGrid[x * 1000000 + y * 1000 + lv + 500]
                    if list then
                        for i = 1, #list do
                            local d = list[i]
                            if d.gone == nil then d.gone = clearedDoor(d) end
                            if not d.actor and not d.bad and not d.gone then
                                local dx, dy = d.x - at.X, d.y - at.Y
                                if dx * dx + dy * dy < reach * reach then
                                    if os.clock() - t0 > 0.0015 then doors.pending = true return end
                                    doorMake(world, s, d)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    if lz ~= 0 then return end
    for x = bx - 6, bx + 6 do
        for y = by - 6, by + 6 do
            local list = s.doorGrid[x * 1000000 + y * 1000 + 500]
            if list then
                for i = 1, #list do
                    local d = list[i]
                    if not d.actor and not d.bad and not d.gone then
                        local dx, dy = d.x - at.X, d.y - at.Y
                        if dx * dx + dy * dy < OFF.STREET_DOOR * OFF.STREET_DOOR and OFF.laneDoor(d) then
                            if d.gone == nil then d.gone = clearedDoor(d) end
                            if os.clock() - t0 > 0.0015 then doors.pending = true return end
                            if not d.gone then doorMake(world, s, d) end
                        end
                    end
                end
            end
        end
    end
end

-- The player's key at the leaf in front of them (the nearest one within two metres on their level): one that
-- stands open or ajar is shut, rests shut from then on, and does not open for them again by itself (it stops
-- them; the people here still walk through); one that is shut is opened away from them and rests open.
local function shutNearest()
    local p = player()
    if not p or not wanted or #doors.live == 0 then return end
    local at = p:K2_GetActorLocation()
    local best, bestD = nil, 220 * 220
    for _, d in ipairs(doors.live) do
        local dz = at.Z - 90 - d.z
        if dz > -80 and dz < 140 then
            local dx, dy = d.cx - at.X, d.cy - at.Y
            local dd = dx * dx + dy * dy
            if dd < bestD then best, bestD = d, dd end
        end
    end
    if best then
        if math.abs(best.ang or best.rest) > 4 or best.hold then
            best.rest, best.hold, best.shut = 0, nil, true
            doors.shuts = (doors.shuts or 0) + 1
        else
            -- a shut one is opened, away from the player, and stays open
            local ac = (at.X - best.cx) * best.nx + (at.Y - best.cy) * best.ny
            best.rest, best.shut = (ac > 0) and -DOOR_OPEN or DOOR_OPEN, nil
            doors.opens = (doors.opens or 0) + 1
        end
    end
end

-- is the way of somebody walking through this doorway: one of their next two steps is on its other side
local function doorAhead(way, d, ac)
    for k = 1, 2 do
        local t = way[k]
        if not t or not t.x then return false end
        local tx, ty = t.x - d.cx, t.y - d.cy
        if (tx * d.nx + ty * d.ny > 0) ~= (ac > 0) then
            local ta = tx * d.ux + ty * d.uy
            return ta > -70 and ta < 70
        end
    end
    return false
end

-- Doors kept shut: locked.txt, written by the co-op mod every few seconds (a line with the time, then a line
-- "x y z" per door: the tile inside it and its floor). The leaf there stays shut whoever walks at it; what stops
-- the player is the co-op mod's.
local locked = { at = -10, gen = 0, spots = {} }
local function lockedRead(now)
    if now - locked.at < 1 then return end
    locked.at = now
    local spots, fresh = {}, false
    local f = io.open(DIR .. "/locked.txt", "r")
    if f then
        local t = tonumber((f:read("*l") or ""):match("%d+"))
        fresh = t ~= nil and math.abs(os.time() - t) < 60
        if fresh then
            for l in f:lines() do
                local x, y, z = l:match("^(-?[%d.]+) (-?[%d.]+) (-?[%d.]+)")
                if x then spots[#spots + 1] = { tonumber(x), tonumber(y), tonumber(z) } end
            end
        end
        f:close()
    end
    locked.spots, locked.gen = spots, locked.gen + 1
end
local function isLocked(d)
    if d.lockGen == locked.gen then return d.locked end
    d.lockGen, d.locked = locked.gen, false
    for _, sp in ipairs(locked.spots) do
        if math.abs(d.cx - sp[1]) < 80 and math.abs(d.cy - sp[2]) < 80 and math.abs(d.z - sp[3]) < 110 then
            d.locked = true
            break
        end
    end
    return d.locked
end

local function doorStep(p, world, s)
    if not s.doorGrid or s.nDoors == 0 or not st or not (st.shellDone or st.homeDone) then return end
    local now = os.clock()
    lockedRead(now)
    clearRead(now)
    local at = p:K2_GetActorLocation()
    local dt = math.min(0.1, now - (doors.t or now))
    doors.t = now
    if doors.pending or now - doors.lookAt > 0.3 then
        local whole = now - doors.lookAt > 0.3
        if whole then doors.lookAt = now end
        doorLook(world, s, at, whole)
    end
    if #doors.live == 0 or dt <= 0 then doors.px, doors.py = at.X, at.Y return end
    -- who is walking: the player and whoever is on their way (x, y, the height of their feet, how fast which way,
    -- and for the people their way: a leaf opens for them only when that goes through its doorway)
    local who = { { at.X, at.Y, at.Z - 90, doors.px and (at.X - doors.px) / dt or 0, doors.py and (at.Y - doors.py) / dt or 0 } }
    doors.px, doors.py = at.X, at.Y
    for _, w in ipairs(folk.list) do
        if not w.still and w.lz then who[#who + 1] = { w.lx, w.ly, w.lz - 90, w.vx or 0, w.vy or 0, w.way } end
    end
    local nw = #who
    for i = 1, #doors.live do
        local d = doors.live[i]
        if not d.idle or d.hold or d.ang ~= d.rest then
        local open, mine, dir = false, false, 1
        local fast = isLocked(d)
        if fast then d.hold, d.shut = nil, nil end
        for j = 1, fast and 0 or nw do
            local m = who[j]
            local dz = m[3] - d.z
            if dz > -80 and dz < 140 then
                local rx, ry = m[1] - d.cx, m[2] - d.cy
                local al = rx * d.ux + ry * d.uy
                if al > -50 and al < 50 then
                    -- in the doorway, or walking at it from either side (from further off on the side it opens
                    -- to, so that it is open before they are where it turns)
                    local ac = rx * d.nx + ry * d.ny
                    local v = m[4] * d.nx + m[5] * d.ny
                    if j == 1 and d.shut then
                        -- the player has shut it: it stays shut for them until they open it with their key
                        mine = true
                    elseif (ac > -30 and ac < 30) or (((ac > 0 and ac < 160 and v < -30) or (ac < 0 and ac > -160 and v > 30)) and (not m[6] or doorAhead(m[6], d, ac))) then
                        open = true
                        -- the side it turns to: away from them (in the doorway: the way they move)
                        if ac >= 30 then dir = -1 elseif ac <= -30 then dir = 1 else dir = (v < -10 and -1) or (v > 10 and 1) or (d.dir or 1) end
                        break
                    end
                end
            end
        end
        if open then
            if not d.hold then
                doors.swings = doors.swings + 1
                d.dir = dir
            end
            d.hold = now + DOOR_HOLD
        elseif d.hold and now > d.hold then
            d.hold = nil
        end
        local want = d.rest
        -- (a leaf that rests wide open stays where it is)
        if fast then want = 0 elseif d.hold and math.abs(d.rest) < 60 then want = (d.dir or 1) >= 0 and math.max(d.rest, DOOR_OPEN) or math.min(d.rest, -DOOR_OPEN) end
        -- a leaf that is shut and stays shut stops the player (nobody else: the people here and the game's own
        -- walk as they did): who stands in it is put back on the side they came from
        if d.ang == 0 and want == 0 then
            local m = who[1]
            local dz = m[3] - d.z
            local rx, ry = m[1] - d.cx, m[2] - d.cy
            local al, ac = rx * d.ux + ry * d.uy, rx * d.nx + ry * d.ny
            if dz > -80 and dz < 140 and al > -62 and al < 62 and ac > -DOOR_STOP and ac < DOOR_STOP then
                local side = d.pside or (ac >= 0 and 1 or -1)
                local push = side * DOOR_STOP - ac
                pcall(function() p:K2_SetActorLocation({ X = at.X + d.nx * push, Y = at.Y + d.ny * push, Z = at.Z }, false, {}, true) end)
                doors.stops = (doors.stops or 0) + 1
            elseif ac >= DOOR_STOP or ac <= -DOOR_STOP then
                d.pside = ac > 0 and 1 or -1
            end
        else
            d.pside = nil
        end
        if d.ang ~= want then
            local turn = (d.hold and 420 or 110) * dt
            if math.abs(want - d.ang) <= turn then d.ang = want else d.ang = d.ang + (want > d.ang and turn or -turn) end
            if ok(d.actor) then
                local loc, rot = doorPose(d, s.dkinds[d.kind + 1], d.ang)
                d.actor:K2_SetActorLocationAndRotation(loc, rot, false, {}, true)
            end
        end
        end
    end
end

---------------------------------------------------------------- music

-- Music as the game's own parts of the town have it: a playlist that now and then plays one track from a
-- speaker (an open window, a radio somewhere). The tracks are the old town's. The city is fourteen floors of
-- rooms, so there is one speaker, and while it is silent it is put somewhere a few rooms from the player; a
-- track that the player has walked out of hearing of is ended, so that the next starts near them.
local MUSIC = { id = "PLAYLIST-KOWLOON", from = "PLAYLIST-EASTOLD", field = "Playlist_3_98E6D365495CCBB80409F583564A6C5D", like = "AmbientSound11",
    table = "/Game/DataTables/PlaylistDatabase.PlaylistDatabase", class = "/Game/Audio/Music/MuzykaOtoczenia/musicAreaPlaylist.musicAreaPlaylist_C" }
local music = { at = 0 }

OFF.music = function()
    if music.actor then
        pcall(function() if ok(music.actor) then music.actor:endMusic() end end)
        pcall(function() if ok(music.speaker) then music.speaker.AudioComponent:Stop() end end)
        kill(music.actor)
        kill(music.speaker)
        log("music: off")
    end
    music = { at = 0 }
end

-- text into a variable of an object, as the engine reads it from a file (how a list gets its length)
local function importText(o, name, text)
    local done = false
    local c = o:GetClass()
    for _ = 1, 12 do
        if done or not ok(c) then break end
        pcall(function()
            c:ForEachProperty(function(prop)
                if not done and prop:GetFName():ToString():lower() == name:lower() then
                    prop:ImportText(text, prop:ContainerPtrToValuePtr(o), 2, o)
                    done = true
                end
            end)
        end)
        local good, super = pcall(function() return c:GetSuperStruct() end)
        if not good then break end
        c = super
    end
    return done
end

local function musicMake(p, at)
    local db, cls = obj(MUSIC.table), obj(MUSIC.class)
    local speakerClass = StaticFindObject("/Script/Engine.AmbientSound")
    if not db or not cls or not ok(speakerClass) then return false, "the game's playlists were not found" end
    local tracks = {}
    pcall(function()
        db:FindRow(MUSIC.from)[MUSIC.field]:ForEach(function(_, el)
            local t = el:get()
            if ok(t) then tracks[#tracks + 1] = t end
        end)
    end)
    if #tracks == 0 then return false, "the old town's playlist has no tracks" end
    local donor = nil
    for _, a in ipairs(FindAllOf("AmbientSound") or {}) do
        pcall(function() if a:IsValid() and a:GetFName():ToString() == MUSIC.like then donor = a end end)
    end
    local world = p:GetWorld()
    local sp = world:SpawnActor(speakerClass, { X = at.X + 600, Y = at.Y, Z = at.Z + 150 }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not ok(sp) then return false, "no speaker" end
    pcall(function()
        local ac = sp.AudioComponent
        ac:Stop()
        ac.bAutoActivate = false
        ac.bIsUISound = true
        ac.VolumeMultiplier = 0.3
        if donor then
            ac.bOverrideAttenuation = true
            ac:AdjustAttenuation(donor.AudioComponent.AttenuationOverrides)
        end
    end)
    local a = world:SpawnActor(cls, { X = at.X, Y = at.Y, Z = at.Z + 1200 }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not ok(a) then kill(sp) return false, "no playlist" end
    pcall(function() local c = a.RamaSave if ok(c) then c:K2_DestroyComponent(a) end end)
    local none = {}
    for i = 1, #tracks do none[i] = "None" end
    local l1 = importText(a, "ambientSoundPoints", "(None)")
    pcall(function() a.ambientSoundPoints[1] = sp end)
    local l2 = importText(a, "playlist", "(" .. table.concat(none, ",") .. ")")
    for i, t in ipairs(tracks) do pcall(function() a.playlist[i] = t end) end
    pcall(function() a.PlaylistID = FName(MUSIC.id) end)
    pcall(function() a.musicIsPlaying = false a.fadeActive = false end)
    music.actor, music.speaker = a, sp
    log("music: a playlist of %d tracks of the old town, one speaker (%s; lists set: %s %s)", #tracks, donor and "carries as the old town's" or "no speaker of the old town found", tostring(l1), tostring(l2))
    return true
end

-- Another mod that plays its own music here says so in quiet.txt of this folder (a line with the time, written
-- again every few seconds): while it does, nothing is played from here.
local function quiet()
    local f = io.open(DIR .. "/quiet.txt", "r")
    if not f then return false end
    local t = tonumber((f:read("*l") or ""):match("%d+"))
    f:close()
    return t ~= nil and math.abs(os.time() - t) < 30
end

local function musicStep(p)
    local now = os.clock()
    if now - music.at < 2 then return end
    music.at = now
    if quiet() then
        if music.actor then OFF.music() music.at = now end
        return
    end
    local at = p:K2_GetActorLocation()
    local inside = inBox(at, 1500)
    if not music.actor then
        if not inside or music.failed then return end
        local good, made, why = pcall(musicMake, p, at)
        if not good or not made then
            music.failed = true
            log("music does not work here: %s", tostring(good and why or made))
        end
        return
    end
    if not ok(music.actor) or not ok(music.speaker) then music = { at = now } return end
    local playing, fading = false, false
    pcall(function() playing = music.actor.musicIsPlaying == true end)
    pcall(function() fading = music.actor.fadeActive == true end)
    local sp = music.speaker:K2_GetActorLocation()
    local dx, dy, dz = sp.X - at.X, sp.Y - at.Y, sp.Z - at.Z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if playing then
        if not music.playing then
            music.playing = true
            local name = "?"
            pcall(function() name = music.speaker.AudioComponent.Sound:GetFName():ToString() end)
            log("music: a track starts (%s), %.0f m from the player", name, d / 100)
        end
        music.far = d > 2600 and (music.far or 0) + 1 or 0
        if music.far >= 3 then
            music.far = 0
            pcall(function() music.actor:endMusic() end)
            log("music: out of hearing, ended")
        end
    else
        if music.playing then music.playing = false log("music: the track is over") end
        music.far = 0
        if inside and not fading and (d > 1100 or d < 350) then
            local a = math.random() * 2 * math.pi
            local far = 450 + math.random() * 400
            pcall(function() music.speaker:K2_SetActorLocation({ X = at.X + math.cos(a) * far, Y = at.Y + math.sin(a) * far, Z = at.Z + 150 }, false, {}, true) end)
        end
    end
end

---------------------------------------------------------------- sliding past people

-- While the player leans (the game's lean keys, the ones that tilt the view), nobody stands in their way: the
-- player's capsule lets people through, and theirs lets the player through. Upright again the player bumps into
-- people as before, once none of this city's people is so near that the two would stand inside one another.
-- The game's own first-person view tilts by itself; it works the same in any other view.
local PAWN, IGNORE, BLOCK = 2, 0, 2
local slide = { on = false, times = 0 }
local function inSomebody(p)
    local l = p:K2_GetActorLocation()
    local function at(x, y, z) return math.abs(x - l.X) + math.abs(y - l.Y) < 70 and math.abs(z - l.Z) < 160 end
    for _, w in ipairs(folk.list) do
        if w.lx and at(w.lx, w.ly, w.lz) then return true end
    end
    for _, o in pairs(folk.staff) do
        if there(o) then
            local n = o.npc:K2_GetActorLocation()
            if at(n.X, n.Y, n.Z) then return true end
        end
    end
    return false
end

local function slideStep(p)
    local lean = 0
    pcall(function() lean = p.leanSideways end)
    if slide.test ~= nil then lean = slide.test and 1 or 0 end
    local address = p:GetAddress()
    if slide.on and slide.owner ~= address then slide.on = false end      -- (another world: its player has their own capsule)
    if lean ~= 0 then
        if slide.on then return end
        local cap = p.CapsuleComponent
        -- (something else lets people through already: it is left to that)
        if cap:GetCollisionResponseToChannel(PAWN) ~= BLOCK then return end
        cap:SetCollisionResponseToChannel(PAWN, IGNORE)
        slide.on, slide.owner, slide.times = true, address, slide.times + 1
        return
    end
    if not slide.on or inSomebody(p) then return end
    p.CapsuleComponent:SetCollisionResponseToChannel(PAWN, BLOCK)
    slide.on = false
end

-- The game's own pause tip (questManager:newGameTip) the first time the player is held up by one of the city's
-- people inside the walls: a movement key is held, the player has not moved for 0.7 s and somebody stands right
-- in front of them. Once per world: tips.txt of this folder lists the worlds it was shown in. A world is the id
-- the co-op mod writes ("cur" in SaveGames/ddsmp_tips[_instance].json), without it the save file last loaded.
local SLIP = { title = "NARROW CORRIDORS", hold = 0.7, reach = 130,
    text = "Hey, slow down. These halls weren't built for two. Hold [Q] or [E] to turn sideways and slip past whoever's in your way. And listen, this whole place is one big maze. Easy to walk in, not so easy to walk out. Stick to the main paths and the shops down low, where there's light and people minding their own business. Up top it's a different story. The card rooms and the gangs run those floors, and they don't like strangers knocking. Get lost up there and... yeah. Let's just not, OK?" }
local slip = { at = 0, since = nil, asked = nil, loaded = nil, seen = nil }
pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_LoadFromFile", function(_, ...)
    for _, a in ipairs({ ... }) do
        pcall(function()
            local v = a:get()
            local s = type(v) == "string" and v or v:ToString()
            if type(s) == "string" and s:lower():find(".save", 1, true) then slip.loaded = s:match("[^/\\]+$") end
        end)
    end
end)

local function slipWorld()
    if slip.instance == nil then
        slip.instance = false
        pcall(function()
            local line = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetCommandLine():ToString()
            slip.instance = line:match("%-ddsmp=([%w_%-]+)") or false
        end)
    end
    local base = os.getenv("LOCALAPPDATA")
    if base then
        local f = io.open(string.format("%s/DrugDealerSimulator/Saved/SaveGames/ddsmp_tips%s.json", base:gsub("\\", "/"),
            slip.instance and ("_" .. slip.instance) or ""), "rb")
        if f then
            local text = f:read("a") or ""
            f:close()
            local id = text:match('"cur"%s*:%s*"([^"]+)"')
            if id then return "w:" .. id end
        end
    end
    return "s:" .. (slip.loaded or "new")
end

local function slipSeen(key)
    if not slip.seen then
        slip.seen = {}
        local f = io.open(DIR .. "/tips.txt", "r")
        if f then
            for line in f:lines() do
                local k = line:match("^slip (.+)$")
                if k then slip.seen[k] = true end
            end
            f:close()
        end
    end
    return slip.seen[key] == true
end

local function slipMark(key)
    slipSeen(key)
    slip.seen[key] = true
    local f = io.open(DIR .. "/tips.txt", "a")
    if f then f:write("slip " .. key .. "\n") f:close() end
end

-- The game's quest manager. Looking one up by its class name walks the whole object table (tens of
-- milliseconds in a world with the city in it), so it is looked up once per world and asked for again only
-- when it is gone, and then no more than every ten seconds.
local function questManager()
    if ok(slip.q) then return slip.q end
    slip.q = nil
    local now = os.clock()
    if now - (slip.qAt or -100) < 10 then return nil end
    slip.qAt = now
    local q = FindFirstOf("questManager_C")
    if ok(q) then slip.q = q end
    return slip.q
end

local function slipStep(p)
    local now = os.clock()
    if now - slip.at < 0.1 then return end
    local dt = now - slip.at
    slip.at = now
    -- (nothing to do, and nothing looked up, while the player is outside the walls or stands still)
    if not slip.asked then
        local idle = true
        pcall(function()
            if not inBox(p:K2_GetActorLocation(), 0) then return end
            local a = p.CharacterMovement:GetCurrentAcceleration()
            idle = a.X * a.X + a.Y * a.Y < 1
        end)
        if idle then slip.since = nil return end
    end
    local q = questManager()
    if not q then return end
    -- the one asked for: counted once it is on the screen
    if slip.asked then
        local title = nil
        pcall(function()
            if q.tipActive == true and ok(q.curGameTip) then title = q.curGameTip.txtTipTitle:GetText():ToString() end
        end)
        if title == SLIP.title then
            slipMark(slip.asked)
            log("tip: narrow corridors shown (%s)", slip.asked)
            slip.asked = nil
        elseif now - slip.askedAt > 60 then
            slip.asked = nil
        end
        return
    end
    local held, where = false, nil
    pcall(function()
        if slide.on or q.tipActive == true or (p.chasingPolicemen or 0) > 0 then return end
        local at = p:K2_GetActorLocation()
        if not inBox(at, 0) then return end
        local a = p.CharacterMovement:GetCurrentAcceleration()
        local alen = math.sqrt(a.X * a.X + a.Y * a.Y)
        if alen < 1 then return end
        where = at
        local fx, fy = a.X / alen, a.Y / alen
        local function blocks(x, y, z)
            local dx, dy = x - at.X, y - at.Y
            local d = math.sqrt(dx * dx + dy * dy)
            return d < SLIP.reach and d > 1 and math.abs(z - at.Z) < 120 and (dx * fx + dy * fy) / d > 0.5
        end
        for _, w in ipairs(folk.list) do
            if there(w) then
                local n = w.npc:K2_GetActorLocation()
                if blocks(n.X, n.Y, n.Z) then held = true return end
            end
        end
        for _, o in pairs(folk.staff) do
            if there(o) then
                local n = o.npc:K2_GetActorLocation()
                if blocks(n.X, n.Y, n.Z) then held = true return end
            end
        end
    end)
    -- (held up: the player has stayed within a few centimetres of where it began; the game's speed of a
    -- character walking into somebody is not 0, so the place is what counts)
    if held and slip.since and (math.abs(where.X - slip.from.X) + math.abs(where.Y - slip.from.Y)) > 25 then held = false end
    if not held or dt > 0.5 then slip.since = nil return end
    if not slip.since then slip.since, slip.from = now, where end
    if now - slip.since < SLIP.hold then return end
    slip.since = nil
    local key = slipWorld()
    if slipSeen(key) then return end
    local good, e = pcall(function() q:newGameTip(FText(SLIP.title), FText(SLIP.text)) end)
    if good then
        slip.asked, slip.askedAt = key, now
        log("tip: narrow corridors asked for (%s)", key)
    else
        log("tip: the game did not take it: %s", tostring(e))
        slipMark(key)
    end
end

-- (for tests) the player is pushed through the nearest of the city's people who stands, upright and leaning:
-- how far they get each time
local function slideTest(p)
    local best, bd = nil, 1e18
    local l = p:K2_GetActorLocation()
    for _, w in ipairs(folk.list) do
        if w.still and not w.seated and there(w) then
            local d = math.abs(w.lx - l.X) + math.abs(w.ly - l.Y) + math.abs(w.lz - l.Z) * 4
            if d < bd then best, bd = w.npc, d end
        end
    end
    if not best then log("slide: nobody stands near") return end
    local n = best:K2_GetActorLocation()
    local kind = -1
    pcall(function() kind = best.CapsuleComponent:GetCollisionObjectType() end)
    log("slide: somebody at %.0f %.0f %.0f, their capsule is of kind %s, the player's answers it with %s", n.X, n.Y, n.Z, tostring(kind),
        tostring(p.CapsuleComponent:GetCollisionResponseToChannel(PAWN)))
    for _, d in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
        local from = { X = n.X + d[1] * 110, Y = n.Y + d[2] * 110, Z = n.Z + 2 }
        local to = { X = n.X - d[1] * 110, Y = n.Y - d[2] * 110, Z = n.Z + 2 }
        local got = {}
        for i, leaning in ipairs({ false, true }) do
            slide.test = leaning
            slideStep(p)
            p:K2_SetActorLocation(from, false, {}, true)
            p:K2_SetActorLocation(to, true, {}, false)
            local e = p:K2_GetActorLocation()
            got[i] = math.sqrt((e.X - from.X) ^ 2 + (e.Y - from.Y) ^ 2)
        end
        log("slide: through them along %d %d: upright %.0f of 220, leaning %.0f of 220", d[1], d[2], got[1], got[2])
    end
    p:K2_SetActorLocation(l, false, {}, true)
    slide.test = false
    slideStep(p)
    slide.test = nil
    log("slide: done (the player's capsule answers people with %s again)", tostring(p.CapsuleComponent:GetCollisionResponseToChannel(PAWN)))
end

---------------------------------------------------------------- the ways in from the town

-- While the city is in the world there are two ways to it from the town, each with one of the game's checkpoints
-- (its wall, which searches who walks through, and its officer):
--   the street that ends at the old wall north-west of the docks: the wall's pieces there are taken out of sight
--     (city.kw has them again with an opening, and the street going on through it);
--   the docks: their north gate stands open, and the unseen wall across the yard is off;
--   the old harbour east of the docks: the unseen walls along its old shore and across it are off (city.kw has a
--     quay over it, one floor from the docks to its east end).
-- And the bank south of the city is levelled: the map's two ground pieces under it (picture and collision) are out
-- of the world, and with them the trees, the rock and the grass that stood on it; city.kw has the ground and the
-- wall out to their edges.
-- All of it is put back when the city goes out. Nothing of it is in a save.
local LEVEL = "/Game/Levels/theCity.theCity:PersistentLevel."
local PORT = {
    hide = { "theGreatWallQuad11", "theGreatWallPilar15", "theGreatWallDouble10",
             "Tree_a2_83", "Tree_bg_dd13_89", "Tree_bg_dd15_95", "SM_Wall_Rock_Set_120", "SM_Gladetree16",
             "SM_Gladetree15_98" },
    land = { "Landscape_0.LandscapeComponent_29", "Landscape_0.LandscapeComponent_36",
             "Landscape_0.LandscapeHeightfieldCollisionComponent_36", "Landscape_0.LandscapeHeightfieldCollisionComponent_42" },
    -- a loose concrete slab of the map that lies in the very same place as a tile of the big floor there: the two
    -- flicker through each other, so the loose one goes this much down
    twin = { name = "docksPlaneConcrete55", z = 100, by = 2 },
    -- the map's grass round the city that would hang in the air or grow through its street: instances of theCity's
    -- foliage parts, listed in city.grass (grass.py); each is checked to stand in the box before it goes
    grass = { box = { -60000, -8000, -40000, 40000 }, parts = nil },
    open = { "BlockingVolume_1", "BlockingVolume13", "BlockingVolume14", "BlockingVolume15", "BlockingVolume17",
             "BlockingVolume18", "BlockingVolume19" },
    gate = { name = "docksGateWing_15", by = -600 },
    wall = "/Game/WorldControlers/wallCheckpoint.wallCheckpoint_C",
    officer = "/Game/Skeletal/NPC/Policeman/PM_CheckpointGuard.PM_CheckpointGuard_C",
    -- (the numbers are the checkpoints' own: none of the game's, and none of its road blocks')
    posts = { { id = 41, x = -16140, y = -6950, ox = -15830, oy = -7300, yaw = 40 },
              { id = 42, x = -10830, y = -2155, ox = -10560, oy = -2520, yaw = 40 } },
}
local port = { on = false, made = {} }

local function levelActor(name)
    local a = StaticFindObject(LEVEL .. name)
    return ok(a) and a or nil
end

-- one of PORT.open: by its path, else among the map's blocking volumes by its name
local function openActor(name)
    local a = levelActor(name)
    if a then return a end
    for _, v in ipairs(FindAllOf("BlockingVolume") or {}) do
        local hit = false
        pcall(function() hit = v:GetFName():ToString() == name end)
        if hit and ok(v) then return v end
    end
    return nil
end

-- the bank's ground pieces and grass out (true) or back; a theCity loaded again brings them back, so portStep looks
-- every 2 s while the city is in
-- city.grass: lines of a foliage part's name and its instance numbers (read once)
PORT.grassParts = function()
    local g = PORT.grass
    if g.parts then return g.parts end
    g.parts = {}
    local f = io.open(DIR .. "/city.grass", "r")
    if not f then log("no city.grass: the map's grass round the city stays") return g.parts end
    local n = 0
    for line in f:lines() do
        if line:sub(1, 1) ~= "#" then
            local name, rest = line:match("^(%S+)%s+(.*)$")
            if name then
                local ids = {}
                for v in rest:gmatch("%d+") do ids[#ids + 1] = tonumber(v) end
                g.parts[#g.parts + 1] = { name = name, ids = ids }
                n = n + #ids
            end
        end
    end
    f:close()
    log("city.grass: %d instances in %d parts", n, #g.parts)
    return g.parts
end

PORT.levelLand = function(out)
    local n = 0
    for _, name in ipairs(PORT.land) do
        local c = levelActor(name)
        if c then
            pcall(function()
                if name:find("Collision", 1, true) then
                    c:SetCollisionEnabled(out and 0 or 3)
                else
                    c:SetVisibility(not out, false)
                    c:SetHiddenInGame(out, false)
                end
            end)
            n = n + 1
        end
    end
    local twin = levelActor(PORT.twin.name)
    if twin then
        pcall(function()
            local l = twin:K2_GetActorLocation()
            if math.abs(l.Z - PORT.twin.z) > PORT.twin.by + 1 then return end
            twin:SetMobility(2)
            twin:K2_SetActorLocation({ X = l.X, Y = l.Y, Z = PORT.twin.z - (out and PORT.twin.by or 0) }, false, {}, true)
        end)
    end
    local g = PORT.grass
    local moved = 0
    local b = g.box
    for _, gp in ipairs(PORT.grassParts()) do
        local part = levelActor("InstancedFoliageActor_0." .. gp.name)
        if part then
            local last = nil
            for _, i in ipairs(gp.ids) do
                pcall(function()
                    local key = gp.name .. "/" .. i
                    local t = {}
                    part:GetInstanceTransform(i, t, true)
                    local at, q = t.Translation, t.Rotation
                    local to
                    if out then
                        if not (at.X > b[1] and at.X < b[2] and at.Y > b[3] and at.Y < b[4]) or t.Scale3D.X == 0 then return end
                        g.kept = g.kept or {}
                        g.kept[key] = { X = t.Scale3D.X, Y = t.Scale3D.Y, Z = t.Scale3D.Z }
                        to = { X = 0, Y = 0, Z = 0 }
                    elseif g.kept and g.kept[key] then
                        to = g.kept[key]
                    else
                        return
                    end
                    -- (the part is drawn anew once, at its last change)
                    part:UpdateInstanceTransform(i, { Rotation = { X = q.X, Y = q.Y, Z = q.Z, W = q.W }, Translation = { X = at.X, Y = at.Y, Z = at.Z },
                        Scale3D = to }, true, false, true)
                    last = i
                    moved = moved + 1
                end)
            end
            if last then
                pcall(function()
                    local t = {}
                    part:GetInstanceTransform(last, t, true)
                    local at, q, k = t.Translation, t.Rotation, t.Scale3D
                    part:UpdateInstanceTransform(last, { Rotation = { X = q.X, Y = q.Y, Z = q.Z, W = q.W }, Translation = { X = at.X, Y = at.Y, Z = at.Z },
                        Scale3D = { X = k.X, Y = k.Y, Z = k.Z } }, true, true, true)
                end)
            end
        end
    end
    if not out then g.kept = nil end
    -- (what the look-again compares: the first ground piece, and whether its picture is on)
    PORT.landAt = out and levelActor(PORT.land[1]) or nil
    return n, moved
end

-- what the game would write into a save of an actor made here is taken off it
local function unsaved(a)
    for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = a[k] if ok(c) then c:K2_DestroyComponent(a) end end)
    end
end

local function portOn(world)
    port.on = true
    port.made = {}
    local n = 0
    for _, name in ipairs(PORT.hide) do
        local a = levelActor(name)
        if a then
            pcall(function() a:SetActorHiddenInGame(true) a:SetActorEnableCollision(false) end)
            n = n + 1
        end
    end
    for _, name in ipairs(PORT.open) do
        local a = openActor(name)
        if a then pcall(function() a:SetActorEnableCollision(false) end) n = n + 1 end
    end
    local g = levelActor(PORT.gate.name)
    if g then
        pcall(function()
            local l = g:K2_GetActorLocation()
            port.gateAt = { X = l.X, Y = l.Y, Z = l.Z }
            g:SetMobility(2)
            g:K2_SetActorLocation({ X = l.X, Y = l.Y + PORT.gate.by, Z = l.Z }, false, {}, true)
            n = n + 1
        end)
    end
    local wallClass, officerClass = obj(PORT.wall), obj(PORT.officer)
    local posts = 0
    if wallClass and officerClass then
        for _, c in ipairs(PORT.posts) do
            pcall(function()
                local w = world:SpawnActor(wallClass, { X = c.x, Y = c.y, Z = 267 }, { Pitch = 0, Yaw = 0, Roll = 0 })
                if not ok(w) then return end
                w.checkPointID = c.id
                w.SectorC = true
                unsaved(w)
                port.made[#port.made + 1] = { a = w, addr = addressOf(w), path = PORT.wall }
                c.wallAt = addressOf(w)
                local o = world:SpawnActor(officerClass, { X = c.ox, Y = c.oy, Z = 195 }, { Pitch = 0, Yaw = c.yaw, Roll = 0 })
                if not ok(o) then return end
                o.checkpointID = c.id
                unsaved(o)
                pcall(function() if not ok(o.Controller) then o:SpawnDefaultController() end end)
                port.made[#port.made + 1] = { a = o, addr = addressOf(o), path = PORT.officer }
                c.wall, c.man = w, o
                posts = posts + 1
            end)
        end
    end
    -- the city file's actors (searchable bins): nothing of them goes into a save
    local made = 0
    local cf = read()
    for _, x in ipairs(cf and cf.actors or {}) do
        pcall(function()
            local cls = obj(x.cls)
            if not cls then return end
            local a = world:SpawnActor(cls, { X = x.x, Y = x.y, Z = x.z }, { Pitch = 0, Yaw = x.yaw, Roll = 0 })
            if not ok(a) then return end
            a:K2_SetActorLocationAndRotation({ X = x.x, Y = x.y, Z = x.z }, { Pitch = 0, Yaw = x.yaw, Roll = 0 }, false, {}, true)
            unsaved(a)
            local c = nil
            pcall(function() c = a[x.part] end)
            if c and ok(c) then
                if x.mat then
                    local m = obj(x.mat)
                    if m then pcall(function() c:SetMaterial(0, m) end) end
                end
                if x.size > 0 then pcall(function() c:SetRelativeScale3D({ X = x.size, Y = x.size, Z = x.size }) end) end
            end
            port.made[#port.made + 1] = { a = a, addr = addressOf(a), path = x.cls }
            made = made + 1
        end)
    end
    local t0 = os.clock()
    local ln, lg = PORT.levelLand(true)
    port.landLook, port.landFrom = os.clock() + 2, nil
    port.checkAt = os.clock() + 4
    log("the ways in: %d of the map's pieces changed, %d checkpoints, %d actors of the city file; the bank: %d ground pieces, %d grass out (%.0f ms)",
        n, posts, made, ln, lg, (os.clock() - t0) * 1000)
end

-- a checkpoint looks at the game's state a moment after it appears; one that has not opened by itself is opened
local function portStep()
    if port.on and port.landLook and os.clock() >= port.landLook then
        -- (every 2 s while a map that was loaded again may still be coming in, then seldom: the look asks the
        -- engine for a piece by its name, which stalls a frame)
        port.landFrom = port.landFrom or os.clock()
        port.landLook = os.clock() + (os.clock() - port.landFrom < 120 and 2 or 20)
        local c = levelActor(PORT.land[1])
        local back = false
        if c then pcall(function() back = c:IsVisible() end) end
        if not back then
            -- (the grass comes back a while after the ground does)
            local gp, g = PORT.grassParts()[1], PORT.grass
            local part = gp and levelActor("InstancedFoliageActor_0." .. gp.name)
            if part then
                pcall(function()
                    local t = {}
                    part:GetInstanceTransform(gp.ids[1], t, true)
                    local at = t.Translation
                    back = t.Scale3D.X ~= 0 and at.X > g.box[1] and at.X < g.box[2] and at.Y > g.box[3] and at.Y < g.box[4]
                end)
            end
        end
        if back then
            -- (theCity was loaded again: its pieces are new ones, shown)
            for _, name in ipairs(PORT.hide) do
                local a = levelActor(name)
                if a then pcall(function() a:SetActorHiddenInGame(true) a:SetActorEnableCollision(false) end) end
            end
            for _, name in ipairs(PORT.open) do
                local a = openActor(name)
                if a then pcall(function() a:SetActorEnableCollision(false) end) end
            end
            PORT.grass.kept = nil
            local ln, lg = PORT.levelLand(true)
            log("the bank: the map's ground came back; %d ground pieces, %d grass out again", ln, lg)
        end
    end
    if not port.on or not port.checkAt or os.clock() < port.checkAt then return end
    port.checkAt = nil
    local p = player()
    local walls = p and living(p, PORT.wall, 0) or {}
    for _, c in ipairs(PORT.posts) do
        pcall(function()
            if c.wall and c.wallAt and walls[c.wallAt] and c.wall.checkPointActive ~= true then
                c.wall:openCheckpoint()
                log("checkpoint %d: opened", c.id)
            end
        end)
        log("checkpoint %d: wall %s", c.id, tostring(c.wallAt ~= nil and walls[c.wallAt] == true))
    end
end

OFF.port = function()
    if not port.on then return end
    port.on = false
    local p = player()
    for _, m in ipairs(port.made) do
        if p and m.addr and living(p, m.path, 0)[m.addr] then pcall(function() m.a:K2_DestroyActor() end) end
    end
    port.made = {}
    for _, c in ipairs(PORT.posts) do c.wall, c.man = nil, nil end
    for _, name in ipairs(PORT.hide) do
        local a = levelActor(name)
        if a then pcall(function() a:SetActorHiddenInGame(false) a:SetActorEnableCollision(true) end) end
    end
    PORT.levelLand(false)
    port.landLook, port.landFrom = nil, nil
    for _, name in ipairs(PORT.open) do
        local a = openActor(name)
        if a then pcall(function() a:SetActorEnableCollision(true) end) end
    end
    local g = levelActor(PORT.gate.name)
    if g and port.gateAt then pcall(function() g:K2_SetActorLocation(port.gateAt, false, {}, true) end) end
    port.gateAt = nil
    log("the ways in: put back")
end

---------------------------------------------------------------- what lies about

-- city.loot (written with city.kw) names places on the floors where something may lie. As in the game's own
-- streets a place holds something 45 times in 100: a spray can, a box of bobby pins, a water bottle, a little bag
-- of a drug, now and then a backpack. A place is looked at again 10 to 30 minutes after it was found empty or
-- emptied. The things exist near the player only, and every player of a co-op game has their own. None is in a
-- save: they are taken out of the world the moment before the game writes one and put back right after.
local LOOT = {
    chance = 0.45, again = { 600, 1800 }, near = 2600, far = 4200, fresh = 1200,
    kinds = { { "spray", 0.40 }, { "pins", 0.25 }, { "water", 0.30 }, { "drug", 0.15 }, { "pack", 0.05 } },
    class = { spray = "/Game/TerritorySpraying/sprayPaintBP.sprayPaintBP_C", pins = "/Game/Interactive/pickupItems/bobbyPinBoxPickupBP.bobbyPinBoxPickupBP_C",
              water = "/Game/Drugs/DrugProduction/WeedClasses/waterBottleBP.waterBottleBP_C", drug = "/Game/Interactive/pickupItems/drugPickupItem.drugPickupItem_C",
              pack = "/Game/Interactive/Backpacks/backpackMediumBP.backpackMediumBP_C" },
    -- (a drug and the form the game keeps it in: 0 powder, 1 crystals, 2 pills, 3 dried plant)
    drugs = { { "DRUG-MARIHUANA", 3 }, { "DRUG-MARIHUANA", 3 }, { "DRUG-MARIHUANA", 3 }, { "DRUG-AMPHETAMINE", 0 }, { "DRUG-AMPHETAMINE", 0 }, { "DRUG-AMPHETAMINE", 0 },
              { "DRUG-ECSTASY", 2 }, { "DRUG-ECSTASY", 2 }, { "DRUG-METH", 1 }, { "DRUG-COCAINE", 0 }, { "DRUG-HEROIN", 0 } },
    mix = '(MixContents_4_087C32B1445FBB5223EDA2A1A88D5B16=("%s"),MixProportions_7_B6CEC0E14F7E77A2F3CFCEB78B49F4C0=(1.000000),SubstanceForm_10_C925520C4AB9EFE7114FA789E8C6ED6A=%d,Humidity_13_89BE6EF14389F8190C5A7FA273040A2B=0.000000,SubstanceName_16_B4DFC395423C963522E86AA3E95B2CFB="")',
}
local loot = { live = {}, at = 0, made = 0, taken = 0 }

-- Whatever lies about inside the walls holds nobody up, whoever put it there: a thing found here, one a player set
-- down, one that came with the save. Every other second the things within 40 m of the player are told to let
-- people through (they are still looked at and taken); each is told again after 20 s, its memory may be another's
-- by then.
LOOT.base, LOOT.soft, LOOT.softAt = "/Game/Interactive/pickupItemBase.pickupItemBase_C", {}, 0
-- (the parts of an actor: the engine's name for the list differs between the game's two builds)
function LOOT.parts(a, class)
    local list = nil
    if not pcall(function() list = a:GetComponentsByClass(class) end) or type(list) ~= "table" then
        pcall(function() list = a:K2_GetComponentsByClass(class) end)
    end
    local out = {}
    if type(list) == "table" then
        for _, c in ipairs(list) do
            if type(c) == "userdata" and c.IsValid == nil and c.get then c = c:get() end
            out[#out + 1] = c
        end
    end
    return out
end
function LOOT.soften(p, now)
    if now - LOOT.softAt < 2 then return end
    LOOT.softAt = now
    local at = p:K2_GetActorLocation()
    if not inBox(at, 500) then return end
    LOOT.prim = ok(LOOT.prim) and LOOT.prim or StaticFindObject("/Script/Engine.PrimitiveComponent")
    if not ok(LOOT.prim) then return end
    living(p, LOOT.base, 0.05, true)
    local seen = {}
    -- (each is looked at again after a while: one far off after 4 s, one that lets people through after 20 s)
    for _, e in ipairs(census[LOOT.base].list) do
        local addr, x = e[1], e[2]
        local due = LOOT.soft[addr]
        if due and now < due then
            seen[addr] = due
        else
            seen[addr] = now + 4
            pcall(function()
                local l = x:K2_GetActorLocation()
                if (l.X - at.X) ^ 2 + (l.Y - at.Y) ^ 2 > 4000 ^ 2 or math.abs(l.Z - at.Z) > 1200 then return end
                for _, c in ipairs(LOOT.parts(x, LOOT.prim)) do
                    pcall(function() c:SetCollisionResponseToChannel(2, 0) end)       -- (pawns: ignore)
                end
                seen[addr] = now + 20
                LOOT.softened = (LOOT.softened or 0) + 1
            end)
        end
    end
    LOOT.soft = seen
end

local function readLoot()
    local grid, n = {}, 0
    local f = io.open(DIR .. "/city.loot", "r")
    if f then
        for l in f:lines() do
            if l:sub(1, 1) == "L" then
                local v = numbers(l:sub(3))
                if #v >= 3 then
                    local k = (math.floor(v[1] / 1600) + 500) * 1000 + math.floor(v[2] / 1600) + 500
                    grid[k] = grid[k] or {}
                    table.insert(grid[k], { x = v[1], y = v[2], z = v[3] })
                    n = n + 1
                end
            end
        end
        f:close()
    end
    log("city.loot: %d places where something may lie", n)
    return grid
end

local function lootRoll()
    local sum = 0
    for _, k in ipairs(LOOT.kinds) do sum = sum + k[2] end
    local u, kind = math.random() * sum, LOOT.kinds[1][1]
    for _, k in ipairs(LOOT.kinds) do
        if u < k[2] then kind = k[1] break end
        u = u - k[2]
    end
    local it = { kind = kind, yaw = math.random(0, 359) }
    if kind == "spray" then it.n = math.random(1, 3)
    elseif kind == "pins" then it.n = math.random(3, 5)
    elseif kind == "water" then it.n = math.random(0, 4)
    elseif kind == "drug" then
        it.drug = LOOT.drugs[math.random(#LOOT.drugs)]
        it.n = math.random(1, 3)
    end
    return it
end

local function lootMake(p, sp)
    local it = sp.item
    local class = obj(LOOT.class[it.kind])
    if not class then return nil end
    local t = { Translation = { X = sp.x, Y = sp.y, Z = sp.z + (it.kind == "pack" and 60 or 4) }, Rotation = quat(0, it.yaw, 0), Scale3D = { X = 1, Y = 1, Z = 1 } }
    local a = statics:BeginDeferredActorSpawnFromClass(p, class, t, 1, nil)
    if not ok(a) then return nil end
    if it.kind == "drug" then
        a.SubstanceID = FName(it.drug[1])
        a.baseGramsPerItem = it.n
        importText(a, "SubstanceMixProp", string.format(LOOT.mix, it.drug[1], it.drug[2]))
    end
    statics:FinishSpawningActor(a, t)
    if it.kind == "drug" then
        pcall(function() a:configPackage() end)
    elseif it.kind ~= "pack" then
        pcall(function() a:setupItem(a.data, it.n, FText(""), FText(""), false, false, false) end)
    end
    -- nobody is held up by a thing that lies about: people walk through it (it is still looked at and taken)
    pcall(function()
        local prim = StaticFindObject("/Script/Engine.PrimitiveComponent")
        for _, c in ipairs(LOOT.parts(a, prim)) do
            pcall(function() c:SetCollisionResponseToChannel(2, 0) end)       -- (pawns: ignore)
        end
    end)
    loot.made = loot.made + 1
    sp.addr, sp.kind = addressOf(a), it.kind
    return a
end

-- -> a function that says whether a thing put down is still in the world (the player has not taken it)
local function lootThere(p)
    local sets = {}
    return function(sp)
        local path = sp.kind and LOOT.class[sp.kind]
        if not path or not sp.addr or not ok(p) then return false end
        sets.all = sets.all or living(p, LOOT.base, 0.05, true)
        return sets.all[sp.addr] == true
    end
end
local function lootKill(sp, has)
    if sp.actor and has(sp) then pcall(function() sp.actor:K2_DestroyActor() end) end
    sp.actor, sp.addr = nil, nil
end

OFF.loot = function()
    local has = lootThere(player())
    for _, sp in ipairs(loot.live) do lootKill(sp, has) end
    loot = { live = {}, at = 0, made = loot.made, taken = loot.taken, hooked = loot.hooked }
end

-- before a save is written: what lies about goes (each place remembers what it held and gets it back)
local function lootHide()
    local has = lootThere(player())
    for _, sp in ipairs(loot.live) do
        if not has(sp) then sp.item = nil end
        lootKill(sp, has)
    end
    loot.live = {}
    loot.at = 0
end

local function lootStep(p)
    local now = os.clock()
    if now - loot.at < 1 then return end
    loot.at = now
    pcall(LOOT.soften, p, now)
    loot.grid = loot.grid or readLoot()
    if not loot.hooked then
        loot.hooked = true
        pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_SaveToFile", function() pcall(lootHide) end, function() end)
    end
    local at = p:K2_GetActorLocation()
    local feet = at.Z - 90
    -- what is in the world: taken by the player, or left behind
    local has = lootThere(p)
    for i = #loot.live, 1, -1 do
        local sp = loot.live[i]
        local gone = false
        if not has(sp) then
            sp.actor, sp.addr, sp.item, sp.again = nil, nil, nil, now + math.random(LOOT.again[1], LOOT.again[2])
            loot.taken = loot.taken + 1
            gone = true
        elseif (sp.x - at.X) ^ 2 + (sp.y - at.Y) ^ 2 > LOOT.far ^ 2 or math.abs(sp.z - feet) > 800 then
            lootKill(sp, has)
            gone = true
        end
        if gone then table.remove(loot.live, i) end
    end
    local bx, by = math.floor(at.X / 1600) + 500, math.floor(at.Y / 1600) + 500
    for x = bx - 2, bx + 2 do
        for y = by - 2, by + 2 do
            local list = loot.grid[x * 1000 + y]
            if list then
                for k = 1, #list do
                    local sp = list[k]
                    local d2 = (sp.x - at.X) ^ 2 + (sp.y - at.Y) ^ 2
                    if not sp.actor and d2 < LOOT.near ^ 2 and math.abs(sp.z - feet) < 450 and not clearAt(sp.x, sp.y, sp.z + 20) then
                        -- (nothing appears in a place the player stands at)
                        if not sp.item and now >= (sp.again or 0) and d2 > LOOT.fresh ^ 2 then
                            sp.again = now + math.random(LOOT.again[1], LOOT.again[2])
                            if math.random() < LOOT.chance then sp.item = lootRoll() end
                        end
                        if sp.item then
                            local good, a = pcall(lootMake, p, sp)
                            if good and ok(a) then
                                sp.actor = a
                                loot.live[#loot.live + 1] = sp
                            else
                                sp.item = nil
                                if not loot.failed then loot.failed = true log("something to find could not be put down: %s", tostring(a)) end
                            end
                        end
                    end
                end
            end
        end
    end
end

-- focus.txt of this folder (x y z and the time, written again every second by whoever shows a room from afar):
-- while it is fresh the city is built round that point instead of round the player.
local focus = { at = 0 }
local function focusPoint(now)
    if now - focus.at > 0.5 then
        focus.at, focus.pt = now, nil
        local f = io.open(DIR .. "/focus.txt", "r")
        if f then
            local x, y, z, t = (f:read("*l") or ""):match("^(%-?[%d%.]+)%s+(%-?[%d%.]+)%s+(%-?[%d%.]+)%s+(%d+)")
            f:close()
            if x and math.abs(os.time() - tonumber(t)) < 5 then focus.pt = { X = tonumber(x), Y = tonumber(y), Z = tonumber(z) } end
        end
    end
    return focus.pt
end

-- Another world (a save loaded, back from the menu): everything made here went with the old one. Nothing of it
-- is touched any more, it is only forgotten.
local seen = { loads = 0 }
local mapLoads = 0
pcall(function() RegisterLoadMapPreHook(function() mapLoads = mapLoads + 1 end) end)
local forget

-- what each part of a step takes (the word "cost" writes it to the log and starts the count again)
local cost = { t = {}, n = 0 }
local function took(name, c0)
    local now = os.clock()
    cost.t[name] = (cost.t[name] or 0) + (now - c0)
    return now
end

-- After a load the player stands where the save put them, and in the city that is often a floor the city has
-- not built yet: they would fall through to the bottom of the map. In a new world, inside the city, the player is
-- held where they are (a move of the game's own, the save putting them in place, is followed) until there is
-- something under their feet, or CATCH_MOST seconds at most.
seen.catch = { most = 60, on = nil }
function seen.catch.step(p)
    local catch = seen.catch
    local c = catch.on
    if not c then return end
    local cm = p.CharacterMovement
    local at = p:K2_GetActorLocation()
    local now = os.clock()
    if not c.anchor then
        if not inBox(at, 300) then catch.on = nil return end
        c.anchor, c.t0 = { X = at.X, Y = at.Y, Z = at.Z }, now
        pcall(function() cm:SetMovementMode(0, 0) end)
        log("held after the load at %.0f %.0f %.0f until there is a floor", at.X, at.Y, at.Z)
    end
    local a = c.anchor
    local dx, dy = at.X - a.X, at.Y - a.Y
    if dx * dx + dy * dy > 300 * 300 or at.Z > a.Z + 100 then
        c.anchor = { X = at.X, Y = at.Y, Z = at.Z }
        a = c.anchor
        -- (put somewhere else by the save: what is round that place comes first now)
        if st then st.looked, st.nearDone = 0, false end
        if not inBox(at, 300) then
            pcall(function() cm:SetMovementMode(1, 0) end)
            catch.on = nil
            log("let go: put outside the city")
            return
        end
    elseif at.Z < a.Z - 20 then
        pcall(function() p:K2_SetActorLocation(a, false, {}, true) end)
    end
    pcall(function() if cm.MovementMode ~= 0 then cm:SetMovementMode(0, 0) end end)
    local hit, floor = {}, false
    pcall(function()
        floor = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):LineTraceSingle(p, { X = a.X, Y = a.Y, Z = a.Z }, { X = a.X, Y = a.Y, Z = a.Z - 250 }, 0, false, {}, 0, hit, true, {}, {}, 0)
    end)
    if (floor and st and st.nearDone and now - c.t0 > 0.5) or now - c.t0 > catch.most then
        pcall(function() cm:SetMovementMode(1, 0) end)
        catch.on = nil
        log("let go after %.1f s (%s)", now - c.t0, floor and "a floor under the feet" or "waited long enough")
    end
end

-- Which group is to be built next round a place, and how near it counts (less is nearer; seen.HOME and less: what
-- the player stands in and right beside). What has been left behind is taken out on the way.
seen.HOME = 2000
seen.STREET = 26000             -- how far the things of the street's lanes are in the world: from end to end
-- The lanes' walls and things, once built, stay in the world as long as the player is in the city, and are only hidden
-- where they cannot be seen. All lanes run straight north or west, so from the street only those far walls and things
-- are seen that are in line with the player; they are shown well before the player can look into their lane. A few places are changed at a time; -> whether this one was.
function seen.show(g, live, d, dx, dy, down, above)
    local hide
    local side = math.min(math.abs(dx), math.abs(dy))
    if g.lane then
        hide = d > (live.hid and g.far or g.far + 800) and (not down or side > (live.hid and 2400 or 2900))
    else
        hide = not above or (d > (live.hid and 3800 or 4200) and side > (live.hid and 1700 or 2200))
    end
    if (live.hid or false) == hide then return false end
    live.hid = hide
    for _, c in pairs(live.carriers) do if ok(c.actor) then pcall(function() c.actor:SetActorHiddenInGame(hide) end) end end
    for _, a in ipairs(live.actors) do if ok(a) then pcall(function() a:SetActorHiddenInGame(hide) end) end end
    return true
end
function seen.pick(s, at, t0)
    local best, bestD = nil, 1e18
    local stop = false
    st.stamp = st.stamp + 1
    local stamp = st.stamp
    -- one group: taken out when the player has left it behind, a candidate for building when it is near and
    -- not all in. Nobody should stand in a lane without walls while chairs are made for a room they cannot see.
    -- (down in the street, or so little above it that they may be back in a moment)
    local down = st.shellDone and at.Z < 400 and inBox(at, 2500)
    local within = inBox(at, 6000)
    local above = at.Z < 1300 and within
    local function look(g)
        if stop or g.stamp == stamp then return end
        g.stamp = stamp
        local live = st.live[g.id]
        local dx, dy, dz = g.cx - at.X, g.cy - at.Y, math.abs(g.cz - at.Z)
        local d = math.sqrt(dx * dx + dy * dy)
        local w = d + dz
        local zfar = g.zfar
        if g.rank == 1 then w = 900 + math.max(0, d - 2300) elseif g.rank == 3 then w = w + 300 elseif g.rank == 4 then w = w + 400 end
        -- the floors and walls right over and under the player: in the world a level earlier than the rest and
        -- before what is beside them, so that who comes up a flight has a ceiling there
        if g.rank == 2 and d < (live.on and 2100 or 1700) then
            zfar = zfar + 300
            w = d + dz * 0.3
        end
        local far, leave, zleave = g.far, g.far + 800, zfar + 100
        if g.street or g.lane then
            if down then far = math.max(far, seen.STREET)
            elseif within and st.shellDone and (d > far or dz > zfar) then
                -- (somebody upstairs: the street is made ready for them when there is nothing else to do)
                far, zfar, w = seen.STREET, 1e9, 1e6 + (g.lane and 0 or 1e5) + d
            end
            if within then leave, zleave = math.max(leave, seen.STREET + 4000), 1e9 end
        end
        if down then
            -- (what is seen from the street: the walls near the player, all the other walls and the garden of the
            -- yard, the things down the player's own lane, the rooms, and last the things of the other lanes)
            local aside = math.min(math.abs(dx), math.abs(dy)) > 2000
            if g.lane then w = 900 + math.max(0, d - 2300) * 0.12 + (aside and d > 5000 and 1500 or 0)
            elseif g.far == 10000 then w = 900 + math.max(0, d - 2300) * 0.12
            elseif g.street and d > 3000 then w = (aside and 3400 or 1500) + d * 0.04 end
        end
        if live.on then
            if d > leave or dz > zleave then
                unload(live)
                st.on[g.id] = nil
                st.lampsDirty = true
                st.busy = true
                if os.clock() - t0 > BUDGET then stop = true end
            elseif live.at <= #g.lines and w < bestD and d < far + 800 then
                best, bestD = g, w
            elseif (g.street or g.lane) and live.at > #g.lines then
                if os.clock() - t0 > 0.002 then st.busy = true
                elseif seen.show(g, live, d, dx, dy, down, above) then st.busy = true end
            end
        elseif d < far and dz < zfar and w < bestD then
            best, bestD = g, w
        end
    end
    for _, g in ipairs(s.wide) do look(g) end
    local bx, by, bz = math.floor(at.X / 1600) + 500, math.floor(at.Y / 1600) + 500, math.floor(at.Z / 300) + 500
    for x = bx - 3, bx + 3 do
        for y = by - 3, by + 3 do
            for z = bz - 3, bz + 3 do
                local list = s.near[x * 1000000 + y * 1000 + z]
                if list then for k = 1, #list do look(list[k]) end end
            end
        end
    end
    -- what is in the world and now far from the player was not among those: it goes
    for _, g in pairs(st.on) do look(g) end
    return best, bestD
end

-- The outside of the city in the order it is built: the squares of 32 m nearest to the player first. Within a
-- square the file's order stays (of two graffiti on one wall the later lies on top).
function seen.nearFirst(g, at)
    local squares, order = {}, {}
    -- (and how many there are of every kind, by the name kindOf gives it)
    local count = {}
    for _, l in ipairs(g.lines) do
        local mesh, x, y, rest = l:match("^(%S+)%s+(%S+)%s+(%S+)%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s*(.*)$")
        if mesh and tonumber(mesh) then
            local wall, mats = rest:match("^(%S*)%s*(.-)%s*$")
            local key = mesh .. (wall == "1" and "w" or "") .. (mats ~= "" and "," .. mats:gsub("%s+", ",") or "")
            count[key] = (count[key] or 0) + 1
        else
            x, y = l:match("^%S+%s+(%S+)%s+(%S+)")
        end
        local cx, cy = math.floor((tonumber(x) or 0) / 3200), math.floor((tonumber(y) or 0) / 3200)
        local k = cx * 10000 + cy
        local q = squares[k]
        if not q then
            local dx, dy = (cx + 0.5) * 3200 - at.X, (cy + 0.5) * 3200 - at.Y
            q = { d = dx * dx + dy * dy, k = k }
            squares[k] = q
            order[#order + 1] = q
        end
        q[#q + 1] = l
    end
    table.sort(order, function(a, b) if a.d ~= b.d then return a.d < b.d end return a.k < b.k end)
    local lines = {}
    for _, q in ipairs(order) do for i = 1, #q do lines[#lines + 1] = q[i] end end
    g.lines, g.count = lines, count
end

local function step()
    cost.n = cost.n + 1
    local c00 = os.clock()
    local p = player()
    -- (far from the city: the loop steps ten times a second instead of every frame, see below)
    cost.far = false
    if p then pcall(function() cost.far = not inBox(p:K2_GetActorLocation(), 6000) end) end
    -- a room is being shown from afar: the city is built round it, and nothing else of it runs meanwhile
    local showing = false
    if not p then
        if not wanted or not focusPoint(os.clock()) then return end
        p = player(true)
        if not p then return end
        showing = true
    end
    if not showing then
        local world = addressOf(p:GetWorld())
        local rt = nil
        pcall(function() rt = statics:GetRealTimeSeconds(p) end)
        if seen.world == nil and world then seen.catch.on = {} end
        local why = (seen.world ~= nil and world ~= seen.world and "world") or (seen.loads ~= mapLoads and "map")
            or (rt ~= nil and seen.rt ~= nil and rt < seen.rt - 0.5 and "clock") or (st ~= nil and st.sentinel ~= nil and not ok(st.sentinel) and "mark")
        seen.world, seen.rt, seen.loads = world, rt, mapLoads
        if why then
            log("another world (%s)", why)
            forget()
            seen.catch.on = {}
        end
    end
    c00 = took("world", c00)
    if not showing then
        if #folk.list + folk.nStaff > 0 then folk.set = living(p, CHARACTER, 0) end
        local slid, why = pcall(slideStep, p)
        if not slid and not slide.failed then slide.failed = true log("leaning past people does not work here: %s", tostring(why)) end
        if st and file then
            local tipped, terr = pcall(slipStep, p)
            if not tipped and not slip.failed then slip.failed = true log("tip: %s", tostring(terr)) end
        end
    end
    if not wanted then
        folkStep(p, false)
        if st then drop() end
        guardStep(p, false)
        return
    end
    c00 = took("people set, slide, tip", c00)
    if not st then start() end
    local s = file
    if not st or not s then wanted = false return end
    if seen.catch.on and not showing then
        local held, why = pcall(seen.catch.step, p)
        if not held then seen.catch.on = nil log("holding after the load: %s", tostring(why)) pcall(function() p.CharacterMovement:SetMovementMode(1, 0) end) end
    end
    local t0 = os.clock()
    local world = p:GetWorld()
    curWorld = world
    SMA = SMA or StaticFindObject("/Script/Engine.StaticMeshActor")
    PL = PL or StaticFindObject("/Script/Engine.PointLight")
    local carrierClass = obj(CARRIER)
    -- While the outside is still being built, what the player stands in comes before it: after a load inside the
    -- city the room they woke up in is there within moments, and the rest of the city follows round it.
    local shell = s.groups[0]
    local building = shell ~= nil and not st.shellDone
    local at, best, bestD, near = nil, nil, 1e18, false
    if st.busy or t0 - (st.looked or 0) > 0.25 then
        at = focusPoint(t0) or p:K2_GetActorLocation()
        st.looked = t0
        st.busy = false
        st.inside = inBox(at, 300)
        if not building or st.inside then best, bestD = seen.pick(s, at, t0) end
        near = best ~= nil and bestD < seen.HOME
        st.nearDone = not near
    end
    if building then
        if not showing then clearRead(t0) end
        if near then
            st.busy = true
            local till = os.clock() + (seen.catch.on and 0.08 or BUDGET * 2.5)
            repeat
                st.on[best.id] = best
                build(world, s, best, st.live[best.id], carrierClass, os.clock(), till - os.clock())
                best, bestD = seen.pick(s, at, t0)
                near = best ~= nil and bestD < seen.HOME
            until not near or os.clock() >= till
        else
            if st.nearDone and not st.homeDone then
                st.homeDone = true
                if st.inside and not showing then
                    tell("home")
                    log("what is round the player is in: %d pieces, %.1f s after the start", st.copies, os.clock() - st.t0)
                end
            end
            if st.live[0].at == 1 then seen.nearFirst(shell, at or focusPoint(t0) or p:K2_GetActorLocation()) end
            if build(world, s, shell, st.live[0], carrierClass, os.clock(), BUDGET * 3) then
                st.shellDone = true
                tell("in")
                if not port.on then portOn(world) end
                log("the outside is in: %d pieces in %d carriers, %.2f s of work, %.1f s in all", st.copies, st.carriers, st.work + (os.clock() - t0), os.clock() - st.t0)
            end
        end
        if st.homeDone and t0 - (st.lampsAt or 0) > 1.0 then
            st.lampsDirty = false
            st.lampsAt = t0
            lamps(world, at or focusPoint(t0) or p:K2_GetActorLocation())
        end
    elseif at then
        if best then
            st.busy = true
            st.on[best.id] = best
            -- the ground under the player's feet and the walls beside them get more of the frame
            build(world, s, best, st.live[best.id], carrierClass, os.clock(), bestD < 1300 and BUDGET * 2.5 or bestD >= 1e6 and BUDGET * 0.5 or BUDGET)
        elseif not st.settled then
            st.settled = true
            log("around the player: %d pieces in %d carriers, %.2f s of work", st.copies, st.carriers, st.work)
        end
        if best then st.settled = false end
        if (st.lampsDirty and not best) or t0 - (st.lampsAt or 0) > 1.0 then
            st.lampsDirty = false
            st.lampsAt = t0
            lamps(world, at)
        end
    end
    st.work = st.work + (os.clock() - t0)
    c00 = took("building", c00)
    OFF.leave(st, 0.0015)
    flicker(t0)
    if showing then return end
    guardStep(p, true)
    c00 = took("flicker, police", c00)
    local c0 = os.clock()
    folkStep(p, true)
    folk.cost, folk.frames = (folk.cost or 0) + (os.clock() - c0), (folk.frames or 0) + 1
    c0 = os.clock()
    local good, e = pcall(doorStep, p, world, s)
    if not good and not doors.failed then doors.failed = true log("doors do not work here: %s", tostring(e)) end
    doors.cost, doors.frames = (doors.cost or 0) + (os.clock() - c0), (doors.frames or 0) + 1
    c00 = took("people, doors", c00)
    good, e = pcall(musicStep, p)
    if not good and not music.broken then music.broken = true log("music failed: %s", tostring(e)) end
    c00 = took("music", c00)
    good, e = pcall(portStep)
    if not good and not port.broken then port.broken = true log("the ways in failed: %s", tostring(e)) end
    c00 = took("ways in", c00)
    if st.shellDone then
        good, e = pcall(lootStep, p)
        if not good and not loot.broken then loot.broken = true log("things to find failed: %s", tostring(e)) end
        c00 = took("loot", c00)
        good, e = pcall(tags.step, world)
        if not good and not tags.broken then tags.broken = true log("graffiti of city.tags failed: %s", tostring(e)) end
        took("graffiti", c00)
    else
        took("loot", c00)
    end
end

forget = function()
    OBJ_AT[0] = nil
    local had = st ~= nil
    st = nil
    for k in pairs(cache) do cache[k] = nil end
    for k in pairs(census) do census[k] = nil end
    holder = nil
    folk.list, folk.staff, folk.nStaff, folk.set, folk.at = {}, {}, 0, {}, nil
    guard.pm, guard.class, guard.on = nil, nil, false
    slip.q, slip.qAt = nil, nil
    slide.on = false
    tell("out")
    for _, d in ipairs(doors.live) do d.actor, d.ang, d.hold = nil, d.rest, nil end
    doors = { live = {}, lookAt = 0, made = doors.made, swings = doors.swings }
    if file then for _, k in ipairs(file.dkinds) do k.mesh, k.kept = nil, nil end end
    music = { at = 0 }
    port = { on = false, made = {} }
    for _, c in ipairs(PORT.posts) do c.wall, c.man, c.wallAt = nil, nil, nil end
    for _, sp in ipairs(loot.live) do sp.actor, sp.addr = nil, nil end
    tags.live, tags.text, tags.at = {}, nil, 0
    loot = { live = {}, at = 0, made = loot.made, taken = loot.taken, hooked = loot.hooked, grid = loot.grid }
    if had then log("new world: building again") end
end

local function remember()
    if wanted then os.remove(DIR .. "/out.txt") else
        local f = io.open(DIR .. "/out.txt", "w")
        if f then f:write("the city stays out of the world until Ctrl+Shift+" .. tostring(KEYS.Toggle) .. " puts it in again\n") f:close() end
    end
end

local function toGate()
    local p = player()
    if not p then return end
    wanted = true
    remember()
    local s = read()
    local g = s and s.gate
    if not g then log("the file names no place to stand") return end
    p:K2_SetActorLocation({ X = g.X, Y = g.Y, Z = g.Z }, false, {}, true)
    pcall(function() p:GetController():SetControlRotation({ Pitch = 0, Yaw = g.Yaw, Roll = 0 }) end)
    log("in front of the city")
end

local function toggle()
    wanted = not wanted
    remember()
    log(wanted and "putting the city in" or "taking the city out")
end

---------------------------------------------------------------- keys, console, loop

local function safely(what, fn, ...)
    local good, e = xpcall(fn, debug.traceback, ...)
    if not good then log("%s failed: %s", what, tostring(e)) end
end

local function bind(name, fn)
    local key = Key[KEYS[name]]
    if not key then log("unknown key '%s'", tostring(KEYS[name])) return end
    RegisterKeyBind(key, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
        ExecuteInGameThread(function() safely(name, fn) end)
    end)
end
bind("Toggle", toggle)
bind("Gate", toGate)
RegisterKeyBind(Key.F, function()
    ExecuteInGameThread(function() safely("shutting a door", shutNearest) end)
end)

local function command(word)
    word = (word or ""):lower()
    if word == "gate" then toGate()
    elseif word == "street" then
        -- (for tests) how much of the street's lanes is in the world, and how much of that is hidden
        local all, full, hid, part, line, lineIn = 0, 0, 0, 0, 0, 0
        local p = player()
        local at = p and p:K2_GetActorLocation() or { X = 0, Y = 0 }
        for _, g in ipairs(file and st and file.wide or {}) do
            if g.street then
                local live = st.live[g.id]
                all = all + 1
                local good = live.on and live.at > #g.lines
                if good then full = full + 1 elseif live.on then part = part + 1 end
                if math.min(math.abs(g.cx - at.X), math.abs(g.cy - at.Y)) < 2000 then
                    line = line + 1
                    if good and not live.hid then lineIn = lineIn + 1 end
                end
                if live.hid then hid = hid + 1 end
            end
        end
        local walls, wallsIn, wallsHid, wl, wlIn = 0, 0, 0, 0, 0
        for _, g in ipairs(file and st and file.wide or {}) do
            local live = st.live[g.id]
            if g.lane then
                walls = walls + 1
                if live.on and live.at > #g.lines then wallsIn = wallsIn + 1 end
                if live.hid then wallsHid = wallsHid + 1 end
                if math.min(math.abs(g.cx - at.X), math.abs(g.cy - at.Y)) < 2000 then
                    wl = wl + 1
                    if live.on and live.at > #g.lines and not live.hid then wlIn = wlIn + 1 end
                end
            end
        end
        log("street: walls %d of %d in, %d hidden; in line %d of %d shown", wallsIn, walls, wallsHid, wlIn, wl)
        log("street: %d of %d places are in (%d being built), %d of them hidden; in the player's lanes %d of %d shown", full, all, part, hid, lineIn, line)
    elseif word:match("^street%d+$") then
        -- (for tests) how far the things of the street's lanes reach, and its doors at most 45 m: "street260"
        local m = tonumber(word:match("%d+"))
        seen.STREET, OFF.STREET_DOOR = m * 100, math.min(m * 100, 4500)
        if m <= 30 then OFF.STREET_DOOR = DOOR_NEAR end
        log("the street's things reach %d m", m)
    elseif word == "off" then wanted = false remember()
    elseif word == "on" then wanted = true remember()
    elseif word == "held" then
        -- (for tests) the city in again and the player held as after a load
        wanted = true remember()
        seen.catch.on = {}
    elseif word == "who" then
        -- (for tests) everybody who sits, lies or squats now: how, where, which way they look
        for _, w in ipairs(folk.list) do
            if w.seated and there(w) then
                local l, r = w.npc:K2_GetActorLocation(), w.npc:K2_GetActorRotation()
                log("who: lives %s %.0f %.0f %.0f %.0f %s %s", w.pose or "?", l.X, l.Y, l.Z, r.Yaw, w.target and w.target.kind or "-", w.target and w.target.item or "-")
            end
        end
        for _, x in pairs(folk.staff) do
            if x.name and there(x) then
                local l, r = x.npc:K2_GetActorLocation(), x.npc:K2_GetActorRotation()
                log("who: room %s %.0f %.0f %.0f %.0f %s %s", x.name, l.X, l.Y, l.Z, r.Yaw, x.place.kind, x.place.item)
            end
        end
        log("who: done")
    elseif word == "loot" then
        -- (for tests) what lies near the player now
        local kinds = {}
        for _, sp in ipairs(loot.live) do kinds[sp.kind or "?"] = (kinds[sp.kind or "?"] or 0) + 1 end
        local ks = {}
        for k, v in pairs(kinds) do ks[#ks + 1] = k .. ":" .. v end
        table.sort(ks)
        log("loot now: %d things near the player (%s), %d put down so far, %d taken or gone", #loot.live, table.concat(ks, " "), loot.made, loot.taken)
        for i, sp in ipairs(loot.live) do
            if i <= 12 then log("loot: %s %s at %.0f %.0f %.0f", tostring(sp.kind), tostring(sp.item and sp.item.n or ""), sp.x, sp.y, sp.z) end
        end
    elseif word == "shut" then shutNearest()
    elseif word == "redraw" then
        -- everything of the city out of the world; the next frame starts it again from its files
        if st then drop() log("redraw: the city is built again") end
    elseif word == "slide" then
        local p = player()
        if p then slideTest(p) end
    elseif word == "cost" then
        local parts = {}
        for name, t in pairs(cost.t) do parts[#parts + 1] = string.format("%s %.2f", name, t / math.max(1, cost.n) * 1000) end
        table.sort(parts)
        log("cost over %d steps, ms a step: %s; file command %.2f", cost.n, table.concat(parts, ", "), (cost.cmd or 0) / math.max(1, cost.n) * 1000)
        cost.t, cost.n, cost.cmd = {}, 0, 0
    elseif word == "quick" then quick = true log("short stays")
    elseif word == "doors" then
        -- (for tests) the leaves that exist now
        local moving, open = 0, 0
        for _, d in ipairs(doors.live) do
            if d.ang ~= d.rest then moving = moving + 1 end
            if d.hold then open = open + 1 end
        end
        log("doors now: %d leaves in the world (%d made so far), %d held open, %d not at rest, %d times one was walked at, %d shut by the player; %.3f ms a frame",
            #doors.live, doors.made, open, moving, doors.swings, doors.shuts or 0, (doors.cost or 0) / math.max(1, doors.frames or 1) * 1000)
        doors.cost, doors.frames = 0, 0
        for _, d in ipairs(doors.live) do
            local pl = player()
            local pa = pl and pl:K2_GetActorLocation()
            if d.hold or d.ang ~= d.rest or (pa and (d.cx - pa.X) ^ 2 + (d.cy - pa.Y) ^ 2 < 300 ^ 2 and math.abs(d.z - pa.Z + 90) < 150) then log("door at %.0f %.0f %.0f: angle %.0f, rest %.0f, side %d", d.cx, d.cy, d.z, d.ang, d.rest, d.dir or 0) end
        end
    elseif word == "people" then
        -- (for tests) where everybody is: how many stay, how many walk, who stands under the open sky, who does
        -- not face the way they walk
        local rooms, levels, sky, askew, walking, asleep = 0, {}, 0, 0, 0, 0
        for _, w in ipairs(folk.list) do
            if w.stay then rooms = rooms + 1 end
            if w.asleep then asleep = asleep + 1 end
            levels[w.n] = (levels[w.n] or 0) + 1
            if w.still and not roofed(tile(w.n, w.r, w.c)) then sky = sky + 1 end
            if not w.still and there(w) and (w.vx or 0) ~= 0 then
                walking = walking + 1
                local off = (math.deg(math.atan(w.vy, w.vx)) - w.npc:K2_GetActorRotation().Yaw + 180) % 360 - 180
                if math.abs(off) > 40 then askew = askew + 1 end
            end
        end
        log("people check: %d staying, %d resting, %d on their way, %d walking now, %d of those not facing their way, %d standing under the open sky",
            rooms, asleep, folk.moving or 0, walking, askew, sky)
        local lv = {}
        for n, k in pairs(levels) do lv[#lv + 1] = n .. ":" .. k end
        table.sort(lv)
        local kinds = {}
        for _, x in pairs(folk.staff) do
            local k = x.place.use .. "/" .. x.place.kind
            kinds[k] = (kinds[k] or 0) + 1
        end
        local ks = {}
        for k, v in pairs(kinds) do ks[#ks + 1] = k .. ":" .. v end
        table.sort(ks)
        log("people now: %d who live here, %d staying in a room, by level %s; at their places %d: %s; %d lost, %d arrivals",
            #folk.list, rooms, table.concat(lv, " "), folk.nStaff, table.concat(ks, " "), folk.lost, folk.visits)
    else toggle() end
end

RegisterConsoleCommandHandler("kowcity", function(_, params)
    ExecuteInGameThread(function() safely("console", command, params[1]) end)
    return true
end)

-- a word in cmd.txt of this folder does the same as the console (for tests without a keyboard)
local lastLook = 0
local function fileCommand()
    local now = os.clock()
    if now - lastLook < 1 then return end
    lastLook = now
    local f = io.open(DIR .. "/cmd.txt", "r")
    if not f then return end
    local word = (f:read("*l") or ""):gsub("%s+", "")
    f:close()
    os.remove(DIR .. "/cmd.txt")
    log("cmd.txt: %s", word)
    command(word)
end

-- The loop is called several times within one frame of the game when the frames are long; a step does
-- nothing new until the world has moved on, so there is one step per STEP_GAP at most (cmd.txt is looked for
-- four times a second). (Kept in a table: the script's main part is at the engine's limit of 200 names.)
-- More than 60 m outside the city's box nothing of it is near enough to need a step every frame
-- (from the old town it cost half a millisecond a frame): one step a tenth of a second then.
cost.gap, cost.stepAt, cost.cmdAt, cost.farGap = 0.012, 0, 0, 0.1
LoopInGameThreadWithDelay(1, function()
    local c0 = os.clock()
    if c0 - cost.stepAt < (cost.far and cost.farGap or cost.gap) then return false end
    cost.stepAt = c0
    if c0 - cost.cmdAt >= 0.25 then
        cost.cmdAt = c0
        safely("cmd", fileCommand)
        cost.cmd = (cost.cmd or 0) + (os.clock() - c0)
    end
    safely("step", step)
    return false
end)

log("ready: Ctrl+Shift+%s puts the city in or takes it out, Ctrl+Shift+%s goes to it (%s)", KEYS.Toggle, KEYS.Gate, DIR)
