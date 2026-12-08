-- DDS Scout: keys, console command and the loop. What it does is in scout.lua (flying) and
-- build.lua / catalog.lua (build mode).
--
-- Keys (change them here; the names are UE4SS's, listed at the end of Mods/Keybinds/Scripts/main.lua):
local KEYS = {
    Fly = "F2",            -- take off / land where you are
    Back = "F3",           -- back to where you took off
    Note = "F4",           -- write the place and what you look at to notes.txt
    Triggers = "F5",       -- collision (and with it every trigger) off / on while flying
    Levels = "HOME",       -- load every level of the map for this flight (going back undoes it)
    Faster = "PAGE_UP",
    Slower = "PAGE_DOWN",
    Build = "F1",          -- build mode on / off
    Day = "END",           -- midday, rain and fog gone
}
-- While flying: W A S D along the view, Space up, Left Ctrl down, Left Shift fast, Left Alt
-- slow (engine key names, in S.config of scout.lua). The keys of build mode are read from the
-- game's input while it is on (engine key names, in B.config of build.lua).

local S = require("scout")

-- With a file play.txt in the mod's folder the Scout only shows its layout: no keys, no console,
-- no tool screen (how it is handed to players, who are to play in the layout and not change it).
local PLAY = false
do
    local f = io.open(S.dir .. "/play.txt", "r")
    if f then f:close() PLAY = true end
end
S.playOnly = PLAY

local function safely(what, fn, ...)
    local ok, e = xpcall(fn, debug.traceback, ...)
    if not ok then S.log("%s failed: %s", what, tostring(e)) end
end

-- The catalog is open (and a search is being typed in it).
local function catalogOpen()
    local C = S.build and S.build.catalog
    if not C or not C.isOpen() then return false, false end
    return true, C.state().typing == true
end

local function bind(what, fn)
    if PLAY then return end
    local key = Key[KEYS[what]]
    if not key then
        S.log("unknown key '%s' for %s", tostring(KEYS[what]), what)
        return
    end
    -- key callbacks arrive on UE4SS's input thread; UE4SS sees keys even while a search is
    -- typed, so they are left alone then
    RegisterKeyBind(key, function()
        ExecuteInGameThread(function()
            local open, typing = catalogOpen()
            if typing then return end
            if open and (what == "Levels" or what == "Faster" or what == "Slower") then return end
            safely(what, fn)
        end)
    end)
end

-- (in build mode PgUp and PgDn lift and lower the piece in hand or the one selected)
local function speedKeysFree()
    local B = S.build
    return not (B and B.on and B.target())
end

bind("Fly", S.toggle)
bind("Back", S.back)
bind("Note", function() S.note() end)
bind("Triggers", S.triggers)
bind("Levels", S.allLevels)
bind("Day", function() S.setHour(12) end)
bind("Faster", function() if S.flying and speedKeysFree() then S.faster(1) end end)
bind("Slower", function() if S.flying and speedKeysFree() then S.faster(-1) end end)
if S.build and not PLAY then
    bind("Build", S.build.toggle)
    -- Escape while a search is typed in the catalog: the search is left (the text box itself
    -- ignores Escape, and the game gets no keys while it is typed in)
    RegisterKeyBind(Key.ESCAPE, function()
        ExecuteInGameThread(function()
            safely("escape", function() if S.build.catalog then S.build.catalog.escape() end end)
        end)
    end)
end

local BUILD_HELP = "scout build | scout catalog | scout layout NAME | scout layouts | scout show | scout hide | scout save | scout clear"
    .. " | scout put MESH | scout lamp | scout pos X Y Z | scout rot PITCH YAW ROLL | scout size S [SY SZ] | scout undo | scout redo | scout group [NAME] | scout ungroup | scout model NAME | scout models | scout take MODEL"
    .. " | scout tools | scout lock | scout unlock | scout saveas NAME | scout police on/off | scout skip HOURS [MINUTES] | scout dealer LEVEL | scout bank AMOUNT | scout cash [AMOUNT] | scout areas | scout respect AREA N"

-- Console: scout | scout goto X Y Z | scout level NAME | scout levels | scout all | scout speed N | scout note some words | scout back
-- | scout day | scout night | scout time HOUR [MINUTE]
-- and the build mode's: see BUILD_HELP
RegisterConsoleCommandHandler("scout", function(_, params, out)
    local cmd = (params[1] or "fly"):lower()
    local function say(text)
        S.log("%s", text)
        pcall(function() out:Log("[Scout] " .. text) end)
    end
    if PLAY then return true end
    ExecuteInGameThread(function()
        safely("console", function()
            local B = S.build
            local n2, n3, n4 = tonumber(params[2]), tonumber(params[3]), tonumber(params[4])
            if cmd == "fly" then
                S.toggle()
            elseif cmd == "back" then
                S.back()
            elseif cmd == "goto" and n2 and n3 and n4 then
                S.goTo(n2, n3, n4)
            elseif cmd == "level" and params[2] then
                if not S.goToLevel(params[2]) then say("no level like '" .. params[2] .. "' in levels.txt") end
            elseif cmd == "levels" then
                local _, names = S.levelBoxes()
                say(table.concat(names, "  "))
            elseif cmd == "all" then
                S.allLevels()
            elseif cmd == "speed" and n2 then
                S.speed = math.max(S.config.SpeedMin, math.min(S.config.SpeedMax, n2))
            elseif cmd == "day" then
                S.setHour(12)
            elseif cmd == "night" then
                S.setHour(23)
            elseif cmd == "time" and n2 then
                S.setHour(n2, n3)
            elseif cmd == "note" then
                S.note(table.concat(params, " ", 2))
            elseif not B then
                say("scout | scout goto X Y Z | scout level NAME | scout levels | scout all | scout speed N | scout note words | scout back | scout day | scout night | scout time H [M]")
            -- build mode
            elseif cmd == "build" then
                B.toggle()
            elseif cmd == "catalog" then
                if B.catalog then B.catalog.open() end
            elseif cmd == "layout" and params[2] then
                B.open(params[2])
            elseif cmd == "layouts" then
                local names = B.layouts()
                say(#names > 0 and table.concat(names, "  ") or "no layouts yet")
            elseif cmd == "show" then
                B.show(true)
            elseif cmd == "hide" then
                B.show(false)
            elseif cmd == "save" then
                say(B.save() and ("saved " .. B.layout.name) or "could not save")
            elseif cmd == "clear" then
                B.clear()
            elseif cmd == "put" and params[2] then
                local wanted = params[2]
                local path = wanted:find("/", 1, true) and wanted or nil
                if not path and B.catalog then
                    -- by name: the shortest catalog name that holds the words
                    local list = B.catalog.entries() or {}
                    local best = nil
                    for _, e in ipairs(list) do
                        if e.key:find(wanted:lower(), 1, true) and (not best or #e.name < #best.name) then best = e end
                    end
                    path = best and best.path
                end
                if not path then say("no mesh like '" .. wanted .. "'") return end
                if not path:find(".", 1, true) then path = path .. "." .. path:match("[^/]+$") end
                B.take({ kind = "mesh", mesh = path })
            elseif cmd == "lamp" then
                B.take({ kind = "light" })
            elseif cmd == "pos" and n2 and n3 and n4 then
                B.set(B.target(), { x = n2, y = n3, z = n4 })
            elseif cmd == "rot" and n2 and n3 and n4 then
                B.set(B.target(), { pitch = n2, yaw = n3, roll = n4 })
            elseif cmd == "size" and n2 then
                local t = B.target()
                if t and t.kind ~= "light" then B.set(t, { sx = n2, sy = n3 or n2, sz = n4 or n2 }) end
            elseif cmd == "model" and params[2] then
                B.saveModel(B.sel, params[2])
            elseif cmd == "models" then
                local names = B.models()
                say(#names > 0 and table.concat(names, "  ") or "no models yet")
            elseif cmd == "take" and params[2] then
                B.takeModel(params[2])
            elseif cmd == "group" then
                B.group(params[2])
            elseif cmd == "ungroup" then
                B.ungroup(B.sel)
            elseif cmd == "tools" then
                if B.tools then B.tools.toggle() end
            elseif cmd == "lock" or cmd == "unlock" then
                B.lockPiece(B.sel or B.hover, cmd == "lock")
            elseif cmd == "police" and params[2] and B.tools then
                B.tools.setPolice(params[2]:lower() == "off")
                say(S.policeOff and "the police are off" or "the police are on")
            elseif cmd == "skip" and n2 and B.tools then
                B.tools.skip(n2, n3 or 0)
            elseif cmd == "dealer" and n2 and B.tools then
                B.tools.setLevel(n2)
                say("dealer level " .. tostring(B.tools.level()))
            elseif cmd == "bank" and n2 and B.tools then
                B.tools.setBank(n2)
            elseif cmd == "cash" and B.tools then
                say(tostring(B.tools.cash(n2)) .. " into the pockets")
            elseif cmd == "respect" and params[2] and n3 and B.tools then
                if not B.tools.setRespect(params[2]:upper(), n3) then say("no area '" .. params[2] .. "' (scout areas lists them)") end
            elseif cmd == "areas" and B.tools then
                local out = {}
                for _, a in ipairs(B.tools.areas()) do out[#out + 1] = string.format("%s %.0f", a.id, a.respect) end
                say(table.concat(out, "  "))
            elseif cmd == "saveas" and params[2] then
                B.saveAs(params[2])
            elseif cmd == "undo" then
                B.undo()
            elseif cmd == "redo" then
                B.redo()
            else
                say("scout | scout goto X Y Z | scout level NAME | scout levels | scout all | scout speed N | scout note words | scout back | scout day | scout night | scout time H [M]")
                say(BUILD_HELP)
            end
        end)
    end)
    return true
end)

local last = os.clock()
local frames, since = 0, os.clock()
LoopInGameThreadWithDelay(1, function()
    local now = os.clock()
    local dt = now - last
    last = now
    frames = frames + 1
    if since and now - since >= 20 then
        S.log("loop: %.0f calls a second", frames / (now - since))
        since = nil
    end
    safely("frame", S.frame, dt)
    return false
end)

if PLAY then S.log("play.txt is there: the layout is built, keys, console and tool screen are off") end
if not PLAY then S.log("ready: %s flies, %s goes back, %s writes a note (notes.txt in %s), %s build mode, Backspace the tool screen", KEYS.Fly, KEYS.Back, KEYS.Note, S.dir, KEYS.Build) end
