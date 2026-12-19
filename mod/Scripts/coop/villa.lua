-- The house the players build: one for everybody.
--
-- A property's progress is in its saved variables (bought, the stage, the stage being built
-- and its timer, the modules installed). The game that pays or installs changes them in its
-- own world; here they are looked at on a timer in every game and what changed goes to the
-- others (Sync.watchObject, as coop/storyworld.lua does it with one storyline; here always).
-- Variables alone show nothing: the game draws a property's walls, fence, table and worker
-- from its stage when it is bought, built on, or loaded. So a game whose property has got
-- another stage or other modules without having drawn them does that drawing itself.
--
-- Renovations (the finish of a wall's two sides, of a floor and its ceiling) are kept in
-- each piece and written into the property only when the world is saved. A piece that gets
-- a finish in one game tells the others, which put the same finish on their piece; a player
-- who arrives gets the finishes of all pieces from the host.

local Core = require("core")
local World = require("coop.world")
local Sync = require("coop.sync")

local log = Core.log

local GEN = (rawget(_G, "DDSMP_VILLA_GEN") or 0) + 1
_G.DDSMP_VILLA_GEN = GEN
local function live() return rawget(_G, "DDSMP_VILLA_GEN") == GEN end

local Villa = { stats = { sent = 0, drawn = 0 } }

local CLASS = "/Game/Villas/VillaPropertyInstance.VillaPropertyInstance_C"
local drawn = {}         -- property address -> what it showed when it was last drawn

-- What a property shows: bought, its stage, how many modules are in.
local function shows(a)
    local ok, v = pcall(function()
        return string.format("%s/%d/%d", tostring(a.VillaBougth == true), a.BuildStage, a.ModulesBuilt:GetArrayNum())
    end)
    return ok and v or nil
end

Core.Hooks.add(CLASS .. ":UpdateBuildStage", function(self)
    if not live() then return end
    local a = self:get()
    if not Core.alive(a) then return end
    drawn[a:GetAddress()] = shows(a)
end)

Core.every(2, function()
    if not live() or not World.shared() or not Core.enabled("Objects") then return end
    local list = Core.actors(CLASS)
    if not list then return end
    for _, a in ipairs(list) do
        if Core.alive(a) then
            local address, now = a:GetAddress(), shows(a)
            if now then
                if drawn[address] == nil then
                    drawn[address] = now
                elseif drawn[address] ~= now then
                    drawn[address] = now
                    local ok, e = pcall(function() a:UpdateBuildStage() end)
                    Villa.stats.drawn = Villa.stats.drawn + 1
                    log("Villa: a property is drawn again here (%s)%s", now, ok and "" or (": " .. tostring(e)))
                end
            end
            local n = Sync.watchObject(a)
            if n > 0 then Villa.stats.sent = Villa.stats.sent + n end
        end
    end
end)

---------------------------------------------------------------- renovations

local Net = require("net")
local WALL = "/Game/Villas/VillaWallPiece.VillaWallPiece_C"
local FLOOR = "/Game/Villas/VillaCeilingPiece.VillaCeilingPiece_C"
local SIDES = { [WALL] = { "FrontMaterial", "BackMaterial" }, [FLOOR] = { "TopMaterial", "BottomMaterial" } }
local PER_MESSAGE = 30
local pieces, scanned = nil, 0     -- piece id -> { actor, sides }

local function idOf(a)
    local g = a.PieceGuid
    if g.A == 0 and g.B == 0 and g.C == 0 and g.D == 0 then return nil end
    return string.format("%x-%x-%x-%x", g.A & 0xFFFFFFFF, g.B & 0xFFFFFFFF, g.C & 0xFFFFFFFF, g.D & 0xFFFFFFFF)
end

local function scan()
    pieces, scanned = {}, os.clock()
    for path, sides in pairs(SIDES) do
        for _, a in ipairs(Core.actors(path) or {}) do
            pcall(function()
                if not Core.alive(a) then return end
                local id = idOf(a)
                if id then pieces[id] = { a = a, sides = sides } end
            end)
        end
    end
end

local function finish(a, sides)
    return a[sides[1]]:ToString(), a[sides[2]]:ToString()
end

local function others(name, data, but)
    if World.role == "host" then
        for id in pairs(World.inWorld) do if id ~= but then Net.send(name, data, id) end end
    elseif not but then
        for _, id in ipairs(World.targets()) do Net.send(name, data, id) end
    end
end

-- This game's player has put a finish on a piece.
local function painted(a, sides)
    if not World.shared() or not Core.enabled("Objects") then return end
    Core.after(0.15, function()
        if not live() or not Core.alive(a) then return end
        local ok, id, one, two = pcall(function() return idOf(a), finish(a, sides) end)
        if not ok or not id then return end
        Villa.stats.painted = (Villa.stats.painted or 0) + 1
        others("villa", { p = { { id, one, two } } })
    end)
end
for path, sides in pairs(SIDES) do
    Core.Hooks.add(path .. ":ApplySurface", function(self)
        if not live() then return end
        local a = self:get()
        if Core.alive(a) then painted(a, sides) end
    end)
end

local function put(row)
    local id, one, two = row[1], row[2], row[3]
    if type(id) ~= "string" or type(one) ~= "string" or type(two) ~= "string" then return false end
    local e = pieces and pieces[id]
    if not (e and Core.alive(e.a)) and os.clock() - scanned > 5 then
        scan()
        e = pieces[id]
    end
    if not e or not Core.alive(e.a) then return false end
    local was1, was2 = finish(e.a, e.sides)
    if was1 == one and was2 == two then return false end
    e.a[e.sides[1]] = FName(one)
    e.a[e.sides[2]] = FName(two)
    e.a:UpdateSurfaces()
    return true
end

Net.on("villa", function(sender, data)
    if not live() or not World.active or type(data.p) ~= "table" then return end
    if World.role == "host" and not World.isPeer(sender) then return end
    if World.role == "guest" and sender ~= Net.S.owner then return end
    if World.role == "host" then others("villa", data, sender) end
    local n = 0
    for _, row in ipairs(data.p) do
        local ok, done = pcall(put, row)
        if ok and done then n = n + 1 end
    end
    if n > 0 then
        Villa.stats.put = (Villa.stats.put or 0) + n
        log("Villa: %d piece(s) got another game's finish", n)
    end
end)

-- A player who arrives: every finished piece, from the host.
World.listen("peer", function(id)
    if World.role ~= "host" then return end
    Core.after(6, function()
        if not live() or World.role ~= "host" or not World.inWorld[id] then return end
        scan()
        local rows, sent = {}, 0
        for key, e in pairs(pieces) do
            pcall(function()
                local one, two = finish(e.a, e.sides)
                if one ~= "None" or two ~= "None" then rows[#rows + 1] = { key, one, two } end
            end)
            if #rows >= PER_MESSAGE then
                Net.send("villa", { p = rows }, id)
                sent, rows = sent + #rows, {}
            end
        end
        if #rows > 0 then Net.send("villa", { p = rows }, id) sent = sent + #rows end
        if sent > 0 then log("Villa: %d finished piece(s) told to a player who arrived", sent) end
    end)
end)

World.listen("loading", function() drawn = {} pieces = nil scanned = 0 end)

function Villa.state() return drawn end
return Villa
