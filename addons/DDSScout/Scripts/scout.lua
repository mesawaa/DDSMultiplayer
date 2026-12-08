-- DDS Scout: fly through the map to look at places that cannot be walked to.
--
-- How it flies: the player's character is taken out of the game's movement (movement mode
-- "none") and put at a new place every frame, without a sweep, so nothing stops it. Its
-- collision stays as it is. That matters: the game shows a building's furniture only while
-- a player with collision is inside, and its area triggers answer to the same thing; a
-- camera without collision sees empty shells. "Triggers off" (a key) switches the
-- collision off for places where a trigger gets in the way.
--
-- Nothing here is written into a save. A game saved while flying is saved where the
-- character is at that moment, so go back (the "back" key) before saving.
--
-- Interiors are separate levels the game loads only near the player. "Every level" (a key)
-- loads them all for the flight; going back puts them as they were. Where each level is:
-- levels.txt in the mod's folder.

local S = {}

S.config = {
    Speed = 1200,          -- units a second (100 units = 1 m); the walking speed is about 300
    SpeedMin = 50,
    SpeedMax = 40000,
    SpeedStep = 1.5,       -- one press of the speed keys multiplies or divides by this
    FastFactor = 4,        -- while the fast key is held
    SlowFactor = 0.2,      -- while the slow key is held
    ReadoutEvery = 0.2,    -- seconds between two looks at what is in front
    -- names of the engine's keys, read while flying
    Forward = "W", Back = "S", Left = "A", Right = "D",
    Up = "SpaceBar", Down = "LeftControl", Fast = "LeftShift", Slow = "LeftAlt",
}

local MOVE_NONE, MOVE_WALKING = 0, 1
local COLLAPSED, NO_HIT = 1, 3
local PLAYER_CLASS = "playerCharacterBP_C"

local function valid(o)
    return o ~= nil and type(o) == "userdata" and o.IsValid ~= nil and o:IsValid()
end

local function alive(actor)
    if not valid(actor) then return false end
    local ok, dying = pcall(function() return actor.bActorIsBeingDestroyed end)
    return not (ok and dying == true)
end

local function here()
    local src = debug.getinfo(1, "S").source:gsub("^@", ""):gsub("\\", "/")
    return (src:match("^(.*)/[Ss]cripts/[^/]+$")) or "."
end
S.dir = here()

function S.log(fmt, ...)
    local line = string.format(fmt, ...)
    print("[DDSScout] " .. line .. "\n")
end

---------------------------------------------------------------- the engine's objects

local cache = {}
local function object(path)
    local o = cache[path]
    if o ~= nil and o:IsValid() then return o end
    o = StaticFindObject(path)
    if valid(o) then cache[path] = o return o end
    cache[path] = nil
    return nil
end
local function statics() return object("/Script/Engine.Default__GameplayStatics") end
local function system() return object("/Script/Engine.Default__KismetSystemLibrary") end

local viewport = nil
local function gameViewport()
    if viewport ~= nil and viewport:IsValid() then return viewport end
    viewport = nil
    local engine = FindFirstOf("GameEngine")
    if not valid(engine) then return nil end
    local ok, vp = pcall(function() return engine.GameViewport end)
    if ok and valid(vp) then viewport = vp end
    return viewport
end

-- The player's own character while it is the one being controlled; nil otherwise (main
-- menu, intro, sitting on a bench, looking at a flat to rent).
function S.player()
    local vp, gs = gameViewport(), statics()
    if not vp or not gs then return nil end
    local ok, pawn = pcall(function() return gs:GetPlayerPawn(vp, 0) end)
    if not ok or not alive(pawn) then return nil end
    local okc, name = pcall(function() return pawn:GetClass():GetFName():ToString() end)
    if not okc or name ~= PLAYER_CLASS then return nil end
    return pawn
end

local function controller(player)
    local pc = nil
    pcall(function() pc = player:GetController() end)
    return valid(pc) and pc or nil
end

local function paused()
    local vp, gs = gameViewport(), statics()
    local ok, p = pcall(function() return gs:IsGamePaused(vp) end)
    return ok and p == true
end

---------------------------------------------------------------- keys

local keys = {}
-- Is the key held? (Replaced by tests.)
function S.keyDown(pc, name)
    local key = keys[name]
    if not key then
        key = { KeyName = FName(name) }
        keys[name] = key
    end
    local ok, down = pcall(function() return pc:IsInputKeyDown(key) end)
    return ok and down == true
end

---------------------------------------------------------------- looking at things

local BLACK = { R = 0, G = 0, B = 0, A = 0 }

-- A line through the world; what it meets first, or nil. `complex` asks for the shapes
-- that are drawn rather than the simple ones things collide with.
local function trace(context, from, to, complex)
    local hit = {}
    local ok, was = pcall(function()
        return system():LineTraceSingle(context, from, to, 0, complex, {}, 0, hit, true, BLACK, BLACK, 0.0)
    end)
    if not ok or not was then return nil end
    return hit
end

local function name(obj) return obj:GetFName():ToString() end

-- What a hit is: { distance, x, y, z, actor, class, level, part, mesh }.
local function describe(hit)
    local d = {}
    pcall(function() d.distance = hit.Distance end)
    pcall(function() d.x, d.y, d.z = hit.ImpactPoint.X, hit.ImpactPoint.Y, hit.ImpactPoint.Z end)
    pcall(function()
        local actor = hit.Actor:Get()
        if not valid(actor) then return end
        d.actor = name(actor)
        d.class = name(actor:GetClass())
        pcall(function() d.level = name(actor:GetOuter():GetOuter()) end)
    end)
    pcall(function()
        local part = hit.Component:Get()
        if not valid(part) then return end
        d.part = name(part)
        local meshClass = object("/Script/Engine.StaticMeshComponent")
        if meshClass and part:IsA(meshClass) then
            local mesh = part.StaticMesh
            if valid(mesh) then d.mesh = (mesh:GetFullName():match("%s(.+)$")) end
        end
    end)
    return d
end

local function eye(player, pc)
    local at, rot = nil, nil
    pcall(function()
        local cam = pc.PlayerCameraManager
        at, rot = cam:GetCameraLocation(), cam:GetCameraRotation()
    end)
    if not at or not rot then
        at, rot = player:K2_GetActorLocation(), pc:GetControlRotation()
    end
    return { X = at.X, Y = at.Y, Z = at.Z }, { Pitch = rot.Pitch, Yaw = rot.Yaw }
end

local function direction(rot)
    local p, y = math.rad(rot.Pitch), math.rad(rot.Yaw)
    return math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p)
end

-- What is in front of the camera, within 500 m.
local function lookingAt(player, pc)
    local at, rot = eye(player, pc)
    local x, y, z = direction(rot)
    local hit = trace(player, at, { X = at.X + x * 50000, Y = at.Y + y * 50000, Z = at.Z + z * 50000 }, true)
    return hit and describe(hit) or nil
end

-- How far it is from the camera to the first thing in six directions (nil: nothing within
-- 200 m), and from them the size of the room one is in.
local function room(player, pc)
    local at = eye(player, pc)
    local function far(dx, dy, dz)
        local hit = trace(player, at, { X = at.X + dx * 20000, Y = at.Y + dy * 20000, Z = at.Z + dz * 20000 }, true)
        local d = nil
        if hit then pcall(function() d = hit.Distance end) end
        return d
    end
    local r = { xp = far(1, 0, 0), xm = far(-1, 0, 0), yp = far(0, 1, 0), ym = far(0, -1, 0), up = far(0, 0, 1), down = far(0, 0, -1) }
    return r
end

---------------------------------------------------------------- the readout

local hud = nil            -- widgets on the game's own HUD
local failedFor = nil
local toast = { text = nil, till = 0 }

local function className(obj) return obj:GetClass():GetFName():ToString() end

local function findWidget(widget, class, depth)
    if not valid(widget) or depth > 7 then return nil end
    if className(widget) == class then return widget end
    local n = 0
    pcall(function() n = widget:GetChildrenCount() end)
    for i = 0, n - 1 do
        local found = findWidget(widget:GetChildAt(i), class, depth + 1)
        if found then return found end
    end
    return nil
end

local function build(widget)
    local tree = widget.WidgetTree
    local root = tree.RootWidget
    local canvas = findWidget(root, "CanvasPanel", 0)
    if not canvas then error("the HUD has no canvas") end
    local fontOf = findWidget(root, "TextBlock", 0)
    local function new(kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end
    local h = { address = widget:GetAddress() }
    h.panel = new("Border")
    h.panel:SetBrushColor({ R = 0, G = 0, B = 0, A = 0.62 })
    h.panel:SetPadding({ Left = 14, Top = 9, Right = 16, Bottom = 10 })
    h.text = new("TextBlock")
    if fontOf then
        h.text:SetFont(fontOf.Font)
        local font = h.text.Font
        font.Size = 13
        h.text:SetFont(font)
    end
    h.text:SetColorAndOpacity({ SpecifiedColor = { R = 1, G = 1, B = 1, A = 1 }, ColorUseRule = 0 })
    h.text:SetText(FText(""))
    h.panel:AddChild(h.text)
    local slot = canvas:AddChildToCanvas(h.panel)
    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
    slot:SetAlignment({ X = 0, Y = 0 })
    slot:SetAutoSize(true)
    slot:SetPosition({ X = 28, Y = 28 })
    slot:SetZOrder(45)
    h.panel:SetVisibility(COLLAPSED)
    h.shown, h.last = false, nil
    hud = h
end

local function hudReady(player)
    local widget = nil
    pcall(function() widget = player.HUD end)
    if not valid(widget) then return false end
    local address = widget:GetAddress()
    if hud and hud.address == address and valid(hud.panel) and valid(hud.text) then return true end
    if failedFor == address then return false end
    hud = nil
    local ok, e = xpcall(build, debug.traceback, widget)
    if not ok then
        failedFor = address
        hud = nil
        S.log("the readout could not be built: %s", tostring(e))
        return false
    end
    return true
end

local function show(player, str)
    if not hudReady(player) then return end
    if str == nil then
        if hud.shown then hud.panel:SetVisibility(COLLAPSED) hud.shown = false end
        S.shown = nil
        return
    end
    if str ~= hud.last then
        hud.text:SetText(FText(str))
        hud.last = str
        S.shown = str
    end
    if not hud.shown then hud.panel:SetVisibility(NO_HIT) hud.shown = true end
end

-- A line shown for a few seconds (and written to the log).
function S.say(str, seconds)
    S.log("%s", str)
    toast.text, toast.till = str, os.clock() + (seconds or 4)
end

---------------------------------------------------------------- levels

-- The game keeps its map in 79 levels and loads most of them only around the player.
local function eachLevel(player, fn)
    local list = player:GetWorld().StreamingLevels
    for i = 1, list:GetArrayNum() do
        local level = list[i]
        local label = "?"
        pcall(function() label = level:GetWorldAssetPackageFName():ToString():match("[^/]+$") end)
        fn(level, label)
    end
end

-- Which levels are loaded and shown right now: { name = { loaded, visible } }.
function S.levelStates(player)
    local states = {}
    pcall(eachLevel, player, function(level, label)
        local loaded, visible = false, false
        pcall(function() loaded = level:IsLevelLoaded() == true end)
        pcall(function() visible = level:IsLevelVisible() == true end)
        states[label] = { loaded = loaded, visible = visible }
    end)
    return states
end

function S.restoreLevels(player, states)
    local n = 0
    pcall(eachLevel, player, function(level, label)
        local was = states and states[label]
        if not was then return end
        if not was.visible then level:SetShouldBeVisible(false) end
        if not was.loaded then level:SetShouldBeLoaded(false) n = n + 1 end
    end)
    return n
end

-- Loads and shows every level (but the main menu's scene), so that every interior the game
-- has is there to be looked at. Undone by "back".
function S.allLevels()
    local player = S.player()
    if not player or not S.flying then
        S.say("Take off first: every level is loaded for a flight, and going back puts them back.", 6)
        return false
    end
    local asked, total = 0, 0
    pcall(eachLevel, player, function(level, label)
        total = total + 1
        if label == "mainMenu" then return end
        local loaded = false
        pcall(function() loaded = level:IsLevelLoaded() == true and level:IsLevelVisible() == true end)
        if not loaded then asked = asked + 1 end
        level:SetShouldBeLoaded(true)
        level:SetShouldBeVisible(true)
    end)
    S.opened = true
    S.say(string.format("Every level is being loaded (%d more of %d). Going back puts them back.", asked, total), 6)
    return true
end

-- The list in levels.txt: { name = { n, x0, y0, z0, x1, y1, z1 } }, and the names in order.
function S.levelBoxes()
    local boxes, names = {}, {}
    local f = io.open(S.dir .. "/levels.txt", "r")
    if not f then return boxes, names end
    for line in f:lines() do
        if not line:match("^#") then
            local p = {}
            for field in line:gmatch("[^\t\r]+") do p[#p + 1] = field end
            if p[1] then
                names[#names + 1] = p[1]
                if #p >= 8 then
                    boxes[p[1]:lower()] = { name = p[1], n = tonumber(p[2]), x0 = tonumber(p[3]), y0 = tonumber(p[4]), z0 = tonumber(p[5]),
                        x1 = tonumber(p[6]), y1 = tonumber(p[7]), z1 = tonumber(p[8]) }
                end
            end
        end
    end
    f:close()
    return boxes, names
end

-- Flies to the middle of a level's box. The name may be shortened ("furniture").
function S.goToLevel(wanted)
    local boxes = S.levelBoxes()
    wanted = tostring(wanted or ""):lower()
    if wanted == "" then return false end
    local box = boxes[wanted] or boxes["stream_" .. wanted]
    if not box then
        for key, b in pairs(boxes) do
            if key:find(wanted, 1, true) and (not box or #b.name < #box.name) then box = b end
        end
    end
    if not box then return false end
    if not S.goTo((box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2, (box.z0 + box.z1) / 2 + 100) then return false end
    S.say("At " .. box.name, 4)
    return true, box.name
end

---------------------------------------------------------------- flying

S.flying = nil             -- { address } while in the air
S.home = nil               -- { address, x, y, z, pitch, yaw, levels }: where the first flight began
S.opened = false           -- every level was asked for (until "back")
S.speed = nil
S.ghost = false            -- collision off: no trigger answers, interiors may be empty
S.last = nil               -- what the readout last saw

local function place(player, x, y, z)
    player:K2_SetActorLocation({ X = x, Y = y, Z = z }, false, {}, true)
end

local function position(player)
    local at = player:K2_GetActorLocation()
    return at.X, at.Y, at.Z
end

local function stopFlying(player)
    if S.ghost then pcall(function() player:SetActorEnableCollision(true) end) end
    S.ghost = false
    pcall(function() player.CharacterMovement:SetMovementMode(MOVE_WALKING, 0) end)
    S.flying = nil
end

function S.takeOff()
    local player = S.player()
    if not player then S.log("no character to fly with right now") return false end
    local pc = controller(player)
    if not pc then return false end
    local address = player:GetAddress()
    if not S.home or S.home.address ~= address then
        local x, y, z = position(player)
        local rot = pc:GetControlRotation()
        S.home = { address = address, x = x, y = y, z = z, pitch = rot.Pitch, yaw = rot.Yaw, levels = S.levelStates(player) }
        S.opened = false
    end
    S.flying = { address = address }
    S.speed = S.speed or S.config.Speed
    pcall(function()
        player.CharacterMovement:StopMovementImmediately()
        player.CharacterMovement:SetMovementMode(MOVE_NONE, 0)
    end)
    S.say("Flying. Look where you want to go.")
    return true
end

-- Sets the character down on what is below it and gives it back to the game.
function S.land()
    local player = S.player()
    if not player or not S.flying then S.flying = nil return false end
    local x, y, z = position(player)
    local hit = trace(player, { X = x, Y = y, Z = z }, { X = x, Y = y, Z = z - 200000 }, false)
    local ground, distance = nil, nil
    if hit then pcall(function() ground, distance = hit.ImpactPoint.Z, hit.Distance end) end
    if not ground then
        S.say("Nothing to stand on below here. Fly on, or go back to where you took off.", 6)
        return false
    end
    if distance < 1 then
        S.say("This spot is inside something solid. Fly into open space first.", 6)
        return false
    end
    local half = 88
    pcall(function() half = player.CapsuleComponent:GetScaledCapsuleHalfHeight() end)
    place(player, x, y, ground + half + 4)
    stopFlying(player)
    S.say("Landed.")
    return true
end

function S.toggle()
    if S.flying then return S.land() end
    return S.takeOff()
end

-- Back to where the first flight began, on foot again, the levels as they were there.
function S.back()
    local player = S.player()
    local s = S.home
    if not player or not s or s.address ~= player:GetAddress() then return false end
    place(player, s.x, s.y, s.z)
    pcall(function() controller(player):SetControlRotation({ Pitch = s.pitch, Yaw = s.yaw, Roll = 0 }) end)
    stopFlying(player)
    if S.opened then S.restoreLevels(player, s.levels) end
    S.home, S.opened = nil, false
    S.say("Back where you took off.")
    return true
end

function S.faster(steps)
    local c = S.config
    S.speed = math.max(c.SpeedMin, math.min(c.SpeedMax, (S.speed or c.Speed) * c.SpeedStep ^ (steps or 1)))
    S.say(string.format("Speed %.0f", S.speed), 2)
end
function S.slower() S.faster(-1) end

function S.triggers()
    local player = S.player()
    if not player or not S.flying then return false end
    S.ghost = not S.ghost
    pcall(function() player:SetActorEnableCollision(not S.ghost) end)
    S.say(S.ghost and "Triggers off: nothing notices you, and interiors may be empty." or "Triggers on.", 5)
    return true
end

-- Puts the character somewhere (flying begins if it is not flying yet).
function S.goTo(x, y, z)
    local player = S.player()
    if not player then return false end
    if not S.flying and not S.takeOff() then return false end
    place(player, x, y, z)
    return true
end

-- Sets the game clock to an hour of the current day (the game's own clock, so it is kept if
-- the game is saved) and clears rain and fog. Without an hour: midday.
function S.setHour(hour, minute)
    hour = math.floor(tonumber(hour) or 12) % 24
    minute = math.max(0, math.min(59, math.floor(tonumber(minute) or 0)))
    local clock = FindFirstOf("BP_WorldTimeAndConditions_C")
    if not valid(clock) then S.say("No game clock here.", 3) return false end
    local ok, e = pcall(function()
        clock:SetTime(clock:GetCurrentIntDay(), hour, minute)
        clock:EndRain()
        clock:EndFog()
    end)
    if not ok then S.log("setting the time failed: %s", tostring(e)) return false end
    S.say(string.format("Time %02d:%02d", hour, minute), 2)
    return true
end

---------------------------------------------------------------- left alone by the police

-- While flying or in build mode the police leave the character alone. The game has a flag
-- for that, questManager.ballenaProtection (the day La Ballena's people look after the
-- player): every policeman asks it before he spots, searches or chases the player. It is
-- held on for as long as this lasts and put back as it was afterwards; a chase or search
-- going on when it begins is called off. It is never saved as set here: the save hook below
-- puts it back for the save, and the next frame sets it again.
S.unseen = nil             -- { gen, before } while the flag is held
local unseenAt = 0
local QM_CLASS = "questManager_C"
local POLICE = "/Game/Skeletal/NPC/Policeman/PolicemanBaseClass.PolicemanBaseClass_C"

local function questManager()
    local q = FindFirstOf(QM_CLASS)
    return valid(q) and q or nil
end

local function policemen(player)
    local out = {}
    pcall(function()
        local class = object(POLICE)
        if not class then return end
        local found = {}
        statics():GetAllActorsOfClass(player, class, found)
        local raw = found
        if #raw == 0 and type(found.OutActors) == "table" then raw = found.OutActors end
        for _, a in ipairs(raw) do
            local actor = a
            if type(a) == "userdata" and a.IsValid == nil and a.get then actor = a:get() end
            if alive(actor) then out[#out + 1] = actor end
        end
    end)
    if #out == 0 then
        for _, a in ipairs(FindAllOf("PolicemanBaseClass_C") or {}) do
            if alive(a) then out[#out + 1] = a end
        end
    end
    return out
end

-- Every officer after the player is called off; a search the player was told to stand still
-- for is over. (An arrest already under way is left to the game.)
function S.callOffPolice(player)
    if not player then return 0 end
    local caught = false
    pcall(function() caught = player.beenCaught == true end)
    if caught then return 0 end
    local n = 0
    for _, cop in ipairs(policemen(player)) do
        local after = false
        pcall(function() after = cop.suspectMode == true or cop.alerted == true end)
        if after then
            pcall(function() cop:EndChase(false, false) end)
            n = n + 1
        end
    end
    pcall(function() if player.isControled == true then player.isControled = false end end)
    return n
end

local function unseenWanted()
    return S.flying ~= nil or (S.build ~= nil and S.build.on == true)
end

local function holdUnseen(player)
    local u = S.unseen
    if u and u.gen ~= S.gen then
        -- another world: its quest manager came from the save, nothing to put back
        S.unseen, u = nil, nil
    end
    local want = unseenWanted()
    if not want and not u then return end
    local now = os.clock()
    if now < unseenAt and (want == (u ~= nil)) then return end
    unseenAt = now + 0.5
    local q = questManager()
    if not q then return end
    if want then
        if not u then
            local before = false
            pcall(function() before = q.ballenaProtection == true end)
            S.unseen = { gen = S.gen, before = before }
            S.callOffPolice(player)
        end
        pcall(function() if q.ballenaProtection ~= true then q.ballenaProtection = true end end)
    else
        if not u.before then pcall(function() q.ballenaProtection = false end) end
        S.unseen = nil
    end
end
S.holdUnseen = holdUnseen

pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_SaveToFile", function()
    local u = S.unseen
    if not u or u.before or u.gen ~= S.gen then return end
    local q = questManager()
    if q then pcall(function() q.ballenaProtection = false end) end
    unseenAt = 0
end, function() end)

-- Ends a flight where it began and takes the readout away.
function S.shutdown()
    if S.build then pcall(S.build.shutdown) end
    pcall(S.back)
    pcall(function()
        local u = S.unseen
        if u and not u.before and u.gen == S.gen then
            local q = questManager()
            if q then q.ballenaProtection = false end
        end
        S.unseen = nil
    end)
    pcall(function() if hud and valid(hud.panel) then hud.panel:SetVisibility(COLLAPSED) hud.shown = false end end)
end

---------------------------------------------------------------- notes

local function num(v) return v and string.format("%.0f", v) or "-" end

-- Writes where the character is and what it looks at to notes.txt in the mod's folder.
function S.note(remark)
    local player = S.player()
    local pc = player and controller(player)
    if not pc then return false end
    local x, y, z = position(player)
    local at, rot = eye(player, pc)
    local d = lookingAt(player, pc)
    local r = room(player, pc)
    local lines = {}
    lines[#lines + 1] = string.format("[%s]%s", os.date("%Y-%m-%d %H:%M:%S"), remark and remark ~= "" and ("  " .. remark) or "")
    lines[#lines + 1] = string.format("  character  X %.0f  Y %.0f  Z %.0f", x, y, z)
    lines[#lines + 1] = string.format("  camera     X %.0f  Y %.0f  Z %.0f  yaw %.0f  pitch %.0f", at.X, at.Y, at.Z, rot.Yaw % 360, ((rot.Pitch + 180) % 360) - 180)
    if d then
        lines[#lines + 1] = string.format("  looking at %s (%s), %s away, at X %s  Y %s  Z %s", d.actor or "?", d.class or "?", num(d.distance), num(d.x), num(d.y), num(d.z))
        if d.part then lines[#lines + 1] = "  part       " .. d.part end
        if d.mesh then lines[#lines + 1] = "  mesh       " .. d.mesh end
        if d.level then lines[#lines + 1] = "  level      " .. d.level end
    else
        lines[#lines + 1] = "  looking at nothing within 500 m"
    end
    lines[#lines + 1] = string.format("  free space from the camera: +X %s  -X %s  +Y %s  -Y %s  up %s  down %s", num(r.xp), num(r.xm), num(r.yp), num(r.ym), num(r.up), num(r.down))
    if r.xp and r.xm and r.yp and r.ym and r.up and r.down then
        lines[#lines + 1] = string.format("  room about %.0f x %.0f, %.0f high (100 = 1 m)", r.xp + r.xm, r.yp + r.ym, r.up + r.down)
    end
    local path = S.dir .. "/notes.txt"
    local f = io.open(path, "a")
    if not f then S.say("The note could not be written to " .. path, 6) return false end
    f:write(table.concat(lines, "\n"), "\n\n")
    f:close()
    S.notes = (S.notes or 0) + 1
    S.say(string.format("Note %d written to notes.txt", S.notes), 3)
    return true, lines
end

---------------------------------------------------------------- every frame

local readoutAt = 0

local function readout(player, pc)
    local x, y, z = position(player)
    local _, rot = eye(player, pc)
    local d = S.last
    local out = {}
    out[#out + 1] = string.format("SCOUT   speed %.0f%s%s%s", S.speed, S.unseen and "   police blind" or "", S.ghost and "   triggers off" or "", S.opened and "   every level loaded" or "")
    out[#out + 1] = string.format("X %.0f   Y %.0f   Z %.0f   yaw %.0f   pitch %.0f", x, y, z, rot.Yaw % 360, ((rot.Pitch + 180) % 360) - 180)
    if d and d.actor then
        out[#out + 1] = string.format("%s  (%s)  %s away", d.actor, d.class or "?", num(d.distance))
        if d.mesh then out[#out + 1] = (d.mesh:match("[^/]+$") or d.mesh) end
        if d.level then out[#out + 1] = "level " .. d.level end
    else
        out[#out + 1] = "nothing in front"
    end
    if toast.text then out[#out + 1] = toast.text end
    return table.concat(out, "\n")
end

-- Called on the game thread as often as possible.
function S.frame(dt)
    local now = os.clock()
    if toast.text and now >= toast.till then toast.text = nil end
    local player = S.player()
    if S.flying and (not player or player:GetAddress() ~= S.flying.address) then
        -- another world, or another body is being controlled: the flight is over
        S.flying, S.ghost = nil, false
    end
    if S.home and player and player:GetAddress() ~= S.home.address then S.home, S.opened = nil, false end
    if player then S.noteWorld(player) end
    do
        local ok, e = pcall(holdUnseen, player)
        if not ok and not S.unseenFailed then
            S.unseenFailed = true
            S.log("keeping the police away failed: %s", tostring(e))
        end
    end
    if not player then
        if S.build then S.build.noPlayer() end
        return
    end
    local pc = controller(player)
    if not pc then return end
    local lines = nil
    if S.build then
        local ok, got = xpcall(S.build.frame, debug.traceback, player, pc, dt or 0)
        if ok then
            lines = got
        elseif not S.buildFailed then
            S.buildFailed = true
            S.log("build mode failed: %s", tostring(got))
        end
    end
    if not S.flying then
        if lines and toast.text then lines = lines .. "\n" .. toast.text end
        show(player, lines or toast.text)
        return
    end
    local movement = player.CharacterMovement
    if movement.MovementMode ~= MOVE_NONE then movement:SetMovementMode(MOVE_NONE, 0) end

    if not paused() and not (S.build and S.build.frozen()) then
        local c = S.config
        local function axis(plus, minus)
            return (S.keyDown(pc, plus) and 1 or 0) - (S.keyDown(pc, minus) and 1 or 0)
        end
        local f, r, u = axis(c.Forward, c.Back), axis(c.Right, c.Left), axis(c.Up, c.Down)
        if f ~= 0 or r ~= 0 or u ~= 0 then
            local rot = pc:GetControlRotation()
            local fx, fy, fz = direction(rot)
            local yaw = math.rad(rot.Yaw)
            local dx, dy, dz = f * fx - r * math.sin(yaw), f * fy + r * math.cos(yaw), f * fz + u
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len > 0.001 then
                local speed = S.speed
                if S.keyDown(pc, c.Fast) then speed = speed * c.FastFactor end
                if S.keyDown(pc, c.Slow) then speed = speed * c.SlowFactor end
                local step = speed * math.min(dt or 0, 0.1) / len
                local x, y, z = position(player)
                place(player, x + dx * step, y + dy * step, z + dz * step)
            end
        end
    end

    if now >= readoutAt then
        readoutAt = now + S.config.ReadoutEvery
        S.last = lookingAt(player, pc)
    end
    local text = readout(player, pc)
    if lines then text = text .. "\n\n" .. lines end
    show(player, text)
end

---------------------------------------------------------------- which world

-- A world is told from the next by the address of its UWorld and by its clock (real time
-- starts again near 0 in every new world): an address alone can come back after a load.
-- S.gen counts the worlds; everything made in a world is forgotten when it changes.
S.gen = 0
local seen = { world = nil, real = -1 }

local function stamp(obj)
    local w, rt = nil, nil
    pcall(function() w = obj:GetWorld():GetAddress() end)
    pcall(function() rt = statics():GetRealTimeSeconds(obj) end)
    return w, rt
end

function S.noteWorld(player)
    local w, rt = stamp(player)
    if w == nil then return S.gen end
    if w ~= seen.world or (rt and rt + 0.5 < seen.real) then
        S.gen = S.gen + 1
        hud, failedFor = nil, nil
    end
    seen.world = w
    if rt then seen.real = rt end
    return S.gen
end

-- Is the world of S.gen still there (while no character of ours is controlled: a bench, the
-- main menu)? Asked of the controller there is now, never of anything kept from before.
function S.sameWorld()
    local vp, gs = gameViewport(), statics()
    if not vp or not gs then return false end
    local pc = nil
    pcall(function() pc = gs:GetPlayerController(vp, 0) end)
    if not valid(pc) then return false end
    local w, rt = stamp(pc)
    return w ~= nil and w == seen.world and rt ~= nil and rt + 0.5 >= seen.real, pc
end

-- What build.lua and catalog.lua use of this file.
S.util = { valid = valid, alive = alive, object = object, statics = statics, system = system, controller = controller,
    paused = paused, trace = trace, eye = eye, direction = direction, name = name, position = position }

-- Build mode (build.lua, catalog.lua): placing the game's meshes in the world.
do
    local chunk, err = loadfile(S.dir .. "/Scripts/build.lua")
    if chunk then
        local ok, made = xpcall(function() return chunk()(S) end, debug.traceback)
        if ok then S.build = made else S.log("build mode could not be loaded: %s", tostring(made)) end
    else
        S.log("build mode could not be loaded: %s", tostring(err))
    end
end

return S
