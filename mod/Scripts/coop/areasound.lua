-- Area sounds: what is heard in the two areas the mod adds, Kowloon and the Bends, besides
-- their music. The game has no system for it: every district of its map has its own placed
-- sound actors (TVs, dogs, birds, crickets, hums, the city's rumble; players of repairs and of
-- gunshots; the curfew megaphone towers; one neighbour's family who argue through a wall and
-- three Polish guys who talk at a table). Here the two areas get the same:
--
--   Kowloon (the KowloonCity addon's walled city; city.sound in its folder, written by
--   kowloon-addon/soundrooms.py, lists its rooms by use):
--     - from the rooms near the player: TVs and radios in homes (three in ten of them, others
--       each day), snoring at night in homes and bunk rooms, tools in workshops, parties in
--       dens and gang rooms, a hum in some workshops;
--     - a family that argues in one flat of each of the three areas (another flat each day),
--       with the game's own lines of its neighbour, one after the other;
--     - the game's Polish guys at a table of an eatery in Mid Kowloon, their lines in order;
--     - the police radio at the two checkpoints' officers;
--     - dogs far off by day, shots far off at night;
--     - the city's rumble over the lanes, birds by day and crickets at night in the garden;
--     - the game's curfew megaphone tower at each checkpoint (the game starts every tower at
--       20:00 itself).
--   The Bends (assets/bends/sounds.json, written by mapext/bends_soundmap.py from the frozen
--   layout): the kit of a vanilla district: the city's rumble, hums, TVs by day, snoring at
--   night, birds and dogs by day, crickets at night (all as the game's own sounds with the
--   game's volumes and fall-offs), the game's repairs players, a megaphone tower in each half
--   and the game's gunshots player in North Bends.
--
-- The rooms' sounds come from a few sound sources that move to the rooms near the player
-- (never more than Max at once): the sounds are muffled (a low-pass filter, as the game's
-- neighbour behind a wall), so that the music stays clear. Every player hears their own; the
-- rooms that are picked for a day come from the day's number, so the players of a game hear
-- the same flats. Nothing of it goes into a save. Switch: AreaSounds (TWEAKS).

local Core = require("core")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_AREASOUND_GEN") or 0) + 1
_G.DDSMP_AREASOUND_GEN = GEN
local function live() return rawget(_G, "DDSMP_AREASOUND_GEN") == GEN end

local AreaSound = {}
AreaSound.config = {
    Max = 6,            -- sources of rooms and far-off sounds playing at once (loops: two fewer); a voice
                        -- or the radio may come on top
    Every = 1.0,        -- seconds between looks round the player
    Cell = 1600,        -- the rooms are looked up in squares of this side
    Fade = 1.5,         -- seconds a room's loop fades in and out
    DayFade = 25,       -- seconds a loop of the day or the night fades (as the game's own)
    VoiceGap = 60,      -- seconds at least between two lines of the arguing family
    PolishGap = 1800,   -- seconds between two lines of the Polish guys (as the game's)
}

local A = "/Game/Audio/"
local function S(dir, name) return A .. dir .. "/" .. name .. "." .. name end
local function series(dir, stem, n)
    local t = {}
    for i = 1, n do t[i] = S(dir, string.format("%s%02d", stem, i)) end
    return t
end

-- What a kind sounds like: its sounds, volume, the distance it is heard in full (inner) and
-- over which it fades out (fall), the low-pass filter (Hz, nil: none), its hours (from, to;
-- nil: all day). loop: plays on while the player is near; else one sound at a time with a
-- gap of gap[1]..gap[2] seconds (night: at night instead). max: sources of the kind at once.
local KINDS = {
    tv = { loop = true, sounds = { S("Ambient/HouseLivingSounds", "radioTvAmbient-01"), S("Ambient/HouseLivingSounds", "radioTvAmbient-02") },
           vol = 0.3, inner = 200, fall = 1000, lpf = 1600, hours = { 7, 2 }, max = 3 },
    snore = { loop = true, sounds = { S("Ambient/NightAmbient", "humanSnoringLong-04") },
           vol = 0.5, inner = 200, fall = 600, lpf = 2500, hours = { 23, 7 }, max = 2 },
    hum = { loop = true, sounds = { S("Ambient/ElectricEquipment", "electricDevicesLoop-01"), S("Ambient/ElectricEquipment", "electricDevicesLoop-02"), S("Ambient/ElectricEquipment", "electricDevicesLoop-03") },
           vol = 0.5, inner = 200, fall = 1000, lpf = 2000, max = 1 },
    work = { sounds = series("Ambient/Repairs", "houseworkSounds-", 10),
           vol = 1.2, inner = 300, fall = 1700, lpf = 3000, hours = { 7, 22 }, max = 2, gap = { 15, 60 } },
    party = { sounds = { S("Ambient/TwoTowers", "randomTwoTowersPartyCue") },
           vol = 0.5, inner = 400, fall = 2600, lpf = 1400, max = 2, gap = { 10, 30 }, night = { 4, 12 } },
    diego = { voice = true, sounds = series("Voice/NoisyNeighbour", "noisy-neighbour-", 12),
           vol = 1.1, inner = 250, fall = 1300, lpf = 320, hours = { 7, 23 }, near = 1500 },
    polish = { voice = true, sounds = series("Voice/PolskaPatola", "polska-patola-", 5),
           vol = 0.35, inner = 80, fall = 2200, hours = { 12, 2 }, near = 1000 },
    radio = { sounds = series("Voice/PoliceRadio", "police-radio-voice-", 7), click = S("SFX/WalkieTalkie", "walkieTalkieCue"),
           vol = 0.5, inner = 200, fall = 2800, gap = { 4, 9 } },
    dogs = { sounds = series("Ambient/Dogs", "dogsAmbient-", 6), far = { 4000, 8000 },
           vol = 0.65, inner = 200, fall = 9000, lpf = 3000, hours = { 6, 20 }, gap = { 60, 240 } },
    guns = { sounds = series("Ambient/Gunshots", "gunshotsAmbient-", 6), far = { 6000, 12000 },
           vol = 1.0, settings = A .. "Ambient/Gunshots/gunshotAttentuation.gunshotAttentuation", hours = { 22, 4 }, gap = { 180, 480 } },
    -- loops that stand in the world while the area is in it (the game's own values)
    city = { static = true, sounds = { S("Ambient/CityAmbient", "cityAmbient-01"), S("Ambient/CityAmbient", "cityAmbient-02") }, vol = 0.5, inner = 1200, fall = 4000 },
    birds = { static = true, sounds = { S("Ambient/Birds", "birdsAmbient-01"), S("Ambient/Birds", "birdsAmbient-02_") }, vol = 0.8, inner = 600, fall = 5000, hours = { 5, 17 } },
    crickets = { static = true, sounds = { S("Ambient/NightAmbient", "cricketsLoop-01") }, vol = 1.0, inner = 700, fall = 3000, hours = { 19, 4 } },
    sdogs = { static = true, sounds = series("Ambient/Dogs", "dogsAmbient-", 6), vol = 0.65, inner = 200, fall = 2500, hours = { 5, 17 } },
    stv = { static = true, sounds = { S("Ambient/HouseLivingSounds", "radioTvAmbient-01"), S("Ambient/HouseLivingSounds", "radioTvAmbient-02") }, vol = 0.3, inner = 200, fall = 4000, hours = { 5, 17 } },
    ssnore = { static = true, sounds = { S("Ambient/NightAmbient", "humanSnoringLong-04") }, vol = 0.5, inner = 200, fall = 1600, hours = { 22, 7 } },
    shum = { static = true, sounds = { S("Ambient/ElectricEquipment", "electricDevicesLoop-01"), S("Ambient/ElectricEquipment", "electricDevicesLoop-03") }, vol = 0.6, inner = 200, fall = 2000, lpf = 2000 },
}
AreaSound.KINDS = KINDS

local ACTORS = {
    mega = "/Game/StaticMeshes/StreetProps/megaphoneTowerBP.megaphoneTowerBP_C",
    repairs = "/Game/Audio/Ambient/Repairs/repairsSoundsPlayer.repairsSoundsPlayer_C",
    guns = "/Game/Audio/Ambient/Gunshots/gunshotsPlayer.gunshotsPlayer_C",
}

---------------------------------------------------------------- small things

-- (looked up each time: a kept pointer to an asset the engine let go of is not safe to ask)
local function asset(path) return Core.asset(path) end

-- the audio component's fades, on either engine (4.27 has one more parameter: the curve)
local function fadeIn(ac, d, level, startAt) Core.call(ac, "FadeIn", table.pack(d, level, startAt or 0), table.pack(0)) end
local function fadeOut(ac, d, level) Core.call(ac, "FadeOut", table.pack(d, level), table.pack(0)) end
local function adjust(ac, d, level) Core.call(ac, "AdjustVolume", table.pack(d, level), table.pack(0)) end

local function hash(a, b)
    local h = (a * 73856093 + b * 19349663) % 2147483647
    h = (h * 1103515245 + 12345) % 2147483648
    return h / 2147483648
end

local function within(h, span)
    if not span then return true end
    local a, b = span[1], span[2]
    if a <= b then return h >= a and h < b end
    return h >= a or h < b
end

local function clock()
    local hour, day = 12, 0
    local dt = Core.find("dayTimeControler_C")
    if dt then pcall(function() hour = dt.curHour + dt.curMinute / 60 day = dt.curDayNum end) end
    return hour, day
end

local function talking()
    local qm = Core.find("questManager_C")
    local on = false
    if qm then pcall(function() on = qm.narrationPlaying == true end) end
    return on
end

local function world()
    local p = Core.player()
    if not p then return nil end
    local w = nil
    pcall(function() w = p:GetWorld() end)
    return w
end

local function spawnActor(path, x, y, z, yaw)
    local w = world()
    local class = Core.asset(path)
    if not (w and class) then return nil end
    local a = nil
    pcall(function() a = w:SpawnActor(class, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw or 0, Roll = 0 }) end)
    if not valid(a) then return nil end
    for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = a[k] if valid(c) then c:K2_DestroyComponent(a) end end)
    end
    return a
end

-- a fall-off to start from: the game's neighbour's (a sphere that fades linearly)
local donor = nil
local function donorOverrides()
    if donor and valid(donor) then return donor end
    donor = nil
    local nb = Core.find("noisyNeighbourBP_C")
    if nb then pcall(function() if valid(nb.Audio) then donor = nb.Audio end end) end
    return donor
end

-- an audio component made to sound as a kind: its fall-off, filter and volume
local function shape(ac, k)
    if k.settings then
        local s = asset(k.settings)
        ac.bOverrideAttenuation = false
        if s then ac.AttenuationSettings = s end
    else
        ac.bOverrideAttenuation = true
        local o = ac.AttenuationOverrides
        o.AttenuationShapeExtents.X = k.inner
        o.FalloffDistance = k.fall
    end
    ac.bEnableLowPassFilter = k.lpf ~= nil
    ac.LowPassFilterFrequency = k.lpf or 20000
    ac.VolumeMultiplier = k.vol
end

local function newSource(x, y, z)
    local a = spawnActor("/Script/Engine.AmbientSound", x, y, z)
    if not a then return nil end
    local ac = a.AudioComponent
    pcall(function() ac:Stop() end)
    ac.bAutoActivate = false
    ac.bIsUISound = false
    local d = donorOverrides()
    if d then pcall(function() ac:AdjustAttenuation(d.AttenuationOverrides) end) end
    return a, ac
end

---------------------------------------------------------------- what the areas hold

local AREAS = {}            -- name -> area (see kowloonArea, bendsArea)
local cur = nil             -- the area the player is in (or near)

-- a list of places looked up by squares
local function grid(cell)
    return { cell = cell, at = {} }
end
local function gridKey(g, x, y) return (math.floor(x / g.cell) + 4000) * 8192 + (math.floor(y / g.cell) + 4000) end
local function gridAdd(g, s)
    local k = gridKey(g, s.x, s.y)
    local list = g.at[k]
    if not list then list = {} g.at[k] = list end
    list[#list + 1] = s
end
local function gridNear(g, x, y, r, fn)
    local cx, cy = math.floor(x / g.cell), math.floor(y / g.cell)
    local n = math.ceil(r / g.cell)
    for i = cx - n, cx + n do
        for j = cy - n, cy + n do
            local list = g.at[(i + 4000) * 8192 + (j + 4000)]
            if list then for _, s in ipairs(list) do fn(s) end end
        end
    end
end

local function readSoundFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local out = { rooms = {}, garden = nil, polish = nil, city = {} }
    for line in f:lines() do
        local kind, rest = line:match("^(%u) (.*)$")
        if kind then
            local v = {}
            for w in rest:gmatch("%S+") do v[#v + 1] = tonumber(w) or w end
            if kind == "R" and #v >= 6 then
                out.rooms[#out.rooms + 1] = { use = v[1], x = v[2], y = v[3], z = v[4], area = v[5], level = v[6] }
            elseif kind == "P" and #v >= 3 then
                out.polish = { x = v[1], y = v[2], z = v[3] }
            elseif kind == "G" and #v >= 3 then
                out.garden = { x = v[1], y = v[2], z = v[3] }
            elseif kind == "C" and #v >= 3 then
                out.city[#out.city + 1] = { x = v[1], y = v[2], z = v[3] }
            end
        end
    end
    f:close()
    return out
end

local function kowloonArea()
    local Kowloon = package.loaded["coop.kowloon"]
    if type(Kowloon) ~= "table" or not Kowloon.DIR then return nil end
    local data = readSoundFile(Kowloon.DIR .. "/city.sound")
    if not data or #data.rooms == 0 then log("AreaSound: no city.sound in the Kowloon addon: Kowloon stays without its sounds") return nil end
    local area = { name = "Kowloon", box = { x0 = -31600, x1 = -19000, y0 = -10500, y1 = 10800 }, margin = 9000,
                   rooms = grid(AreaSound.config.Cell), homes = { {}, {}, {} }, statics = {}, actors = {} }
    for i, r in ipairs(data.rooms) do
        r.id = i
        local u = r.use
        if u == "home" then r.kinds = { "tv", "snore", "diego" }
        elseif u == "bunks" then r.kinds = { "snore" }
        elseif u == "workshop" then r.kinds = hash(i, 7) < 0.125 and { "work", "hum" } or { "work" }
        elseif u == "den" or u == "gang" then r.kinds = { "party" }
        end
        if r.kinds then gridAdd(area.rooms, r) end
        if u == "home" and r.level >= 2 and r.level <= 8 and area.homes[r.area] then
            local h = area.homes[r.area]
            h[#h + 1] = r
        end
    end
    if data.polish then
        local p = data.polish
        p.id, p.kinds = -1, { "polish" }
        gridAdd(area.rooms, p)
    end
    for _, c in ipairs(data.city) do area.statics[#area.statics + 1] = { kind = "city", x = c.x, y = c.y, z = c.z } end
    if data.garden then
        local g = data.garden
        area.statics[#area.statics + 1] = { kind = "birds", x = g.x, y = g.y, z = g.z + 300 }
        area.statics[#area.statics + 1] = { kind = "crickets", x = g.x, y = g.y, z = g.z }
    end
    area.far = { "dogs", "guns" }
    area.inWorld = function() return Core.expansion("Kowloon") and Kowloon.inWorld() end
    -- the checkpoints' officers (the addon's; found again now and then)
    area.radios = function(self)
        local now = os.clock()
        if not self.officersAt or now - self.officersAt > 10 then
            self.officersAt, self.officers = now, {}
            for _, o in ipairs(Core.actors(AreaSound.OFFICER) or {}) do
                local l = nil
                pcall(function() l = o:K2_GetActorLocation() end)
                if l and l.X < self.box.x1 + self.margin and l.X > self.box.x0 - self.margin and l.Y > self.box.y0 - self.margin and l.Y < self.box.y1 + self.margin then
                    self.officers[#self.officers + 1] = { id = "radio" .. #self.officers, x = l.X, y = l.Y, z = l.Z + 60 }
                end
            end
        end
        return self.officers
    end
    -- the megaphone towers: a step behind each checkpoint's officer, away from its wall
    area.towers = function()
        local out = {}
        for _, p in ipairs(AreaSound.KOWLOON_POSTS) do
            local dx, dy = p.ox - p.x, p.oy - p.y
            local d = math.sqrt(dx * dx + dy * dy)
            out[#out + 1] = { x = p.ox + dx / d * p.back, y = p.oy + dy / d * p.back, yaw = p.yaw }
        end
        return out
    end
    log("AreaSound: Kowloon: %d rooms, the Polish guys %s", #data.rooms, data.polish and "in" or "out")
    return area
end
AreaSound.OFFICER = "/Game/Skeletal/NPC/Policeman/PM_CheckpointGuard.PM_CheckpointGuard_C"
-- the checkpoints of the Kowloon addon (its PORT.posts): the wall's middle, its officer
AreaSound.KOWLOON_POSTS = {
    { x = -16140, y = -6950, ox = -15830, oy = -7300, yaw = 40, back = 350 },
    { x = -10830, y = -2155, ox = -10560, oy = -2520, yaw = 40, back = 350 },
}

local function bendsArea()
    local Layout = package.loaded["coop.layout"]
    if type(Layout) ~= "table" then return nil end
    local f = io.open(Core.MOD_DIR .. "/assets/bends/sounds.json", "r")
    if not f then log("AreaSound: no assets/bends/sounds.json: the Bends stay without their sounds") return nil end
    local text = f:read("a")
    f:close()
    local ok, data = pcall(function() return require("json").decode(text) end)
    if not ok or type(data) ~= "table" then log("AreaSound: assets/bends/sounds.json could not be read") return nil end
    local area = { name = "Bends", box = { x0 = 9900, x1 = 36600, y0 = 10700, y1 = 25200 }, margin = 6000, statics = {}, actors = {} }
    local KIND = { city = "city", hum = "shum", tv = "stv", snore = "ssnore", birds = "birds", dogs = "sdogs", crickets = "crickets" }
    local UP = { city = 900, hum = 150, tv = 120, snore = 120, birds = 400, dogs = 80, crickets = 60 }
    for key, kind in pairs(KIND) do
        for _, s in ipairs(data[key] or {}) do
            area.statics[#area.statics + 1] = { kind = kind, x = s[1], y = s[2], z = s[3] + UP[key] }
        end
    end
    area.games = {}
    for _, s in ipairs(data.repairs or {}) do area.games[#area.games + 1] = { cls = ACTORS.repairs, x = s[1], y = s[2], z = s[3] + 150 } end
    for _, s in ipairs(data.guns or {}) do area.games[#area.games + 1] = { cls = ACTORS.guns, x = s[1], y = s[2], z = s[3] + 1500 } end
    area.towers = function()
        local out = {}
        for _, s in ipairs(data.mega or {}) do
            if s[5] == 1 then
                -- a tower prop of the layout: the game's tower in it, only heard
                out[#out + 1] = { x = s[1], y = s[2], z = s[3], yaw = s[4] or 0, unseen = true }
            else
                local yaw, d = math.rad(s[4] or 0), AreaSound.BENDS_TOWER
                out[#out + 1] = { x = s[1] + math.cos(yaw) * d, y = s[2] + math.sin(yaw) * d, z = s[3], yaw = s[4] or 0 }
            end
        end
        return out
    end
    area.inWorld = function() return Layout.shown() end
    log("AreaSound: Bends: %d loops, %d of the game's players, %d towers", #area.statics, #area.games, #(data.mega or {}))
    return area
end
-- a tower stands this far from the electric pole its spot was taken from, along the pole's line
AreaSound.BENDS_TOWER = 200

---------------------------------------------------------------- what stands while an area is in the world

local function staticLevel(s, hour)
    return within(hour, KINDS[s.kind].hours) and 1 or 0
end

local function placeArea(area)
    local hour = clock()
    for i, s in ipairs(area.statics) do
        local k = KINDS[s.kind]
        local a, ac = newSource(s.x, s.y, s.z)
        if a then
            pcall(function()
                shape(ac, k)
                ac:SetSound(asset(k.sounds[1 + (i % #k.sounds)]))
                s.level = staticLevel(s, hour)
                fadeIn(ac, 1, s.level, math.random() * 20)
            end)
            s.actor, s.ac = a, ac
        end
    end
    for _, g in ipairs(area.games or {}) do
        local a = spawnActor(g.cls, g.x, g.y, g.z)
        if a then area.actors[#area.actors + 1] = a end
    end
    area.placed = true
    log("AreaSound: %s: %d loops, %d of the game's actors in the world", area.name, #area.statics, #area.actors)
end

-- the megaphone towers, once their ground is known (Kowloon's: the ground its checkpoints' officers stand on)
local function placeTowers(area)
    local list = area.towers and area.towers() or {}
    local made = 0
    for _, t in ipairs(list) do
        local z = t.z
        if not z and area.radios then  -- (an officer's radio is 150 over the ground)
            for _, o in ipairs(area:radios()) do
                if math.abs(o.x - t.x) < 1500 and math.abs(o.y - t.y) < 1500 then z = o.z - 150 end
            end
        end
        if not z then return end
        t.z = z
    end
    for _, t in ipairs(list) do
        local a = spawnActor(ACTORS.mega, t.x, t.y, t.z, t.yaw)
        if a then
            if t.unseen then
                pcall(function()
                    a.megaphoneTower:SetVisibility(false, true)
                    a.megaphoneTower:SetCollisionEnabled(0)
                end)
            end
            area.actors[#area.actors + 1] = a
            made = made + 1
        end
    end
    area.towersDone = true
    log("AreaSound: %s: %d megaphone towers", area.name, made)
end

local function clearArea(area, gone)
    for _, s in ipairs(area.statics) do
        if not gone and s.actor and valid(s.actor) then pcall(function() s.actor:K2_DestroyActor() end) end
        s.actor, s.ac = nil, nil
    end
    for _, a in ipairs(area.actors) do
        if not gone and valid(a) then pcall(function() a:K2_DestroyActor() end) end
    end
    area.actors = {}
    area.placed, area.towersDone = false, false
    if area.radios then area.officersAt = nil end
end

-- the loops of the day and of the night fade as the game's own
local function stepStatics(area, hour)
    for _, s in ipairs(area.statics) do
        if s.ac and s.level then
            local want = staticLevel(s, hour)
            if want ~= s.level then
                s.level = want
                pcall(adjust, s.ac, AreaSound.config.DayFade, want)
            end
        end
    end
end

---------------------------------------------------------------- the sources that move to the rooms

local slots = {}            -- { actor, ac, src, kind, loop, till, voice }
AreaSound.counts = {}       -- kind -> { started, playing (at once after the start) } (for tests)
local plays = {}            -- source id .. kind -> its slot (loops)
local due = {}              -- source id .. kind -> os.clock() of its next sound
local lines = { diego = 0, polish = 0, radio = 0 }
local lastVoice = { diego = -1e9, polish = -1e9 }
local farAt = {}

local function freeSlot()
    for _, s in ipairs(slots) do
        if not s.src and not s.fading then return s end
    end
    if #slots >= AreaSound.config.Max + 2 then return nil end
    local a, ac = newSource(0, 0, -100000)
    if not a then return nil end
    local s = { actor = a, ac = ac }
    slots[#slots + 1] = s
    return s
end

local function busy()
    local n = 0
    for _, s in ipairs(slots) do if s.src or s.fading then n = n + 1 end end
    return n
end

local function start(src, kindName, soundPath, loop)
    local k = KINDS[kindName]
    local s = freeSlot()
    if not s then return nil end
    local snd = asset(soundPath)
    if not snd then return nil end
    local ok = pcall(function()
        s.actor:K2_SetActorLocation({ X = src.x, Y = src.y, Z = src.z }, false, {}, true)
        shape(s.ac, k)
        s.ac:SetSound(snd)
        if loop then fadeIn(s.ac, AreaSound.config.Fade, 1, math.random() * 30) else s.ac:Play(0) end
    end)
    if not ok then return nil end
    s.src, s.kind, s.loop, s.voice = src, kindName, loop, k.voice
    local on = false
    pcall(function() on = s.ac:IsPlaying() end)
    local c = AreaSound.counts[kindName] or { started = 0, playing = 0 }
    AreaSound.counts[kindName] = c
    c.started = c.started + 1
    if on then c.playing = c.playing + 1 end
    local len = 5
    pcall(function() len = snd.Duration end)
    if not loop then s.till = os.clock() + math.min(len > 0 and len or 5, 120) + 0.5 end
    return s, len
end

local function stop(s, fade)
    if fade then
        pcall(fadeOut, s.ac, AreaSound.config.Fade, 0)
        s.fading = os.clock() + AreaSound.config.Fade + 0.2
    else
        pcall(function() s.ac:Stop() end)
    end
    if s.src and s.loop then plays[s.src.id .. s.kind] = nil end
    s.src, s.kind, s.loop, s.voice, s.till = nil, nil, nil, nil, nil
end

local function stopAll()
    for _, s in ipairs(slots) do if s.src then stop(s, true) end end
end

local function voicePlaying()
    for _, s in ipairs(slots) do if s.voice and s.src then return true end end
    return false
end

-- today's flat of the arguing family in each of the three areas
local family = { day = nil, rooms = {} }
local function familyRoom(area, day, part)
    if family.day ~= day then
        family.day, family.rooms = day, {}
        for k = 1, 3 do
            local list = area.homes[k]
            if list and #list > 0 then family.rooms[list[1 + math.floor(hash(day, k * 977) * #list)].id] = true end
        end
    end
    return family.rooms
end

local seenLast = {}
local function look(area, at, hour, day)
    local now = os.clock()
    seenLast.at, seenLast.hour = { at.X, at.Y, at.Z }, hour
    local px, py, pz = at.X, at.Y, at.Z
    local night = hour >= 22 or hour < 6
    -- the rooms near the player, by kind, nearest first
    local near = {}
    if area.rooms then
        local fam = familyRoom(area, day)
        gridNear(area.rooms, px, py, 3000, function(r)
            local dx, dy, dz = r.x - px, r.y - py, r.z - pz
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            for _, kn in ipairs(r.kinds) do
                local k = KINDS[kn]
                local reach = k.near or (k.inner + k.fall)
                if d < reach and within(hour, k.hours) then
                    local yes = true
                    if kn == "tv" then yes = hash(r.id, day) < 0.3
                    elseif kn == "diego" then yes = fam[r.id] == true
                    end
                    if yes then
                        local l = near[kn]
                        if not l then l = {} near[kn] = l end
                        l[#l + 1] = { r = r, d = d }
                    end
                end
            end
        end)
        for _, l in pairs(near) do table.sort(l, function(a, b) return a.d < b.d end) end
    end
    seenLast.near = {}
    for kn, l in pairs(near) do seenLast.near[kn] = #l end
    seenLast.talking, seenLast.busy = talking(), busy()
    -- loops: the nearest of each kind play, the others stop
    local want = {}
    for kn, l in pairs(near) do
        local k = KINDS[kn]
        if k.loop then
            for i = 1, math.min(k.max or 1, #l) do want[l[i].r.id .. kn] = { r = l[i].r, kind = kn } end
        end
    end
    for _, s in ipairs(slots) do
        if s.src and s.loop and not want[s.src.id .. s.kind] then stop(s, true) end
    end
    for key, w in pairs(want) do
        if not plays[key] and busy() < AreaSound.config.Max - 2 then
            local k = KINDS[w.kind]
            local s = start(w.r, w.kind, k.sounds[1 + (w.r.id % #k.sounds)], true)
            if s then plays[key] = s end
        end
    end
    -- the voices: one line at a time, never over the player's own words
    if not voicePlaying() and not talking() then
        local d = near.diego and near.diego[1]
        if d and now - lastVoice.diego >= AreaSound.config.VoiceGap then
            lines.diego = lines.diego % #KINDS.diego.sounds + 1
            local s, len = start(d.r, "diego", KINDS.diego.sounds[lines.diego], false)
            if s then lastVoice.diego = now + len end
        end
        local p = near.polish and near.polish[1]
        if p and not voicePlaying() and now - lastVoice.polish >= AreaSound.config.PolishGap then
            lines.polish = lines.polish % #KINDS.polish.sounds + 1
            local s, len = start(p.r, "polish", KINDS.polish.sounds[lines.polish], false)
            if s then lastVoice.polish = now + len end
        end
    end
    -- one sound now and then from each of the nearest rooms of a kind
    for _, kn in ipairs({ "work", "party" }) do
        local l = near[kn]
        local k = KINDS[kn]
        local gap = (night and k.night) or k.gap
        for i = 1, math.min(k.max or 1, l and #l or 0) do
            local r = l[i].r
            local key = r.id .. kn
            if not due[key] then
                due[key] = now + math.random() * gap[2]
            elseif now >= due[key] and busy() < AreaSound.config.Max then
                local s, len = start(r, kn, k.sounds[math.random(#k.sounds)], false)
                due[key] = now + (s and len or 0) + gap[1] + math.random() * (gap[2] - gap[1])
            end
        end
    end
    -- the checkpoints' radios: a click, then the next of the station's lines
    for _, o in ipairs(area.radios and area:radios() or {}) do
        local dx, dy, dz = o.x - px, o.y - py, o.z - pz
        local k = KINDS.radio
        if dx * dx + dy * dy + dz * dz < (k.inner + k.fall) ^ 2 then
            local key = o.id
            if not due[key] then due[key] = now + math.random() * k.gap[2]
            elseif now >= due[key] then
                o.click = not o.click
                local path = KINDS.radio.click
                if not o.click then lines.radio = lines.radio % #k.sounds + 1 path = k.sounds[lines.radio] end
                local s, len = start(o, "radio", path, false)
                due[key] = now + (s and len or 0) + k.gap[1] + math.random() * (k.gap[2] - k.gap[1])
            end
        end
    end
    -- far off: dogs by day, shots at night, somewhere round the player in the area
    local b = area.box
    if px > b.x0 and px < b.x1 and py > b.y0 and py < b.y1 then
        for _, kn in ipairs(area.far or {}) do
            local k = KINDS[kn]
            if within(hour, k.hours) then
                if not farAt[kn] then farAt[kn] = now + k.gap[1] + math.random() * (k.gap[2] - k.gap[1])
                elseif now >= farAt[kn] and busy() < AreaSound.config.Max then
                    local a = math.random() * 2 * math.pi
                    local r = k.far[1] + math.random() * (k.far[2] - k.far[1])
                    local spot = { id = "far" .. kn, x = px + math.cos(a) * r, y = py + math.sin(a) * r, z = pz + 300 }
                    local s, len = start(spot, kn, k.sounds[math.random(#k.sounds)], false)
                    farAt[kn] = now + (s and len or 0) + k.gap[1] + math.random() * (k.gap[2] - k.gap[1])
                end
            end
        end
    end
end

---------------------------------------------------------------- the clock

local nextAt = 0
local tried = {}

local function areas()
    for _, name in ipairs({ "Kowloon", "Bends" }) do
        if AREAS[name] == nil and not tried[name] then
            tried[name] = true
            local ok, a = pcall(name == "Kowloon" and kowloonArea or bendsArea)
            if not ok then log("AreaSound: %s: %s", name, tostring(a)) a = nil end
            AREAS[name] = a or false
        end
    end
    return AREAS
end

local function step()
    local player = Core.player()
    local on = Core.experimental("AreaSounds")
    local at = nil
    if player then pcall(function() at = player:K2_GetActorLocation() end) end
    -- a slot or a loop of a world that is gone: forgotten
    for i = #slots, 1, -1 do
        if not valid(slots[i].actor) then
            if slots[i].src and slots[i].loop then plays[slots[i].src.id .. slots[i].kind] = nil end
            table.remove(slots, i)
        end
    end
    local hour, day = clock()
    cur = nil
    for _, area in pairs(areas()) do
        if area then
            local inWorld = on and player ~= nil and area.inWorld()
            if area.placed then
                local gone = false
                for _, s in ipairs(area.statics) do if s.actor and not valid(s.actor) then gone = true break end end
                if gone or not inWorld then clearArea(area, gone) end
            end
            if inWorld and not area.placed and donorOverrides() then placeArea(area) end
            if area.placed and not area.towersDone then placeTowers(area) end
            if area.placed then
                stepStatics(area, hour)
                local b, m = area.box, area.margin
                if at and at.X > b.x0 - m and at.X < b.x1 + m and at.Y > b.y0 - m and at.Y < b.y1 + m then cur = area end
            end
        end
    end
    -- slots done with their sound
    local now = os.clock()
    for _, s in ipairs(slots) do
        if s.fading and now >= s.fading then pcall(function() s.ac:Stop() end) s.fading = nil end
        if s.src and not s.loop and s.till and now >= s.till then stop(s, false) end
    end
    if not cur or not at then
        stopAll()
        return
    end
    look(cur, at, hour, day)
end

Core.onTick(function()
    if not live() then return end
    local now = os.clock()
    if now < nextAt then return end
    nextAt = now + AreaSound.config.Every
    local ok, e = xpcall(step, debug.traceback)
    local took = os.clock() - now
    AreaSound.took = math.max(AreaSound.took or 0, took)
    if not ok then
        log("AreaSound: step failed: %s", tostring(e))
        nextAt = now + 30
    end
end)

-- what plays now (for tests)
function AreaSound.state()
    local out = { area = cur and cur.name or nil, slots = {}, statics = 0, actors = 0 }
    for _, s in ipairs(slots) do
        local playing = false
        pcall(function() playing = s.ac:IsPlaying() end)
        out.slots[#out.slots + 1] = { kind = s.kind, id = s.src and s.src.id, playing = playing, x = s.src and s.src.x, y = s.src and s.src.y, z = s.src and s.src.z,
            sound = (function() local n = nil pcall(function() n = s.ac.Sound:GetFName():ToString() end) return n end)() }
    end
    for _, a in pairs(AREAS) do
        if a and a.placed then out.statics = out.statics + #a.statics out.actors = out.actors + #a.actors end
    end
    return out
end
AreaSound.areas = function() return AREAS end
AreaSound.last = function() return seenLast end
AreaSound.familyRoom = familyRoom

return AreaSound
