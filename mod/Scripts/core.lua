-- Shared plumbing for the DDS Multiplayer modules: logging, config, hook registration
-- that survives Blueprint class reloads, and timers driven by the main game-thread tick.

local Core = {}

Core.VERSION = "0.20.3-test1"
Core.config = require("config")
Core.instance = nil      -- set from the command line (-ddsmp=NAME), nil normally
Core.logFile = nil       -- extra log file, set once the ipc directory is known

local function modDir()
    local src = debug.getinfo(1, "S").source or ""
    src = src:gsub("^@", ""):gsub("\\", "/")
    local dir = src:match("^(.*)/[Ss]cripts/[^/]+$")
    return dir or "ue4ss/Mods/DDSMultiplayer"
end

Core.MOD_DIR = modDir()

-- The player's own settings: every value changed on the MOD OPTIONS screen is also kept in
-- settings.lua beside the Scripts folder ("return { Key = value, Sync = { ... }, ... }"),
-- because an update of the mod brings a new config.lua. Its values are put over config.lua's
-- here, before any module reads them; coop/options.lua writes the file and puts the values
-- back into a new config.lua. A setting config.lua no longer has, or has as another kind of
-- value, is passed over.
Core.SETTINGS_FILE = Core.MOD_DIR .. "/settings.lua"
Core.kept = {}
do
    local f = io.open(Core.SETTINGS_FILE, "rb")
    local text = f and f:read("a")
    if f then f:close() end
    local fn = text and load(text, "=settings.lua", "t", {})
    local ok, kept = pcall(function() return fn and fn() end)
    if ok and type(kept) == "table" then
        Core.kept = kept
        for key, value in pairs(kept) do
            if type(value) == "table" then
                -- (the tables of switches: Sync, Experimental)
                if Core.config[key] == nil then Core.config[key] = {} end
                if type(Core.config[key]) == "table" then
                    for name, v in pairs(value) do
                        if type(v) == "boolean" then Core.config[key][name] = v end
                    end
                end
            elseif type(Core.config[key]) == type(value) then
                Core.config[key] = value
            end
        end
    end
end

-- The two expansions, each with a switch of its own in config.lua (Bends, Kowloon): on unless
-- it says false. Who comes to this version with settings of their own already (a settings.lua
-- that says nothing of them) starts with both off, and switches them on in MOD OPTIONS.
-- The Bends are this mod's own (coop/layout.lua). Kowloon is an addon of its own, which puts
-- its city in unless out.txt is in its folder; that file is kept as the switch says.
-- Earlier versions shipped DDS Scout to show the Bends: a Scout installed that way (play.txt
-- in its folder) is told to show nothing, with off.txt. A Scout used as the dev tool is left
-- as it is. `host`: the host's switches, for a guest in the host's world (nil: this game's
-- own count again).
Core.EXPANSIONS = { "Bends", "Kowloon" }
if next(Core.kept) ~= nil then
    for _, key in ipairs(Core.EXPANSIONS) do
        if Core.kept[key] == nil then Core.config[key] = false end
    end
end
local expansionHost = nil
function Core.expansion(name)
    if expansionHost and expansionHost[name] ~= nil then return expansionHost[name] == true end
    return Core.config[name] ~= false
end
function Core.applyExpansions(host)
    expansionHost = type(host) == "table" and host or nil
    local function exists(path)
        local f = io.open(path, "r")
        if f then f:close() end
        return f ~= nil
    end
    local function there(dir) return exists(dir .. "/enabled.txt") end
    local function put(path, text)
        local f = io.open(path, "w")
        if f then f:write(text) f:close() end
    end
    local scout, city = Core.MOD_DIR .. "/../DDSScout", Core.MOD_DIR .. "/../KowloonCity"
    if there(scout) and exists(scout .. "/play.txt") and not exists(scout .. "/off.txt") then
        put(scout .. "/off.txt", "The co-op mod shows the Bends itself now.\n")
    end
    if there(city) then
        local on = Core.expansion("Kowloon")
        if on == exists(city .. "/out.txt") then
            if on then os.remove(city .. "/out.txt") else put(city .. "/out.txt", "Kowloon is switched off in the co-op mod's options.\n") end
            put(city .. "/cmd.txt", on and "on" or "off")
        end
    end
end
pcall(Core.applyExpansions)

function Core.log(fmt, ...)
    local ok, text = pcall(string.format, fmt, ...)
    if not ok then text = tostring(fmt) end
    print((Core.instance and ("[DDSMP:" .. Core.instance .. "] ") or "[DDSMP] ") .. text .. "\n")
    if Core.logFile then
        local f = io.open(Core.logFile, "ab")
        if f then
            f:write(os.date("%H:%M:%S "), text, "\n")
            f:close()
        end
    end
end

function Core.vlog(fmt, ...)
    if Core.config.Verbose then Core.log(fmt, ...) end
end

function Core.valid(obj)
    return obj ~= nil and type(obj) == "userdata" and obj.IsValid ~= nil and obj:IsValid()
end

-- obj:fname(args...) on either engine. UE 4.27 (the controller update) added parameters at
-- the end of some engine functions (SpawnAIFromClass: Owner; K2_SetTimer: start delays), and
-- UE4SS wants every parameter. When the call is refused for that, it is made again with the
-- missing ones from `extra` (table.pack(...), so nils count), and that number is kept.
local arity = {}
function Core.call(obj, fname, args, extra)
    local n = args.n or #args
    local want = arity[fname]
    if want and want > n then
        local full = {}
        for i = 1, n do full[i] = args[i] end
        for i = n + 1, want do full[i] = extra[i - n] end
        return obj[fname](obj, table.unpack(full, 1, want))
    end
    local ok, r = pcall(function() return obj[fname](obj, table.unpack(args, 1, n)) end)
    if ok then return r end
    local need = tonumber(tostring(r):match("expected (%d+) parameters"))
    local more = extra and (extra.n or #extra) or 0
    if not need or need <= n or need - n > more then error(r, 0) end
    arity[fname] = need
    return Core.call(obj, fname, args, extra)
end

-- A render target (KismetRenderingLibrary), cleared to black, on either engine.
function Core.renderTarget(outer, w, h, format)
    return Core.call(StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"), "CreateRenderTarget2D",
        table.pack(outer, w, h, format), table.pack({ R = 0, G = 0, B = 0, A = 1 }, false))
end

-- A sound played once without a place (GameplayStatics.PlaySound2D), on either engine.
function Core.sound2D(outer, sound, volume, pitch)
    return Core.call(StaticFindObject("/Script/Engine.Default__GameplayStatics"), "PlaySound2D",
        table.pack(outer, sound, volume or 1, pitch or 1, 0, nil, nil), table.pack(false))
end

-- A dynamic material made from `base` (KismetMaterialLibrary). The function takes three
-- parameters in the game until UE 4.21 and four in UE 4.27 (the controller update: creation
-- flags); which one this engine wants is learnt on the first call.
local midFlags = nil
function Core.dynMaterial(outer, base, name)
    local KML = StaticFindObject("/Script/Engine.Default__KismetMaterialLibrary")
    local n = FName(name or "None")
    if midFlags == nil then
        local ok, m = pcall(function() return KML:CreateDynamicMaterialInstance(outer, base, n) end)
        if ok then midFlags = false return m end
        if not tostring(m):find("expected 4", 1, true) then error(m, 0) end
        midFlags = true
    end
    if midFlags then return KML:CreateDynamicMaterialInstance(outer, base, n, 0) end
    return KML:CreateDynamicMaterialInstance(outer, base, n)
end

-- The mix of an item that is no substance, as InventoryComponent:AddItem wants it. Every field has to be there:
-- a struct handed over as an empty table leaves its text field without a value, and the game cannot write a save
-- while an inventory holds such an item.
function Core.noMix()
    return { SubstanceForm_10_C925520C4AB9EFE7114FA789E8C6ED6A = 0, Humidity_13_89BE6EF14389F8190C5A7FA273040A2B = 0.0,
        SubstanceName_16_B4DFC395423C963522E86AA3E95B2CFB = FText("") }
end

-- After a world load the engine keeps the old, destroyed actors around until its next
-- garbage collection, and FindFirstOf can return those. These helpers skip them.
function Core.alive(actor)
    if not Core.valid(actor) then return false end
    -- The flag is reliable; the IsActorBeingDestroyed() function is not (it stays false).
    local ok, dying = pcall(function() return actor.bActorIsBeingDestroyed end)
    return not (ok and dying == true)
end

-- Optional profiler. `Core.profile = {}` switches it on; Core.profileReport() logs what
-- cost the most since then.
function Core.mark(key, seconds)
    local p = Core.profile
    if not p then return end
    local s = p[key]
    if not s then
        s = { n = 0, t = 0, max = 0 }
        p[key] = s
    end
    s.n, s.t = s.n + 1, s.t + seconds
    if seconds > s.max then s.max = seconds end
end

-- pcall(fn, ...) that also counts its time under `key` while the profiler is on.
function Core.timed(key, fn, ...)
    if not Core.profile then return pcall(fn, ...) end
    local a = os.clock()
    local r = table.pack(pcall(fn, ...))
    Core.mark(key, os.clock() - a)
    return table.unpack(r, 1, r.n)
end

function Core.profileReport(top)
    local p = Core.profile
    if not p then return end
    local rows = {}
    for key, s in pairs(p) do rows[#rows + 1] = { key = key, n = s.n, t = s.t, max = s.max } end
    table.sort(rows, function(a, b) return a.t > b.t end)
    for i = 1, math.min(top or 15, #rows) do
        local r = rows[i]
        Core.log("PROFILE %-34s %7.0f ms total, %5d call(s), %6.2f ms each, worst %5.0f ms", r.key, r.t * 1000, r.n, r.t / r.n * 1000, r.max * 1000)
    end
end

-- Looking an object up by class name (FindFirstOf / FindAllOf) walks the engine's whole
-- object table: about 30 ms a call in this game. Nothing that runs every tick may do
-- that. The player comes from the engine's own "player pawn" query; the world's managers
-- are looked up once and kept for as long as the same player character exists (a load or
-- a return to the menu replaces the character together with them).
local PLAYER_CLASS = "playerCharacterBP_C"
local persistent = {}    -- path -> object that lives as long as the process (native class defaults)
local viewport = nil     -- the game viewport: lives as long as the process, knows the world
local found = {}         -- class name -> { obj, owner = player address, at }
local missing = {}       -- class name -> { owner, at } of the last search that found nothing
local slowPlayer = nil   -- { obj, at } the character while another pawn is controlled
local unsettledUntil = 0 -- a load is replacing the world's objects until then

-- Objects that are never unloaded (class default objects of native classes, native classes).
function Core.object(path)
    local o = persistent[path]
    if o ~= nil and o:IsValid() then return o end
    o = StaticFindObject(path)
    if Core.valid(o) then
        persistent[path] = o
        return o
    end
    return nil
end

-- Everything under "/Script/" is native (classes, their default objects) and is never
-- unloaded, but looking one up by path costs up to a few milliseconds, and building one
-- screen does that dozens of times. Inside this mod such lookups are answered from memory
-- after the first time.
local findObject = StaticFindObject
function StaticFindObject(path, ...)
    if type(path) == "string" and select("#", ...) == 0 and path:sub(1, 8) == "/Script/" then
        local o = persistent[path]
        if o ~= nil and o:IsValid() then return o end
        o = findObject(path)
        if o ~= nil and o:IsValid() then persistent[path] = o end
        return o
    end
    return findObject(path, ...)
end

-- An asset of the game (a model, a material, a picture, a sound) by its full path. The engine's loader
-- answers in a fraction of a millisecond; a search of the engine's objects by name takes six to thirty
-- in this game, which is a long frame when a room of a hundred pieces is put up. What the loader does
-- not know (a class, an object that is no asset) is searched for as before. Nothing is kept here: the
-- engine frees an asset once nothing in the world uses it.
function Core.asset(path)
    local o = nil
    if path:sub(-2) ~= "_C" then
        pcall(function() o = LoadAsset(path) end)
        if Core.valid(o) then return o end
    end
    o = StaticFindObject(path)
    if Core.valid(o) then return o end
    pcall(function() o = LoadAsset(path) end)
    if Core.valid(o) then return o end
    return nil
end

-- The widgets of a class (by path) that are on screen, from the engine's own list of widgets:
-- a hundredth of a millisecond, where a search by name walks every object of the engine (fifty).
-- With `all` also the widgets inside other widgets. nil when the class is not in memory or the
-- question could not be asked.
function Core.widgets(path, all)
    local class, lib, player = Core.class(path), Core.object("/Script/UMG.Default__WidgetBlueprintLibrary"), Core.player()
    if not class or not lib or not player then return nil end
    local out = {}
    if not pcall(function() lib:GetAllWidgetsOfClass(player, out, class, not all) end) then return nil end
    local raw = out
    if #raw == 0 and type(out.FoundWidgets) == "table" then raw = out.FoundWidgets end
    local list = {}
    for _, w in ipairs(raw) do
        local o = w
        if type(w) == "userdata" and w.IsValid == nil and w.get then
            local ok, v = pcall(function() return w:get() end)
            o = ok and v or nil
        end
        if o ~= nil and Core.valid(o) then list[#list + 1] = o end
    end
    return list
end

-- The same for a class known by name only: its path is learned from the first widget a search by
-- name finds (that search is the slow one, and is made at most every two seconds until it finds).
local widgetPath, widgetTried = {}, {}
function Core.widgetsNamed(name, all)
    local path = widgetPath[name]
    if path then
        local list = Core.widgets(path, all)
        if list then return list end
    end
    local now = os.clock()
    if now - (widgetTried[name] or -10) < 2 then return {} end
    widgetTried[name] = now
    local list = {}
    for _, w in ipairs(FindAllOf(name) or {}) do
        if Core.valid(w) then
            list[#list + 1] = w
            if not widgetPath[name] then
                pcall(function() widgetPath[name] = w:GetClass():GetFullName():match("^%S+%s+(.*)$") end)
            end
        end
    end
    return list
end

function Core.statics() return Core.object("/Script/Engine.Default__GameplayStatics") end
function Core.system() return Core.object("/Script/Engine.Default__KismetSystemLibrary") end

-- Where the classes that are looked up by name live. With its path a class's actors are
-- asked from the world's own list (a fraction of a millisecond); searching by name walks
-- every object of the engine (thirty to forty). Paths of other actor classes are learned
-- the first time one is found.
local classPath = {
    playerCharacterBP_C = "/Game/Player/playerCharacterBP.playerCharacterBP_C",
    statisticsManager_C = "/Game/Interactive/statisticsManager.statisticsManager_C",
    mainComputer_C = "/Game/Interactive/mainComputer.mainComputer_C",
    questManager_C = "/Game/WorldControlers/questManager.questManager_C",
    salesManager_C = "/Game/WorldControlers/salesManager.salesManager_C",
    policeManager_C = "/Game/WorldControlers/policeManager.policeManager_C",
    dayTimeControler_C = "/Game/WorldControlers/dayTimeControler.dayTimeControler_C",
    BP_WorldTimeAndConditions_C = "/Game/WorldControlers/BP_WorldTimeAndConditions.BP_WorldTimeAndConditions_C",
    gangManager_C = "/Game/WorldControlers/Gangs/gangManager.gangManager_C",
    ballenaClubManager_C = "/Game/WorldControlers/Gangs/ballenaClubManager.ballenaClubManager_C",
    populationManager_C = "/Game/Skeletal/NPC/StreetPopulation/populationManager.populationManager_C",
    contactsManager_C = "/Game/Player/Telephone/contactsManager.contactsManager_C",
    saleAreaManager_C = "/Game/TerritorySpraying/saleAreaManager.saleAreaManager_C",
    difficultyManager_C = "/Game/Difficulty/difficultyManager.difficultyManager_C",
    psychedelicGangManager_C = "/Game/PsychedelicGang/psychedelicGangManager.psychedelicGangManager_C",
}
local function slowSearch(className)
    local a = Core.profile and os.clock()
    local first = FindFirstOf(className)
    if a then Core.mark("search " .. className, os.clock() - a) end
    if Core.alive(first) then return first end
    for _, obj in ipairs(FindAllOf(className) or {}) do
        if Core.alive(obj) then return obj end
    end
    return nil
end

-- The living actors of a class given by path, without needing to know the player (this
-- is what finds the player). Second result: false when the class is not loaded at all
-- (then nothing of it exists), nil when the question could not be asked.
local gameViewport
local function quickActors(path)
    local class = StaticFindObject(path)
    if not Core.valid(class) then return nil, false end
    local gs, vp = Core.statics(), gameViewport()
    if not gs or not vp then return nil, nil end
    local out = {}
    if not pcall(function() gs:GetAllActorsOfClass(vp, class, out) end) then return nil, nil end
    local raw = out
    if #raw == 0 and type(out.OutActors) == "table" then raw = out.OutActors end
    local list = {}
    for _, a in ipairs(raw) do
        local actor = a
        if type(a) == "userdata" and a.IsValid == nil and a.get then
            local okg, v = pcall(function() return a:get() end)
            actor = okg and v or nil
        end
        if actor ~= nil and Core.alive(actor) then list[#list + 1] = actor end
    end
    return list, true
end

local function search(className)
    local path = classPath[className]
    if path then
        -- By path the answer is that of the world being played. (By name the engine also
        -- hands out what is left of the world before, while a load is under way.)
        local list, asked = quickActors(path)
        if asked ~= nil then return list and list[1] or nil end
    end
    local obj = slowSearch(className)
    if obj and not path then
        pcall(function()
            local actorClass = Core.object("/Script/Engine.Actor")
            if actorClass and obj:IsA(actorClass) then
                local full = obj:GetClass():GetFullName()
                classPath[className] = full:match("%s(/.+)$")
            end
        end)
    end
    return obj
end

gameViewport = function()
    if viewport ~= nil and viewport:IsValid() then return viewport end
    viewport = nil
    local engine = FindFirstOf("GameEngine")
    if not Core.valid(engine) then return nil end
    local ok, vp = pcall(function() return engine.GameViewport end)
    if ok and Core.valid(vp) then viewport = vp end
    return viewport
end
Core.viewport = gameViewport

-- The player's character, or nil at the main menu.
function Core.player()
    local vp, gs = gameViewport(), Core.statics()
    local controlled = 0
    if vp and gs then
        local ok, pawn = pcall(function() return gs:GetPlayerPawn(vp, 0) end)
        if ok and Core.valid(pawn) then
            local okc, name = pcall(function() return pawn:GetClass():GetFName():ToString() end)
            if okc and name == PLAYER_CLASS then
                slowPlayer = nil
                if Core.alive(pawn) then return pawn end
                return nil
            end
            controlled = pawn:GetAddress()
        end
    end
    -- No pawn, or another one is controlled (the intro, sitting on a bench, peeking out of
    -- a sewer exit, the main menu): search. The answer is kept for as long as that same
    -- pawn is controlled, five seconds at most (one second when there is no pawn at all).
    local now = os.clock()
    local s = slowPlayer
    if s and s.controlled == controlled and now - s.at < (controlled ~= 0 and 5 or 1) then
        if s.obj == nil then return nil end
        if Core.alive(s.obj) then return s.obj end
    end
    local obj = search(PLAYER_CLASS)
    slowPlayer = { obj = obj, at = now, controlled = controlled }
    return obj
end

-- Forgets what was looked up; for `seconds` afterwards results are trusted for one second
-- only (a load destroys the managers and creates new ones a few seconds later).
function Core.flush(seconds)
    found, missing, slowPlayer = {}, {}, nil
    if seconds then unsettledUntil = os.clock() + seconds end
end

function Core.find(className)
    if className == PLAYER_CLASS then return Core.player() end
    local now = os.clock()
    local player = Core.player()
    local owner = player and player:GetAddress() or 0
    local c = found[className]
    if c and c.owner == owner then
        local fresh = (owner ~= 0 and now >= unsettledUntil) or now - c.at < 1
        if fresh and Core.alive(c.obj) then return c.obj end
        found[className] = nil
    end
    local m = missing[className]
    if m and m.owner == owner and now - m.at < ((owner ~= 0 and now >= unsettledUntil) and 12 or 2) then return nil end
    local obj = search(className)
    if obj then
        found[className], missing[className] = { obj = obj, owner = owner, at = now }, nil
    else
        found[className], missing[className] = nil, { owner = owner, at = now }
    end
    return obj
end

-- A Blueprint class object, kept for as long as the same player character exists (its
-- class stays loaded while the world that uses it is).
local classes = {}

function Core.class(path)
    local player = Core.player()
    local owner = player and player:GetAddress() or 0
    local c = classes[path]
    if c and c.owner == owner and owner ~= 0 and c.obj:IsValid() then return c.obj end
    local obj = StaticFindObject(path)
    if not Core.valid(obj) then
        classes[path] = nil
        return nil
    end
    classes[path] = { obj = obj, owner = owner }
    return obj
end

-- Every living actor of a class (and its subclasses), asked from the engine's own list of
-- the world's actors: a fraction of a millisecond where FindAllOf takes 40. Returns nil
-- when that is not possible (the caller then falls back to FindAllOf).
function Core.actors(path)
    local class, gs, vp = Core.class(path), Core.statics(), gameViewport()
    if not class or not gs or not vp then return nil end
    local out = {}
    local ok = pcall(function() gs:GetAllActorsOfClass(vp, class, out) end)
    if not ok then return nil end
    local raw = out
    if #raw == 0 and type(out.OutActors) == "table" then raw = out.OutActors end
    local list = {}
    for _, a in ipairs(raw) do
        local actor = a
        if type(a) == "userdata" and a.IsValid == nil and a.get then
            local okg, v = pcall(function() return a:get() end)
            actor = okg and v or nil
        end
        if actor ~= nil and Core.alive(actor) then list[#list + 1] = actor end
    end
    return list
end

-- Switches the profiler on, including the three global lookups.
function Core.profileOn()
    Core.profile = {}
    if Core.profileWrapped then return end
    Core.profileWrapped = true
    for _, name in ipairs({ "FindFirstOf", "FindAllOf", "StaticFindObject" }) do
        local real = _G[name]
        _G[name] = function(...)
            if not Core.profile then return real(...) end
            local a = os.clock()
            local r = real(...)
            local arg = tostring((...))
            local took = os.clock() - a
            Core.mark(name .. " " .. (name == "StaticFindObject" and "(all)" or arg), took)
            if name == "StaticFindObject" then Core.mark("  lookup " .. (arg:match("[^/.:]+$") or arg), took) end
            return r
        end
    end
end

function Core.fileSize(path)
    local f = io.open(path, "rb")
    if not f then return 0 end
    local size = f:seek("end") or 0
    f:close()
    return size
end

-- True when the given sync feature is switched on in config.lua (default on).
function Core.enabled(feature)
    local sync = Core.config.Sync
    return not sync or sync[feature] ~= false
end

-- True when a switch of the EXPERIMENTAL or TWEAKS page of MOD OPTIONS is on (the
-- Experimental table of config.lua). The features are listed in coop/experimental.lua.
-- Without a word in config.lua a feature is off, the ones of SWITCH_ON are on. ALWAYS: what
-- has left the list and is part of the mod now (a word left in config.lua does nothing).
Core.SWITCH_ON = { DeliveryList = true, ClientMarks = true, AutoMark = true, DanceFloor = true, KowloonLocator = true, AreaSounds = true }
Core.ALWAYS = { UseWithF = true, PlayerStacking = true }
function Core.switchDefault(feature) return Core.SWITCH_ON[feature] == true end
function Core.experimental(feature)
    if Core.ALWAYS[feature] then return true end
    local e = Core.config.Experimental
    local v = nil
    if type(e) == "table" then v = e[feature] end
    if v == nil then return Core.SWITCH_ON[feature] == true end
    return v == true
end

---------------------------------------------------------------- hooks

-- Blueprint classes can be loaded late and reloaded between sessions, so each hook is
-- (re)registered whenever its function object appears or changes.
local Hooks = { list = {} }
Core.Hooks = Hooks

-- fn(context, params...) is called for every call of the Blueprint function at `path`.
-- UE4SS runs it after the function has returned on this engine version. `path` can be a
-- list of paths: the first function that exists is hooked (the game's UE 4.27 build renamed
-- some of its Blueprint functions, "renderContacts" became "Render Contacts").
function Hooks.add(path, fn, onRegistered)
    Hooks.list[#Hooks.list + 1] = { path = path, fn = fn, onRegistered = onRegistered }
end

local function ensureOne(h)
    local path, fn = h.path, nil
    if type(path) == "table" then
        for _, p in ipairs(path) do
            fn = StaticFindObject(p)
            if Core.valid(fn) then path = p break end
        end
    else
        fn = StaticFindObject(path)
    end
    if not Core.valid(fn) then return end
    local addr = fn:GetAddress()
    if h.addr == addr then return end
    -- the registration made for the function object of an earlier world goes first
    if h.pre ~= nil and UnregisterHook then pcall(UnregisterHook, h.at or path, h.pre, h.post) end
    h.pre, h.post, h.at = nil, nil, path
    h.gen = (h.gen or 0) + 1
    local gen = h.gen
    local callback = function(...)
        if h.gen ~= gen then return end
        local was = Core.running
        Core.running = h.fn
        local onRun = Core.onRun
        if onRun then onRun(h.fn) end
        local ok, e = xpcall(h.fn, debug.traceback, ...)
        Core.running = was
        if onRun then onRun(was) end
        if not ok then Core.log("Hook error in %s: %s", path, tostring(e)) end
    end
    local ok, pre, post = pcall(RegisterHook, path, callback, function() end)
    if ok then
        h.addr = addr
        if type(pre) == "number" then h.pre, h.post = pre, post end
        if h.onRegistered then pcall(h.onRegistered) end
        Core.vlog("Hooked %s", path)
    else
        Core.log("Could not hook %s: %s", path, tostring(pre))
    end
end

-- obj:name(...) with the first of `names` the object has (Blueprint functions the game's
-- UE 4.27 build renamed: { "renderContacts", "Render Contacts" }).
function Core.callFirst(obj, names, ...)
    local args = table.pack(...)
    local last = nil
    for _, name in ipairs(names) do
        local ok, r = pcall(function() return obj[name](obj, table.unpack(args, 1, args.n)) end)
        if ok then return r end
        last = tostring(r)
        -- only "there is no such function" moves on to the next name
        if not (last:find("TrivialObject", 1, true) or last:find("a nil value", 1, true)) then error(r, 0) end
    end
    error(last, 0)
end

-- Looking a function up costs several milliseconds, so only a few hooks are looked at per
-- call: every hook twice over after the world has changed (classes are loaded again then),
-- otherwise one of the hooks that could not be registered yet.
local cursor, round, lastOwner, lastWaiting = 0, 0, nil, 0

function Hooks.ensure()
    local n = #Hooks.list
    if n == 0 then return end
    local player = Core.player()
    local owner = player and player:GetAddress() or 0
    if owner ~= lastOwner then
        lastOwner = owner
        round = n * 2
        for _, h in ipairs(Hooks.list) do h.absent = nil end
    end
    if round > 0 then
        for _ = 1, math.min(2, round) do
            cursor = cursor % n + 1
            round = round - 1
            ensureOne(Hooks.list[cursor])
        end
        return
    end
    -- A lookup that finds nothing is the slow kind (about fifty milliseconds): one every
    -- few seconds was a hitch every few seconds for as long as any function was missing.
    -- A function of a class that is loaded but does not have it (a function of the game's
    -- other engine version) is not asked for again in this world; one whose class is not
    -- loaded yet is asked for by its class, one hook at a time and seldom.
    local now = os.clock()
    if now - lastWaiting < 8 then return end
    lastWaiting = now
    for _ = 1, n do
        cursor = cursor % n + 1
        local h = Hooks.list[cursor]
        if not h.addr and not h.absent then
            local first = type(h.path) == "table" and h.path[1] or h.path
            local class = type(first) == "string" and first:match("^(.-):") or nil
            if class and not Core.valid(StaticFindObject(class)) then return end
            ensureOne(h)
            if not h.addr and class then h.absent = true end
            return
        end
    end
end

---------------------------------------------------------------- timers and tick

local timers = {}
local tickers = {}

-- The first run comes at a random point between one and two intervals from now: the files
-- all start their timers in the same moment, and on the same phase about a hundred of them
-- ran in one frame every two seconds.
function Core.every(seconds, fn)
    timers[#timers + 1] = { interval = seconds, at = os.clock() + seconds * (1 + math.random()), fn = fn }
end

function Core.after(seconds, fn)
    timers[#timers + 1] = { at = os.clock() + seconds, fn = fn }
end

-- fn(dt) runs on every main tick (about 30 times a second) on the game thread.
function Core.onTick(fn)
    tickers[#tickers + 1] = fn
end

local lastTick = os.clock()

function Core.where(fn)
    local i = debug.getinfo(fn, "S")
    return (i.short_src:match("[^/\\]+$") or "?") .. ":" .. tostring(i.linedefined)
end

function Core.runTick()
    local now = os.clock()
    local dt = now - lastTick
    lastTick = now
    local profiling = Core.profile ~= nil
    local onRun = Core.onRun
    for _, fn in ipairs(tickers) do
        local a = profiling and os.clock()
        Core.running = fn
        if onRun then onRun(fn) end
        local ok, e = xpcall(fn, debug.traceback, dt)
        Core.running = nil
        if a then Core.mark("tick " .. Core.where(fn), os.clock() - a) end
        if not ok then Core.log("Tick error: %s", tostring(e)) end
    end
    if profiling then Core.mark("WHOLE TICK (tickers)", os.clock() - now) end
    local i = 1
    while i <= #timers do
        local t = timers[i]
        if now >= t.at then
            if t.interval then t.at = now + t.interval else table.remove(timers, i) i = i - 1 end
            local a = profiling and os.clock()
            Core.running = t.fn
            if onRun then onRun(t.fn) end
            local ok, e = xpcall(t.fn, debug.traceback)
            Core.running = nil
            if a then Core.mark((t.interval and "every " or "after ") .. Core.where(t.fn), os.clock() - a) end
            if not ok then Core.log("Timer error: %s", tostring(e)) end
        end
        i = i + 1
    end
    if onRun then onRun(nil) end
end

return Core
