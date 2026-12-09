-- MOD OPTIONS: the mod's own screen for getting a game unstuck, in the game.
--
-- Opened from the pause menu (its MOD OPTIONS entry) or with ModOptionsKey, always on
-- SETTINGS. Its pages:
--
--   SETTINGS  the settings of config.lua, written into that file. Most take effect at
--             once; the Sync switches after a restart (every player should have the same).
--   REPAIR    dealers and clients that stopped answering are put right (coop/clients.lua);
--             draw jars, boxes and bags again; ask for the whole shared state again (a
--             guest from the host, the host for every guest); UNSTUCK, a stuck player
--             moved to the nearest open ground. Under these, QUESTS: the open story steps
--             (and the step of Olivia's wall), each with RELOAD: the step is set up again
--             so that the player can do it (Eddie back on his bench, the first package
--             back in the player's own dead drop, the first clients' orders asked for
--             again, the ATMs switched on, the marker, the task list). Nothing is
--             completed, so nobody is asked.
--   TWEAKS    changes to how the game plays that a player may want or not, each with its
--             switch (the list of coop/experimental.lua, kept like EXPERIMENTAL's).
--
-- Every page's rows stand under group titles (GENERAL, QUESTS, MISC, ...).
--   EXPERIMENTAL  the features that are not fully tested yet (coop/experimental.lua),
--             each with its switch, off until the player switches it on; kept in
--             the Experimental table of config.lua.

local Core = require("core")
local World = require("coop.world")
local Screen = require("coop.screen")
local Keys = require("coop.keys")
local Hud = require("coop.hud")
local Story = require("coop.story")
local Sync = require("coop.sync")
local Experimental = require("coop.experimental")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_OPTIONS_GEN") or 0) + 1
_G.DDSMP_OPTIONS_GEN = GEN
local function live() return rawget(_G, "DDSMP_OPTIONS_GEN") == GEN end

local Options = { tab = "settings" }

local scr = nil          -- the open screen
local drawn = {}         -- what the page put on it
local BUTTON_INSET = 10.5
local BAR = 18            -- the room a scroll bar takes
local ROW_BG = { R = 0.03, G = 0.03, B = 0.035, A = 0.95 }
local ACCENT = { R = 0.55, G = 0.02, B = 0.02, A = 1 }
local YELLOW = { R = 0.95, G = 0.75, B = 0.2, A = 1 }

-- Olivia's wall, while its step is one this player can be stuck on.
local function wall()
    local Quest = package.loaded["coop.wallquest"]
    if type(Quest) ~= "table" or not Quest.state or not Quest.state() then return nil end
    local s = Quest.step()
    if s < Quest.ASK or s > Quest.TELL then return nil end
    return Quest
end

---------------------------------------------------------------- unstuck

-- UNSTUCK moves the player to the nearest open, flat ground. Rings of points around them,
-- nearest first: a line down from each finds the ground (no steeper than about 37 degrees,
-- wide enough to stand on) and the player's own capsule has to fit there without touching
-- anything. A place in plain sight of the player is taken before one behind something.
-- The first look allows ground only a little higher than the player's middle (no landing
-- on a car roof); a second look allows more (a player sunk into the floor). Pressed again
-- within AGAIN_SECONDS it looks further out than the last move, so it never sends a
-- player back and forth. With nothing near, or while falling: the last place the player
-- stood on the ground.
local KSL = nil
local TRACE_RED, TRACE_GREEN = { R = 1, G = 0, B = 0, A = 1 }, { R = 0, G = 1, B = 0, A = 1 }
local FLAT = 0.8                  -- the ground's normal, upward part, at least
local NEAREST, FARTHEST, STEP = 60, 1000, 50
local REACH = { 30, 250 }         -- how far over the player's middle the ground may be, first and second look
local DOWN = 300                  -- how far under the player's middle it may be
local AGAIN_SECONDS = 20
local BUSY = { "inventoryOpen", "phoneUp", "computerOpen", "mapOpen", "saveScreenOpen", "isTrading", "inDialogue",
    "atWorkStation", "inAppartmentMode", "RenovationMode", "isLockpicking", "equipmentShopOpen", "beenCaught",
    "waiting", "sleepDialogue" }
local lastGround = nil            -- { X, Y, Z }: the capsule's middle where the player last stood on the ground
local lastMove = nil              -- { at, dist }

local function ksl()
    KSL = KSL or StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    return KSL
end

local function lineHit(p, from, to)
    local hit = {}
    local ok, yes = pcall(function()
        return ksl():LineTraceSingle(p, from, to, 0, false, {}, 0, hit, true, TRACE_RED, TRACE_GREEN, 0)
    end)
    return ok and yes == true, hit
end

-- True when a capsule of this size with its middle at `c` touches nothing.
local function roomAt(p, c, r, h)
    local hit = {}
    local ok, yes = pcall(function()
        return ksl():CapsuleTraceSingle(p, c, { X = c.X, Y = c.Y, Z = c.Z + 1 }, r, h, 0, false, {}, 0, hit, true,
            TRACE_RED, TRACE_GREEN, 0)
    end)
    return ok and yes == false
end

-- Where the player's middle would be standing on the ground under (x, y), or nil.
local function standAt(p, x, y, z, r, h, reach)
    local yes, hit = lineHit(p, { X = x, Y = y, Z = z + reach }, { X = x, Y = y, Z = z - DOWN })
    if not yes then return nil end
    local n, at = hit.ImpactNormal, hit.ImpactPoint
    if type(n) ~= "table" or type(at) ~= "table" or (n.Z or 0) < FLAT then return nil end
    local c = { X = x, Y = y, Z = at.Z + h + 3 }
    if not roomAt(p, c, r, h) then return nil end
    -- ground under the whole capsule, not the top of a fence
    for k = 0, 3 do
        local a = k * math.pi / 2
        local sx, sy = x + math.cos(a) * r * 0.8, y + math.sin(a) * r * 0.8
        if not lineHit(p, { X = sx, Y = sy, Z = at.Z + 20 }, { X = sx, Y = sy, Z = at.Z - 30 }) then return nil end
    end
    return c
end

local function find(p, minDist)
    local l = p:K2_GetActorLocation()
    local cap = p.CapsuleComponent
    local r, h = cap:GetScaledCapsuleRadius(), cap:GetScaledCapsuleHalfHeight()
    for _, reach in ipairs(REACH) do
        local hidden = nil
        for d = math.max(NEAREST, minDist), FARTHEST, STEP do
            local n = math.min(24, math.max(8, math.floor(2 * math.pi * d / 80)))
            for i = 0, n - 1 do
                local a = 2 * math.pi * i / n
                local c = standAt(p, l.X + math.cos(a) * d, l.Y + math.sin(a) * d, l.Z, r, h, reach)
                if c then
                    if not lineHit(p, l, c) then return c, d end
                    hidden = hidden or { c = c, d = d }
                end
            end
            -- (one behind something counts once nothing in sight is as near plus 2 m)
            if hidden and d >= hidden.d + 200 then break end
        end
        if hidden then return hidden.c, hidden.d end
    end
    return nil
end

local function busyFlag(p)
    for _, f in ipairs(BUSY) do
        local yes = false
        pcall(function() yes = p[f] == true end)
        if yes then return f end
    end
    local Casino = package.loaded["coop.casino"]
    if type(Casino) == "table" and Casino.seated then return "card table" end
    local Slots = package.loaded["coop.slots"]
    if type(Slots) == "table" and Slots.seated then return "slot machine" end
    local Poker = package.loaded["coop.poker"]
    if type(Poker) == "table" and Poker.seated then return "poker table" end
    return nil
end

local function unstuck()
    local p = World.player()
    if not p then return end
    local why = busyFlag(p)
    if why then
        pcall(Hud.toast, "Close what is open first, then UNSTUCK", 4)
        log("Options: unstuck refused (%s)", why)
        return
    end
    local minDist = 0
    if lastMove and os.clock() - lastMove.at < AGAIN_SECONDS then minDist = lastMove.dist + STEP end
    local from = p:K2_GetActorLocation()
    -- falling (through the floor, off the map): back up to the last ground stood on, not
    -- to whatever is under the world
    local falling = false
    pcall(function() falling = p.CharacterMovement:IsFalling() == true end)
    local ok, c, d = true, nil, nil
    if not (falling and lastGround) then ok, c, d = pcall(find, p, minDist) end
    if not ok then
        log("Options: unstuck: %s", tostring(c))
        c, d = nil, nil
    end
    local how = "open ground"
    if not c and lastGround then
        local dx, dy, dz = lastGround.X - from.X, lastGround.Y - from.Y, lastGround.Z - from.Z
        local far = math.sqrt(dx * dx + dy * dy + dz * dz)
        if far > 50 then c, d, how = lastGround, far, "the last ground you stood on" end
    end
    if not c then
        pcall(Hud.toast, "No open ground found nearby", 4)
        log("Options: unstuck found no ground near (%.0f %.0f %.0f)", from.X, from.Y, from.Z)
        return
    end
    pcall(function() p:K2_SetActorLocation(c, false, {}, true) end)
    pcall(function() p.CharacterMovement.Velocity = { X = 0, Y = 0, Z = 0 } end)
    pcall(function() p.CharacterMovement:SetMovementMode(3, 0) end)
    lastMove = { at = os.clock(), dist = d }
    pcall(Hud.toast, string.format("Moved %.1f m to %s", d / 100, how), 4)
    log("Options: unstuck from (%.0f %.0f %.0f) to (%.0f %.0f %.0f), %.0f cm", from.X, from.Y, from.Z, c.X, c.Y, c.Z, d)
end

-- the last place the player stood on the ground with room around them
Core.every(1, function()
    if not live() then return end
    local p = World.player()
    if not p then
        lastGround = nil
        return
    end
    pcall(function()
        if p.CharacterMovement:IsMovingOnGround() ~= true or busyFlag(p) then return end
        local l = p:K2_GetActorLocation()
        local cap = p.CapsuleComponent
        if roomAt(p, l, cap:GetScaledCapsuleRadius() - 2, cap:GetScaledCapsuleHalfHeight() - 2) then
            lastGround = { X = l.X, Y = l.Y, Z = l.Z + 2 }
        end
    end)
end)

---------------------------------------------------------------- config.lua

local CONFIG = Core.MOD_DIR .. "/Scripts/config.lua"

-- Every setting the screen shows. `sync` = a switch of the Sync table (after a restart);
-- `zero` = what 0 means; `desc` = grey words under the name; `warn` = yellow words on a
-- group's title line, after its grey words; `choices` = the words a setting goes through.
local SETTINGS = {
    { group = "EXPANSIONS", note = "after a restart; the host's count" },
    { key = "Bends", name = "The Bends" },
    { key = "Kowloon", name = "Kowloon" },
    { group = "CO-OP" },
    { key = "ShowPlayersOnMap", name = "Other players on the map" },
    { key = "PopulationPerExtraPlayer", name = "Street population per extra player", min = 0, max = 3, step = 0.1 },
    { key = "ClientsPerExtraPlayer", name = "Clients per extra player", min = 0, max = 3, step = 0.05 },
    { key = "OrderLimitMultiplier", name = "Eddie's order limit, times", min = 0.5, max = 5, step = 0.25 },
    { key = "OrderLimitPerExtraPlayer", name = "Eddie's order limit per extra player", min = 0, max = 3, step = 0.25 },
    { key = "SharedXpMultiplier", name = "Share of a partner's XP", min = 0, max = 1, step = 0.05 },
    { key = "MaxPlayers", name = "Players in a lobby", min = 2, max = 16, step = 1 },
    { key = "AutosaveMinutes", name = "Co-op autosave, minutes", min = 0, max = 60, step = 1, zero = "OFF" },
    { key = "AutosaveKeep", name = "Co-op autosaves kept", min = 1, max = 50, step = 1 },
    { key = "StoryCatchUpMinutes", name = "Steps done by others complete after, minutes", min = 0, max = 240, step = 5, zero = "NEVER" },
    { key = "InGameNotifications", name = "Lobby messages in the game" },
    { key = "NotifyRemoteXp", name = "Message for every XP from a partner" },
    { group = "GAME" },
    { key = "MaxLevel", name = "Highest level", min = 0, max = 300, step = 5, zero = "NONE" },
    { key = "PoliceDogs", name = "Police dogs" },
    { key = "PoliceDogChance", name = "Police dog chance", min = 0, max = 1, step = 0.05 },
    { key = "SoloExtras", name = "Card room, clothes shop, and extras in singleplayer" },
    { key = "CardRoomAlwaysOpen", name = "Club open at any hour" },
    { key = "JunkBuyer", name = "Trash man in East Oldtown" },
    { key = "Demos", name = "DEMOS market in Shady Comm" },
    { key = "DemosLevel", name = "DEMOS from level", min = 1, max = 35, step = 1 },
    { key = "Verbose", name = "Detailed log" },
    { group = "SYNC", note = "after a restart; every player the same",
        warn = "Switching these off is not thoroughly tested." },
    { key = "Police", sync = true, name = "Police chasing other players" },
    { key = "Time", sync = true, name = "Shared clock" },
    { key = "Objects", sync = true, name = "Containers, stashes, dead drops" },
    { key = "Homes", sync = true, name = "Hideouts" },
    { key = "Labs", sync = true, name = "Drug labs" },
    { key = "Tags", sync = true, name = "Wall tags" },
    { key = "Spawns", sync = true, name = "Dropped items, placed furniture" },
    { key = "Clients", sync = true, name = "Clients" },
    { key = "Population", sync = true, name = "Passers-by and police patrols" },
    { key = "Money", sync = true, name = "Bank account, messages, contacts" },
    { key = "Orders", sync = true, name = "Orders, tasks, gang business" },
    { key = "Managers", sync = true, name = "Exposure, reputation, and sale areas" },
    { group = "TAGGING" },
    { key = "TagSprays1x1", name = "Sprays for a 1x1 tag", min = 1, max = 12, step = 1 },
    { key = "TagSprays2x1", name = "Sprays for a 2x1 tag", min = 1, max = 12, step = 1 },
    { key = "TagSprays3x2", name = "Sprays for a 3x2 tag", min = 1, max = 12, step = 1 },
    { key = "TagRespect1x1", name = "Respect of a 1x1 tag, times", min = 0.25, max = 10, step = 0.25 },
    { key = "TagRespect2x1", name = "Respect of a 2x1 tag, times", min = 0.25, max = 10, step = 0.25 },
    { key = "TagRespect3x2", name = "Respect of a 3x2 tag, times", min = 0.25, max = 10, step = 0.25 },
    { key = "TagSeconds", name = "A tag takes, seconds", min = 0.5, max = 20, step = 0.5 },
    { key = "TagLifetimeMinutes", name = "A tag lasts, minutes", min = 5, max = 240, step = 5 },
    { group = "STORY", note = "after a restart; the host's counts" },
    { key = "Story", sync = true, name = "Independent story",
        desc = "ON: every player has their own quests and level of the story. OFF: one storyline for everybody, the quests are shared." },
}

local fileValues = nil   -- what config.lua says right now (a table), read when the page is drawn

local function readFile()
    local f = io.open(CONFIG, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local function evaluate(text)
    local fn = load(text, "=config.lua", "t", {})
    if not fn then return nil end
    local ok, t = pcall(fn)
    return ok and type(t) == "table" and t or nil
end

local function literal(v)
    if type(v) == "boolean" then return v and "true" or "false" end
    if type(v) == "string" then return '"' .. v:gsub('[\\"]', "") .. '"' end
    if math.type(v) == "integer" or v == math.floor(v) then return string.format("%d", math.floor(v)) end
    return (string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", ""))
end

-- The player's own settings file (Core.SETTINGS_FILE, read by core.lua when the game starts):
-- everything written into config.lua from this screen is noted there too, so that it is
-- still known after an update has brought a new config.lua.
local restoring = false

local function keep(key, tbl, value)
    if restoring then return end
    local kept = Core.kept
    if tbl then
        if type(kept[tbl]) ~= "table" then kept[tbl] = {} end
        kept[tbl][key] = value
    else
        kept[key] = value
    end
    -- (the two expansions are off for who has settings that say nothing of them: with the first
    -- setting kept, what they are now is kept with it)
    for _, name in ipairs(Core.EXPANSIONS) do
        if kept[name] == nil then kept[name] = Core.config[name] ~= false end
    end
    local function sorted(t, tables)
        local names = {}
        for name, v in pairs(t) do
            if type(name) == "string" and name:match("^[%a_][%w_]*$") and (type(v) == "table") == tables then names[#names + 1] = name end
        end
        table.sort(names)
        return names
    end
    local out = { "-- DDS1 Co-op: your settings from the MOD OPTIONS screen. An update of the mod keeps this file.",
        "-- Its values count over config.lua's. Delete the file to go back to what config.lua says.", "return {" }
    for _, name in ipairs(sorted(kept, false)) do out[#out + 1] = "    " .. name .. " = " .. literal(kept[name]) .. "," end
    for _, name in ipairs(sorted(kept, true)) do
        out[#out + 1] = "    " .. name .. " = {"
        for _, inner in ipairs(sorted(kept[name], false)) do out[#out + 1] = "        " .. inner .. " = " .. literal(kept[name][inner]) .. "," end
        out[#out + 1] = "    },"
    end
    out[#out + 1] = "}"
    local text = table.concat(out, "\r\n") .. "\r\n"
    local tmp = Core.SETTINGS_FILE .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return end
    f:write(text)
    f:close()
    os.remove(Core.SETTINGS_FILE)
    if not os.rename(tmp, Core.SETTINGS_FILE) then log("Options: settings.lua could not be written") end
end

-- Writes one value into config.lua, keeping every comment and line as it is. `where` says
-- which table of the file the key is in: false = the file's own, true = Sync, a name =
-- that table (put at the end of the file when it is not there yet). Returns true when the
-- file has it afterwards.
local function writeValue(key, where, value)
    local tbl = where == true and "Sync" or (type(where) == "string" and where) or nil
    local text = readFile()
    if not text then return false end
    local eol = text:find("\r\n", 1, true) and "\r\n" or "\n"
    local entry = key .. " = " .. literal(value) .. ","
    local lines, inside, done = {}, nil, false      -- inside: the table of the file a line is in
    for line in (text .. (text:sub(-1) == "\n" and "" or "\n")):gmatch("([^\n]*)\n") do
        local body = line:gsub("\r$", "")
        local opened = body:match("^%s*([%a_][%w_]*)%s*=%s*{%s*$") or body:match("^%s*([%a_][%w_]*)%s*=%s*{%s*%-%-.*$")
        local empty = tbl and not inside and not done and body:match("^(%s*)" .. tbl .. "%s*=%s*{%s*},?%s*$")
        if empty then
            -- (the table on one line with nothing in it: opened up)
            lines[#lines + 1] = empty .. tbl .. " = {"
            lines[#lines + 1] = empty .. "    " .. entry
            body = empty .. "},"
            done = true
        elseif not inside and opened then
            inside = opened
        elseif inside and body:match("^%s*},?%s*$") then
            if inside == tbl and not done then
                lines[#lines + 1] = "        " .. entry
                done = true
            end
            inside = nil
        elseif not done and inside == tbl then
            local indent, name, rest = body:match("^(%s*)([%a_][%w_]*)%s*=%s*(.-)$")
            if name == key and (tbl or #indent <= 4) then
                local tail = rest:match("^[^,]-(,.*)$") or ","
                body = indent .. name .. " = " .. literal(value) .. tail
                done = true
            end
        end
        lines[#lines + 1] = body
    end
    while #lines > 0 and lines[#lines] == "" do lines[#lines] = nil end
    -- what the file does not have yet goes in before its closing brace: a setting of its
    -- own as a line, a table with the setting in it
    if not done and tbl ~= "Sync" then
        for i = #lines, 1, -1 do
            if lines[i]:match("^}") then
                if tbl then
                    table.insert(lines, i, "    },")
                    table.insert(lines, i, "        " .. entry)
                    table.insert(lines, i, "    " .. tbl .. " = {")
                else
                    table.insert(lines, i, "    " .. entry)
                end
                done = true
                break
            end
        end
    end
    if not done then return false end
    local out = table.concat(lines, eol) .. eol
    local t = evaluate(out)
    local now = nil
    if t and tbl then
        if type(t[tbl]) == "table" then now = t[tbl][key] end
    elseif t then
        now = t[key]
    end
    if now ~= value then
        log("Options: config.lua would not have read %s%s = %s; nothing written", tbl and (tbl .. ".") or "", key, literal(value))
        return false
    end
    local tmp = CONFIG .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    f:write(out)
    f:close()
    os.remove(CONFIG .. ".bak")
    os.rename(CONFIG, CONFIG .. ".bak")
    local ok = os.rename(tmp, CONFIG)
    if not ok then
        os.rename(CONFIG .. ".bak", CONFIG)
        return false
    end
    os.remove(CONFIG .. ".bak")
    keep(key, tbl, value)
    return true
end

-- After an update: what settings.lua holds and the new config.lua does not say is written
-- into it, so the file and this screen show what the game runs with (core.lua has put the
-- values over config.lua's already). Only settings the new config.lua still has.
local function restoreKept()
    local file = evaluate(readFile() or "")
    if not file then return end
    local count = 0
    restoring = true
    for key, value in pairs(Core.kept) do
        if type(value) == "table" then
            if key == "Sync" or key == "Experimental" then
                for name, v in pairs(value) do
                    local has = type(file[key]) == "table" and file[key][name]
                    local known = key == "Experimental" or (type(file[key]) == "table" and file[key][name] ~= nil)
                    if type(v) == "boolean" and known and has ~= v and not (key == "Experimental" and v == Core.switchDefault(name) and has == nil) then
                        if writeValue(name, key == "Sync" and true or key, v) then count = count + 1 end
                    end
                end
            end
        elseif type(file[key]) == type(value) and file[key] ~= value then
            if writeValue(key, false, value) then count = count + 1 end
        end
    end
    restoring = false
    if count > 0 then log("Options: %d of your settings put back into config.lua (settings.lua)", count) end
end
do
    local ok, err = pcall(restoreKept)
    restoring = false
    if not ok then log("Options: settings.lua could not be put back: %s", tostring(err)) end
end

local function current(s)
    if s.sync then
        local file = fileValues and type(fileValues.Sync) == "table" and fileValues.Sync[s.key]
        if file == nil then file = Core.enabled(s.key) end
        return file
    end
    local v = Core.config[s.key]
    if v == nil and fileValues then v = fileValues[s.key] end
    return v
end

local function set(s, value)
    if not writeValue(s.key, s.sync == true, value) then
        pcall(Hud.toast, "config.lua could not be written", 4)
        return
    end
    if s.sync then
        fileValues = evaluate(readFile() or "") or fileValues
    else
        Core.config[s.key] = value
        if s.key == "Bends" or s.key == "Kowloon" then pcall(Core.applyExpansions) end
    end
    log("Options: %s%s = %s", s.sync and "Sync." or "", s.key, literal(value))
end

---------------------------------------------------------------- the screen

local render

-- (the music addon's page lets go of its widgets: coop/music.lua)
local function leaveMusic()
    local M = package.loaded["coop.music"]
    if type(M) == "table" and M.leavePage then pcall(M.leavePage) end
end

local function close()
    leaveMusic()
    local s = scr
    scr, drawn = nil, {}
    if s and s.open then pcall(s.close) end
end

local function put(column, widget, bottom, top)
    local slot = column:AddChildToVerticalBox(widget)
    slot:SetPadding({ Left = 0, Top = top or 0, Right = 0, Bottom = bottom or 0 })
    return slot
end


-- A row: words on the left (a name and, under it, smaller grey words), controls on the right.
local function row(inner, name, sub, controls, subColor)
    local h = scr.new("HorizontalBox")
    local words = scr.new("VerticalBox")
    words:AddChildToVerticalBox(scr.text(name, "name", 19))
    if sub and sub ~= "" then
        local t = scr.text(sub, "small", 14, subColor or Screen.GREY)
        pcall(function() t:SetAutoWrapText(true) end)
        words:AddChildToVerticalBox(t):SetPadding({ Left = 0, Top = 3, Right = 0, Bottom = 0 })
    end
    local ws = h:AddChildToHorizontalBox(words)
    ws:SetSize({ SizeRule = 1, Value = 1 })
    ws:SetVerticalAlignment(2)
    ws:SetPadding({ Left = 0, Top = 0, Right = 24, Bottom = 0 })
    for _, c in ipairs(controls or {}) do
        local cs = h:AddChildToHorizontalBox(c)
        cs:SetVerticalAlignment(2)
    end
    local box = scr.box(ROW_BG, h)
    box:SetPadding({ Left = 18, Top = 10, Right = 18 - BUTTON_INSET, Bottom = 10 })
    put(inner, box, 6)
end

-- A group's title, with grey words after it and a yellow warning after those, on one line.
local function group(inner, title, note, first, warn)
    local h = scr.new("HorizontalBox")
    h:AddChildToHorizontalBox(scr.text(title, "button", 17, Screen.GREY)):SetVerticalAlignment(2)
    if note then
        local n = h:AddChildToHorizontalBox(scr.text(note, "small", 14, Screen.GREY))
        n:SetVerticalAlignment(2)
        n:SetPadding({ Left = 16, Top = 0, Right = 0, Bottom = 0 })
    end
    if warn then
        local w = h:AddChildToHorizontalBox(scr.text(warn, "small", 14, YELLOW))
        w:SetVerticalAlignment(2)
        w:SetPadding({ Left = 16, Top = 0, Right = 0, Bottom = 0 })
    end
    put(inner, h, 8, first and 0 or 14)
end

local function emptyLine(inner, text)
    put(inner, scr.text(text, "name", 18, Screen.GREY), 0, 6)
end


-- QUESTS, the last part of REPAIR: every open story step with RELOAD, which sets the step
-- up again for the player to do (nothing is completed, so nobody is asked).
local function reloadPage(inner)
    group(inner, "QUESTS", nil, false)
    local any = false
    local function reloaded(name, done)
        local what = (done and #done > 0) and (": " .. table.concat(done, ", ")) or ""
        pcall(Hud.toast, string.format('"%s" reloaded%s', name, what), 6)
        Core.after(1, function() if scr then render() end end)
    end
    if World.player() and Core.find("questManager_C") then
        for _, step in ipairs(Story.openSteps()) do
            any = true
            local b = scr.button("RELOAD", nil, function()
                local name, done = Story.reload(step.id, step.name)
                if name then reloaded(name, done) end
            end)
            local label = step.name ~= "" and step.name or step.desc
            row(inner, label, step.name ~= "" and step.desc or nil, { b.widget })
        end
    end
    local Quest = wall()
    if Quest and Quest.reload then
        any = true
        local b = scr.button("RELOAD", nil, function()
            if Quest.reload() then reloaded(Quest.TITLE) end
        end)
        row(inner, Quest.TITLE, Quest.goal and Quest.goal() or nil, { b.widget })
    end
    if not any then emptyLine(inner, "No open story steps.") end
end

local function repairPage(inner)
    group(inner, "GENERAL", nil, true)
    local redraw = scr.button("REDRAW", nil, function()
        local n = Sync.redrawAll()
        pcall(Hud.toast, string.format("%d jars, boxes and bags drawn again", n), 4)
    end)
    row(inner, "Redraw jars, boxes and packages", nil, { redraw.widget })
    -- the Kowloon city addon builds all of the city again (walls or furniture that went missing)
    local Kowloon = package.loaded["coop.kowloon"]
    if Core.expansion("Kowloon") and type(Kowloon) == "table" and Kowloon.inWorld and Kowloon.inWorld() then
        local again = scr.button("REDRAW", nil, function()
            local f = io.open(Kowloon.DIR .. "/cmd.txt", "w")
            if f then
                f:write("redraw")
                f:close()
                pcall(Hud.toast, "Kowloon is being built again", 4)
                close()
            end
        end)
        row(inner, "Redraw Kowloon", nil, { again.widget })
    end
    if World.shared() then
        local guest = World.role == "guest"
        local b = scr.button("RESYNC", nil, function()
            if Sync.resyncAll() then
                pcall(Hud.toast, guest and "Asked the host for everything again" or "Sending everything to every guest again", 4)
            end
        end)
        row(inner, guest and "Resync with the host" or "Resync every guest", nil, { b.widget })
    end
    -- dealers and clients that have stopped answering (coop/clients.lua): done by the game
    -- that runs the sales, the host's
    local Clients = package.loaded["coop.clients"]
    if type(Clients) == "table" and Clients.ask then
        local fix = scr.button("FIX", nil, function() Clients.ask() end)
        row(inner, "Repair dealers and clients that stopped answering", "A dealer who never reports his cash, a client who never orders again", { fix.widget })
    end
    -- the dark-net market's USB stick, for a world where no package of Eddie's can bring it
    local Letters = package.loaded["coop.letters"]
    if type(Letters) == "table" and Letters.canGiveStick and Letters.canGiveStick() then
        local give = scr.button("GIVE", nil, function()
            if Letters.giveStick() then
                pcall(Hud.toast, "USB stick added to your pockets", 4)
                close()
            end
        end)
        row(inner, "USB stick", nil, { give.widget })
    end
    local move = scr.button("UNSTUCK", nil, function()
        close()
        Core.after(0.1, unstuck)
    end)
    row(inner, "Unstuck: move to the nearest open, flat ground", "Press again to go further", { move.widget })
    reloadPage(inner)
end

local function valueText(s, v)
    if type(v) == "boolean" then return v and "ON" or "OFF" end
    if type(v) ~= "number" then return tostring(v) end
    if v == 0 and s.zero then return s.zero end
    return literal(v)
end

local function settingsPage(inner)
    fileValues = evaluate(readFile() or "") or fileValues
    local first = true
    for _, s in ipairs(SETTINGS) do
        if s.group then
            group(inner, s.group, s.note, first, s.warn)
            first = false
        else
            local v = current(s)
            local controls = {}
            local sub, subColor = s.desc, nil
            if s.sync and World.hostSyncInUse and World.hostSyncInUse() then
                if v ~= Core.enabled(s.key) then
                    sub, subColor = (s.desc and (s.desc .. "  ") or "") .. "The host's setting counts in this world.", YELLOW
                end
            elseif s.sync and v ~= Core.enabled(s.key) then
                sub, subColor = (s.desc and (s.desc .. "  ") or "") .. "Changes after a restart.", YELLOW
            end
            if s.choices then
                v = tostring(v or ""):upper()
                local at = 1
                for i, c in ipairs(s.choices) do if c == v then at = i end end
                local function step(dir)
                    return function()
                        set(s, s.choices[(at - 1 + dir) % #s.choices + 1])
                        render()
                    end
                end
                local minus = scr.button("-", nil, step(-1))
                local plus = scr.button("+", nil, step(1))
                local value = scr.text(s.choices[at], "button", 18)
                local vb = scr.sized(nil, 92)
                local center = scr.new("HorizontalBox")
                center:AddChildToHorizontalBox(value):SetHorizontalAlignment(2)
                vb:AddChild(center)
                pcall(function() center.Slot:SetHorizontalAlignment(2) end)
                controls = { minus.widget, vb, plus.widget }
            elseif s.min then
                v = tonumber(v) or s.min
                local function nudge(dir)
                    return function()
                        local n = math.floor((v + dir * s.step) / s.step + 0.5) * s.step
                        n = math.max(s.min, math.min(s.max, n))
                        if s.step >= 1 then n = math.floor(n + 0.5) else n = math.floor(n * 100 + 0.5) / 100 end
                        if n ~= v then
                            set(s, n)
                            render()
                        end
                    end
                end
                local minus = scr.button("-", nil, nudge(-1))
                local plus = scr.button("+", nil, nudge(1))
                if v <= s.min then scr.enable(minus, false) end
                if v >= s.max then scr.enable(plus, false) end
                local value = scr.text(valueText(s, v), "price", 18)
                local vb = scr.sized(nil, 92)
                local center = scr.new("HorizontalBox")
                center:AddChildToHorizontalBox(value):SetHorizontalAlignment(2)
                vb:AddChild(center)
                pcall(function() center.Slot:SetHorizontalAlignment(2) end)
                controls = { minus.widget, vb, plus.widget }
            else
                local on = v ~= false
                local b = scr.button(on and "ON" or "OFF", nil, function()
                    set(s, not on)
                    render()
                end)
                scr.tint(b, on and Screen.GREEN or Screen.GREY)
                controls = { b.widget }
            end
            row(inner, s.name, sub, controls, subColor)
        end
    end
end

-- EXPERIMENTAL and TWEAKS: the features of coop/experimental.lua, each with its switch (off
-- until the player switches it on).
local function experimentalPage(inner, which)
    Experimental.page({
        scr = scr, inner = inner, row = row, put = put, emptyLine = emptyLine, group = group, YELLOW = YELLOW,
        write = writeValue,
        render = function() render() end,
        file = function() return evaluate(readFile() or "") end,
    }, which)
end

---------------------------------------------------------------- KEYBINDS

-- Every key of the mod (config.lua). A key is bound when the game starts, so a change counts
-- after a restart. `group` = a title above the rows that follow.
local BINDS = {
    { group = "LOBBY" },
    { key = "HostInviteKey", name = "Host a lobby and invite", default = "F6" },
    { key = "LeaveKey", name = "Leave the lobby", default = "F7" },
    { key = "StatusKey", name = "Lobby status", default = "F8" },
    { key = "ModOptionsKey", name = "Mod options", default = "F9" },
    { key = "ChatKey", name = "Chat", default = "/" },
    { group = "CHARACTER" },
    { key = "EmoteKey", name = "Emote wheel", default = "V" },
    { key = "StrutKey", name = "Strut walk", default = "CAPS_LOCK" },
    { key = "ThirdPersonKey", name = "Third-person view", default = "P" },
    { group = "WORLD" },
    { key = "WardrobeKey", name = "Use the mod's places", desc = "F uses them. This key does the same wherever the game has F for something of its own", default = "U" },
    { key = "TagNextKey", name = "Next tag", desc = "While the spray marker is out", default = "R" },
    { key = "TagPaintKey", name = "Coats of paint", desc = "While the spray marker is out", default = "C" },
    { key = "DeliveryListKey", name = "Sort the task list", desc = "Delivery list. Long press: hide/show what others have marked", default = "O" },
    { key = "KowloonMarkersKey", name = "Kowloon markers", desc = "In Kowloon: the next set of markers. Long press: off", default = "L" },
}

-- What the screen is doing about a key: { key (of config.lua), phase = "listen" | "confirm",
-- held (keys that were down when listening began), picked, clash }.
local binding = nil

local function bindValue(b)
    local v = fileValues and fileValues[b.key]
    if v == nil then v = Core.config[b.key] end
    if v == nil then v = b.default end
    return tostring(v)
end

-- What the game itself has on its keys: engine key name (upper case) -> what for.
local function gameKeys()
    local out = {}
    for _, k in ipairs({ "Y", "H", "F10", "ESCAPE" }) do out[k] = "the game" end
    pcall(function()
        local is = StaticFindObject("/Script/Engine.Default__InputSettings")
        is.ActionMappings:ForEach(function(_, v)
            local m = v:get()
            out[m.Key.KeyName:ToString():upper()] = "the game (" .. m.ActionName:ToString() .. ")"
        end)
        is.AxisMappings:ForEach(function(_, v)
            local m = v:get()
            out[m.Key.KeyName:ToString():upper()] = "the game (" .. m.AxisName:ToString() .. ")"
        end)
    end)
    return out
end

-- Who else has that key: another binding of the mod, or the game. nil: nobody.
local function clashOf(configKey, name)
    local ue = Keys.ue(name):upper()
    for _, b in ipairs(BINDS) do
        if b.key and b.key ~= configKey and Keys.ue(bindValue(b)):upper() == ue then return b.name end
    end
    return gameKeys()[ue]
end

local function endBinding()
    if binding and binding.phase == "listen" then Core.typing = nil end
    binding = nil
end

local function writeBind(configKey, name)
    if not writeValue(configKey, false, name) then
        pcall(Hud.toast, "config.lua could not be written", 4)
        return
    end
    fileValues = evaluate(readFile() or "") or fileValues
    log("Options: %s = %s (after a restart)", configKey, name)
end

local function keysPage(inner)
    fileValues = evaluate(readFile() or "") or fileValues
    local first = true
    for _, b in ipairs(BINDS) do
        if b.group then
            group(inner, b.group, nil, first)
            first = false
            goto continue
        end
        local value = bindValue(b)
        local sub, subColor = b.desc, nil
        local controls = {}
        local mine = binding and binding.key == b.key and binding or nil
        if mine and mine.phase == "confirm" then
            sub, subColor = string.format("%s is already used by: %s.", Keys.label(mine.picked), mine.clash), YELLOW
            local yes = scr.button("CONFIRM", nil, function()
                local picked = mine.picked
                endBinding()
                writeBind(b.key, picked)
                render()
            end)
            scr.tint(yes, Screen.GREEN)
            local no = scr.button("BACK", nil, function()
                endBinding()
                render()
            end)
            controls = { yes.widget, no.widget }
        elseif mine then
            local stop = scr.button("PRESS A KEY", nil, function()
                endBinding()
                render()
            end)
            scr.tint(stop, YELLOW)
            controls = { stop.widget }
        else
            if Keys.ue(value):upper() ~= Keys.ue(tostring(Core.config[b.key] or b.default)):upper() then
                sub, subColor = (b.desc and (b.desc .. "  ") or "") .. "Changes after a restart.", YELLOW
            end
            local change = scr.button(Keys.label(value), nil, function()
                endBinding()
                local held = {}
                pcall(function() held = Keys.down(World.player():GetController()) end)
                binding = { key = b.key, phase = "listen", held = held }
                Core.typing = true
                render()
            end)
            controls = { change.widget }
        end
        row(inner, b.name, sub, controls, subColor)
        ::continue::
    end
end

-- While a key is waited for: the first key of the list that goes down.
Core.onTick(function()
    if not live() or not binding or binding.phase ~= "listen" then return end
    if not scr or Options.tab ~= "keys" then
        endBinding()
        return
    end
    local player = World.player()
    local pc = player and player:GetController()
    if not valid(pc) then return end
    local now = Options.testDown or Keys.down(pc)
    local picked = nil
    for _, k in ipairs(Keys.LIST) do
        if now[k.name] and not binding.held[k.name] then picked = picked or k.name end
    end
    -- (a key that was held when the waiting began counts once it has been let go)
    for name in pairs(binding.held) do if not now[name] then binding.held[name] = nil end end
    if not picked then return end
    local key = binding.key
    Core.typing = nil
    local clash = clashOf(key, picked)
    if clash then
        binding = { key = key, phase = "confirm", picked = picked, clash = clash }
    else
        binding = nil
        writeBind(key, picked)
    end
    render()
end)

-- (the height of the guests' line under the tabs, with its gap)
local NOTE_H = 34

local TABS = { { "settings", "SETTINGS" }, { "repair", "REPAIR" },
    { "tweaks", "TWEAKS" }, { "experimental", "EXPERIMENTAL" }, { "keys", "KEYBINDS" } }

-- (MUSIC while the music addon is installed: coop/music.lua and its DLL)
local function musicModule()
    local M = package.loaded["coop.music"]
    if type(M) == "table" and M.page and M.enabled and M.enabled() then return M end
    return nil
end

local function tabs()
    if not musicModule() then return TABS end
    local out = {}
    for _, t in ipairs(TABS) do
        if t[1] == "keys" then out[#out + 1] = { "music", "MUSIC" } end
        out[#out + 1] = t
    end
    return out
end

render = function()
    if not scr or not scr.open then return end
    -- (the same page drawn again keeps where it was scrolled to)
    local scroll = 0
    if scr.list and Options.tab == scr.listTab then pcall(function() scroll = scr.list:GetScrollOffset() end) end
    scr.list = nil
    scr.removeAll(drawn)
    drawn = {}
    local U, H = scr.units()
    local W = math.floor(math.min(1200, U * 0.7))

    local column = scr.new("VerticalBox")
    local head = scr.new("HorizontalBox")
    local title = head:AddChildToHorizontalBox(scr.text("MOD OPTIONS", "button", 30))
    title:SetSize({ SizeRule = 1, Value = 1 })
    title:SetVerticalAlignment(2)
    local version = head:AddChildToHorizontalBox(scr.text("v" .. tostring(Core.VERSION), "small", 14, Screen.GREY))
    version:SetVerticalAlignment(2)
    version:SetPadding({ Left = 0, Top = 0, Right = 24, Bottom = 0 })
    local x = scr.bigButton("X", 1.3, close)
    scr.tint(x, Screen.RED)
    local xs = head:AddChildToHorizontalBox(x.box)
    xs:SetVerticalAlignment(2)
    xs:SetPadding({ Left = 0, Top = 0, Right = -BUTTON_INSET * 1.3, Bottom = 0 })
    put(column, scr.sized(head, W), 10):SetHorizontalAlignment(1)

    local line = scr.box(ACCENT, scr.sized(nil, W, 2))
    put(column, line, 14):SetHorizontalAlignment(1)

    -- The tabs from the start of the red line to its end, with the same gap between every
    -- two (whatever is left of the line's width); smaller in a window too narrow for them.
    local bar = scr.new("HorizontalBox")
    if Options.tab == "music" and not musicModule() then Options.tab = "experimental" end
    if Options.tab ~= "music" and musicModule() then musicModule().leavePage() end
    local tabScale = 1.3 * math.min(1, W / 1200)
    for i, t in ipairs(tabs()) do
        if i > 1 then
            local gap = bar:AddChildToHorizontalBox(scr.new("Spacer"))
            gap:SetSize({ SizeRule = 1, Value = 1 })
        end
        local b = scr.bigButton(t[2], tabScale, function()
            if Options.tab ~= t[1] then
                endBinding()
                Options.tab = t[1]
                render()
            end
        end)
        if Options.tab == t[1] then scr.tint(b, Screen.GREEN) end
        bar:AddChildToHorizontalBox(b.box)
    end
    local bs = column:AddChildToVerticalBox(scr.sized(bar, W + 2 * BUTTON_INSET * tabScale))
    bs:SetHorizontalAlignment(1)
    bs:SetPadding({ Left = -BUTTON_INSET * tabScale, Top = 0, Right = 0, Bottom = 16 })

    -- A page taller than the room has a scroll bar, which takes its width from the rows:
    -- such a page is drawn again as wide as the rows plus the bar (the bar right of the
    -- red line's end), so that every page's rows end under the end of the red line.
    -- guests: a line under the tabs saying the settings are the host's (the list is made
    -- shorter by its height, so the panel stays the same size)
    local listHeight = math.floor(H * 0.6)
    if Options.tab == "settings" and World.active and World.role == "guest" then
        local note = scr.text("Settings are the host's: changed here, most of them only count when you host.", "small", 14, YELLOW)
        put(column, scr.sized(note, W), 12):SetHorizontalAlignment(1)
        listHeight = listHeight - NOTE_H
    end

    local scrollBox = scr.new("ScrollBox")
    local inner = scr.new("VerticalBox")
    scrollBox:AddChild(inner)
    scr.overflow = scr.overflow or {}
    local over = scr.overflow[Options.tab] == true
    local ls = column:AddChildToVerticalBox(scr.sized(scrollBox, over and W + BAR or W, listHeight))
    scr.list, scr.listTab, scr.listInner, scr.listHeight = scrollBox, Options.tab, inner, listHeight
    -- (where the bar is across the picture, with some room to both sides: the column is in
    -- the middle and the bar is its right end)
    local right = U / 2 + (W + BAR) / 2
    scr.barStrip = over and { (right - BAR - 10) / U, (right + 14) / U } or nil

    local ok, e = xpcall(function()
        if Options.tab == "repair" then repairPage(inner)
        elseif Options.tab == "experimental" then experimentalPage(inner, "experimental")
        elseif Options.tab == "tweaks" then experimentalPage(inner, "tweaks")
        elseif Options.tab == "keys" then keysPage(inner)
        elseif Options.tab == "music" then
            musicModule().page({
                scr = scr, inner = inner, row = row, put = put, emptyLine = emptyLine, group = group, YELLOW = YELLOW,
                render = function() render() end,
                -- (a row's panel around any widget)
                panel = function(child)
                    local box = scr.box(ROW_BG, child)
                    box:SetPadding({ Left = 18, Top = 10, Right = 18 - BUTTON_INSET, Bottom = 10 })
                    put(inner, box, 6)
                end,
            })
        else settingsPage(inner) end
    end, debug.traceback)
    if not ok then log("Options: the %s page: %s", Options.tab, tostring(e)) end

    scr.place(column, 0.5, 0.5, 0, 0)
    drawn = { column }
    if scroll > 0 then pcall(function() scrollBox:SetScrollOffset(scroll) end) end
    local s, tab = scr, Options.tab
    Core.after(0.1, function()
        if scr ~= s or not s.open or Options.tab ~= tab or s.list == nil then return end
        -- (the rows' own height against the room they have)
        local ok, taller = pcall(function() return s.listInner:GetDesiredSize().Y > s.listHeight + 1 end)
        if ok and type(taller) == "boolean" and taller ~= over then
            s.overflow[tab] = taller
            render()
        end
    end)
end

-- The scroll bar being dragged: the screen takes the mouse again twice a second
-- (coop/screen.lua), and taking it makes the engine let go of whatever the mouse holds, the
-- bar's handle too, which no script can ask about. So the screen is told to leave the
-- mouse alone while the list is moving and while the pointer is on the bar.
local scrolled = { offset = nil, at = -100 }

-- True while the pointer is on the scroll bar's strip of the screen (`s.barStrip`: from
-- where to where across the picture, as fractions of its width; nil on a page without a
-- bar).
local function overBar(s)
    local player = World.player()
    local strip = s.barStrip
    if not player or not strip or not valid(s.list) then return false end
    local pc = player:GetController()
    local x, y, w, h = {}, {}, {}, {}
    if pc:GetMousePosition(x, y) ~= true then return false end
    pc:GetViewportSize(w, h)
    local at, width = tonumber(x.LocationX), tonumber(w.SizeX)
    if not at or not width or width <= 0 then return false end
    return at >= strip[1] * width and at <= strip[2] * width
end
Options.overBar = function() return scr and overBar(scr) or false end

local function holdMouse(s)
    if not s.list then return false end
    if os.clock() - scrolled.at < 0.8 then return true end
    local ok, over = pcall(overBar, s)
    return ok and over == true
end

Core.onTick(function()
    if not live() or not scr or not scr.list then return end
    local ok, offset = pcall(function() return scr.list:GetScrollOffset() end)
    if not ok or type(offset) ~= "number" then return end
    if scrolled.list ~= scr.list then
        scrolled.list, scrolled.offset = scr.list, offset       -- (a page drawn again)
    elseif offset ~= scrolled.offset then
        scrolled.offset, scrolled.at = offset, os.clock()
    end
end)

function Options.open(tab)
    if not live() or World.gone or World.joining then return false end
    local player = World.player()
    if not player then return false end
    if Screen.current and Screen.current ~= scr then return false end      -- another of the mod's screens
    -- (a fresh screen starts on SETTINGS)
    if tab then Options.tab = tab elseif not scr then Options.tab = "settings" end
    if scr then
        render()
        return true
    end
    local s = Screen.open()
    if not s then return false end
    scr, drawn = s, {}
    s.holdMouse = function() return holdMouse(s) end
    s.onClose = function()
        leaveMusic()
        if scr == s then scr, drawn = nil, {} end
        endBinding()
    end
    s.fill(s.box({ R = 0, G = 0, B = 0, A = 0.9 }), 0)
    render()
    return true
end

function Options.close() close() end
Options.unstuck = unstuck
function Options.isOpen() return scr ~= nil end
function Options.binding() return binding end
Options.BINDS = BINDS
Options.writeValue, Options.SETTINGS = writeValue, SETTINGS

Options.render = function() if scr then render() end end

-- From the pause menu: the game goes on (the pause menu closes the way its RESUME does),
-- then the screen opens.
function Options.fromPause()
    local player = World.player()
    if not player then return end
    pcall(function() player:resumeGame() end)
    Core.after(0.15, function()
        if not live() then return end
        local ok, e = pcall(Options.open)
        if not ok then log("Options: %s", tostring(e)) end
    end)
end

-- Escape opens the game's pause menu over the screen: the screen gives way to it.
Core.onTick(function()
    if not live() or not scr then return end
    local player = World.player()
    if not player then return end
    local menu = nil
    pcall(function() menu = player.pauseMenu end)
    local up = false
    pcall(function() up = valid(menu) and menu:IsInViewport() end)
    if not up then return end
    close()
    pcall(function()
        local pc = player:GetController()
        StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):SetInputMode_GameAndUIEx(pc, menu, 2, false)
        pc.bShowMouseCursor = true
    end)
end)

if Core.bindKey then
    Core.bindKey(Core.config.ModOptionsKey or "F9", function()

        if not live() then return end
        if scr then
            close()
            return
        end
        local player = World.player()
        local paused = false
        pcall(function() paused = valid(player.pauseMenu) and player.pauseMenu:IsInViewport() end)
        if player and not paused then pcall(Options.open) end
    end)
end

return Options
