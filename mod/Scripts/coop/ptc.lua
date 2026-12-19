-- The price of PTC moves from day to day.
--
-- The game sells and buys its crypto currency at one price that never changes (the
-- laptop's mainComputer.cryptoCurrencyPrice, $18, saved with the game). Here it moves once
-- every game day: the day's change is drawn around the last day's (a run up tends to go on
-- for a while, so the price can be read and gambled on), most days move it 2 to 6 %, a move
-- of 10 % up or down comes now and then, and no day moves it more than 10 %. The price the
-- game shows and trades at is the whole dollar nearest to the exact one, which is kept here.
-- There is no highest or lowest price (it stays a dollar at least: the game divides by it).
--
-- The host's game moves it (a game alone is its own host); the price reaches the guests with
-- the laptop's other numbers (coop/sync.lua). What it was each day is kept with the save
-- (Guests.worldData), for whatever wants to show the price's course (coop/wallet.lua); the
-- guests are sent the last days of it now and then.

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Guests = require("coop.guests")

local log = Core.log

local GEN = (rawget(_G, "DDSMP_PTC_GEN") or 0) + 1
_G.DDSMP_PTC_GEN = GEN
local function live() return rawget(_G, "DDSMP_PTC_GEN") == GEN end

local Ptc = {
    MAX = 0.10,          -- no day moves the price by more than this share
    SPREAD = 0.05,       -- the spread of a day's change (most days: 2 to 6 %)
    CARRY = 0.35,        -- the share of the last day's change that carries over into today's
    KEEP = 60,           -- days of the course kept
}

local function authority() return not World.shared() or World.role == "host" end

local function record()
    local r = Guests.worldData("ptc")
    r.hist = r.hist or {}
    return r
end

local function computer() return Core.find("mainComputer_C") end
local function today()
    local d = nil
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) end)
    return d
end

-- A number drawn from the bell curve (mean 0, spread 1).
local function bell()
    local u = math.max(1e-9, math.random())
    return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * math.random())
end

-- One day: the change drawn and the price set. `r`: the change in place of a drawn one (tests).
function Ptc.step(r)
    local rec = record()
    local c = computer()
    if not c then return nil end
    local change = r or (Ptc.CARRY * (tonumber(rec.r) or 0) + bell() * Ptc.SPREAD)
    change = math.max(-Ptc.MAX, math.min(Ptc.MAX, change))
    local exact = (tonumber(rec.exact) or tonumber(c.cryptoCurrencyPrice) or 18) * (1 + change)
    local price = math.max(1, math.floor(exact + 0.5))
    rec.exact, rec.r, rec.price = exact, change, price
    rec.hist[#rec.hist + 1] = { d = rec.day, p = price, r = math.floor(change * 1000 + 0.5) / 10 }
    while #rec.hist > Ptc.KEEP do table.remove(rec.hist, 1) end
    pcall(function() c.cryptoCurrencyPrice = price end)
    Core.touched("mainComputer_C")
    return price, change
end

local function tend()
    local day = today()
    local c = computer()
    if not day or not c then return end
    local rec = record()
    local shown = tonumber(c.cryptoCurrencyPrice) or 18
    if not rec.day then
        -- (a world the price has not moved in yet: it moves from the next day on)
        rec.day, rec.exact, rec.price, rec.r = day, shown, shown, 0
        return
    end
    -- (the price was set some other way, a save from before or a cheat: it goes on from there)
    if rec.price and shown ~= rec.price then rec.exact, rec.price = shown, shown end
    if day < rec.day then rec.day = day return end
    local steps = 0
    while rec.day < day and steps < 30 do
        rec.day = rec.day + 1
        steps = steps + 1
        local price, change = Ptc.step()
        if price then log("PTC: day %d, $%d (%+.1f %%)", rec.day, price, change * 100) end
    end
    if rec.day < day then rec.day = day end
end

Core.every(3, function()
    if not live() or not authority() then return end
    if not World.player() or World.joining or World.gone then return end
    local ok, e = pcall(tend)
    if not ok then log("PTC: %s", tostring(e)) end
end)

-- The guests' copy of the course's last days.
local told = nil
Core.every(15, function()
    if not live() or not World.shared() or World.role ~= "host" then return end
    local hist = record().hist
    local prices = {}
    for i = math.max(1, #hist - 29), #hist do prices[#prices + 1] = hist[i].p end
    local data = { p = prices, r = hist[#hist] and hist[#hist].r or 0 }
    for _, id in ipairs(World.targets()) do Net.send("ptch", data, id) end
end)
Net.on("ptch", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) or type(data.p) ~= "table" then return end
    local hist = {}
    for i, p in ipairs(data.p) do
        if i > 60 then break end
        hist[#hist + 1] = { p = tonumber(p) or 18, r = 0 }
    end
    if hist[#hist] then hist[#hist].r = tonumber(data.r) or 0 end
    told = hist
end)

-- The course: { { d = day, p = price, r = change in % }, ... }, the oldest first.
function Ptc.course()
    if World.shared() and World.role == "guest" then return told or {} end
    return record().hist
end
Ptc.record = record
return Ptc
