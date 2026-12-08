-- The ground a story of the co-op kind stands on.
--
-- The game's quests know one player. A story told to several players in one world needs
-- three things the game has none of, and this file keeps them:
--
--   * Every player's own progress. Each player has a record of their own: the side they
--     are on, the quests they have and where each stands, and what they have done. A
--     guest's quest moves when the guest acts, not when the host does.
--   * The world's facts. One list everybody shares: who is on which side, whether a market
--     is open or seized, who is dead, what was delivered or lost. A fact has a value, the
--     player who made it so and the day it happened.
--   * Quests that answer to the facts. A quest is a row of steps; each step says what it
--     waits for and what fails it, in terms of the player's own doings, the facts, and who
--     else is in the world ("only with a player on the other side", "only with one on the
--     same side"). A quest can fail because of what somebody else did, and it ends in one
--     of several ways.
--
-- Sides are handed out by the game, never picked: Saga.handOut (the odds: Saga.ODDS).
--
-- All of it is the host's to keep and to move on (in a game alone the player is the host):
-- it is written with the host's save (coop/guests.lua, Guests.worldData), so a world put
-- back from an older save has its story back as it was then. A guest's game is told its own
-- record, the facts and who is on which side whenever they change, and sends what its
-- player does to the host. Stories are written in files of their own (they call
-- Saga.quest); nothing here knows any story.
--
--   Saga.quest({ id = "name", side = nil | "fractalgarden" | "whitelotus",
--       steps = { { id = "first", wait = function(c) ... end, fail = function(c) ... end,
--                   enter = function(c) ... end, leave = function(c) ... end }, ... },
--       ending = function(c) return "how it ended" end,
--       failed = function(c, why) ... end })
--   A step is passed when `wait` returns something true (the last step's becomes the
--   quest's ending when the quest has no `ending` of its own); it fails the quest when
--   `fail` returns something true (the reason). `enter` and `leave` run on the host when a
--   player's quest comes to the step or passes it. `c` is what a step can ask:
--     c.key, c.side, c.here (is that player in the world now), c.rec (the quest's record:
--     a step may keep things in it), c.did(name), c.fact(name), c.day (today),
--     c.others(side) (players in the world now, other than this one, on that side; without
--     a side: all others), c.same(), c.opposite() (those on the player's own side / on the
--     other), c.set(name, value) (make a fact so).
--   Saga.did(name [, value])   the player here has done something (a guest's game tells the host)
--   Saga.fact(name), Saga.setFact(name, value), Saga.side([key]), Saga.state([quest [, key]])
--   Saga.listen(function(event, data) ... end)   "fact", "side", "step", "done", "failed", "told"

local Core = require("core")
local Net = require("net")
local json = require("json")
local World = require("coop.world")
local Guests = require("coop.guests")

local log = Core.log

local GEN = (rawget(_G, "DDSMP_SAGA_GEN") or 0) + 1
_G.DDSMP_SAGA_GEN = GEN
local function live() return rawget(_G, "DDSMP_SAGA_GEN") == GEN end

local Saga = { stats = { steps = 0, done = 0, failed = 0, told = 0, acts = 0 } }

Saga.SIDES = { "fractalgarden", "whitelotus" }
-- The odds of the hand-out. The world's first player: `first` is the chance of
-- fractalgarden. A later player while the first player is on fractalgarden's side:
-- `opposite` is the chance of whitelotus. Anybody else: even.
Saga.ODDS = { first = 0.5, opposite = 0.75 }
Saga.SELF = "self"            -- the key of the world's own player (the host; the player of a game alone)
Saga.EVERY = 2                -- seconds between looks at the quests

local quests, order = {}, {}
local listeners = {}
local mirror = { facts = {}, me = nil, roster = {} }      -- a guest's: what the host told it

local function authority() return not World.shared() or World.role == "host" end
Saga.authority = authority

local function emit(event, data)
    for _, fn in ipairs(listeners) do
        local ok, e = pcall(fn, event, data)
        if not ok then log("Saga: a listener: %s", tostring(e)) end
    end
end
function Saga.listen(fn) listeners[#listeners + 1] = fn end

local function today()
    local d = 0
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) or 0 end)
    return d
end

-- The world's record (the host's). players[key] = { side, q = { [quest] = { step, state, why,
-- ending, day } }, did = { [name] = value } }, facts[name] = { v, by, day }.
local function world()
    local w = Guests.worldData("saga")
    w.facts = w.facts or {}
    w.players = w.players or {}
    return w
end

-- The key of the player at this computer, and of a player by their id in the session.
local function keyOf(id)
    if id == nil or id == Net.S.me or id == "me" then return Saga.SELF end
    return tostring(id)
end
local function myKey()
    if authority() then return Saga.SELF end
    return tostring(Net.S.me or "me")
end
Saga.key = myKey

local function playerRecord(key)
    local w = world()
    local p = w.players[key]
    if not p then
        p = { q = {}, did = {} }
        w.players[key] = p
    end
    p.q, p.did = p.q or {}, p.did or {}
    return p
end

-- The keys of the players in the world now (the host's own first).
local function present()
    local out = { Saga.SELF }
    if World.shared() then
        for _, id in ipairs(World.targets()) do out[#out + 1] = tostring(id) end
    end
    return out
end
local function isHere(key)
    for _, k in ipairs(present()) do if k == key then return true end end
    return false
end

---------------------------------------------------------------- facts

function Saga.fact(name)
    local f = (authority() and world().facts or mirror.facts)[name]
    return f and f.v or nil
end
function Saga.factOf(name) return (authority() and world().facts or mirror.facts)[name] end

local dirty = true            -- the host: something changed that the guests are to be told

-- Makes a fact so (the host's game only; a guest's game asks through Saga.did and a step).
function Saga.setFact(name, value, by)
    if not authority() then return false end
    local w = world()
    local old = w.facts[name] and w.facts[name].v
    if old == value then return true end
    if value == nil then w.facts[name] = nil else w.facts[name] = { v = value, by = by or Saga.SELF, day = today() } end
    dirty = true
    log("Saga: fact %s = %s (was %s)", name, tostring(value), tostring(old))
    emit("fact", { name = name, value = value, old = old, by = by or Saga.SELF })
    return true
end

---------------------------------------------------------------- sides

function Saga.side(key)
    if authority() then
        local p = world().players[key or Saga.SELF]
        return p and p.side or nil
    end
    if key == nil or key == myKey() then return mirror.me and mirror.me.side or nil end
    local r = mirror.roster[key]
    return r and r.side or nil
end

-- Hands a player their side, once (`roll`: a number from 0 to 1 in place of chance, for tests).
function Saga.handOut(key, roll)
    if not authority() then return nil end
    key = key or Saga.SELF
    local p = playerRecord(key)
    if p.side then return p.side end
    roll = roll or math.random()
    local first = world().first
    -- (what the player has done decides, where there is something to go by: coop/sides.lua)
    local earned = nil
    if Saga.sideFor then
        local firstSide = first and world().players[first] and world().players[first].side or nil
        pcall(function() earned = Saga.sideFor(key, first == nil or first == key, firstSide) end)
    end
    if not first then world().first = key end
    if earned then
        p.side = earned
    elseif not first then
        p.side = roll < Saga.ODDS.first and "fractalgarden" or "whitelotus"
    elseif world().players[first] and world().players[first].side == "fractalgarden" then
        p.side = roll < Saga.ODDS.opposite and "whitelotus" or "fractalgarden"
    else
        p.side = roll < 0.5 and "fractalgarden" or "whitelotus"
    end
    dirty = true
    log("Saga: %s is on %s's side", key, p.side)
    emit("side", { key = key, side = p.side })
    return p.side
end

-- Who is on which side, of the players in the world now: { { key, side, here } }.
function Saga.roster()
    local out = {}
    if authority() then
        for _, key in ipairs(present()) do
            local p = world().players[key]
            out[#out + 1] = { key = key, side = p and p.side or nil, here = true }
        end
    else
        out[1] = { key = myKey(), side = mirror.me and mirror.me.side or nil, here = true }
        for key, r in pairs(mirror.roster) do out[#out + 1] = { key = key, side = r.side, here = r.here == true } end
    end
    return out
end

---------------------------------------------------------------- what a player has done

-- The player at this computer has done something a quest may wait for.
function Saga.did(name, value)
    if value == nil then value = true end
    if authority() then
        local p = playerRecord(Saga.SELF)
        if p.did[name] ~= value then
            p.did[name] = value
            dirty = true
        end
        return true
    end
    Saga.stats.acts = Saga.stats.acts + 1
    Net.send("sgdo", { n = tostring(name), v = value }, World.host or Net.S.owner)
    -- (it shows here at once; the host's word comes with its next telling)
    mirror.me = mirror.me or { q = {}, did = {} }
    mirror.me.did = mirror.me.did or {}
    mirror.me.did[name] = value
    return true
end
function Saga.has(name, key)
    if authority() then
        local p = world().players[key or Saga.SELF]
        return p and p.did and p.did[name] or nil
    end
    return mirror.me and mirror.me.did and mirror.me.did[name] or nil
end

Net.on("sgdo", function(sender, data)
    if not live() or not authority() or type(data) ~= "table" or type(data.n) ~= "string" then return end
    if not World.isPeer(sender) then return end
    local v = data.v
    if type(v) ~= "boolean" and type(v) ~= "number" and type(v) ~= "string" then return end
    local p = playerRecord(keyOf(sender))
    if p.did[data.n] ~= v then
        p.did[data.n] = v
        dirty = true
    end
end)

---------------------------------------------------------------- quests

function Saga.quest(def)
    if type(def) ~= "table" or type(def.id) ~= "string" or type(def.steps) ~= "table" then error("a quest needs an id and steps") end
    if not quests[def.id] then order[#order + 1] = def.id end
    quests[def.id] = def
    return def
end

-- Where a quest of a player stands: { step = the step's id, state = "run" | "done" | "failed",
-- ending, why } or nil (not begun). Without a quest: the whole record of the player.
function Saga.state(quest, key)
    local p
    if authority() then p = world().players[key or Saga.SELF] else p = mirror.me end
    if not p then return nil end
    if not quest then return p end
    local q = p.q and p.q[quest]
    if not q then return nil end
    local def = quests[quest]
    local step = def and def.steps[q.step]
    return { step = step and step.id or q.step, index = q.step, state = q.state, ending = q.ending, why = q.why }
end

local function context(key, def, q)
    local p = playerRecord(key)
    local c = { key = key, side = p.side, here = isHere(key), rec = q, day = today() }
    c.did = function(name) return p.did[name] end
    c.fact = Saga.fact
    c.set = function(name, value) return Saga.setFact(name, value, key) end
    c.others = function(side)
        local out = {}
        for _, k in ipairs(present()) do
            local o = world().players[k]
            if k ~= key and (side == nil or (o and o.side == side)) then out[#out + 1] = k end
        end
        return out
    end
    c.same = function() return p.side and c.others(p.side) or {} end
    c.opposite = function()
        if not p.side then return {} end
        return c.others(p.side == "fractalgarden" and "whitelotus" or "fractalgarden")
    end
    return c
end

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if not ok then
        log("Saga: a step: %s", tostring(a))
        return nil
    end
    return a
end

-- Begins a quest for a player (the host's game). A quest of one side is not begun for a
-- player of the other.
function Saga.begin(quest, key)
    if not authority() then return false end
    key = key or Saga.SELF
    local def = quests[quest]
    if not def then return false end
    local p = playerRecord(key)
    if p.q[quest] then return false end
    if def.side and p.side ~= def.side then return false end
    local q = { step = 1, state = "run", day = today() }
    p.q[quest] = q
    dirty = true
    log("Saga: %s begins '%s'", key, quest)
    call(def.steps[1].enter, context(key, def, q))
    emit("step", { key = key, quest = quest, step = def.steps[1].id })
    return true
end

local function look()
    local w = world()
    for key, p in pairs(w.players) do
        for _, id in ipairs(order) do
            local def, q = quests[id], p.q and p.q[id]
            if def and q and q.state == "run" then
                -- (several steps may be passed in one look)
                for _ = 1, #def.steps do
                    local step = def.steps[q.step]
                    if not step then break end
                    local c = context(key, def, q)
                    local why = call(step.fail, c)
                    if why then
                        q.state, q.why = "failed", type(why) == "string" and why or step.id
                        dirty = true
                        Saga.stats.failed = Saga.stats.failed + 1
                        log("Saga: '%s' of %s failed at '%s': %s", id, key, tostring(step.id), q.why)
                        call(def.failed, c, q.why)
                        emit("failed", { key = key, quest = id, step = step.id, why = q.why })
                        break
                    end
                    local passed = call(step.wait, c)
                    if not passed then break end
                    call(step.leave, c)
                    Saga.stats.steps = Saga.stats.steps + 1
                    dirty = true
                    if q.step >= #def.steps then
                        q.state = "done"
                        q.ending = call(def.ending, c) or (type(passed) == "string" and passed or "done")
                        Saga.stats.done = Saga.stats.done + 1
                        log("Saga: '%s' of %s ended: %s", id, key, tostring(q.ending))
                        emit("done", { key = key, quest = id, ending = q.ending })
                        break
                    end
                    q.step = q.step + 1
                    call(def.steps[q.step].enter, context(key, def, q))
                    emit("step", { key = key, quest = id, step = def.steps[q.step].id })
                end
            end
        end
    end
end

---------------------------------------------------------------- telling the guests

local lastTold = {}           -- guest id -> what it was told last (text)

local function tell(force)
    if not authority() or not World.shared() then return end
    local w = world()
    for _, id in ipairs(World.targets()) do
        local key = tostring(id)
        local roster = {}
        for _, k in ipairs(present()) do
            if k ~= key then
                local o = w.players[k]
                roster[k] = { side = o and o.side or false, here = true }
            end
        end
        local data = { f = w.facts, p = w.players[key] or { q = {}, did = {} }, r = roster }
        local text = json.encode(data)
        if force or lastTold[key] ~= text then
            lastTold[key] = text
            Saga.stats.told = Saga.stats.told + 1
            Net.send("sgst", data, id)
        end
    end
end

Net.on("sgst", function(sender, data)
    if not live() or authority() or type(data) ~= "table" then return end
    if sender ~= (World.host or Net.S.owner) then return end
    local old = mirror
    mirror = { facts = type(data.f) == "table" and data.f or {}, me = type(data.p) == "table" and data.p or { q = {}, did = {} },
        roster = type(data.r) == "table" and data.r or {} }
    mirror.me.q, mirror.me.did = mirror.me.q or {}, mirror.me.did or {}
    -- (what changed is said here as it is on the host)
    for name, f in pairs(mirror.facts) do
        local was = old.facts[name] and old.facts[name].v
        if was ~= f.v then emit("fact", { name = name, value = f.v, old = was, by = f.by }) end
    end
    for name, f in pairs(old.facts) do
        if mirror.facts[name] == nil then emit("fact", { name = name, value = nil, old = f.v }) end
    end
    if (old.me and old.me.side) ~= mirror.me.side then emit("side", { key = myKey(), side = mirror.me.side }) end
    for id, q in pairs(mirror.me.q) do
        local was = old.me and old.me.q and old.me.q[id]
        if not was or was.step ~= q.step or was.state ~= q.state then
            local def = quests[id]
            local step = def and def.steps[q.step]
            if q.state == "done" then emit("done", { key = myKey(), quest = id, ending = q.ending })
            elseif q.state == "failed" then emit("failed", { key = myKey(), quest = id, why = q.why })
            else emit("step", { key = myKey(), quest = id, step = step and step.id or q.step }) end
        end
    end
    emit("told", {})
end)

Core.every(Saga.EVERY, function()
    if not live() then return end
    local player = World.player()
    if not player or World.joining or World.gone then return end
    if not authority() then return end
    local ok, e = pcall(look)
    if not ok then log("Saga: %s", tostring(e)) end
    if dirty then
        dirty = false
        tell(false)
    end
end)

-- (a guest that has just come in is told where things stand)
Core.every(20, function()
    if live() and authority() and World.shared() then tell(true) end
end)

World.listen("loading", function()
    if not live() then return end
    mirror = { facts = {}, me = nil, roster = {} }
    lastTold = {}
    dirty = true
end)

function Saga.shutdown() listeners = {} end

Saga.world = function() return authority() and world() or mirror end
Saga.quests = function() return quests end
return Saga
