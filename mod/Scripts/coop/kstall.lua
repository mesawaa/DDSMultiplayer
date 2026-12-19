-- Market stalls in the Kowloon city: a corner of a store where the store's keeper sells the
-- player's product for them.
--
--   * A stall is bought from the keeper of a den, for KStall.PRICE: every player can have one in
--     each area of the city (three). It is set up in the nearest store of that area that sells plain goods (the two
--     fixed shops and the trades with a screen of their own are left out). The store goes on
--     with its own trade.
--   * A small safe then stands in that store (the game's small safe as a plain container, made smaller): on
--     the counter beside the till where there is room, else on the floor by the counter. It
--     is a container of the game's: the player puts bags in and takes them out with the
--     game's own screen. It takes the drugs Shady has a price for and holds KStall.CAP grams.
--   * What lies in the safe is sold on a timer: nobody comes to buy. The price of a gram is
--     the player's own price for that drug in Shady, of which the player gets KStall.SHARE.
--     How fast it goes follows what the game's clients go by: the price against the price
--     they expect and the reputation, how pure the bag is against what the area expects
--     (well under it: not sold at all), the area's taste for the drug, and whether the drug
--     is on sale in Shady at all.
--   * The money is kept by the keeper and asked for in their talk ("My money"). When a drug
--     has sold out every player is told.
--   * The stall is on the map with the game's hideout icon, and in Shady Comm under KOWLOON
--     STALLS (the second half of this file).
--
-- A stall belongs to the player who bought it (one per player in each area, and only they are told
-- when a drug sells out), but in co-op every player sees every stall (in Shady, on the map), fills
-- and empties its safe and takes its money. The host keeps every
-- player's (Guests.worldData) and sells; a guest's game is told of every change (of all stalls:
-- a store has one stall at most), and tells the host what its player put into the safe or took
-- out of it. The safe itself is in no save: the owner's game makes it while its player is near,
-- and fills it with what the stall holds.

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Guests = require("coop.guests")
local Repl = require("coop.repl")
local Hud = require("coop.hud")
local Sync = require("coop.sync")
local KShop = require("coop.kshop")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KSTALL_GEN") or 0) + 1
_G.DDSMP_KSTALL_GEN = GEN
local function live() return rawget(_G, "DDSMP_KSTALL_GEN") == GEN end

local KStall = { stats = { sold = 0, paid = 0, made = 0 } }

KStall.PRICE = 1200
KStall.CAP = 100                 -- grams the safe holds
KStall.SHARE = 0.6               -- of the price, to the player (the keeper keeps the rest)
KStall.RATE = 6                  -- grams a game hour, at a fair price and a clean bag
KStall.CHUNK = { 1, 4 }          -- grams sold at a time
KStall.HOLD = 6                  -- seconds nothing is sold after somebody was at the safe
KStall.TRADES = { general = true, chemist = true, kiosk = true, herbs = true, rags = true, pawn = true, powder = true }
KStall.SCALE = 0.5               -- of the game's small safe
KStall.TILL = 28                 -- the till on a counter, from its middle
KStall.GRID = { 4, 3 }
KStall.NAME = "Stall safe"
KStall.NEAR, KStall.FAR = 2500, 3500
KStall.REACH = 450               -- the safe is watched for changes while the player is this near
KStall.YAW = 0                   -- of the safe against the way the keeper looks
KStall.MARKER = 2                -- the game's hideout icon

-- (the game's plain container with the small safe's mesh. Never the safe's own class: the game takes
-- every one of those for a safe its dealers can drop cash in, and one that goes takes the area's
-- cash drop with it)
local SAFE = "/Game/Interactive/containerBase.containerBase_C"
local SAFE_MESH = "/Game/StaticMeshes/Furniture/smallSafe.smallSafe"
local DRUG_CATEGORIES = { 4, 8 }
local DRUGS = { ["DRUG-MARIHUANA"] = "Marijuana", ["DRUG-AMPHETAMINE"] = "Amphetamine", ["DRUG-ECSTASY"] = "Ecstasy", ["DRUG-METH"] = "Meth",
    ["DRUG-COCAINE"] = "Cocaine", ["DRUG-HEROIN"] = "Heroin", ["DRUG-FENTANYL"] = "Fentanyl" }
KStall.DRUGS = DRUGS
local K_FORM, K_HUM, K_NAME = "SubstanceForm_10_C925520C4AB9EFE7114FA789E8C6ED6A", "Humidity_13_89BE6EF14389F8190C5A7FA273040A2B",
    "SubstanceName_16_B4DFC395423C963522E86AA3E95B2CFB"
-- (a bag's mix travels with these names cut short)
local LONG = { "MixContents_4_087C32B1445FBB5223EDA2A1A88D5B16", "MixProportions_7_B6CEC0E14F7E77A2F3CFCEB78B49F4C0", K_FORM, K_HUM, K_NAME }

local function active() return World.extras() and Core.config.KowloonShop ~= false and Core.config.KowloonStalls ~= false end
local function guest() return World.role == "guest" end
local function hostId() return World.host or Net.S.owner end

local function kowloon()
    local K = nil
    pcall(function() K = require("coop.kowloon") end)
    return K
end

local function zoneOf(pl)
    local K, z = kowloon(), nil
    pcall(function() z = K.zoneAt(pl.x, pl.y) end)
    return z
end

local function zoneRow(id)
    local K = kowloon()
    for _, z in ipairs(K and K.ZONES or {}) do
        if z.id == id then return z end
    end
    return nil
end
function KStall.zoneName(id) return (zoneRow(id) or {}).name or "Kowloon" end

---------------------------------------------------------------- the stalls of this world

-- stall id (the area's zone id for the host's, "ZONE@<player id>" for a guest's) -> { zn (the area), ow
--   (the owner: "h" the host of this world, else the guest's player id), k (the store), d (the den it was bought at), x, y, z, lv (of the store's keeper),
--   sx, sy, sz, syaw (the safe, once a game has found its place), nm (the keeper's name, once
--   seen), rows = { { n, g, q, m } } (bags: item, grams of one, how many, mix), cash,
--   acc = { [item] = grams due }, made = { [item] = dollars since it was last sold out },
--   log = { text } (what the keeper wrote), at (game minutes the sales were last run at) }
local guestView = {}
local function stalls()
    if guest() then return guestView end
    local s = nil
    pcall(function()
        local d = Guests.worldData("kstall")
        d.s = type(d.s) == "table" and d.s or {}
        s = d.s
    end)
    return s or {}
end
KStall.stalls = stalls

-- Who owns a stall, and which area it is in (stalls from before owners were kept are the host's).
local function me() if guest() then return tostring(Net.S.me or "?") end return "h" end
local function idFor(zone, owner) return owner == "h" and zone or (zone .. "@" .. tostring(owner)) end
local function ownerOf(id, s) return (s and s.ow) or tostring(id):match("@(.+)$") or "h" end
local function areaOf(id, s) return (s and s.zn) or tostring(id):match("^[^@]+") end
local function mine(id, s) return s ~= nil and ownerOf(id, s) == me() end
KStall.areaOf, KStall.ownerOf = areaOf, ownerOf
-- The colour a stall's icon has where it is shown (the map, the markers in the city): in a shared
-- world the colour of the player who owns it, as the map has the players; nil in a game alone
-- (the map's own yellow).
function KStall.colourOf(id, s)
    if not World.active then return nil end
    local colour = nil
    pcall(function()
        local Colours = require("coop.colours")
        local owner = ownerOf(id, s)
        if owner == me() then colour = Colours.of(nil)
        elseif owner == "h" then colour = Colours.of(hostId())
        else colour = Colours.of(owner) end
    end)
    return colour
end
-- This player's stalls: id -> stall.
function KStall.mine()
    local out = {}
    for id, s in pairs(stalls()) do if mine(id, s) then out[id] = s end end
    return out
end

local function stallOfStore(key)
    for zone, s in pairs(stalls()) do
        if s.k == key then return zone, s end
    end
    return nil
end

local function gramsOf(rows)
    local g = 0
    for _, r in ipairs(rows or {}) do g = g + (r.g or 0) * (r.q or 1) end
    return g
end
KStall.gramsOf = gramsOf

local function short(m)
    m = tostring(m or "")
    for i, name in ipairs(LONG) do m = m:gsub(name, "#" .. i) end
    return m
end
local function long(m)
    m = tostring(m or "")
    for i, name in ipairs(LONG) do m = m:gsub("#" .. i, name) end
    return m
end

-- The keeper's look, for their face in Shady: the parts of the game's character who keeps the store, read
-- once the owner has been near ({ { m, t, h } } as Avatar.buildCopy takes them). Paths under the
-- character parts' folder are kept short ("~").
local PARTS_ROOT = "/Game/CitizenNPC/CharacterParts/"
local function pathOf(obj)
    local full = tostring(obj:GetFullName()):match("^%S+%s+(%S+)$")
    if not full or full:find(":", 1, true) then return nil end
    local pkg = full:match("^([^.]+)")
    if pkg:sub(1, #PARTS_ROOT) == PARTS_ROOT then return "~" .. pkg:sub(#PARTS_ROOT + 1) end
    return pkg
end
local function fullPath(short)
    if type(short) ~= "string" or short == "" then return nil end
    local pkg = short:sub(1, 1) == "~" and (PARTS_ROOT .. short:sub(2)) or short
    return pkg .. "." .. (pkg:match("[^/]+$") or "")
end
local function readFace(npc)
    local list, seen = {}, {}
    local function one(c)
        if not valid(c) or seen[c:GetAddress()] then return end
        seen[c:GetAddress()] = true
        local m = c.SkeletalMesh
        if not valid(m) then return end
        local part = { m = pathOf(m), t = {} }
        if not part.m then return end
        for i = 0, c:GetNumMaterials() - 1 do
            local mt, path = c:GetMaterial(i), nil
            if valid(mt) then
                path = pathOf(mt)
                -- (a material made in the world: the one it was made from)
                if not path then pcall(function() if valid(mt.Parent) then path = pathOf(mt.Parent) end end) end
            end
            part.t[i + 1] = path or ""
        end
        if not c:IsVisible() then part.h = true end
        list[#list + 1] = part
    end
    -- (the body first: the others take their pose from it)
    pcall(one, npc.Mesh)
    local comps = npc:GetComponentsByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"))
    for _, e in ipairs(type(comps) == "table" and comps or {}) do
        local c = e
        if type(e) == "userdata" and e.IsValid == nil and e.get then c = e:get() end
        pcall(one, c)
    end
    return #list > 0 and list or nil
end
function KStall.faceOfWire(f)
    if type(f) ~= "table" or #f == 0 or #f > 12 then return nil end
    local out = {}
    for i, p in ipairs(f) do
        if type(p) ~= "table" or type(p.m) ~= "string" or #p.m > 200 then return nil end
        local t = {}
        for j, mt in ipairs(type(p.t) == "table" and p.t or {}) do
            if j > 16 then break end
            t[j] = (type(mt) == "string" and #mt <= 200) and mt or ""
        end
        out[i] = { m = p.m, t = t, h = p.h == true or nil }
    end
    return out
end

local function wireRows(rows)
    local out = {}
    for i, r in ipairs(rows or {}) do out[i] = { r.n, r.g, r.q, short(r.m) } end
    return out
end
local function rowsOfWire(list)
    local out = {}
    for _, e in ipairs(type(list) == "table" and list or {}) do
        if type(e) == "table" and type(e[1]) == "string" and tonumber(e[2]) and tonumber(e[3]) then
            out[#out + 1] = { n = e[1], g = tonumber(e[2]), q = math.floor(tonumber(e[3])), m = long(e[4]) }
        end
    end
    return out
end

local function wire(s)
    return { zn = s.zn, ow = s.ow, fc = s.fc, k = s.k, d = s.d, x = s.x, y = s.y, z = s.z, lv = s.lv, sx = s.sx, sy = s.sy, sz = s.sz, syaw = s.syaw, nm = s.nm,
        rows = wireRows(s.rows), cash = s.cash or 0, log = s.log or {}, pr = s.pr }
end
local function ofWire(w)
    if type(w) ~= "table" or not tonumber(w.k) then return nil end
    return { zn = type(w.zn) == "string" and w.zn or nil, ow = type(w.ow) == "string" and w.ow or nil, fc = KStall.faceOfWire(w.fc),
        k = tonumber(w.k), d = tonumber(w.d), x = tonumber(w.x) or 0, y = tonumber(w.y) or 0, z = tonumber(w.z) or 0, lv = tonumber(w.lv) or 0,
        sx = tonumber(w.sx), sy = tonumber(w.sy), sz = tonumber(w.sz), syaw = tonumber(w.syaw), nm = type(w.nm) == "string" and w.nm or nil,
        rows = rowsOfWire(w.rows), cash = tonumber(w.cash) or 0, log = type(w.log) == "table" and w.log or {},
        pr = type(w.pr) == "table" and w.pr or nil }
end

---------------------------------------------------------------- the time and the prices

local function gameMinutes()
    local m = nil
    pcall(function()
        local d = Core.find("dayTimeControler_C")
        m = (tonumber(d.curDayNum) or 0) * 1440 + (tonumber(d.curHour) or 0) * 60 + (tonumber(d.curMinute) or 0)
    end)
    return m
end

local function plain(s) return (tostring(s):gsub('"', ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function drugId(s)
    s = plain(s):upper()
    if s:sub(1, 5) ~= "DRUG-" then s = "DRUG-" .. s end
    return s
end

-- The drug a bag is sold as: its own item, or for a cut bag (the game's ITEM-DRUG-MIX, whose
-- drugs are named only in its mix) the drug with the largest share of it. Nil: no drug.
local function drugOf(r)
    if DRUGS[r.n] then return r.n end
    local m = tostring(r.m or "")
    local names, parts = m:match("MixContents[^=]*=%((.-)%)"), m:match("MixProportions[^=]*=%((.-)%)")
    if not names or not parts then return nil end
    local shares = {}
    for p in parts:gmatch("[^,]+") do shares[#shares + 1] = tonumber(p) or 0 end
    local best, top, i = nil, 0, 0
    for n in names:gmatch("[^,]+") do
        i = i + 1
        n = plain(n)
        if DRUGS[n] and (shares[i] or 0) > top then best, top = n, shares[i] end
    end
    return best
end
KStall.drugOf = drugOf

-- What Shady has for every drug in this game: { [item] = { price, expected, on } }, and the two
-- numbers the game's clients judge a price by.
local function shadyPrices()
    local P = { mult = 0.9, rep = 0 }
    pcall(function()
        local mc = Core.find("mainComputer_C")
        local v = Repl.export(mc, { "drugsAvailableIDs", "drugSalePrices", "drugExpectedPrices", "drugsSaleEnabled" })
        local ids, sale = Repl.splitArray(v.drugsAvailableIDs or "()"), Repl.splitArray(v.drugSalePrices or "()")
        local exp, on = Repl.splitArray(v.drugExpectedPrices or "()"), Repl.splitArray(v.drugsSaleEnabled or "()")
        for i, id in ipairs(ids) do
            P[drugId(id)] = { price = tonumber(sale[i]) or 0, expected = tonumber(exp[i]) or 0, on = plain(on[i] or "True"):lower() ~= "false" }
        end
    end)
    pcall(function() P.mult = tonumber(Core.find("salesManager_C").priceMultiplierDef) or 0.9 end)
    pcall(function() P.rep = (tonumber(Core.find("statisticsManager_C").reputationFactorLevel) or 0) / 100 end)
    if P.mult <= 0 then P.mult = 0.9 end
    return P
end
KStall.shadyPrices = shadyPrices

-- How fast a bag goes, against KStall.RATE: 0 is never.
local function pace(zone, id, pure, P)
    local p = P[id]
    if not p or not p.on or p.price <= 0 or p.expected <= 0 then return 0 end
    -- (the price, as salesManager's checkClientInterested takes it: too high is no sale, high is seven in ten lost)
    local m = (p.price / p.expected - 1) / P.mult
    local over = m - P.rep
    local f = 1
    if over > 0.175 then return 0 end
    if over > 0.06 then f = 0.3 else f = math.max(0.6, math.min(1.5, 1 - m)) end
    local z = zoneRow(zone) or {}
    local q = tonumber(z.quality) or 0.5
    if pure < q * 0.5 then return 0 end
    if pure < q then
        f = f * (0.1 + 0.5 * (pure - q * 0.5) / (q * 0.5))
    else
        f = f * (0.6 + 0.4 * (pure - q) / math.max(0.01, 1 - q))
    end
    local taste = type(z.demand) == "table" and z.demand[id] and tonumber(z.demand[id][1]) or 1
    return f * math.max(0.4, math.min(1.6, taste))
end
KStall.pace = pace

local function cut(grams, price) return grams * price * KStall.SHARE end

-- What the screen in Shady and the talk show of a stall: { lines = { { id, name, grams, pure,
-- price, cut, pace } } by drug, grams, cash }. The prices are the host's (a guest is sent them).
function KStall.view(zone)
    local s = stalls()[zone]
    if not s then return nil end
    local P = (guest() and s.pr) and nil or shadyPrices()
    local by, order = {}, {}
    for _, r in ipairs(s.rows or {}) do
        local id = drugOf(r)
        if id then
            local e = by[id]
            if not e then
                e = { id = id, name = DRUGS[id] or id, grams = 0, pureSum = 0 }
                by[id] = e
                order[#order + 1] = e
            end
            local g = r.g * r.q
            e.grams = e.grams + g
            e.pureSum = e.pureSum + g * KShop.pureOf(r.m, id)
        end
    end
    for _, e in ipairs(order) do
        e.pure = e.grams > 0 and e.pureSum / e.grams or 1
        if P then
            e.price = P[e.id] and P[e.id].price or 0
            e.pace = pace(areaOf(zone, s), e.id, e.pure, P)
        else
            local sent = s.pr[e.id]
            e.price, e.pace = sent and tonumber(sent[1]) or 0, sent and tonumber(sent[2]) or 0
        end
        e.cut = math.floor(cut(e.grams, e.price) + 0.5)
    end
    table.sort(order, function(a, b) return a.name < b.name end)
    return { lines = order, grams = gramsOf(s.rows), cash = math.floor(s.cash or 0), name = s.nm, zone = zone, log = s.log or {} }
end

---------------------------------------------------------------- telling the other games

local dirty = {}             -- zone -> its stall has changed (the host tells the guests; every game redraws)
local changedAt = 0
local function touch(zone)
    dirty[zone] = true
    changedAt = os.clock()
end

local function send(zone, target)
    if World.role ~= "host" then return end
    local s = stalls()[zone]
    local w = s and wire(s) or nil
    if w then
        -- (a guest shows the host's prices, and how each drug goes)
        w.pr = {}
        local v = KStall.view(zone)
        for _, e in ipairs(v and v.lines or {}) do w.pr[e.id] = { e.price, math.floor(e.pace * 100 + 0.5) / 100 } end
    end
    Net.send("kst", { z = zone, s = w }, target)
end

local function toastOwner(zone, text)
    local s = stalls()[zone]
    local who = s and s.nm or "Kowloon stall"
    local owner = ownerOf(zone, s)
    if owner == "h" then
        Hud.toast(who .. ": " .. text, 7)
    elseif World.role == "host" then
        Net.send("kstm", { z = zone, m = text }, owner)
    end
end

---------------------------------------------------------------- bags: reading and filling an inventory

local INV = { "InventoryComponent.ItemNames", "InventoryComponent.ItemQuantities", "InventoryComponent.ItemCurAmount",
    "InventoryComponent.ItemMixProportions", "InventoryComponent.ItemLocalGuids" }

local function guidOf(text)
    local g = {}
    for k, v in tostring(text):gmatch("(%a)=(%-?%d+)") do g[k] = tonumber(v) end
    if not (g.A and g.B and g.C and g.D) then return nil end
    return { A = g.A, B = g.B, C = g.C, D = g.D }
end

local function read(actor)
    local v = Repl.export(actor, INV)
    local names, counts = Repl.splitArray(v[INV[1]] or "()"), Repl.splitArray(v[INV[2]] or "()")
    local amounts, mixes, guids = Repl.splitArray(v[INV[3]] or "()"), Repl.splitArray(v[INV[4]] or "()"), Repl.splitArray(v[INV[5]] or "()")
    local out = {}
    for i, name in ipairs(names) do
        out[#out + 1] = { n = plain(name), q = math.floor(tonumber(counts[i]) or 0), g = tonumber(amounts[i]) or 0, m = tostring(mixes[i] or ""),
            guid = guidOf(guids[i]), guidText = tostring(guids[i] or "") }
    end
    return out
end

local function keyOf(r) return string.format("%s|%.2f|%s", r.n, r.g, r.m) end
local function mapOf(rows)
    local map, first = {}, {}
    for _, r in ipairs(rows or {}) do
        local k = keyOf(r)
        map[k] = (map[k] or 0) + (r.q or 1)
        first[k] = first[k] or r
    end
    return map, first
end
local function sigOf(rows)
    local map = mapOf(rows)
    local keys = {}
    for k, q in pairs(map) do keys[#keys + 1] = k .. "x" .. q end
    table.sort(keys)
    return table.concat(keys, ";")
end
local function copy(rows)
    local out = {}
    for i, r in ipairs(rows or {}) do out[i] = { n = r.n, g = r.g, q = r.q, m = r.m } end
    return out
end

-- What went in and what came out between two lists of bags.
local function diff(old, new)
    local a, fa = mapOf(old)
    local b, fb = mapOf(new)
    local adds, takes = {}, {}
    for k, q in pairs(b) do
        local d = q - (a[k] or 0)
        if d > 0 then adds[#adds + 1] = { n = fb[k].n, g = fb[k].g, q = d, m = fb[k].m } end
    end
    for k, q in pairs(a) do
        local d = q - (b[k] or 0)
        if d > 0 then takes[#takes + 1] = { n = fa[k].n, g = fa[k].g, q = d, m = fa[k].m } end
    end
    return adds, takes
end

local function formOf(m) return math.floor(tonumber(tostring(m):match("SubstanceForm[^=]*=(%-?%d+)")) or 0) end

-- Puts bags into an inventory (a safe's, a player's) with their mixes: the add call cannot carry a
-- mix's two lists, so each is written into the row the call has made. Returns how many bags did not go in,
-- as rows.
local function addRows(actor, rows)
    local inv = actor.InventoryComponent
    local G, M = INV[5], INV[4]
    local left = {}
    for _, r in ipairs(rows) do
        local before = {}
        for _, g in ipairs(Repl.splitArray(Repl.export(actor, { G })[G] or "()")) do before[tostring(g)] = true end
        local rest = r.q
        local ok, e = pcall(function()
            local added, restOut, guid = {}, {}, {}
            inv:AddItem(FName(r.n), FText(""), r.q, r.g, { [K_FORM] = formOf(r.m), [K_HUM] = 0.0, [K_NAME] = FText("") },
                { A = 0, B = 0, C = 0, D = 0 }, true, false, -1, false, false, added, restOut, guid)
            rest = math.max(0, math.floor(tonumber(restOut.QuantityLeft) or 0))
        end)
        if not ok then
            log("Market stalls: %s x%d could not be added: %s", r.n, r.q, tostring(e))
            rest = r.q
        end
        if rest < r.q and r.m ~= "" then
            local v = Repl.export(actor, { G, M })
            local guids, mixes = Repl.splitArray(v[G] or "()"), Repl.splitArray(v[M] or "()")
            local wrote = false
            for i, g in ipairs(guids) do
                if not before[tostring(g)] then
                    mixes[i] = r.m
                    wrote = true
                end
            end
            if wrote then Repl.import(actor, { [M] = Repl.joinArray(mixes) }) end
        end
        if rest > 0 then left[#left + 1] = { n = r.n, g = r.g, q = rest, m = r.m } end
    end
    pcall(function() inv:DispatchUpdate() end)
    return left
end
KStall.addRows = addRows

local function empty(actor)
    local inv = actor.InventoryComponent
    for _, r in ipairs(read(actor)) do
        if r.guid then pcall(function() inv:RemoveItem(r.guid, r.q) end) end
    end
end

local function fill(actor, rows)
    empty(actor)
    local left = addRows(actor, rows)
    if #left > 0 then log("Market stalls: %d kind(s) of bag did not fit into the safe", #left) end
end

-- True while the player has the safe's screen open.
local function isOpen(player, actor)
    local yes = false
    pcall(function() yes = player.inventoryOpen == true and valid(player.curContainer) and player.curContainer:GetAddress() == actor:GetAddress() end)
    return yes
end

local function redraw(player, actor)
    pcall(function()
        if not isOpen(player, actor) then return end
        local w = player.InventoryWidget
        w:renderContainer(actor)
        w:RefreshInventory()
    end)
    pcall(function() player:refreshBackpackData() end)
end

---------------------------------------------------------------- the stall's stock (the host's, or single player's)

local hold = {}              -- zone -> os.clock() until which nothing is sold (somebody is at the safe)

local function note(s, text)
    s.log = s.log or {}
    s.log[#s.log + 1] = text
    while #s.log > 8 do table.remove(s.log, 1) end
end

-- Takes bags out of a stall's stock and puts bags in; returns what did not fit under the cap.
local function apply(zone, adds, takes)
    local s = stalls()[zone]
    if not s then return adds end
    s.rows = s.rows or {}
    for _, t in ipairs(takes or {}) do
        local k, need = keyOf(t), t.q
        for i = #s.rows, 1, -1 do
            local r = s.rows[i]
            if need > 0 and keyOf(r) == k then
                local n = math.min(need, r.q)
                r.q, need = r.q - n, need - n
                if r.q <= 0 then table.remove(s.rows, i) end
            end
        end
    end
    local back = {}
    local total = gramsOf(s.rows)
    for _, a in ipairs(adds or {}) do
        local fits = a.q
        if a.g > 0 then fits = math.max(0, math.min(a.q, math.floor((KStall.CAP - total + 0.001) / a.g))) end
        if fits > 0 then
            local k, merged = keyOf(a), false
            for _, r in ipairs(s.rows) do
                if keyOf(r) == k then r.q, merged = r.q + fits, true break end
            end
            if not merged then s.rows[#s.rows + 1] = { n = a.n, g = a.g, q = fits, m = a.m } end
            total = total + fits * a.g
            -- (a drug that is stocked again starts a new count of what it has made)
            local d = drugOf(a)
            if s.made and d then s.made[d] = s.made[d] or 0 end
        end
        if fits < a.q then back[#back + 1] = { n = a.n, g = a.g, q = a.q - fits, m = a.m } end
    end
    hold[zone] = os.clock() + KStall.HOLD
    touch(zone)
    return back
end

-- Sells `grams` of a drug out of the purest bag of it.
local function sell(s, id, grams, price)
    local best, bestPure = nil, -1
    for i, r in ipairs(s.rows) do
        if drugOf(r) == id then
            local p = KShop.pureOf(r.m, id)
            if p > bestPure then best, bestPure = i, p end
        end
    end
    if not best then return 0 end
    local r = s.rows[best]
    -- (one bag of a stack is opened)
    if r.q > 1 then
        r.q = r.q - 1
        r = { n = r.n, g = r.g, q = 1, m = r.m }
        s.rows[#s.rows + 1] = r
        best = #s.rows
    end
    local sold = math.min(grams, r.g)
    r.g = r.g - sold
    if r.g <= 0.001 then table.remove(s.rows, best) end
    local money = cut(sold, price)
    s.cash = (s.cash or 0) + money
    s.made = s.made or {}
    s.made[id] = (s.made[id] or 0) + money
    KStall.stats.sold, KStall.stats.made = KStall.stats.sold + sold, KStall.stats.made + money
    return sold
end

local priceSig = {}
local function runSales()
    if guest() or not active() then return end
    local now = gameMinutes()
    if not now then return end
    local P = nil
    for zone, s in pairs(stalls()) do
        local last = tonumber(s.at)
        s.at = now
        local dt = last and (now - last) or 0
        if dt > 0 and dt < 3 * 1440 and #(s.rows or {}) > 0 and (hold[zone] or 0) < os.clock() then
            P = P or shadyPrices()
            -- the drugs in the safe that go at all, each by its purest bag
            local kinds, n = {}, 0
            for _, r in ipairs(s.rows) do
                local d = drugOf(r)
                local f = d and pace(areaOf(zone, s), d, KShop.pureOf(r.m, d), P) or 0
                if f > 0 and (not kinds[d] or f > kinds[d]) then
                    if not kinds[d] then n = n + 1 end
                    kinds[d] = f
                end
            end
            s.acc = s.acc or {}
            local any = false
            for id, f in pairs(kinds) do
                s.acc[id] = (s.acc[id] or 0) + KStall.RATE * f / n * dt / 60
                while s.acc[id] >= 1 do
                    local want = math.min(math.floor(s.acc[id]), math.random(KStall.CHUNK[1], KStall.CHUNK[2]))
                    local sold = sell(s, id, want, P[id].price)
                    if sold <= 0 then
                        s.acc[id] = 0
                        break
                    end
                    s.acc[id] = s.acc[id] - sold
                    any = true
                end
                local leftOf = 0
                for _, r in ipairs(s.rows) do if drugOf(r) == id then leftOf = leftOf + r.g * r.q end end
                if leftOf <= 0 then
                    s.acc[id] = nil
                    local text = string.format("%s sold out. $%d is waiting for you.", DRUGS[id] or id, math.floor(s.cash or 0))
                    note(s, text)
                    if s.made then s.made[id] = nil end
                    toastOwner(zone, text)
                    any = true
                end
            end
            if any then touch(zone) end
        end
        -- (the host's prices have changed: the guests' screens show them)
        if World.role == "host" and #(s.rows or {}) > 0 then
            P = P or shadyPrices()
            local parts = {}
            for id in pairs(DRUGS) do parts[#parts + 1] = id .. (P[id] and (P[id].price .. (P[id].on and "+" or "-")) or "") end
            table.sort(parts)
            local sig = table.concat(parts)
            if priceSig[zone] and priceSig[zone] ~= sig then touch(zone) end
            priceSig[zone] = sig
        end
    end
end
KStall.runSales = runSales

---------------------------------------------------------------- buying a stall, and the money

-- The store a stall bought at a den goes to: the nearest of the den's area with a plain trade.
local function pickStore(den, zone)
    local taken = {}
    for _, s in pairs(stalls()) do taken[s.k] = true end
    local best, bd = nil, nil
    for _, p in ipairs(KShop.places() or {}) do
        if p.use == "store" and not p.fixed and not taken[p.key] and KStall.TRADES[KShop.tradeOf(p)] and zoneOf(p) == zone then
            local d = (p.x - den.x) ^ 2 + (p.y - den.y) ^ 2 + ((p.z - den.z) * 3) ^ 2
            if not bd or d < bd then best, bd = p, d end
        end
    end
    return best
end
KStall.pickStore = pickStore

local function create(zone, rec)
    local all = stalls()
    if all[zone] then return false end
    -- (a store has one stall at most)
    for _, o in pairs(all) do if o.k == rec.k then return false end end
    all[zone] = { zn = rec.zn, ow = rec.ow, k = rec.k, d = rec.d, x = rec.x, y = rec.y, z = rec.z, lv = rec.lv, rows = {}, cash = 0, log = {}, acc = {}, made = {},
        at = gameMinutes() }
    KStall.stats.paid = KStall.stats.paid + 1
    log("Market stalls: a stall %s, at store %d (bought at den %d)", zone, rec.k, rec.d or 0)
    touch(zone)
    return true
end

-- loose words for how high a shop is (the map shows the exact place)
local function floorName(level)
    level = level or 0
    if level <= 2 then return "near the bottom floor" end
    if level <= 6 then return "a few floors up" end
    return "high up"
end

local pendingBuy = nil       -- a guest's purchase the host has not confirmed: { zone (the area), at }

local function buy(player, den)
    local zone = zoneOf(den)
    if not zone then return "Not from here." end
    if stalls()[idFor(zone, me())] or pendingBuy then return "You have one here already." end
    local store = pickStore(den, zone)
    if not store then return "Nobody has room for you. Not this week." end
    if KShop.cash(player) < KStall.PRICE then return string.format("$%d. Come back when you have it.", KStall.PRICE) end
    pcall(function() player:chargeMoney(KStall.PRICE, false) end)
    local rec = { zn = zone, ow = me(), k = store.key, d = den.key, x = store.x, y = store.y, z = store.z, lv = store.level }
    if guest() then
        pendingBuy = { zone = zone, at = os.clock() }
        Net.send("kstn", { z = zone, r = rec }, hostId())
    else
        create(idFor(zone, "h"), rec)
    end
    return string.format("Done. The shop is %s. It is on your map.", floorName(store.level))
end

local function collect(player, store)
    local zone, s = stallOfStore(store.key)
    if not s then return "Nothing for you." end
    local amount = s and math.floor(s.cash or 0) or 0
    if amount <= 0 then return "Nothing yet." end
    -- only what finds room on the player leaves the safe; the rest waits there
    local placed = KShop.pocket(player, amount)
    if placed <= 0 then return "Not enough space, the rest is in the safe boss." end
    if guest() then
        -- (the host takes it out of the safe and says how much there was; more than that goes back)
        Net.send("kstc", { z = zone, a = placed }, hostId())
    else
        s.cash = math.max(0, math.floor(((s.cash or 0) - placed) * 100 + 0.5) / 100)
        touch(zone)
    end
    if placed < amount then return string.format("$%d. Not enough space, the rest is in the safe boss.", placed) end
    return string.format("$%d. Count it.", placed)
end

Net.on("kstn", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local zone, r = data.z, data.r
    if type(zone) ~= "string" or not zoneRow(zone) or type(r) ~= "table" or not tonumber(r.k) then return end
    local owner = tostring(sender)
    local rec = { zn = zone, ow = owner, k = math.floor(tonumber(r.k)), d = tonumber(r.d), x = tonumber(r.x) or 0, y = tonumber(r.y) or 0,
        z = tonumber(r.z) or 0, lv = tonumber(r.lv) or 0 }
    if not create(idFor(zone, owner), rec) then Net.send("kstx", { z = zone }, sender) end
end)
Net.on("kstx", function(sender, data)
    if not live() or not guest() or sender ~= hostId() then return end
    if pendingBuy and pendingBuy.zone == data.z then
        pendingBuy = nil
        local player = World.player()
        if player then KShop.pay(player, KStall.PRICE, "Kowloon stall") end
    end
end)
Net.on("kstc", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local s = stalls()[data.z]
    if not s then return end
    -- (the guest has already pocketed `a`, what found room on them)
    local placed = math.floor(tonumber(data.a) or 0)
    if placed <= 0 or placed >= 1000000 then return end
    local amount = math.min(placed, math.floor(s.cash or 0))
    if amount > 0 then
        s.cash = math.max(0, math.floor((s.cash - amount) * 100 + 0.5) / 100)
        touch(data.z)
    end
    Net.send("kstp", { z = data.z, a = amount, p = placed }, sender)
end)
Net.on("kstp", function(sender, data)
    if not live() or not guest() or sender ~= hostId() then return end
    -- the safe had less than the guest pocketed (somebody collected first): the difference goes back
    local over, player = math.floor((tonumber(data.p) or 0) - (tonumber(data.a) or 0)), World.player()
    if over > 0 and over < 1000000 and player then pcall(function() player:chargeMoney(over, false) end) end
end)
Net.on("kstm", function(sender, data)
    if not live() or not guest() or sender ~= hostId() or type(data.m) ~= "string" then return end
    local s = guestView[data.z]
    Hud.toast((s and s.nm or "Kowloon stall") .. ": " .. data.m, 7)
end)

---------------------------------------------------------------- the keepers' talk

KShop.talkExt[#KShop.talkExt + 1] = function(pl, offer, answers, add, lines, info)
    if not live() or not active() or #answers > 2 then return end
    local blank = KShop.blank
    if pl.use == "den" then
        local zone = zoneOf(pl)
        if not zone or stalls()[idFor(zone, me())] or pendingBuy or not pickStore(pl, zone) then return end
        local ask = add({ string.format("A corner of a shop, with a safe. $%d. What you leave in the safe gets sold at your price. The shop takes %d percent.",
            KStall.PRICE, math.floor((1 - KStall.SHARE) * 100 + 0.5)) })
        local done = add({ blank(4), { "Right", to = 1 } })
        lines[ask + 1][2], lines[ask + 1][3] = { "Deal", to = done, act = true }, { "No", to = 1 }
        info.acts[blank(4)] = "stallbuy"
        answers[#answers + 1] = { "I want to sell in here", to = ask }
        return
    end
    local id, s = stallOfStore(pl.key)
    if s and math.floor(s.cash or 0) > 0 then
        local paid = add({ blank(5), { "Thanks", to = 1 } })
        info.acts[blank(5)] = "stallcash"
        answers[#answers + 1] = { "My money", to = paid, act = true }
    end
end
KShop.stampExt[#KShop.stampExt + 1] = function(pl)
    if not live() or not active() then return "" end
    if pl.use == "den" then
        local zone = zoneOf(pl)
        return (zone and (stalls()[idFor(zone, me())] or pendingBuy)) and "s" or "n"
    end
    local id, s = stallOfStore(pl.key)
    return s and (math.floor(s.cash or 0) > 0 and "c" or "e") or ""
end
KShop.actExt.stallbuy = function(player, pl) return buy(player, pl) end
KShop.actExt.stallcash = function(player, pl) return collect(player, pl) end

---------------------------------------------------------------- the safe

local boxes = {}             -- zone -> { actor, rows (as the stall had them when it was last filled), sig, address }
local spotTried = {}         -- zone -> os.clock() of the last look for a place
local faceTried = {}         -- zone -> os.clock() of the last look at the keeper

local function down(player, x, y, z0, z1)
    local hit = {}
    local ok, got = pcall(function()
        return Core.system():LineTraceSingle(player, { X = x, Y = y, Z = z0 }, { X = x, Y = y, Z = z1 }, 0, false, {}, 0, hit, true, {}, {}, 0)
    end)
    if not ok or not got then return nil end
    local z = nil
    pcall(function() z = hit.ImpactPoint.Z end)
    if not z then pcall(function() z = hit.Location.Z end) end
    return z
end

-- Where the safe goes in a store: on the counter beside the till when the top has the room,
-- else on the floor at an end of the counter, else on the floor beside the keeper. `half` is
-- half the safe's width and depth. Returns x, y, z (of its underside), or nil while the
-- store's furniture is not in the world.
local function findSpot(player, pl, half)
    local a = math.rad(pl.yaw)
    local fx, fy = math.cos(a), math.sin(a)
    local rx, ry = -fy, fx
    local floor = pl.z - 90
    local function at(d, off) return pl.x + fx * d + rx * off, pl.y + fy * d + ry * off end
    local function top(d, off)
        local x, y = at(d, off)
        return down(player, x, y, floor + 175, floor - 30)
    end
    -- (the floor, where nothing stands: never under the keeper)
    local ground = nil
    for _, o in ipairs({ { 165, 0 }, { 165, 60 }, { 165, -60 }, { 0, 125 }, { 0, -125 }, { -40, 125 }, { -40, -125 } }) do
        local z = top(o[1], o[2])
        if z and math.abs(z - floor) < 25 and (not ground or z < ground) then ground = z end
    end
    if not ground then return nil end
    floor = ground
    local function clear(d, o) local v = top(d, o) return v and math.abs(v - floor) < 4 end
    -- the counter before the keeper: the heights along the way they look, a little to both sides (the
    -- till stands in the middle)
    local seen, count = {}, {}
    for _, off in ipairs({ 30, -30 }) do
        for d = 30, 150, 5 do
            local z = top(d, off)
            if z and z > floor + 50 and z < floor + 125 then
                local k = math.floor(z / 3 + 0.5)
                count[k] = (count[k] or 0) + 1
                seen[#seen + 1] = { d = d, z = z, k = k }
            end
        end
    end
    local bestK, bestN = nil, 0
    for k, n in pairs(count) do if n > bestN then bestK, bestN = k, n end end
    if bestK and bestN >= 8 then
        local d0, d1, z = nil, nil, nil
        for _, e in ipairs(seen) do
            if e.k == bestK then
                d0, d1, z = math.min(d0 or e.d, e.d), math.max(d1 or e.d, e.d), e.z
            end
        end
        local mid = (d0 + d1) / 2
        local function flat(d, off) local v = top(d, off) return v and math.abs(v - z) < 2.5 end
        if d1 - d0 >= half * 2 - 6 then
            -- (the till is taken to reach KStall.TILL from the middle: it is not in the way of a trace)
            for off = KStall.TILL + half, 160, 4 do
                for _, side in ipairs({ 1, -1 }) do
                    local c = side * off
                    local e, w = half - 2, half - 4
                    if flat(mid, c) and flat(mid, c - e) and flat(mid, c + e) and flat(mid - w, c - e) and flat(mid - w, c + e)
                        and flat(mid + w, c - e) and flat(mid + w, c + e) then
                        local x, y = at(mid, c)
                        return x, y, z + 0.3, "on the counter"
                    end
                end
            end
        end
        -- no room on it: the floor at an end of it
        for off = 50, 260, 6 do
            for _, side in ipairs({ 1, -1 }) do
                local c = side * off
                if clear(mid, c) and clear(mid, c - half) and clear(mid, c + half) and clear(mid - half, c) and clear(mid + half, c)
                    and clear(mid - half, c - half) and clear(mid + half, c + half) and clear(mid - half, c + half) and clear(mid + half, c - half) then
                    -- (set against the counter's end, not a hand away from it)
                    local x, y = at(mid, c)
                    return x, y, floor + 0.3, "by the counter"
                end
            end
        end
    end
    for off = 70, 220, 8 do
        for _, side in ipairs({ 1, -1 }) do
            local c = side * off
            if clear(0, c) and clear(0, c - half) and clear(0, c + half) and clear(-half, c) and clear(half, c) then
                local x, y = at(0, c)
                return x, y, floor + 0.3, "beside the keeper"
            end
        end
    end
    return nil
end
KStall.findSpot = findSpot

local function step(what, fn)
    local ok, e = pcall(fn)
    if not ok then log("Market stalls: %s failed: %s", what, tostring(e)) end
    return ok
end

local function dropBox(zone)
    local b = boxes[zone]
    boxes[zone] = nil
    if b and valid(b.actor) then
        pcall(function() Sync.setPrivate(b.key, false) end)
        pcall(function() b.actor:K2_DestroyActor() end)
    end
end

local function makeBox(player, zone, s)
    local class = Core.asset(SAFE)
    if not class then
        log("Market stalls: the game's safe is not to be had")
        return nil
    end
    local a = player:GetWorld():SpawnActor(class, { X = s.sx, Y = s.sy, Z = s.sz + 40 }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then return nil end
    -- (this game's own: not copied to the other players' games, each makes its own)
    pcall(function() require("coop.dyn").keepLocal(a) end)
    step("keeping the safe out of the saves", function()
        local saver = Repl.ramaComponent(a)
        if saver then saver:K2_DestroyComponent(a) end
    end)
    step("the safe's name", function()
        a.objName = FText(KStall.NAME)
        -- (without a word for what E does, the game shows no prompt)
        a.objActionName = FText("open")
        a.needsHandsFreeToActivate = false
    end)
    pcall(function()
        a.openSound = Core.asset("/Game/Audio/SFX/Furniture/OpeningSounds/metalCupboard-02.metalCupboard-02")
        a.closeSound = Core.asset("/Game/Audio/SFX/Furniture/OpeningSounds/metalCupboard-01.metalCupboard-01")
    end)
    step("the safe's look", function()
        local mesh = Core.asset(SAFE_MESH)
        if not mesh then error("no mesh") end
        pcall(function() a.Model:SetMobility(2) end)
        a.Model:SetStaticMesh(mesh)
    end)
    step("the safe's room", function()
        a.InventoryComponent.ContainerWidth = KStall.GRID[1]
        a.InventoryComponent.ContainerHeight = KStall.GRID[2]
    end)
    step("what the safe takes", function()
        local list = a.AcceptedCategories
        for i, c in ipairs(DRUG_CATEGORIES) do list[i] = c end
    end)
    step("the safe's size", function() a:SetActorScale3D({ X = KStall.SCALE, Y = KStall.SCALE, Z = KStall.SCALE }) end)
    step("the safe's place", function()
        a:K2_SetActorRotation({ Pitch = 0, Yaw = (s.syaw or 0) + KStall.YAW, Roll = 0 }, false)
        local o, e = {}, {}
        a:GetActorBounds(false, o, e)
        local l = a:K2_GetActorLocation()
        -- (set down on its underside, its middle over the place found)
        a:K2_SetActorLocation({ X = s.sx + (l.X - o.X), Y = s.sy + (l.Y - o.Y), Z = s.sz + (l.Z - (o.Z - e.Z)) }, false, {}, true)
    end)
    local b = { actor = a, address = a:GetAddress(), key = Repl.key(a) }
    step("keeping the safe to this game", function() Sync.setPrivate(b.key, true) end)
    fill(a, s.rows or {})
    b.rows = copy(s.rows)
    b.sig = sigOf(read(a))
    boxes[zone] = b
    return b
end

-- Half the safe's width, at our scale.
local half = 17

local function near(player, s, range, dz)
    local l = player:K2_GetActorLocation()
    return math.abs(l.Z - s.z) < (dz or 450) and (l.X - s.x) ^ 2 + (l.Y - s.y) ^ 2 < range * range
end

-- What the player has done at the safe: what is no drug a stall sells goes back into the
-- pockets, and so does what is over the cap (a bag is split). The rest is the stall's.
local function tendBox(player, zone, s, b)
    local now = read(b.actor)
    local sig = sigOf(now)
    if sig == b.sig then return false end
    local keep, back, total = {}, {}, 0
    for _, r in ipairs(now) do
        if not drugOf(r) then
            back[#back + 1] = { n = r.n, g = r.g, q = r.q, m = r.m }
        else
            local room = KStall.CAP - total
            local whole = r.g > 0 and math.min(r.q, math.floor((room + 0.001) / r.g)) or r.q
            if whole > 0 then
                keep[#keep + 1] = { n = r.n, g = r.g, q = whole, m = r.m }
                total = total + whole * r.g
            end
            local rest = r.q - whole
            if rest > 0 then
                local part = math.floor(KStall.CAP - total)
                if part >= 1 and r.g > part then
                    keep[#keep + 1] = { n = r.n, g = part, q = 1, m = r.m }
                    back[#back + 1] = { n = r.n, g = r.g - part, q = 1, m = r.m }
                    total = total + part
                    rest = rest - 1
                end
                if rest > 0 then back[#back + 1] = { n = r.n, g = r.g, q = rest, m = r.m } end
            end
        end
    end
    if #back > 0 then
        -- (what the pockets have no room for stays in the safe, and is the stall's as it is)
        local left = addRows(player, back)
        for _, r in ipairs(left) do keep[#keep + 1] = r end
        fill(b.actor, keep)
        redraw(player, b.actor)
    end
    local adds, takes = diff(b.rows, keep)
    b.rows = copy(keep)
    b.sig = sigOf(read(b.actor))
    if #adds == 0 and #takes == 0 then return false end
    if guest() then
        -- (shown at once; the host's word follows)
        s.rows = copy(keep)
        Net.send("kstd", { z = zone, a = wireRows(adds), r = wireRows(takes) }, hostId())
    else
        local over = apply(zone, adds, takes)
        if #over > 0 then log("Market stalls: %d kind(s) of bag over the cap stayed out of the stall's count", #over) end
    end
    return true
end

Net.on("kstd", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local s = stalls()[data.z]
    if not s then return end
    local over = apply(data.z, rowsOfWire(data.a), rowsOfWire(data.r))
    if #over > 0 then Net.send("kstb", { z = data.z, b = wireRows(over) }, sender) end
end)
Net.on("kstb", function(sender, data)
    if not live() or not guest() or sender ~= hostId() then return end
    local player = World.player()
    if player then addRows(player, rowsOfWire(data.b)) end
end)
Net.on("ksta", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    if stalls()[data.z] then hold[data.z] = os.clock() + KStall.HOLD end
end)
Net.on("ksts", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local s, p = stalls()[data.z], data.p
    if not s or s.sx or type(p) ~= "table" or not (tonumber(p[1]) and tonumber(p[2]) and tonumber(p[3])) then return end
    s.sx, s.sy, s.sz, s.syaw = tonumber(p[1]), tonumber(p[2]), tonumber(p[3]), tonumber(p[4]) or 0
    touch(data.z)
end)
Net.on("kstf", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local s = stalls()[data.z]
    if not s or s.fc then return end
    s.fc = KStall.faceOfWire(data.f)
    if s.fc then touch(data.z) end
end)
Net.on("kstq", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local s = stalls()[data.z]
    if s and not s.nm and type(data.n) == "string" and #data.n < 40 then
        s.nm = data.n
        touch(data.z)
    end
end)

local pingAt = 0
local function tendBoxes()
    local player = World.player()
    if not player then return end
    local on = active()
    local all = on and stalls() or {}
    for zone in pairs(boxes) do
        local b, s = boxes[zone], all[zone]
        if not s or not valid(b.actor) or b.address ~= b.actor:GetAddress() or not near(player, s, KStall.FAR, 900) then dropBox(zone) end
    end
    for zone, s in pairs(all) do
        -- the keeper's name, once they have been seen
        if not s.nm then
            local o = (KShop.open() or {})[s.k]
            if o and o.name then
                if guest() then
                    Net.send("kstq", { z = zone, n = o.name }, hostId())
                    s.nm = o.name
                else
                    s.nm = o.name
                    touch(zone)
                end
            end
        end
        -- the keeper's look, for their face in Shady
        if not s.fc and near(player, s, KStall.NEAR, 700) and os.clock() - (faceTried[zone] or -10) > 3 then
            faceTried[zone] = os.clock()
            local npc = KShop.keeperOf(s.k)
            if npc then
                local ok, f = pcall(readFace, npc)
                if ok and f then
                    s.fc = f
                    log("Market stalls: the keeper of %s has been seen (%d parts)", zone, #f)
                    if guest() then Net.send("kstf", { z = zone, f = f }, hostId()) else touch(zone) end
                end
            end
        end
        if not s.sx and near(player, s, 700, 160) and os.clock() - (spotTried[zone] or -10) > 2 then
            spotTried[zone] = os.clock()
            local pl = KShop.place(s.k) or { x = s.x, y = s.y, z = s.z, yaw = 0 }
            local x, y, z, where = nil, nil, nil, nil
            pcall(function() x, y, z, where = findSpot(player, pl, half) end)
            if x then
                log("Market stalls: the safe of %s stands %s (%.0f %.0f %.0f)", zone, tostring(where), x, y, z)
                s.sx, s.sy, s.sz, s.syaw = x, y, z, pl.yaw or 0
                if guest() then Net.send("ksts", { z = zone, p = { x, y, z, s.syaw } }, hostId()) else touch(zone) end
            end
        end
        if s.sx and not boxes[zone] and near(player, s, KStall.NEAR, 700) then
            local ok, e = pcall(makeBox, player, zone, s)
            if not ok then log("Market stalls: the safe of %s: %s", zone, tostring(e)) end
        end
        local b = boxes[zone]
        if b and near(player, s, KStall.REACH, 250) then
            local ok, e = pcall(tendBox, player, zone, s, b)
            if not ok then log("Market stalls: the safe of %s: %s", zone, tostring(e)) end
            if isOpen(player, b.actor) then
                if guest() then
                    if os.clock() - pingAt > 2 then
                        pingAt = os.clock()
                        Net.send("ksta", { z = zone }, hostId())
                    end
                else
                    hold[zone] = os.clock() + KStall.HOLD
                end
            end
        end
    end
end

-- The stall has changed (a sale, another player): the safe of this game shows it.
local function refill(zone)
    local b, s = boxes[zone], stalls()[zone]
    local player = World.player()
    if not b or not s or not player or not valid(b.actor) then return end
    if sigOf(s.rows) == sigOf(b.rows) then return end
    -- (what this game's player has just done at it goes to the stall first)
    local sent = false
    pcall(function() sent = tendBox(player, zone, s, b) end)
    if sent and guest() then return end
    fill(b.actor, s.rows or {})
    b.rows = copy(s.rows)
    b.sig = sigOf(read(b.actor))
    redraw(player, b.actor)
end

---------------------------------------------------------------- on the map

local marks = {}             -- zone -> { marker, name }
local function tendMarks()
    local on = active() and Hud.ready()
    local all = on and stalls() or {}
    for zone, m in pairs(marks) do
        local s = all[zone]
        if not s or not Core.alive(m.marker) or m.name ~= (s.nm or "") then
            pcall(Hud.forgetMarker, m.marker)
            marks[zone] = nil
        end
    end
    for zone, s in pairs(all) do
        if not marks[zone] then
            local name = s.nm and (s.nm .. "'s stall") or "Kowloon stall"
            local marker = Hud.mapMarker(name, "Kowloon stall", s.x, s.y, s.z, KStall.MARKER)
            if marker then marks[zone] = { marker = marker, name = s.nm or "" } end
        end
    end
end

-- The map draws a marker of the hideout kind with the game's house: a stall's has the safe (the
-- picture the locator and Shady show). The game sets the picture in the marker's Setup, after
-- this hook: it is swapped right after.
local MAP_MARKER_UI = "/Game/GUI/WorldMap/worldMapUI_Marker.worldMapUI_Marker_C"
-- The colour of the map marker with this name: its stall's owner's (nil alone, and where two
-- stalls of different owners have keepers of one name).
function KStall.markColour(name)
    local found, colour = 0, nil
    for id, s in pairs(stalls()) do
        local n = s.nm and (s.nm .. "'s stall") or "Kowloon stall"
        if n == name then
            local c = KStall.colourOf(id, s)
            if not c then return nil end
            if found > 0 and (c.R ~= colour.R or c.G ~= colour.G or c.B ~= colour.B) then return nil end
            found, colour = found + 1, c
        end
    end
    return colour
end
local function isStallMarker(name, tip)
    return tip == "Kowloon stall" and (name == "Kowloon stall" or name:sub(-8) == "'s stall")
end
Core.Hooks.add(MAP_MARKER_UI .. ":Setup", function(ctx, name, kind, pos, tip)
    if not live() or not active() then return end
    local n, t = "", ""
    pcall(function() n = name:get():ToString() end)
    pcall(function() t = tip:get():ToString() end)
    if not isStallMarker(n, t) then return end
    local w = ctx:get()
    Core.after(0, function()
        pcall(function()
            if not valid(w) then return end
            local tex = KStall.icon()
            if tex then w.icon:SetBrushFromTexture(tex, false) end
            local colour = KStall.markColour(n)
            if colour then w.icon:SetColorAndOpacity(colour) end
        end)
    end)
end)
-- (the marker's class is loaded only once the map is first opened, and the hook comes a while
-- later: until then the open map's stall markers are looked at here)
local swapped = {}
Core.every(0.2, function()
    if not live() then return end
    local player = World.player()
    local open = false
    pcall(function() open = player.mapOpen == true end)
    if not open or not active() then
        if next(swapped) then swapped = {} end
        return
    end
    local tex = nil
    for _, w in ipairs(Core.widgets(MAP_MARKER_UI, true) or {}) do
        pcall(function()
            local a = w:GetAddress()
            if swapped[a] or not w:IsInViewport() and not valid(w:GetParent()) then return end
            local n, t = "", ""
            pcall(function() n = w.txtMarkerName:GetText():ToString() end)
            pcall(function() t = w.mainCanvas.ToolTipText:ToString() end)
            swapped[a] = true
            if not isStallMarker(n, t) then return end
            tex = tex or KStall.icon()
            if tex then w.icon:SetBrushFromTexture(tex, false) end
            local colour = KStall.markColour(n)
            if colour then w.icon:SetColorAndOpacity(colour) end
        end)
    end
end)

---------------------------------------------------------------- keeping it all going

KStall.onChange = {}         -- functions called with a zone whose stall has changed (the screen in Shady)

Net.on("kst", function(sender, data)
    if not live() or not guest() or sender ~= hostId() or type(data.z) ~= "string" then return end
    local s = ofWire(data.s)
    if pendingBuy and idFor(pendingBuy.zone, me()) == data.z then pendingBuy = nil end
    guestView[data.z] = s
    pcall(refill, data.z)
    for _, fn in ipairs(KStall.onChange) do pcall(fn, data.z) end
end)

World.listen("peer", function(id)
    if not live() or World.role ~= "host" then return end
    for zone in pairs(stalls()) do send(zone, id) end
end)
local function forget()
    guestView, pendingBuy = {}, nil
    for zone in pairs(boxes) do dropBox(zone) end
    for zone, m in pairs(marks) do
        pcall(Hud.forgetMarker, m.marker)
        marks[zone] = nil
    end
    dirty, hold, spotTried, faceTried = {}, {}, {}, {}
end
World.listen("start", function() if live() then forget() end end)
World.listen("stop", function() if live() then forget() end end)
World.listen("loading", function()
    if not live() then return end
    -- (the level's actors go with it)
    boxes, marks, spotTried, faceTried = {}, {}, {}, {}
end)

Core.every(0.5, function()
    if not live() then return end
    local ok, e = pcall(tendBoxes)
    if not ok then log("Market stalls: %s", tostring(e)) end
    -- what has changed: told to the guests, and shown
    for zone in pairs(dirty) do
        dirty[zone] = nil
        if World.role == "host" then pcall(send, zone) end
        pcall(refill, zone)
        for _, fn in ipairs(KStall.onChange) do pcall(fn, zone) end
    end
    if pendingBuy and os.clock() - pendingBuy.at > 20 then pendingBuy = nil end
end)
Core.every(5, function()
    if not live() then return end
    local ok, e = pcall(runSales)
    if not ok then log("Market stalls: the sales: %s", tostring(e)) end
end)
Core.every(2, function()
    if not live() then return end
    pcall(tendMarks)
end)

---------------------------------------------------------------- in Shady Comm

-- Under KOWLOON STALLS in the contacts stands every stall, with the game's hideout icon. A click
-- on one shows it where a contact's messages are: what is in the safe by drug (grams, how pure,
-- the price of a gram, the player's cut of what is still to sell), how full the safe is, the
-- money waiting, and what the keeper has written. Nothing is set there: the prices are the ones
-- of Shady's price list.
--
-- The rows are the game's contact rows, never set up as contacts (a click on one does nothing in
-- the game); the view is made of plain texts and boxes with the fonts of the screen's own texts.

local INTERFACE = "/Game/GUI/shadyCommInterface.shadyCommInterface_C"
local CONTACT = "/Game/GUI/shadyCommContactWidget.shadyCommContactWidget_C"
local GROUP = "/Game/GUI/shadyCommContactGroupTitle.shadyCommContactGroupTitle_C"
local MESSAGE = "/Game/GUI/shadyMessageWidget.shadyMessageWidget_C"
local ICON = "/Game/GUI/MarkerIcons/markerIconHideout.markerIconHideout"
-- The stalls' own icon (assets/kowloon/stall_safe.png, drawn by tools/stall_icon.py): a small safe, white with a
-- dark outline like the game's marker icons, tinted where it is shown. The hideout's house if it cannot be read.
local ICON_FILE = Core.MOD_DIR .. "/assets/kowloon/stall_safe.png"
local iconTex, iconTold = nil, false
function KStall.icon()
    if iconTex and valid(iconTex) then return iconTex end
    local ok, made = pcall(function()
        local KRL = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        return KRL:ImportFileAsTexture2D(World.player() or KRL, ICON_FILE)
    end)
    if ok and valid(made) then
        iconTex = made
        return made
    end
    if not iconTold then
        iconTold = true
        log("Kowloon stalls: the icon %s could not be read: %s", ICON_FILE, tostring(made))
    end
    return Core.asset(ICON)
end
local GROUP_NAME = "KOWLOON STALLS"
local COLLAPSED, NO_HIT, SELF_NO_HIT, VISIBLE = 1, 3, 4, 0

KStall.SHADY = { width = 1460, left = 30, cols = { 20, 350, 160, 160, 220 }, row = 56, gap = 6, bar = 6 }

local function lin(hex)
    local function c(i)
        local v = tonumber(hex:sub(i, i + 1), 16) / 255
        return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    return { R = c(1), G = c(3), B = c(5), A = 1 }
end
local C = { text = lin("f2f2f2"), grey = lin("7f7f7f"), green = lin("8fd41f"), row = lin("303338"), line = lin("4d4d4d"), bar = lin("292d31"),
    fill = lin("58a100") }

local sel = nil              -- { zone, ui (the screen's address) } while a stall is shown
local rowZone = {}           -- address of a row of ours -> its zone
local hidInput = false

local function interface()
    local computer = Core.find("mainComputer_C")
    local ui = nil
    pcall(function() ui = computer and computer.interface end)
    if not valid(ui) then return nil end
    local shown = false
    pcall(function() shown = ui:IsInViewport() end)
    return shown and ui or nil
end

-- A widget of the screen that is no variable of it, by its name in the screen's tree.
local function named(ui, name)
    local w = nil
    pcall(function()
        local tree = ui.WidgetTree:GetFullName():match("^%S+%s+(.+)$")
        w = StaticFindObject(tree .. "." .. name)
    end)
    return valid(w) and w or nil
end

local function stallName(zone)
    local s = stalls()[zone]
    return (s and s.nm) and (s.nm .. "'s stall") or "Kowloon stall"
end

-- (a render target is no texture of the kind the setter takes: then it goes into the brush itself)
local function setPicture(img, tex)
    pcall(function()
        local size = img.Brush.ImageSize
        local w, h = size.X, size.Y
        local set = pcall(function() img:SetBrushFromTexture(tex, false) end)
        local now = nil
        pcall(function() now = img.Brush.ResourceObject end)
        if not set or not valid(now) or now:GetAddress() ~= tex:GetAddress() then img.Brush.ResourceObject = tex end
        img.Brush.ImageSize = { X = w, Y = h }
    end)
end

-- The keeper's face, cut round like the players' face pictures in Shady (coop/shady.lua), from the look
-- read at the store; nil until the owner has been there.
function KStall.face(id)
    local s = stalls()[id]
    if not s or type(s.fc) ~= "table" then return nil end
    local Thumbs, Tags, Shady = package.loaded["coop.thumbs"], package.loaded["coop.tags"], package.loaded["coop.shady"]
    if type(Thumbs) ~= "table" or type(Tags) ~= "table" or not Tags.roundPicture or type(Shady) ~= "table" or not Shady.PORTRAIT then return nil end
    local rt = nil
    pcall(function()
        Thumbs.SHOTS.portrait, Thumbs.FEMALE_DROP.portrait = Shady.PORTRAIT, Shady.PORTRAIT.drop
        local parts, female = {}, false
        for i, p in ipairs(s.fc) do
            local t = {}
            for j, mt in ipairs(p.t or {}) do t[j] = fullPath(mt) or "" end
            parts[i] = { m = fullPath(p.m), t = t, h = p.h }
            if tostring(p.m):find("SK_fe_", 1, true) then female = true end
        end
        local key = Shady.FACE_SHOT .. ":kstall" .. tostring(s.k)
        local e = Thumbs.get("shady:" .. key, { copy = parts, female = female, shot = Shady.FACE_SHOT })
        if e then rt = Tags.roundPicture(key, e) end
    end)
    return valid(rt) and rt or nil
end

local function addGroup(ui)
    rowZone = {}
    local all = active() and stalls() or {}
    if next(all) == nil then return end
    local list = ui.contactList
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local groupClass, rowClass = Core.asset(GROUP), Core.asset(CONTACT)
    if not valid(list) or not valid(lib) or not groupClass or not rowClass then return end
    local zones = {}
    for zone in pairs(all) do zones[#zones + 1] = zone end
    table.sort(zones, function(a, b) return KStall.zoneName(areaOf(a, all[a])) < KStall.zoneName(areaOf(b, all[b])) end)
    local made = {}
    local title = lib:Create(ui, groupClass, nil)
    if not valid(title) then return end
    pcall(function() title.txtHeading:SetText(FText(GROUP_NAME)) end)
    made[1] = title
    local icon = KStall.icon()
    for _, zone in ipairs(zones) do
        local row = lib:Create(ui, rowClass, nil)
        if valid(row) then
            pcall(function() row.txtUsername:SetText(FText(stallName(zone))) end)
            pcall(function() row.txtAreaNam:SetText(FText(KStall.zoneName(areaOf(zone, all[zone])))) end)
            local pic = KStall.face(zone) or icon
            if pic then setPicture(row.avatar, pic) end
            for _, name in ipairs({ "txtNewMessages", "unreadMarker", "arrestCover", "blackRibon", "expProgress", "dealerLevelPanel" }) do
                pcall(function() row[name]:SetVisibility(COLLAPSED) end)
            end
            pcall(function() row.userBgActive:SetRenderOpacity((sel and sel.zone == zone) and 1 or 0) end)
            rowZone[row:GetAddress()] = zone
            made[#made + 1] = row
        end
    end
    -- under the first of the game's groups (a list only adds at its end: what it holds is taken out
    -- and put back around ours)
    local rest, titles, at = {}, 0, nil
    for i = 0, list:GetChildrenCount() - 1 do
        local w = list:GetChildAt(i)
        rest[#rest + 1] = w
        local isTitle, text = false, ""
        pcall(function() isTitle = w:GetClass():GetFName():ToString() == "shadyCommContactGroupTitle_C" end)
        if isTitle then
            pcall(function() text = w.txtHeading:GetText():ToString() end)
            if text ~= "PLAYERS" then
                titles = titles + 1
                if titles == 2 and not at then at = #rest end
            end
        end
    end
    list:ClearChildren()
    for i, w in ipairs(rest) do
        if at == i then for _, m in ipairs(made) do list:AddChild(m) end end
        if valid(w) then list:AddChild(w) end
    end
    if not at then for _, m in ipairs(made) do list:AddChild(m) end end
end

-- The widgets of the view, made in the screen's tree.
local function builder(ui)
    local tree = ui.WidgetTree
    local B = {}
    local fonts = {}
    pcall(function() fonts.head = ui.txtCurUserHeading end)
    function B.new(kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end
    function B.font(name, widget) fonts[name] = widget end
    function B.text(str, font, size, color)
        local t = B.new("TextBlock")
        local src = fonts[font] or fonts.head
        pcall(function() t:SetFont(src.Font) end)
        if size then
            pcall(function()
                local f = t.Font
                f.Size = size
                t:SetFont(f)
            end)
        end
        t:SetColorAndOpacity({ SpecifiedColor = color or C.text, ColorUseRule = 0 })
        t:SetText(FText(str))
        t:SetVisibility(NO_HIT)
        return t
    end
    function B.box(color, child, pad)
        local b = B.new("Border")
        b:SetBrushColor(color)
        if pad then b:SetPadding(pad) end
        if child then b:AddChild(child) end
        b:SetVisibility(SELF_NO_HIT)
        return b
    end
    function B.sized(child, w, h)
        local box = B.new("SizeBox")
        if w then box:SetWidthOverride(w) end
        if h then box:SetHeightOverride(h) end
        if child then box:AddChild(child) end
        return box
    end
    function B.row(cells, widths)
        local h = B.new("HorizontalBox")
        for i, cell in ipairs(cells) do
            local slot = h:AddChildToHorizontalBox(widths[i] and B.sized(cell, widths[i]) or cell)
            pcall(function() slot:SetVerticalAlignment(2) end)
        end
        return h
    end
    return B
end

local function dollars(n) return "$ " .. tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") end

local function renderPane(ui)
    if not sel then return end
    local v = KStall.view(sel.zone)
    if not v then return end
    local S = KStall.SHADY
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local list = ui.messageList
    if not valid(list) then return end
    local name = stallName(sel.zone)
    pcall(function() ui.txtCurUserHeading:SetText(FText(name)) end)
    for _, n in ipairs({ "expectationsPanel", "txtHiredForTime", "markAsReadPanel", "desktopPanel", "txtIsTyping" }) do
        pcall(function() ui[n]:SetVisibility(COLLAPSED) end)
    end
    -- (nothing is written to a stall)
    local input = named(ui, "inputPanel")
    if input then
        pcall(function() input:SetVisibility(COLLAPSED) end)
        hidInput = true
    end
    list:ClearChildren()
    local B = builder(ui)
    -- (the fonts: a group's title for the small grey words, a contact's name for the rest)
    pcall(function()
        local g = lib:Create(ui, Core.asset(GROUP), nil)
        B.font("label", g.txtHeading)
        local r = lib:Create(ui, Core.asset(CONTACT), nil)
        B.font("name", r.txtUsername)
    end)
    local V = B.new("VerticalBox")
    local function add(w, top, bottom)
        local slot = V:AddChildToVerticalBox(w)
        pcall(function() slot:SetPadding({ Left = 0, Top = top or 0, Right = 0, Bottom = bottom or 0 }) end)
        return slot
    end
    local function line() return B.sized(B.box(C.line), S.width, 1) end
    add(B.row({ B.text("IN THE SAFE", "label", 15, C.grey), B.text(string.format("%d / %d g", math.floor(v.grams + 0.5), KStall.CAP), "name", 17) }, { 120 }), 22, 7)
    add(line(), 0, 11)
    local widths = { S.cols[1], S.cols[2], S.cols[3], S.cols[4], S.cols[5] }
    add(B.row({ B.new("Spacer"), B.text("PRODUCT", "label", 13, C.grey), B.text("GRAMS", "label", 13, C.grey), B.text("PURITY", "label", 13, C.grey),
        B.text("PRICE A GRAM", "label", 13, C.grey), B.text("YOUR CUT", "label", 13, C.grey) }, widths), 0, 9)
    for _, e in ipairs(v.lines) do
        local cells = B.row({ B.new("Spacer"), B.text(e.name, "name", 19), B.text(string.format("%d g", math.floor(e.grams + 0.5)), "name", 19),
            B.text(string.format("%d%%", math.floor(e.pure * 100 + 0.5)), "name", 19), B.text(dollars(e.price), "name", 19),
            B.text(dollars(e.cut), "name", 19, C.green) }, widths)
        local box = B.sized(B.box(C.row, cells, { Left = 0, Top = 0, Right = 0, Bottom = 0 }), S.width, S.row)
        pcall(function() box:GetChildAt(0):SetVerticalAlignment(2) end)
        -- (a drug that does not go at its price, or as it is cut, stands pale)
        if (e.pace or 0) <= 0 then pcall(function() box:SetRenderOpacity(0.4) end) end
        add(box, 0, S.gap)
    end
    -- how full the safe is
    local bar = B.new("HorizontalBox")
    local share = math.max(0, math.min(1, v.grams / KStall.CAP))
    local function part(color, weight)
        if weight <= 0.001 then return end
        local slot = bar:AddChildToHorizontalBox(B.box(color))
        pcall(function() slot:SetSize({ Value = weight, SizeRule = 1 }) end)
        pcall(function() slot:SetHorizontalAlignment(0) end)
    end
    part(C.fill, share)
    part(C.bar, 1 - share)
    add(B.sized(bar, S.width, S.bar), 4, 34)
    add(B.text("CASH TO COLLECT", "label", 15, C.grey), 0, 7)
    add(line(), 0, 12)
    add(B.text(dollars(v.cash), "head", 34, C.green), 0, 40)
    local slot = list:AddChild(V)
    pcall(function() slot:SetPadding({ Left = S.left, Top = 0, Right = 0, Bottom = 0 }) end)
    pcall(function() slot:SetHorizontalAlignment(1) end)
    -- what the keeper has written, the newest last
    local icon, messageClass = KStall.icon(), Core.asset(MESSAGE)
    local who = (stalls()[sel.zone] or {}).nm or "Kowloon stall"
    for _, text in ipairs(v.log) do
        pcall(function()
            local w = lib:Create(ui, messageClass, nil)
            -- (the name is a text, the message a plain string: a text in its place takes the game down)
            w:Setup(FText(who), tostring(text), icon, false)
            list:AddChild(w)
        end)
    end
    pcall(function() list:ScrollToStart() end)
end

local function leave(ui, redraw)
    sel = nil
    local input = hidInput and valid(ui) and named(ui, "inputPanel") or nil
    if input then pcall(function() input:SetVisibility(SELF_NO_HIT) end) end
    hidInput = false
    if redraw and valid(ui) then pcall(function() ui:renderContacts() end) end
end

local function choose(zone)
    local ui = interface()
    if not ui or not stalls()[zone] then return end
    sel = { zone = zone, ui = ui:GetAddress() }
    pcall(function() ui.curSelectedUser = -1 end)
    pcall(function() ui:renderContacts() end)
    local ok, e = pcall(renderPane, ui)
    if not ok then log("Market stalls: the view in Shady: %s", tostring(e)) end
end
KStall.choose = choose

Core.Hooks.add({ INTERFACE .. ":renderContacts", INTERFACE .. ":Render Contacts" }, function(ctx)
    if not live() then return end
    local ok, e = pcall(function()
        local ui = ctx:get()
        if not valid(ui) then return end
        -- (a screen opened anew shows no stall)
        if sel and sel.ui ~= ui:GetAddress() then sel, hidInput = nil, false end
        addGroup(ui)
    end)
    if not ok then log("Market stalls: the contacts in Shady: %s", tostring(e)) end
end)

Core.Hooks.add({ INTERFACE .. ":renderMessages", INTERFACE .. ":Render Messages" }, function(ctx)
    if not live() or not sel then return end
    pcall(function()
        local ui = ctx:get()
        if not valid(ui) or ui:GetAddress() ~= sel.ui then return end
        local cur = -1
        pcall(function() cur = tonumber(ui.curSelectedUser) or -1 end)
        if cur ~= -1 then
            -- a contact was chosen: the screen is the game's again
            leave(ui)
            Core.after(0.05, function() if live() and valid(ui) then pcall(function() ui:renderContacts() end) end end)
        else
            renderPane(ui)
        end
    end)
end)

Core.Hooks.add(CONTACT .. ":OnMouseButtonDown", function(ctx)
    if not live() or next(rowZone) == nil then return end
    local zone = nil
    pcall(function() zone = rowZone[ctx:get():GetAddress()] end)
    if not zone then return end
    Core.after(0.05, function() if live() then choose(zone) end end)
end)

KStall.onChange[#KStall.onChange + 1] = function(zone)
    local ui = interface()
    if not ui then return end
    if sel and sel.zone == zone and sel.ui == ui:GetAddress() then
        local ok, e = pcall(renderPane, ui)
        if not ok then log("Market stalls: the view in Shady: %s", tostring(e)) end
    end
end

Core.every(0.5, function()
    if not live() or not sel then return end
    local ui = interface()
    if not ui or ui:GetAddress() ~= sel.ui then
        sel, hidInput = nil, false
        return
    end
    -- the game's own start page was asked for
    local desk = false
    pcall(function() desk = ui.desktopPanel.Visibility == VISIBLE end)
    if desk then
        leave(ui, true)
        return
    end
    -- (a row's light goes out when the mouse leaves it)
    local list = ui.contactList
    pcall(function()
        for i = 0, list:GetChildrenCount() - 1 do
            local w = list:GetChildAt(i)
            if rowZone[w:GetAddress()] == sel.zone then w.userBgActive:SetRenderOpacity(1) end
        end
    end)
end)

function KStall.selected() return sel and sel.zone or nil end

function KStall.shutdown() forget() end
-- (for the test scripts in tools/rig)
KStall.create, KStall.apply, KStall.buy, KStall.collect, KStall.read, KStall.touch = create, apply, buy, collect, read, touch
function KStall.box(zone) return boxes[zone] end
function KStall.hold() return hold end

return KStall
