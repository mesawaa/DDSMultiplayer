-- DDS Multiplayer (co-op): the way through Kowloon's floors.
--
-- The addon's city.walk says where somebody can walk, a character per 1 m tile on every level,
-- and where the flights of stairs run. On most levels the towers are not joined: a place a few
-- metres away can be in another part of the floor, reached only over other levels. This module
-- knows the parts and the flights between them and answers one question: standing here, which
-- flight is the first on the way to that place.
--
-- The parts are found a level at a time (KWalk.step, called now and then by who uses it), so
-- that nothing stops the game; until all are known there is no answer.

local Core = require("core")

local KWalk = {}

KWalk.WALK = 1.3                -- a way on a floor is this much longer than the straight line
KWalk.FLIGHT = 700              -- what a flight costs, in cm of walking
KWalk.REACH = 2                 -- a place off the map's ways counts as the nearest way this many tiles off
KWalk.MANY, KWalk.SPAN = 60, 9000
KWalk.AT_ONCE, KWalk.asked = 1, 0
KWalk.KEEP = 24                 -- answers kept for this many places

local map = nil                 -- nil: not read; false: there is none
local parts = {}                -- level -> { [r * W + c] = part }
local nextLevel, nextPart = 0, 0
local ends = {}                 -- part -> the flight ends in it
local allEnds = {}              -- every flight end: { x, y, z, part, other (the flight's other end), up, id }
local ready = false
local togo, togoOrder = {}, {}  -- place key -> { [end id] = cost from there to the place }

local function read()
    if map ~= nil then return map or nil end
    local Kowloon = require("coop.kowloon")
    local f = io.open(Kowloon.DIR .. "/city.walk", "rb")
    if not f then map = false return nil end
    local w = { rows = {}, flights = {} }
    for l in f:lines() do
        local c1 = l:sub(1, 1)
        if c1 == "R" then
            local n, r, s = l:match("^R (%d+) (%d+) ([^\r\n]+)")
            n, r = tonumber(n), tonumber(r)
            w.rows[n] = w.rows[n] or {}
            w.rows[n][r] = s
        elseif c1 == "F" then
            local v = {}
            for s in l:sub(3):gmatch("%-?%d+") do v[#v + 1] = tonumber(s) end
            w.flights[#w.flights + 1] = { n = v[1], br = v[2], bc = v[3], er = v[4], ec = v[5] }
        elseif c1 == "D" then
            local v = {}
            for s in l:sub(3):gmatch("%-?%d+") do v[#v + 1] = tonumber(s) end
            w.H, w.W, w.L, w.XN, w.YW, w.Z0, w.T, w.LH = v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8]
        end
    end
    f:close()
    if not w.T then map = false return nil end
    map = w
    return w
end

local function tile(n, r, c)
    local rows = map.rows[n]
    local s = rows and rows[r]
    if not s or c < 0 then return 0 end
    local b = s:byte(c + 1)
    return b and (b - 48) or 0
end

local STEPS = { { 1, -1, 0 }, { 2, 1, 0 }, { 4, 0, -1 }, { 8, 0, 1 } }

-- The parts of one level: tiles that can be walked between without leaving the level.
local function label(n)
    local w = map
    local of = {}
    parts[n] = of
    local rows = w.rows[n]
    if not rows then return end
    for r = 0, w.H - 1 do
        local s = rows[r]
        if s then
            for c = 0, #s - 1 do
                if s:byte(c + 1) - 48 >= 32 and not of[r * w.W + c] then
                    nextPart = nextPart + 1
                    local id = nextPart
                    of[r * w.W + c] = id
                    local stack = { r * w.W + c }
                    while #stack > 0 do
                        local k = stack[#stack]
                        stack[#stack] = nil
                        local kr, kc = k // w.W, k % w.W
                        local v = tile(n, kr, kc)
                        for _, st in ipairs(STEPS) do
                            if v & st[1] ~= 0 then
                                local r2, c2 = kr + st[2], kc + st[3]
                                local k2 = r2 * w.W + c2
                                if r2 >= 0 and c2 >= 0 and c2 < w.W and not of[k2] and tile(n, r2, c2) >= 32 then
                                    of[k2] = id
                                    stack[#stack + 1] = k2
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function place(n, r, c)
    local w = map
    return w.XN - r * w.T - w.T / 2, w.YW + c * w.T + w.T / 2, w.Z0 + n * w.LH
end

local function join()
    local w = map
    for _, fl in ipairs(w.flights) do
        local pb = parts[fl.n] and parts[fl.n][fl.br * w.W + fl.bc]
        local pe = parts[fl.n + 1] and parts[fl.n + 1][fl.er * w.W + fl.ec]
        if pb and pe then
            local a, b = { part = pb, up = true }, { part = pe, up = false }
            a.x, a.y, a.z = place(fl.n, fl.br, fl.bc)
            b.x, b.y, b.z = place(fl.n + 1, fl.er, fl.ec)
            a.other, b.other = b, a
            for _, e in ipairs({ a, b }) do
                allEnds[#allEnds + 1] = e
                e.id = #allEnds
                ends[e.part] = ends[e.part] or {}
                table.insert(ends[e.part], e)
            end
        end
    end
end

-- One more level's parts. true once everything is known; nil when there is no map.
function KWalk.step()
    if ready then return true end
    if not read() then return nil end
    if nextLevel < map.L then
        label(nextLevel)
        nextLevel = nextLevel + 1
        return false
    end
    join()
    ready = true
    Core.log("KWalk: %d parts on %d levels, %d flights between them", nextPart, map.L, #allEnds // 2)
    return true
end

function KWalk.ready() return ready end

-- The part a place in the world is in: (part, level), or nil off the ways.
function KWalk.partAt(x, y, feet)
    if not ready then return nil end
    local w = map
    local r, c = math.floor((w.XN - x) / w.T), math.floor((y - w.YW) / w.T)
    local n0 = math.floor((feet - w.Z0 + 60) / w.LH)
    for _, n in ipairs({ n0, n0 + 1, n0 - 1 }) do
        local of = parts[n]
        if of then
            local best, bestD = nil, nil
            for dr = -KWalk.REACH, KWalk.REACH do
                for dc = -KWalk.REACH, KWalk.REACH do
                    local r2, c2 = r + dr, c + dc
                    local p = c2 >= 0 and c2 < w.W and r2 >= 0 and of[r2 * w.W + c2]
                    local d = dr * dr + dc * dc
                    if p and (not bestD or d < bestD) then best, bestD = p, d end
                end
            end
            if best then return best, n end
        end
    end
    return nil
end

local function far(a, x, y, z)
    return math.sqrt((a.x - x) ^ 2 + (a.y - y) ^ 2) * KWalk.WALK + math.abs(a.z - z)
end

-- What it costs from every flight end to a place: looked for from the place outwards.
local function costs(part, x, y, z)
    local cost = {}
    local heap, size = {}, 0
    local function push(c, e)
        size = size + 1
        heap[size] = { c, e }
        local i = size
        while i > 1 do
            local p = i // 2
            if heap[p][1] <= heap[i][1] then break end
            heap[p], heap[i] = heap[i], heap[p]
            i = p
        end
    end
    local function pop()
        local top = heap[1]
        heap[1] = heap[size]
        heap[size] = nil
        size = size - 1
        local i = 1
        while true do
            local l, r, m = i * 2, i * 2 + 1, i
            if l <= size and heap[l][1] < heap[m][1] then m = l end
            if r <= size and heap[r][1] < heap[m][1] then m = r end
            if m == i then break end
            heap[m], heap[i] = heap[i], heap[m]
            i = m
        end
        return top[1], top[2]
    end
    for _, e in ipairs(ends[part] or {}) do
        local c = far(e, x, y, z)
        cost[e.id] = c
        push(c, e)
    end
    local done = {}
    while size > 0 do
        local c, e = pop()
        if not done[e.id] and c <= (cost[e.id] or math.huge) then
            done[e.id] = true
            local o = e.other
            if not done[o.id] and c + KWalk.FLIGHT < (cost[o.id] or math.huge) then
                cost[o.id] = c + KWalk.FLIGHT
                push(cost[o.id], o)
            end
            -- (a part with very many flights, the lanes: only the ones within reach of a walk)
            local many = #ends[e.part] > KWalk.MANY
            for _, b in ipairs(ends[e.part]) do
                if not done[b.id] and not (many and math.abs(b.x - e.x) + math.abs(b.y - e.y) > KWalk.SPAN) then
                    local c2 = c + far(b, e.x, e.y, e.z)
                    if c2 < (cost[b.id] or math.huge) then
                        cost[b.id] = c2
                        push(c2, b)
                    end
                end
            end
        end
    end
    return cost
end

-- Standing at (x, y, feet), the first flight on the way to (tx, ty, tfloor): its end on the
-- player's part { x, y, z, up } and the way's length; nil when the place is on the player's own
-- part, off the ways, or cannot be walked to.
function KWalk.first(x, y, feet, tx, ty, tfloor)
    if not ready then return nil end
    local mine = KWalk.partAt(x, y, feet)
    local theirs = KWalk.partAt(tx, ty, tfloor)
    if not mine or not theirs or mine == theirs then return nil end
    local key = string.format("%d %d %d", theirs, math.floor(tx / 100), math.floor(ty / 100))
    local cost = togo[key]
    if not cost then
        -- (a new place takes a moment to work out: one at a time, KWalk.asked is set back by who asks)
        if KWalk.asked >= KWalk.AT_ONCE then return nil end
        KWalk.asked = KWalk.asked + 1
        cost = costs(theirs, tx, ty, tfloor)
        togo[key] = cost
        togoOrder[#togoOrder + 1] = key
        if #togoOrder > KWalk.KEEP then togo[table.remove(togoOrder, 1)] = nil end
    end
    local best, bestC = nil, nil
    for _, e in ipairs(ends[mine] or {}) do
        local rest = cost[e.other.id]
        if rest then
            local c = far(e, x, y, feet) + KWalk.FLIGHT + rest
            if not bestC or c < bestC then best, bestC = e, c end
        end
    end
    return best, bestC
end

function KWalk.stats() return { parts = nextPart, ends = #allEnds, ready = ready, level = nextLevel } end

return KWalk
