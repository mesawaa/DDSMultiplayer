-- What decides a player's side in the dark-net story: what the player has done.
--
-- Every player's sales are counted by kind: psychedelics (LSD, mushrooms, DMT, and ecstasy,
-- which fractalgarden carries too) against the hard drugs (heroin, cocaine, meth); weed and
-- amphetamine count for neither. Clients who overdose on what a player sold them, and
-- clients a player has got addicted, count toward the hard side. The game keeps none of this
-- per drug or per player, so it is counted here, in every player's own record of the story
-- (coop/saga.lua: what a player has done).
--
-- How far a player leans to whitelotus is
--     (hard grams + OD * ods + ADDICTED * addicted clients) / (all of that + psychedelic grams);
-- the first player handed a side goes to whitelotus above one half, a later one while the
-- first is on fractalgarden's side already from a quarter on (the host's side pulls guests
-- the other way), and anyone else again from one half. A player who has sold nothing of
-- either kind gets the game's odds (Saga.ODDS).
--
-- A sale happens in the game of the player who made it; that game tells the host (the
-- client's number with it, so that the host knows whose client overdosed or got addicted).

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Guests = require("coop.guests")
local Saga = require("coop.saga")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_SIDES_GEN") or 0) + 1
_G.DDSMP_SIDES_GEN = GEN
local function live() return rawget(_G, "DDSMP_SIDES_GEN") == GEN end

local Sides = { OD = 30, ADDICTED = 15, PULL = 0.25, stats = { sales = 0, od = 0 } }
Sides.PSY = { ["DRUG-LSD"] = true, ["DRUG-MUSHROOMS"] = true, ["DRUG-DMT"] = true, ["DRUG-ECSTASY"] = true }
Sides.HARD = { ["DRUG-HEROIN"] = true, ["DRUG-COCAINE"] = true, ["DRUG-METH"] = true }

local NPC = "/Game/Skeletal/NPC/baseNPC.baseNPC_C"

local function authority() return not World.shared() or World.role == "host" end
local function sales() return Core.find("salesManager_C") end

-- The host's record: client number (as text) -> key of the player who last sold to them;
-- the clients already counted as overdosed.
local function record()
    local r = Guests.worldData("sides")
    r.last = r.last or {}
    r.od = r.od or {}
    return r
end

local function add(key, name, amount)
    local p = Saga.world().players
    p[key] = p[key] or { q = {}, did = {} }
    local did = p[key].did
    did = did or {}
    p[key].did = did
    did[name] = (tonumber(did[name]) or 0) + amount
end

-- A sale, as the host keeps it.
local function counted(key, kind, grams, client)
    if kind == "psy" or kind == "hard" then add(key, "sold:" .. kind, grams) end
    if client and client >= 0 then record().last[tostring(client)] = key end
    Sides.stats.sales = Sides.stats.sales + 1
end
Sides.counted = counted

-- What a client got: the drug's item name and the grams.
local function sold(npc)
    local id, grams = nil, 0
    pcall(function() grams = tonumber(npc.drugReceivedQuantity) or 0 end)
    pcall(function()
        npc.drugsDemandedID:ForEach(function(_, el) if not id then id = el:get():ToString() end end)
    end)
    local client = nil
    pcall(function()
        local s = sales()
        client = tonumber(s.orderListClientID[npc.orderID + 1])
    end)
    local kind = id and (Sides.PSY[id] and "psy" or (Sides.HARD[id] and "hard")) or nil
    return kind, grams, client, id
end

Core.Hooks.add(NPC .. ":drugSaleSuccesfull", function(ctx)
    if not live() then return end
    local npc = ctx:get()
    if not valid(npc) then return end
    local kind, grams, client, id = sold(npc)
    if not id then return end
    if authority() then
        counted(Saga.SELF, kind, grams, client)
    else
        Net.send("sdsale", { k = kind or "", g = grams, c = client or -1 }, World.host or Net.S.owner)
    end
    Core.vlog("Sides: sold %d g of %s (%s) to client %s", grams, tostring(id), tostring(kind), tostring(client))
end)

Net.on("sdsale", function(sender, data)
    if not live() or not authority() or type(data) ~= "table" or not World.isPeer(sender) then return end
    local kind = (data.k == "psy" or data.k == "hard") and data.k or nil
    counted(tostring(sender), kind, math.max(0, math.min(100000, tonumber(data.g) or 0)), tonumber(data.c))
end)

-- (the host, now and then) Clients who overdosed since the last look: the player who last
-- sold to them gets it counted. Addicted clients are counted as they are now.
local function look()
    local s = sales()
    if not valid(s) then return end
    local r = record()
    local ods, addicted = {}, {}
    pcall(function() s.clientsOD:ForEach(function(i, el) ods[i] = el:get() == true end) end)
    pcall(function() s.clientsDrugAddictedTo:ForEach(function(i, el) addicted[i] = tonumber(el:get()) or -1 end) end)
    for i, od in pairs(ods) do
        local client = tostring(i - 1)
        if od and not r.od[client] then
            r.od[client] = true
            local key = r.last[client]
            if key then
                add(key, "od", 1)
                Sides.stats.od = Sides.stats.od + 1
                log("Sides: client %s overdosed (sold by %s)", client, key)
            end
        end
    end
    local per = {}
    for i, a in pairs(addicted) do
        local key = r.last[tostring(i - 1)]
        if key and a > 0 then per[key] = (per[key] or 0) + 1 end
    end
    for key, p in pairs(Saga.world().players) do
        p.did = p.did or {}
        p.did.addicted = per[key] or 0
    end
end

Core.every(10, function()
    if not live() or not authority() or not World.player() or World.joining or World.gone then return end
    local ok, e = pcall(look)
    if not ok then log("Sides: %s", tostring(e)) end
end)

-- How far a player leans to whitelotus: 0 (all psychedelics) to 1, nil with nothing to go by.
function Sides.lean(key)
    local p = Saga.world().players[key or Saga.SELF]
    local did = p and p.did or {}
    local psy, hard = tonumber(did["sold:psy"]) or 0, tonumber(did["sold:hard"]) or 0
    local dark = hard + Sides.OD * (tonumber(did.od) or 0) + Sides.ADDICTED * (tonumber(did.addicted) or 0)
    if psy + dark <= 0 then return nil end
    return dark / (psy + dark)
end

-- The side a player gets, from the lean (Saga.handOut asks this; nil: the game's odds).
Saga.sideFor = function(key, first, firstSide)
    local lean = Sides.lean(key)
    if not lean then return nil end
    local from = 0.5
    if not first and firstSide == "fractalgarden" then from = Sides.PULL end
    if lean == from then return nil end
    return lean > from and "whitelotus" or "fractalgarden"
end

function Sides.shutdown() if Saga.sideFor then Saga.sideFor = nil end end
Sides.record = record
return Sides
