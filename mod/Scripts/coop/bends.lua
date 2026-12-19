-- The Bends: the sector east of sector B as two sale areas of its own, South Bends (the
-- old district and the way in) and North Bends (the curved blocks, the lab, the depot).
--
-- The sector's streets and houses are a layout of its own; with it come two of the game's
-- sale areas (DrugSaleArea actors with the ids below and their sale points). This file
-- makes the game know those two ids the way it knows its own twenty:
--
--   - a row each in the game's table of sale areas (what sells there, how much respect a
--     sale gives, how many clients): made as a copy of one of the game's rows, then changed;
--   - an entry each in the sale area manager's lists (respect, unlocked, ...);
--   - they unlock by level and by the respect in the area before them, as the game's do
--     (the game's own unlock button is on Shady's map, where they are not drawn yet).
--
-- Nothing of this may stay in a save: the game would go on sending clients to an area that
-- is not there once the sector is gone. So while the game writes a save the two areas are
-- taken out of everything it writes and put back right after, and what they hold (respect,
-- unlocked, their clients) is kept with the world's own record beside the save
-- (coop/guests.lua) and put in again when that save is loaded.
--
-- All of it happens only while the two sale areas are in the world.

local Core = require("core")
local World = require("coop.world")
local Repl = require("coop.repl")
local Guests = require("coop.guests")
local Hud = require("coop.hud")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_BENDS_GEN") or 0) + 1
_G.DDSMP_BENDS_GEN = GEN
local function live() return rawget(_G, "DDSMP_BENDS_GEN") == GEN end

local Bends = {}

-- The two areas. `from`: the game's row a new row starts as (its list of drugs comes with
-- it; `demand` changes the numbers of drugs that list has: { weight among orders, order size }).
-- `level`, `after`, `respect`: unlocked from that level on, once the area `after` is
-- unlocked and has that much respect.
Bends.ZONES = {
    { id = "BENDS_SOUTH", name = "South Bends", from = "STINK", level = 18, after = "CEMETERY01", respect = 600,
      gain = 0.9, quality = 0.65, clients = 3, dealers = 1,
      demand = { ["DRUG-MARIHUANA"] = { 0.7, 1.0 }, ["DRUG-AMPHETAMINE"] = { 1.3, 1.2 }, ["DRUG-ECSTASY"] = { 0.8, 1.0 },
                 ["DRUG-METH"] = { 1.3, 1.2 }, ["DRUG-MUSHROOMS"] = { 0.5, 1.0 } } },
    { id = "BENDS_NORTH", name = "North Bends", from = "BAD_ASIA", level = 20, after = "BENDS_SOUTH", respect = 500,
      gain = 1.0, quality = 0.7, clients = 3, dealers = 1,
      demand = { ["DRUG-ECSTASY"] = { 1.2, 1.2 }, ["DRUG-COCAINE"] = { 0.9, 1.2 }, ["DRUG-HEROIN"] = { 0.5, 1.0 }, ["DRUG-LSD"] = { 0.6, 1.0 },
                 ["DRUG-METH"] = { 1.0, 1.2 }, ["DRUG-AMPHETAMINE"] = { 0.6, 1.0 }, ["DRUG-DMT"] = { 0.5, 1.0 } } },
}
local BY_ID = {}
for _, z in ipairs(Bends.ZONES) do BY_ID[z.id] = z end
-- (an area with a `group` is another part's: see Bends.addZone)
local function ofBends(z) return z.group == nil end

local DB = "/Game/DataTables/SaleAreaDatabase.SaleAreaDatabase"
local SAM = "/Game/TerritorySpraying/saleAreaManager.saleAreaManager_C"
local F = {
    name = "DisplayName_5_3CE1C7854877077B880F229F7603596A", level = "UnlockLevel_8_FA9B90D647CAEBAB3C1B949025224C83",
    area = "UnlockArea_33_79B8D66148EC11D706824790AD122DF8", min = "UnlockExposureMin_36_F37B01574A3CA5827665CFB528672F9B",
    gain = "RespectMultiplier_11_AFCF083E4EC89D2654B039BB04E01FB1", quality = "ClientAverage_13_C03A78164B46DDF87346049DF2C1C656",
    available = "DefaultAvailable_16_784ADD5249F4E14F49C0A0B9AC060B1C", demand = "DrugDemand_23_9A27ACAF406F6695681AF5ADEE2090CB",
    dealers = "DefaultMaxDealers_30_D9ED266C49CF49FCEF5EB294781E2732", clients = "DefaultMaxClients_39_262BE34F49C709B7221131A1B0A444B3",
    drug = "DrugID_3_8A4153D543909CAFA5827CB1D0748A56", weight = "DemandMultiplier_6_1B3944FB4F5B160F5D8B619B2496D513",
    size = "OrderMultiplier_8_6060069246A02C2C57D7D888592B823D",
}

-- The manager's lists, one entry per area, and what a new area's entry is. The first
-- seventeen are written into saves; the others the game fills anew in every session (the
-- game's own entries for them stop at its thirteenth area: the rest reads as nothing).
local ADDS = {}              -- area id -> what it adds to the number of clients the world may have
local SAVED = {
    { "saleAreaStrings", function(z) return '"' .. z.id .. '"' end },
    { "saleAreaDisplayName", function(z) return '"' .. z.name .. '"' end },
    { "saleAreaExposure", "0.000000" }, { "saleAreaExposureAdd", "0.000000" }, { "saleAreaClampExposure", "0.000000" },
    { "saleAreaUnlocked", "False" }, { "saleAreaAvailable", "False" },
    { "saleAreaUnlockLevel", function(z) return tostring(z.level) end },
    { "saleAreaNumSpraySymbols", "0" }, { "saleAreaApartmentBoost", "0.000000" },
    { "saleAreaUnlockArea", function(z) return '"' .. z.after .. '"' end },
    { "saleAreaUnlockExposureMin", function(z) return string.format("%.6f", z.respect) end },
    { "saleAreaRespectBoost", "0.000000" }, { "saleAreaRespectDropBoost", "0.000000" }, { "saleAreaExpBoost", "0.000000" },
    { "saleAreaClientMaxBoost", "0" }, { "saleAreaOrderBoost", "0.000000" },
}
local UNSAVED = {
    -- (what the area adds to the number of clients the world may have: see "clients of their own")
    { "saleAreaClientsMax", function(z) return tostring(ADDS[z.id] or 0) end, "0" },
    { "saleAreaRespMultiplier", function(z) return string.format("%.6f", z.gain) end, "0.000000" },
    { "saleAreaClientAverage", function(z) return string.format("%.6f", z.quality) end, "0.000000" },
    { "saleAreaDisplayedAvailable", "False", "False" },
    { "SaleAreaDealersMax", function(z) return tostring(z.dealers) end, "0" },
}
local GAME_AREAS = 20          -- the game's own areas: the unsaved lists are padded up to them
-- what the record beside the save keeps of an area: key -> the manager's list
local KEPT = { e = "saleAreaExposure", ea = "saleAreaExposureAdd", c = "saleAreaClampExposure", u = "saleAreaUnlocked",
    a = "saleAreaAvailable", n = "saleAreaNumSpraySymbols", ab = "saleAreaApartmentBoost", rb = "saleAreaRespectBoost",
    rd = "saleAreaRespectDropBoost", xb = "saleAreaExpBoost", cb = "saleAreaClientMaxBoost", ob = "saleAreaOrderBoost" }
local CLIENT_LISTS = { "clientAreas", "clientAreaQuantities", "clientAreaTimeMultiplier" }
local STAND_IN = "CEMETERY01"   -- the area a Bends client is written into a save as

-- The people of the Bends who will keep shop there: for now each only stands at his place.
-- (x, y: where he stands; he is put on the ground found there; yaw: the way he looks.)
Bends.PEOPLE = {
    { key = "store", zone = "BENDS_SOUTH", x = 20560, y = 19985, yaw = -90,          -- the general store's owner, by his door on the main street
      look = { body = "SK_ma_casual_02_b", head = "SK_ma_head_02", hair = "Hats_Hair/SK_ma_hair_04", arms = true } },
    { key = "furniture", zone = "BENDS_NORTH", x = 33060, y = 23530, yaw = -90,      -- the furniture dealer, at the house that closes the end street's court
      look = { body = "SK_ma_casual_jacket_01_b", head = "SK_ma_head_01", hair = "", beard = "Hats_Hair/SK_ma_beard_single_02", arms = true } },
    { key = "driver", zone = "BENDS_NORTH", x = 35480, y = 18330, yaw = 180,         -- the print shop's driver, by his truck's cab in the depot
      look = { body = "SK_ma_casual_jacket_01_b", head = "SK_ma_head_02", hair = "", hat = "Hats_Hair/SK_ma_hat_casual_set_army_cap_01_back_hair", arms = true } },
}

-- The hideout "Two garages" (North Bends): the sector brings the garages, their doors and the
-- area the game rents; here the game is given its row in the hideout table (a copy of the
-- Stink garages' row, changed) and what the area holds is kept beside the save, as nothing
-- of the sector's own actors is written into a save.
Bends.HIDEOUT = { id = "DDSMP-BENDS-GARAGES", from = "HIDEOUT-STINK-THREE-GARAGES", name = "Two garages",
    text = "Two garages in the back corner of the Bends. Behind them, shut in by the border wall, a yard of their own.", area = "North Bends",
    zone = "BENDS_NORTH", level = 16, price = 700, half = { 565, 568, 160 }, picture = "hideout_garages" }
-- Two more, each with a save station: buildings of the sector that are the game's own
-- hideouts stood elsewhere (the small shop of the Commune, the small warehouse of East old
-- town), with their area, camera and station put back where those have them. The first of
-- the list keeps its place in the save's record (`h`), the others are kept by their id.
-- `zone`: the area a hideout lies in; it is offered only once that area is unlocked.
Bends.HIDEOUTS = { Bends.HIDEOUT,
    { id = "DDSMP-BENDS-SHOP", from = "COMMUNE-01", name = "Back room", save = true,
      text = "A room behind the shops of North Bends, with a door of its own to the street.", area = "North Bends",
      zone = "BENDS_NORTH", level = 20, price = 1800, half = { 462.4, 278.2, 189 }, picture = "hideout_shop" },
    { id = "DDSMP-BENDS-WAREHOUSE", from = "HIDEOUT-OLDTOWN-SMALL-WAREHOUSE", name = "Small warehouse", save = true,
      text = "A small warehouse in South Bends. One metal door, no neighbours.", area = "South Bends",
      zone = "BENDS_SOUTH", level = 18, price = 1400, half = { 487, 391.9, 160 }, picture = "hideout_warehouse" },
    { id = "DDSMP-BENDS-BLOCK", from = "HIDEOUT-OLDTOWN-SMALL-WAREHOUSE", name = "Ground floor", save = true,
      text = "The whole ground floor of a block at the edge of the Bends. One room, one door.", area = "North Bends",
      zone = "BENDS_NORTH", level = 21, price = 2100, half = { 500, 805, 160 }, picture = "hideout_block", arm = 2600, pitch = -55 },
    { id = "DDSMP-BENDS-FLAT", from = "HIDEOUT-OLDTOWN-SMALL-WAREHOUSE", name = "Flat by the swings", save = true,
      text = "A ground floor flat in South Bends, by the swings. A door of its own and a fire escape at the back.", area = "South Bends",
      zone = "BENDS_SOUTH", level = 19, price = 1600, half = { 490, 435, 160 }, picture = "hideout_flat" },
}
local HIDE_DB = "/Game/DataTables/HideoutDatabase.HideoutDatabase"
local HF = { name = "HidoutName_2_0878FE454DDCB9B12F4A00ABECFB6214", text = "HideoutDescription_4_3857FE4649F4BC6A12EB38B84D4BF5AE",
    area = "Area_6_E845C8BD4A2D60C0D54143A5C6C5163B", level = "HideoutMinLevel_12_8C8008ED4E4843B2B1F8E6A7ACC654DC",
    price = "HidoutPrice_15_208A0A93481A551120BB4EAB2334C450", save = "SaveStation_21_3A62421F4292A1519F766B8BBE1EC079",
    icon = "HideoutIcon_9_2C1BD03846E7813C87DAFCB01A22E415" }
-- What a hideout adds to its area (`boosts` of a hideout: these names, each an override of the
-- row it was made from; the last two are whole numbers).
local HB = { respect = "RespectBoost_24_663EAF1D45C2A8033B7209AA9DD9EC1F", respectPerc = "RespectPercBoost_30_094A96FB4FEDF2F87B30AEBE0ABBA072",
    respectDrop = "RespectDropBoost_33_7ED87EB74917CD6D82779D91634462B8", exp = "ExpBoost_34_1A9687AA41E403E3ED455997C7981035",
    saleSpeed = "SaleSpeedBoost_36_F2BD0EA5486334216A30C184348BC10D",
    clients = "ClientBoost_27_D94690514103FD85A581DEB2864C3D59", dealers = "MaxDealerBoost_39_D89D2A234CF0CA439535E581158CC71D" }
local HIDE_KEPT = { "areaRented", "areaRentedTill", "areaOnDebt", "areaTerminated", "areaVisits", "appartmentInventoryNames",
    "appartmentInventoryQuantities", "CustomHideoutName" }

-- Music in the streets, as the game's areas have it: a playlist per zone that plays one
-- track at a time from one of its speakers (open windows, a garage, a court). The tracks
-- are the old town's; each zone has a playlist id of its own, so the player's own music
-- (coop/music.lua) can be given to each.
Bends.MUSIC = {
    { id = "PLAYLIST-BENDS-S", points = { { 18300, 19650, 420 }, { 20500, 20150, 520 }, { 21800, 18250, 420 }, { 19300, 16900, 420 }, { 23300, 19800, 520 } } },
    { id = "PLAYLIST-BENDS-N", points = { { 25600, 19950, 520 }, { 27800, 21000, 420 }, { 29300, 18350, 520 }, { 30400, 23600, 620 },
                                          { 26100, 22000, 300 }, { 33400, 22300, 420 }, { 31800, 19950, 520 } } },
}
local TRACKS_FROM = "PLAYLIST-EASTOLD"
local TRACKS_FIELD = "Playlist_3_98E6D365495CCBB80409F583564A6C5D"
local SPEAKER_LIKE = "AmbientSound11"       -- one of the old town's speakers: how far its music carries

-- `active`: the Bends' two areas are in the world. `areas`: every area that is in the world
-- now, by id (also another part's: Bends.present). `restored`: the areas that have been given
-- what the save's record holds of them, in this world.
local S = { people = {}, active = false, areas = {}, given = {}, restored = {}, lookAt = 0, world = nil, cut = nil, told = {} }

-- the areas that are in the world now
local function here()
    local out = {}
    for _, z in ipairs(Bends.ZONES) do
        if S.areas[z.id] then out[#out + 1] = z end
    end
    return out
end

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function manager() return Core.find("saleAreaManager_C") end
local function sales() return Core.find("salesManager_C") end

local function list(obj, name)
    return Repl.splitArray(Repl.export(obj, { name })[name] or "()")
end
local function put(obj, name, elements)
    return Repl.import(obj, { [name] = Repl.joinArray(elements) }) == 1
end
local function plain(text) return (tostring(text):gsub('^"', ""):gsub('"$', "")) end

-- id -> its place (1 is the first) in the manager's lists
local function places(sam)
    local out = {}
    for i, t in ipairs(list(sam, "saleAreaStrings")) do out[plain(t)] = i end
    return out
end

---------------------------------------------------------------- the table rows

local rowsAt, rowsDone = nil, {}
local function ensureRows()
    local db = Core.class(DB) or asset(DB)
    if not db then return false end
    if rowsAt ~= db:GetAddress() then rowsAt, rowsDone = db:GetAddress(), {} end
    local all = true
    for _, z in ipairs(here()) do
        local have = false
        if rowsDone[z.id] then
            local ok, row = pcall(function() return db:FindRow(z.id) end)
            have = ok and row ~= nil
        end
        local ok, e = have, nil
        if not have then ok, e = pcall(function()
            local have = nil
            pcall(function() have = db:FindRow(z.id) end)
            if have == nil then db:AddRow(z.id, db:FindRow(z.from)) end
            local r = db:FindRow(z.id)
            r[F.name] = FText(z.name)
            r[F.level] = z.level
            r[F.area] = z.after
            r[F.min] = z.respect + 0.0
            r[F.gain] = z.gain + 0.0
            r[F.quality] = z.quality + 0.0
            r[F.available] = false
            r[F.dealers] = z.dealers
            r[F.clients] = z.clients
            r[F.demand]:ForEach(function(_, el)
                local d = el:get()
                local w = z.demand[d[F.drug]:ToString()]
                if w then
                    d[F.weight] = w[1] + 0.0
                    d[F.size] = w[2] + 0.0
                end
            end)
        end) end
        if not ok then
            all = false
            log("Bends: the area row %s could not be made: %s", z.id, tostring(e))
        elseif not have then
            rowsDone[z.id] = true
            log("Bends: the area row %s is in the game's table", z.id)
        end
    end
    return all
end

---------------------------------------------------------------- the manager's entries

local function value(spec, z)
    local v = spec[2]
    return type(v) == "function" and v(z) or v
end

-- Each area has its entry in every list. Returns true when the lists are right.
local function ensureEntries(sam)
    local at = places(sam)
    local zones = here()
    for _, z in ipairs(zones) do
        if not at[z.id] then
            local n = #list(sam, "saleAreaStrings")
            for _, spec in ipairs(SAVED) do
                local l = list(sam, spec[1])
                if #l ~= n then
                    log("Bends: the list %s has %d entries, not %d: left alone", spec[1], #l, n)
                    return false
                end
                l[n + 1] = value(spec, z)
                if not put(sam, spec[1], l) then return false end
            end
            log("Bends: %s added to the sale area manager at place %d", z.id, n + 1)
        end
    end
    at = places(sam)
    -- the lists no save holds: the game's own entries kept, nothing up to its last area, then ours
    for _, spec in ipairs(UNSAVED) do
        local l = list(sam, spec[1])
        local changed = false
        for _, z in ipairs(zones) do
            local i = at[z.id]
            for k = #l + 1, i - 1 do l[k] = spec[3] changed = true end
            local v = value(spec, z)
            if l[i] ~= v then l[i] = v changed = true end
        end
        if changed then put(sam, spec[1], l) end
    end
    return true
end

-- Right after the game has gone through its table at the end of a load: when it has added
-- the two areas itself, it has put their client numbers at the wrong places of the lists
-- no save holds (they are shorter than the saved ones) and has given Downtown ten respect
-- for "new areas". Both are taken back.
local function afterGameAdded(sam)
    for _, spec in ipairs(UNSAVED) do
        if spec[1] ~= "SaleAreaDealersMax" then
            local l = list(sam, spec[1])
            local own = 13
            -- (as many more as it found rows of ours in its table)
            if #l > own and #l <= own + #Bends.ZONES then
                for k = #l, own + 1, -1 do l[k] = nil end
                put(sam, spec[1], l)
            end
        end
    end
    local data = Guests.worldData("bends")
    local at = places(sam)
    if type(data.dt) == "number" and at.DOWNTOWN then
        local l = list(sam, "saleAreaExposure")
        l[at.DOWNTOWN] = string.format("%.6f", data.dt)
        put(sam, "saleAreaExposure", l)
    end
end

---------------------------------------------------------------- what the areas hold, kept beside the save

local function capture(sam, sm)
    local data = Guests.worldData("bends")
    local at = places(sam)
    -- An area that is not settled in this world (it is not in the lists, or the game has put
    -- it there as a new one and it has not been given the record's values yet: its sector or
    -- its part of the mod is away, or not there yet) keeps what the record has of it.
    local function settled(id) return at[id] ~= nil and S.restored[id] == true end
    local was = { z = type(data.z) == "table" and data.z or {}, ca = type(data.ca) == "table" and data.ca or {},
        cl = type(data.cl) == "table" and data.cl or {}, loc = type(data.loc) == "table" and data.loc or {} }
    data.z = {}
    for id, rec in pairs(was.z) do
        if BY_ID[id] and not settled(id) then data.z[id] = rec end
    end
    for _, z in ipairs(Bends.ZONES) do
        local i = at[z.id]
        if i and settled(z.id) then
            local rec = {}
            for key, name in pairs(KEPT) do rec[key] = list(sam, name)[i] end
            data.z[z.id] = rec
        end
    end
    if at.DOWNTOWN then data.dt = tonumber(list(sam, "saleAreaExposure")[at.DOWNTOWN]) end
    data.ca, data.cl = {}, {}
    for id, rec in pairs(was.ca) do
        if BY_ID[id] and not settled(id) then data.ca[id] = rec end
    end
    if sm then
        local ids = list(sm, "clientAreas")
        local q, t = list(sm, "clientAreaQuantities"), list(sm, "clientAreaTimeMultiplier")
        for i, id in ipairs(ids) do
            if BY_ID[plain(id)] and settled(plain(id)) then data.ca[plain(id)] = { q = q[i], t = t[i] } end
        end
        local assigned = list(sm, "clientsAssignedArea")
        for i, id in ipairs(assigned) do
            if BY_ID[plain(id)] then data.cl[tostring(i)] = plain(id) end
        end
        for k, id in pairs(was.cl) do
            local i = tonumber(k)
            if BY_ID[id] and not settled(id) and i and assigned[i] and plain(assigned[i]) == STAND_IN then data.cl[k] = id end
        end
    else
        data.cl = was.cl
    end
    -- the contacts whose place reads as one of the areas (a client's place is the area's name)
    data.loc = {}
    local cm = Core.find("contactsManager_C")
    if valid(cm) then
        for i, e in ipairs(list(cm, "characterList")) do
            for _, z in ipairs(Bends.ZONES) do
                if e:find('="' .. z.name .. '"', 1, true) then data.loc[tostring(i)] = z.name end
            end
        end
    end
    for k, name in pairs(was.loc) do
        for _, z in ipairs(Bends.ZONES) do
            if z.name == name and not settled(z.id) and data.loc[k] == nil then data.loc[k] = name end
        end
    end
    return data
end

-- the name of the area a Bends client is written into a save under
local function standInName(sam)
    local at = places(sam)
    return at[STAND_IN] and plain(list(sam, "saleAreaDisplayName")[at[STAND_IN]]) or nil
end

-- `only`: the ids of the areas to put back (the ones that have just come into the world)
local function restore(sam, sm, only)
    local data = Guests.worldData("bends")
    local at = places(sam)
    local n = 0
    local names = {}
    for _, z in ipairs(Bends.ZONES) do
        if only[z.id] then names[z.name] = true end
    end
    for id, rec in pairs(type(data.z) == "table" and data.z or {}) do
        local i = at[id]
        if i and only[id] and type(rec) == "table" then
            for key, name in pairs(KEPT) do
                if type(rec[key]) == "string" then
                    local l = list(sam, name)
                    if l[i] ~= rec[key] then
                        l[i] = rec[key]
                        put(sam, name, l)
                    end
                end
            end
            n = n + 1
        end
    end
    if sm and type(data.ca) == "table" then
        local ids = list(sm, "clientAreas")
        local have = {}
        for _, id in ipairs(ids) do have[plain(id)] = true end
        local q, t = list(sm, "clientAreaQuantities"), list(sm, "clientAreaTimeMultiplier")
        local changed = false
        for id, rec in pairs(data.ca) do
            if BY_ID[id] and only[id] and not have[id] and #q == #ids and #t == #ids then
                ids[#ids + 1], q[#q + 1], t[#t + 1] = '"' .. id .. '"', tostring(rec.q or "0"), tostring(rec.t or "1.000000")
                changed = true
            end
        end
        if changed then
            put(sm, "clientAreas", ids)
            put(sm, "clientAreaQuantities", q)
            put(sm, "clientAreaTimeMultiplier", t)
        end
        if type(data.cl) == "table" and next(data.cl) ~= nil then
            local l = list(sm, "clientsAssignedArea")
            local moved = false
            for k, id in pairs(data.cl) do
                local i = tonumber(k)
                if i and l[i] and plain(l[i]) == STAND_IN and BY_ID[id] and only[id] then
                    l[i] = '"' .. id .. '"'
                    moved = true
                end
            end
            if moved then put(sm, "clientsAssignedArea", l) end
        end
    end
    local cm = Core.find("contactsManager_C")
    local standIn = standInName(sam)
    if valid(cm) and standIn and type(data.loc) == "table" and next(data.loc) ~= nil then
        local l = list(cm, "characterList")
        local moved = false
        for k, name in pairs(data.loc) do
            local i = tonumber(k)
            if i and names[name] and l[i] and l[i]:find('="' .. standIn .. '"', 1, true) then
                l[i] = l[i]:gsub('="' .. standIn:gsub("%p", "%%%0") .. '"', function() return '="' .. name .. '"' end, 1)
                moved = true
            end
        end
        if moved then put(cm, "characterList", l) end
    end
    if n > 0 then log("Bends: %d area(s) put back as the save's record has them", n) end
end

---------------------------------------------------------------- out of the save while it is written

local function names(specs)
    local out = {}
    for _, s in ipairs(specs) do out[#out + 1] = s[1] end
    return out
end

local function cutOut()
    local sam, sm = manager(), sales()
    if not valid(sam) then return end
    local at = places(sam)
    local mine = {}
    for _, z in ipairs(Bends.ZONES) do if at[z.id] then mine[#mine + 1] = at[z.id] end end
    if #mine == 0 then return end
    table.sort(mine, function(a, b) return a > b end)
    local data = capture(sam, valid(sm) and sm or nil)
    for i, h in ipairs(Bends.HIDEOUTS) do
        local area = S.hides and S.hides[h.id]
        if area and valid(area) then
            if i == 1 then data.h = Repl.export(area, HIDE_KEPT)
            else
                data.hs = type(data.hs) == "table" and data.hs or {}
                data.hs[h.id] = Repl.export(area, HIDE_KEPT)
            end
        end
    end
    local cut = { sam = sam, samText = Repl.export(sam, names(SAVED)) }
    for _, spec in ipairs(SAVED) do
        local l = Repl.splitArray(cut.samText[spec[1]] or "()")
        for _, i in ipairs(mine) do if l[i] ~= nil then table.remove(l, i) end end
        put(sam, spec[1], l)
    end
    if valid(sm) then
        cut.sm = sm
        cut.smText = Repl.export(sm, { "clientAreas", "clientAreaQuantities", "clientAreaTimeMultiplier", "clientsAssignedArea" })
        local ids = Repl.splitArray(cut.smText.clientAreas or "()")
        local gone = {}
        for i = #ids, 1, -1 do if BY_ID[plain(ids[i])] then gone[#gone + 1] = i end end
        for _, name in ipairs(CLIENT_LISTS) do
            local l = Repl.splitArray(cut.smText[name] or "()")
            if #l == #ids then
                for _, i in ipairs(gone) do table.remove(l, i) end
                put(sm, name, l)
            end
        end
        local l = Repl.splitArray(cut.smText.clientsAssignedArea or "()")
        local changed = false
        for i, id in ipairs(l) do
            if BY_ID[plain(id)] then l[i] = '"' .. STAND_IN .. '"' changed = true end
        end
        if changed then put(sm, "clientsAssignedArea", l) end
    end
    local cm = Core.find("contactsManager_C")
    local standIn = standInName(cut.sam) or ""
    if valid(cm) then
        local text = Repl.export(cm, { "characterList" }).characterList
        if type(text) == "string" then
            local l = Repl.splitArray(text)
            local changed = false
            for i, e in ipairs(l) do
                for _, z in ipairs(Bends.ZONES) do
                    if e:find('="' .. z.name .. '"', 1, true) then
                        l[i] = e:gsub('="' .. z.name:gsub("%p", "%%%0") .. '"', function() return '="' .. standIn .. '"' end)
                        changed = true
                    end
                end
            end
            if changed then
                cut.cm, cut.cmText = cm, text
                put(cm, "characterList", l)
            end
        end
    end
    S.cut = cut
end

local function putBack()
    local cut = S.cut
    S.cut = nil
    if not cut then return end
    if valid(cut.sam) then Repl.import(cut.sam, cut.samText) end
    if cut.sm and valid(cut.sm) then Repl.import(cut.sm, cut.smText) end
    if cut.cm and valid(cut.cm) then Repl.import(cut.cm, { characterList = cut.cmText }) end
end

pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_SaveToFile", function()
    if not live() then return end
    local ok, e = pcall(cutOut)
    if not ok then log("Bends: before the save: %s", tostring(e)) end
end, function()
    if not live() then return end
    local ok, e = pcall(putBack)
    if not ok then log("Bends: after the save: %s", tostring(e)) end
end)

---------------------------------------------------------------- the areas in the world, unlocking

local function findAreas()
    local out = {}
    for _, a in ipairs(Core.actors("/Game/Interactive/DrugSale/DrugSaleArea.DrugSaleArea_C") or FindAllOf("DrugSaleArea_C") or {}) do
        pcall(function()
            if a:IsValid() and not a:GetFullName():find("Default__", 1, true) then
                local id = a.AreaID:ToString()
                if BY_ID[id] and a.salePoints:GetArrayNum() > 0 then out[id] = a end
            end
        end)
    end
    return out
end

---------------------------------------------------------------- clients of their own

-- The game has no number of clients for an area. It has one number for the whole world (the
-- sum of every unlocked area's entry in saleAreaClientsMax and its hideouts' boost), makes a
-- new client every twelve minutes while the world has fewer, and puts him in the area that
-- has the fewest (of equals: the one that was unlocked first). An area that comes late into
-- a world whose old areas are thin gets its one client at the unlock and then waits behind
-- all of them, and what it added to the world's number is spent elsewhere.
--
-- The Bends keep their own count instead: an unlocked area that has fewer clients than its
-- number (Bends.ZONES `clients`, and one more for every client its hideouts add) gets one
-- every CLIENT_EVERY seconds, made by the game's own function with the area made the one
-- it picks. To the world's number an area adds exactly the clients it has, so nothing of it
-- is spent in other areas and the game's own count for them is as it was.
Bends.CLIENT_EVERY = 240
-- The clients of every area, counted in one go: area -> number.
local function clientsByArea(sm)
    local areas, lost = list(sm, "clientsAssignedArea"), list(sm, "clientsLost")
    local n = {}
    for i, a in ipairs(areas) do
        if lost[i] ~= "True" then
            local id = plain(a)
            n[id] = (n[id] or 0) + 1
        end
    end
    return n
end

local function addClientIn(sm, id)
    local ids, q, t = list(sm, "clientAreas"), list(sm, "clientAreaQuantities"), list(sm, "clientAreaTimeMultiplier")
    local at = nil
    for i, v in ipairs(ids) do if plain(v) == id then at = i end end
    if not at then
        if #q ~= #ids or #t ~= #ids then return false end
        ids[#ids + 1], q[#q + 1], t[#t + 1] = '"' .. id .. '"', "0", "1.000000"
        at = #ids
        put(sm, "clientAreas", ids)
        put(sm, "clientAreaTimeMultiplier", t)
    end
    local was = tonumber(q[at]) or 0
    local before = #list(sm, "clientsAssignedArea")
    -- (the game picks the area with the smallest number)
    q[at] = "-1"
    put(sm, "clientAreaQuantities", q)
    local ok, e = pcall(function() sm:generateNewClient(false) end)
    q = list(sm, "clientAreaQuantities")
    local areas = list(sm, "clientsAssignedArea")
    local made = ok and #areas == before + 1 and plain(areas[#areas]) == id
    q[at] = tostring(was + (made and 1 or 0))
    put(sm, "clientAreaQuantities", q)
    if not made then log("Bends: no client could be made in %s (%s)", id, tostring(e)) end
    return made
end

local function clients(sam)
    if World.role == "guest" or S.cut then return end
    local sm = sales()
    if not valid(sm) then return end
    local ready = false
    pcall(function() ready = sm.initialised == true and sm.salesActive == true end)
    if not ready then return end
    local at = places(sam)
    local unlocked, boost = list(sam, "saleAreaUnlocked"), list(sam, "saleAreaClientMaxBoost")
    local now = os.clock()
    S.nextClient = S.nextClient or {}
    local have = clientsByArea(sm)
    for _, z in ipairs(here()) do
        local i = at[z.id]
        if i and unlocked[i] == "True" then
            local extra = tonumber(boost[i]) or 0
            local n = have[z.id] or 0
            S.nextClient[z.id] = S.nextClient[z.id] or (now + 20)
            if n < z.clients + extra and now >= S.nextClient[z.id] then
                -- (the area's own number is its only limit: the game's limit by level is for its own
                -- areas, which fill it long before these are reached)
                S.nextClient[z.id] = now + (z.every or Bends.CLIENT_EVERY)
                local made = addClientIn(sm, z.id)
                have = clientsByArea(sm)
                if made then
                    n = n + 1
                    log("Bends: a new client in %s (%d of %d)", z.id, n, z.clients + extra)
                end
            end
            ADDS[z.id] = math.max(0, n - extra)
        else
            ADDS[z.id] = 0
        end
    end
end

-- An area shows on Shady's map once the one before it is unlocked. Unlocking is the player's,
-- with the game's own button on the area's marker (see Shady's map below), under the row's
-- conditions; only where the markers could not be made does an area unlock by itself here.
local refreshShady = function() end        -- (below: the markers on an open area screen read the lists again)
local function unlock(sam)
    local changed = false
    local at = places(sam)
    local stats = Core.find("statisticsManager_C")
    local level = stats and stats.playerLevel or 0
    local unlocked, respect = list(sam, "saleAreaUnlocked"), list(sam, "saleAreaExposure")
    local available = list(sam, "saleAreaAvailable")
    for _, z in ipairs(here()) do
        local i, b = at[z.id], at[z.after]
        -- (Bends.gate: the story may hold an area back, coop/letters.lua; the game itself
        -- lets an area show as soon as the one before it gains respect)
        local held = false
        if Bends.gate then pcall(function() held = Bends.gate(z.id) == false end) end
        if i and held and unlocked[i] ~= "True" then
            if available[i] == "True" then
                available[i] = "False"
                put(sam, "saleAreaAvailable", available)
                changed = true
            end
        elseif i and b and unlocked[i] ~= "True" then
            local open = unlocked[b] == "True"
            if open and available[i] ~= "True" then
                available[i] = "True"
                put(sam, "saleAreaAvailable", available)
                changed = true
            end
            if S.shadyFailed and open and level >= z.level and (tonumber(respect[b]) or 0) >= z.respect then
                unlocked[i] = "True"
                put(sam, "saleAreaUnlocked", unlocked)
                log("Bends: %s unlocked (level %d, %s respect %s)", z.id, level, z.after, tostring(respect[b]))
                if not S.told[z.id] then
                    S.told[z.id] = true
                    pcall(Hud.toast, z.name .. " unlocked", 5)
                end
                -- the laundering drops of the area show themselves
                for _, d in ipairs(FindAllOf("launderDoor_C") or {}) do
                    pcall(function() if d:IsValid() then d:VerifyAvailability() end end)
                end
                changed = true
            end
        end
    end
    if changed then pcall(refreshShady) end
end

-- True once the area `id` is unlocked.
function Bends.unlocked(id)
    local sam = manager()
    if not valid(sam) then return false end
    local i = places(sam)[id]
    return i ~= nil and list(sam, "saleAreaUnlocked")[i] == "True"
end

-- The game gives its award for every area once nothing in the manager's lists is locked any
-- more (Bad Asia aside), and it looks when an area is unlocked or the area screen opens. With
-- the Bends in the lists that would ask for them as well: the game's own areas are enough.
local function award(sam)
    if S.told.award then return end
    local ids, unlocked = list(sam, "saleAreaStrings"), list(sam, "saleAreaUnlocked")
    if #ids < 20 then return end
    for i, id in ipairs(ids) do
        id = plain(id)
        if not BY_ID[id] and id ~= "BAD_ASIA" and unlocked[i] ~= "True" then return end
    end
    S.told.award = true
    local qm = Core.find("questManager_C")
    if valid(qm) then pcall(function() qm:AchievementUnlocked(FName("UNLOCK-ALL-AREAS")) end) end
end

local hideRowsAt = nil
local function ensureHideRow(h)
    local db = asset(HIDE_DB)
    if not db then return false end
    if hideRowsAt ~= db:GetAddress() then hideRowsAt, S.hideRows = db:GetAddress(), {} end
    S.hideRows = S.hideRows or {}
    if S.hideRows[h.id] then
        local ok, row = pcall(function() return db:FindRow(h.id) end)
        if ok and row ~= nil then return true end
    end
    local ok, e = pcall(function()
        local have = nil
        pcall(function() have = db:FindRow(h.id) end)
        if have == nil then db:AddRow(h.id, db:FindRow(h.from)) end
        local r = db:FindRow(h.id)
        r[HF.name] = FText(h.name)
        r[HF.text] = FText(h.text)
        r[HF.area] = FText(h.area)
        r[HF.level] = h.level
        r[HF.price] = h.price + 0.0
        r[HF.save] = h.save == true
        for k, v in pairs(h.boosts or {}) do
            if k == "clients" or k == "dealers" then r[HB[k]] = math.floor(v) else r[HB[k]] = v + 0.0 end
        end
        -- (its own picture, where there is one; else that of the hideout its row was made from)
        local t = h.picture and Bends.picture and Bends.picture(h.picture)
        if t then r[HF.icon] = t end
    end)
    if not ok then
        log("Bends: the row of the hideout '%s' could not be made: %s", h.name, tostring(e))
        return false
    end
    S.hideRows[h.id] = true
    if S.hideOpen then S.hideOpen[h.id] = nil end
    return true
end

-- The game offers a hideout from its level on, wherever it lies. One of these is held back
-- until the area it lies in (`zone`) is unlocked: until then its row and its area ask for a
-- level nobody has, so that the game's list leaves it out. One that is rented stays.
local HELD_LEVEL = 99
local function gateHideouts(sam)
    if not S.hides or not S.hideSet then return end
    S.hideOpen = S.hideOpen or {}
    local at, unlocked, db, changed = nil, nil, nil, false
    for _, h in ipairs(Bends.HIDEOUTS) do
        local area = S.hides[h.id]
        if h.zone and S.hideSet[h.id] and area and valid(area) then
            at = at or places(sam)
            unlocked = unlocked or list(sam, "saleAreaUnlocked")
            local i = at[h.zone]
            local open = i ~= nil and unlocked[i] == "True"
            pcall(function() open = open or area.areaRented == true end)
            if S.hideOpen[h.id] ~= open then
                local level = open and h.level or HELD_LEVEL
                local ok = pcall(function()
                    db = db or asset(HIDE_DB)
                    db:FindRow(h.id)[HF.level] = level
                    area.areaMinLevel = level
                end)
                if ok then
                    S.hideOpen[h.id] = open
                    changed = true
                    log("Bends: the hideout '%s' is %s", h.name, open and "offered" or "held back until its area is unlocked")
                end
            end
        end
    end
    if changed then
        pcall(function()
            local am = Core.find("appartmentManager_C")
            if valid(am) then am:refreshAppartments() end
        end)
    end
end

local function hideoutAreas()
    S.hides = S.hides or {}
    local missing = false
    for _, h in ipairs(Bends.HIDEOUTS) do
        if not (S.hides[h.id] and valid(S.hides[h.id])) then
            S.hides[h.id] = nil
            if not h.group then missing = true end      -- (another part's is handed in: Bends.rented)
        end
    end
    if not missing then return S.hides end
    for _, a in ipairs(Core.actors("/Game/Interactive/rentAppartmentArea.rentAppartmentArea_C") or FindAllOf("rentAppartmentArea_C") or {}) do
        pcall(function()
            if not a:IsValid() then return end
            local id = a.HideoutID:ToString()
            for _, h in ipairs(Bends.HIDEOUTS) do
                if h.id == id then
                    S.hides[id] = a
                    -- (the layout's areas carry the prices they were placed with)
                    if h.price and not h.group then a.areaPrice = h.price end
                    -- (and the camera of Mike's screen as far out and as steep as `arm` and `pitch` say)
                    if h.arm then
                        pcall(function()
                            local pawn = a.wallPickerRef.appartmentViewer
                            pawn.camArmLength = h.arm
                            pawn.SpringArm.TargetArmLength = h.arm
                            if h.pitch then
                                pawn.camRotOffset = h.pitch
                                pawn.SpringArm:K2_SetRelativeRotation({ Pitch = h.pitch, Yaw = 0, Roll = 0 }, false, {}, false)
                            end
                        end)
                    end
                end
            end
        end)
    end
    return S.hides
end

-- Once per world for each hideout, when its area stands: its row, its box, what the save's
-- record holds of it, and the game's own start of a hideout after a load.
local function hideout()
    if S.hideDone then return end
    if os.clock() < (S.hideAt or 0) then return end
    S.hideAt = os.clock() + 6
    S.hideSet = S.hideSet or {}
    local areas, left, changed = nil, 0, false
    for i, h in ipairs(Bends.HIDEOUTS) do
        if not S.hideSet[h.id] and (h.group or S.active) then
            left = left + 1
            if ensureHideRow(h) then
                areas = areas or hideoutAreas()
                local area = areas[h.id]
                if area then
                    S.hideSet[h.id] = true
                    left, changed = left - 1, true
                    pcall(function() area.Overlap:SetBoxExtent({ X = h.half[1], Y = h.half[2], Z = h.half[3] }, true) end)
                    local data = Guests.worldData("bends")
                    local kept = i == 1 and data.h or (type(data.hs) == "table" and data.hs[h.id] or nil)
                    if type(kept) == "table" then Repl.import(area, kept) end
                    pcall(function() area:OldLoadReinit() end)
                    log("Bends: the hideout '%s' is set up (rented: %s)", h.name, tostring(area.areaRented))
                end
            end
        end
    end
    if changed then
        pcall(function()
            local am = Core.find("appartmentManager_C")
            if valid(am) then am:refreshAppartments() end
        end)
    end
    -- (a hideout whose area is not in the sector's layout is looked for a minute, then left)
    S.hideTries = (S.hideTries or 0) + 1
    if left == 0 or ((not S.active or S.hideSet[Bends.HIDEOUT.id]) and S.hideTries > 10) then S.hideDone = true end
end

-- A hideout of another part of the mod (coop/kowloon.lua), whose area that part has put into
-- the world: it gets its row, its box and what the save's record holds of it like the Bends'
-- own. `h` as an entry of Bends.HIDEOUTS, with a `group`.
function Bends.rented(h, area)
    local known = false
    for i, o in ipairs(Bends.HIDEOUTS) do
        if o.id == h.id then Bends.HIDEOUTS[i], known = h, true end
    end
    if not known then Bends.HIDEOUTS[#Bends.HIDEOUTS + 1] = h end
    S.hides = S.hides or {}
    local have = S.hides[h.id]
    if not (have and valid(have) and have:GetAddress() == area:GetAddress()) then
        S.hides[h.id] = area
        if S.hideSet then S.hideSet[h.id] = nil end
        S.hideDone, S.hideTries, S.hideAt = false, 0, 0
    end
end

-- For such a hideout that is offered by a rule of its own (coop/harbor.lua): its row and its
-- area ask for `level` when `open`, for a level nobody has otherwise. False until the
-- hideout is set up here.
function Bends.offer(h, open, level)
    local area = S.hides and S.hides[h.id]
    if not (S.hideSet and S.hideSet[h.id] and area and valid(area)) then return false end
    local want = open and level or HELD_LEVEL
    local ok = pcall(function()
        asset(HIDE_DB):FindRow(h.id)[HF.level] = want
        area.areaMinLevel = want
    end)
    if not ok then return false end
    pcall(function()
        local am = Core.find("appartmentManager_C")
        if valid(am) then am:refreshAppartments() end
    end)
    return true
end

local function music(player)
    if S.musicDone then return end
    if os.clock() < (S.musicAt or 0) then return end
    S.musicAt = os.clock() + 8
    local db = asset("/Game/DataTables/PlaylistDatabase.PlaylistDatabase")
    local cls = asset("/Game/Audio/Music/MuzykaOtoczenia/musicAreaPlaylist.musicAreaPlaylist_C")
    local speakerClass = StaticFindObject("/Script/Engine.AmbientSound")
    if not db or not cls or not valid(speakerClass) then return end
    local tracks = {}
    pcall(function()
        db:FindRow(TRACKS_FROM)[TRACKS_FIELD]:ForEach(function(_, el)
            local t = el:get()
            if valid(t) then tracks[#tracks + 1] = t end
        end)
    end)
    if #tracks == 0 then return end
    local donor = nil
    for _, a in ipairs(FindAllOf("AmbientSound") or {}) do
        pcall(function() if a:IsValid() and a:GetFName():ToString() == SPEAKER_LIKE then donor = a end end)
    end
    S.musicDone = true
    local world = player:GetWorld()
    local none = function(n) local t = {} for i = 1, n do t[i] = "None" end return "(" .. table.concat(t, ",") .. ")" end
    S.music = {}
    for _, m in ipairs(Bends.MUSIC) do
        local speakers = {}
        for _, pt in ipairs(m.points) do
            local sp = world:SpawnActor(speakerClass, { X = pt[1], Y = pt[2], Z = pt[3] }, { Pitch = 0, Yaw = 0, Roll = 0 })
            if valid(sp) then
                pcall(function()
                    local ac = sp.AudioComponent
                    ac:Stop()
                    ac.bAutoActivate = false
                    ac.bIsUISound = true
                    ac.VolumeMultiplier = 0.3
                    if donor then
                        ac.bOverrideAttenuation = true
                        ac:AdjustAttenuation(donor.AudioComponent.AttenuationOverrides)
                    end
                end)
                speakers[#speakers + 1] = sp
            end
        end
        local a = world:SpawnActor(cls, { X = m.points[1][1], Y = m.points[1][2], Z = 1200 }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if valid(a) and #speakers > 0 then
            pcall(function() local c = a.RamaSave if valid(c) then c:K2_DestroyComponent(a) end end)
            Repl.importRaw(a, "ambientSoundPoints", none(#speakers))
            for i, sp in ipairs(speakers) do pcall(function() a.ambientSoundPoints[i] = sp end) end
            Repl.importRaw(a, "playlist", none(#tracks))
            for i, t in ipairs(tracks) do pcall(function() a.playlist[i] = t end) end
            pcall(function() a.PlaylistID = FName(m.id) end)
            pcall(function() a.musicIsPlaying = false a.fadeActive = false end)
            S.music[#S.music + 1] = { actor = a, speakers = speakers, id = m.id }
            log("Bends: music %s: %d speakers, %d tracks", m.id, #speakers, #tracks)
        end
    end
end

-- the ground's height under a point (nil when nothing is there)
local function groundAt(player, x, y)
    local hit = {}
    local ok = false
    pcall(function()
        ok = Core.system():LineTraceSingle(player, { X = x, Y = y, Z = 330 }, { X = x, Y = y, Z = -200 }, 0, false, {}, 0, hit, true, {}, {}, 0)
    end)
    if not ok then return nil end
    local z = nil
    pcall(function() z = 330 - hit.Distance end)      -- (from just over head height: not a balcony or a roof above)
    return z
end

-- Where somebody stands can be set by eye: a spot of the sector's layout (placed with DDS
-- Scout's tool screen, OBJECTS) that has his key for its name takes the place of the x, y and
-- yaw above. The spots are read from the mod's own copy of the layout (coop/layout.lua);
-- while DDS Scout, the dev tool, shows the layout itself, from Scout's file, looked through
-- again every now and then so that a spot moved in build mode moves the man.
Bends.SPOTS_FROM = nil          -- (another layout file to read them from)
Bends.SPOTS_EVERY = 15
local function spotsFile()
    if Bends.SPOTS_FROM then return Bends.SPOTS_FROM end
    local okL, Layout = pcall(require, "coop.layout")
    if okL and type(Layout) == "table" and not Layout.scoutShows() then return Layout.FILE end
    local dir = Core.MOD_DIR .. "/../DDSScout"
    local f = io.open(dir .. "/build_state.json", "r")
    if not f then return nil end
    local text = f:read("a")
    f:close()
    local name = tostring(text):match('"layout"%s*:%s*"([%w_%-]+)"')
    return name and (dir .. "/layouts/" .. name .. ".json") or nil
end

local function readSpots()
    local out = {}
    local path = spotsFile()
    local f = path and io.open(path, "r")
    if not f then return out end
    local text = f:read("a") or ""
    f:close()
    -- (build mode writes a piece a line, a spot as "kind":"spot")
    local at = 1
    while true do
        local i = text:find('"kind":"spot"', at, true)
        if not i then break end
        local a = i
        while a > 1 and i - a < 2000 and text:byte(a - 1) ~= 10 do a = a - 1 end
        local b = text:find("\n", i, true) or #text
        local line = text:sub(a, b)
        local name = line:match('"name"%s*:%s*"([%w_%-]+)"')
        local x = tonumber(line:match('"x"%s*:%s*(-?[%d%.]+)'))
        local y = tonumber(line:match('"y"%s*:%s*(-?[%d%.]+)'))
        local z = tonumber(line:match('"z"%s*:%s*(-?[%d%.]+)'))
        if name and x and y and z and b - a < 2000 then out[name] = { x = x, y = y, z = z, yaw = tonumber(line:match('"yaw"%s*:%s*(-?[%d%.]+)')) or 0 } end
        at = b + 1
    end
    return out
end
Bends.readSpots = readSpots

-- the ground under a spot (the spot's own height is that of a person's middle)
local function groundUnder(player, sp)
    local hit = {}
    local ok = false
    pcall(function()
        ok = Core.system():LineTraceSingle(player, { X = sp.x, Y = sp.y, Z = sp.z + 20 }, { X = sp.x, Y = sp.y, Z = sp.z - 300 }, 0, false, {}, 0, hit, true, {}, {}, 0)
    end)
    local z = sp.z - 88
    if ok then pcall(function() z = sp.z + 20 - hit.Distance end) end
    return z
end

local function people(player)
    local Avatar = require("coop.avatar")
    if os.clock() >= (S.spotsAt or 0) then
        S.spotsAt = os.clock() + Bends.SPOTS_EVERY
        local ok, got = pcall(readSpots)
        S.spots = ok and got or {}
    end
    for _, who in ipairs(Bends.PEOPLE) do
        local sp = S.spots and S.spots[who.key]
        if sp then who = { key = who.key, look = who.look, x = sp.x, y = sp.y, yaw = sp.yaw, spot = sp } end
        local have = S.people[who.key]
        -- (Bends.shown: the story may keep somebody away, coop/letters.lua)
        local wanted = true
        if Bends.shown then pcall(function() wanted = Bends.shown(who.key) ~= false end) end
        if not wanted then
            if have then
                pcall(Avatar.destroyStandIn, have)
                S.people[who.key] = nil
            end
        elseif have and have.body and valid(have.body) then
            -- (his spot was moved)
            if have.stoodAt and (math.abs(have.stoodAt[1] - who.x) > 1 or math.abs(have.stoodAt[2] - who.y) > 1 or math.abs(have.stoodAt[3] - who.yaw) > 0.5) then
                local z = who.spot and groundUnder(player, who.spot) or groundAt(player, who.x, who.y)
                if z then
                    pcall(Avatar.moveStandIn, have, who.x, who.y, z + 88, who.yaw)
                    have.stoodAt = { who.x, who.y, who.yaw }
                end
            end
        else
            local z = who.spot and groundUnder(player, who.spot) or groundAt(player, who.x, who.y)
            if z then
                local ok, p = pcall(Avatar.buildStandIn, who.look, who.x, who.y, z + 88, who.yaw, nil, "calm")
                if ok and p then
                    p.stoodAt = { who.x, who.y, who.yaw }
                    S.people[who.key] = p
                elseif not S.told["no " .. who.key] then
                    S.told["no " .. who.key] = true
                    log("Bends: %s could not be put at his place: %s", who.key, tostring(p))
                end
            end
        end
    end
end

---------------------------------------------------------------- the old cellar

-- The sector's own pair of the game's technical passages (the farm in sector A, the bend's
-- yard). The game takes every passage of the map as one thing: a worker stands at each from
-- the day sector B opens, and paying any of them opens them all. Here the pair is its own:
--   - its workers are there only once the area `zone` is unlocked, and the hatches stay shut
--     until then;
--   - paying one of the game's workers does not open it, paying one of its own does not open
--     the game's;
--   - its men are no workmen: the cellar is a gang's way in (the crew that carries for the
--     vendor who ships from outside), and they look it.
-- (false: the part is not worn; a list: the first mesh that is there; "MESH#MATERIAL": the
-- mesh in another cloth.)
Bends.CELLAR = { zone = "BENDS_SOUTH", near = 700, name = "farmhand",
    look = { SK_Chest = "SK_ma_sport_01_a#MI_ma_sport_Sicario", SK_Head = { "SK_ma_head_03", "SK_ma_head_02" },
        SK_Hat = "Hats_Hair/SK_ma_hat_cap_02", SK_Eyeglasses = "SK_ma_glass_04", SK_Hair = false } }
local NPC_CLOTH = "/Game/CitizenNPC/CharacterParts/Materials/"
local PASSAGE_TALK = "/Game/Interactive/Teleports/passageTraderDialogue.passageTraderDialogue_C"
local NPC_PARTS = "/Game/CitizenNPC/CharacterParts/Meshes/"

-- (asked from the engine's own list of the world's actors: looking a class's objects up by
-- name walks every object there is, 45 ms a time, and this runs every two seconds)
local PATHS = { technicalPassageTeleport_C = "/Game/Interactive/Teleports/technicalPassageTeleport.technicalPassageTeleport_C",
    passageTrader_C = "/Game/Interactive/Teleports/passageTrader.passageTrader_C" }
local function each(class, fn)
    for _, a in ipairs(Core.actors(PATHS[class]) or {}) do
        pcall(function()
            if a:IsValid() then fn(a) end
        end)
    end
end

-- Every passage of the world: { actor, mine, x, y }. One put in while the game runs has its
-- class's name and a number; the map's own have the names they were given in the editor.
-- (Looked for anew every few seconds: going through the world's objects is slow.)
local function passages()
    local c = S.cellar
    local fresh = c.list ~= nil and os.clock() < c.listAt
    if fresh then
        for _, p in ipairs(c.list) do if not valid(p.actor) then fresh = false end end
    end
    if fresh then return c.list end
    local out = {}
    each("technicalPassageTeleport_C", function(a)
        local l = a:K2_GetActorLocation()
        out[#out + 1] = { actor = a, x = l.X, y = l.Y, mine = a:GetFName():ToString():match("^technicalPassageTeleport_C_%d+$") ~= nil }
    end)
    c.list, c.listAt = out, os.clock() + 6
    return out
end

local function nearMine(list, x, y)
    for _, p in ipairs(list) do
        if p.mine and (p.x - x) ^ 2 + (p.y - y) ^ 2 < Bends.CELLAR.near ^ 2 then return true end
    end
    return false
end

-- A worker in the cellar's own clothes. (A part's mesh comes with its own materials: what the
-- worker's Blueprint laid over the hard hat does not fit another hat.)
local function dressWorker(t)
    for name, want in pairs(Bends.CELLAR.look) do
        local c = t[name]
        if valid(c) then
            if want == false then
                c:SetHiddenInGame(true, false)
                c:SetVisibility(false, false)
            else
                local mesh, cloth = nil, nil
                for _, n in ipairs(type(want) == "table" and want or { want }) do
                    local meshName, material = n:match("^([^#]+)#?(.*)$")
                    if not mesh then
                        mesh = asset(NPC_PARTS .. meshName .. "." .. meshName:match("[^/]+$"))
                        if mesh and material ~= "" then cloth = asset(NPC_CLOTH .. material .. "." .. material) end
                    end
                end
                if mesh then
                    c:SetSkeletalMesh(mesh, true)
                    c:SetHiddenInGame(false, false)
                    c:SetVisibility(true, false)
                    pcall(function()
                        for i = 0, c:GetNumMaterials() - 1 do
                            local m = mesh.Materials[i + 1].MaterialInterface
                            local skin = false
                            pcall(function()
                                local n = m:GetFName():ToString()
                                skin = n:find("skin", 1, true) ~= nil or n:find("_body_01", 1, true) ~= nil
                            end)
                            if cloth and not skin then m = cloth end
                            if valid(m) then c:SetMaterial(i, m) end
                        end
                    end)
                end
            end
        end
    end
    for _, k in ipairs({ "characterName", "CharacterName", "characterFullName" }) do
        pcall(function() t[k] = FText(Bends.CELLAR.name) end)
    end
end

local function cellar()
    S.cellar = S.cellar or { listAt = 0, was = {}, dressed = {} }
    local c = S.cellar
    local list = passages()
    local any = false
    for _, p in ipairs(list) do if p.mine then any = true end end
    if not any then return end
    local open = Bends.unlocked(Bends.CELLAR.zone)
    if not open then
        for _, p in ipairs(list) do
            if p.mine and valid(p.actor) then pcall(function() if p.actor.passageUnlocked == true then p.actor.passageUnlocked = false end end) end
        end
    end
    -- A hatch looks for its worker every few seconds until it has put one there, by what its
    -- box touches: a worker who is away (nothing touches him) would be taken for missing and
    -- a second one put beside him. So a hatch that has its worker stops looking, and of two
    -- workers at one hatch one goes.
    local have = {}
    each("passageTrader_C", function(t)
        local l = t:K2_GetActorLocation()
        if not nearMine(list, l.X, l.Y) then return end
        local hatch, best = nil, nil
        for _, p in ipairs(list) do
            local d = (p.x - l.X) ^ 2 + (p.y - l.Y) ^ 2
            if p.mine and valid(p.actor) and (not best or d < best) then hatch, best = p, d end
        end
        if not hatch then return end
        local at = hatch.actor:GetAddress()
        if have[at] then
            t:K2_DestroyActor()
            return
        end
        have[at] = true
        if not c.stopped or not c.stopped[at] then
            c.stopped = c.stopped or {}
            c.stopped[at] = true
            pcall(function() Core.system():K2_ClearTimer(hatch.actor, "checkSectorUnlock") end)
        end
        local key = t:GetAddress()
        local body = nil
        pcall(function() body = t.SK_Chest.SkeletalMesh:GetFName():ToString() end)
        if c.dressed[key] ~= body or body == nil then
            dressWorker(t)
            pcall(function() c.dressed[key] = t.SK_Chest.SkeletalMesh:GetFName():ToString() end)
        end
        if c.shown == nil or c.shown[key] ~= open then
            c.shown = c.shown or {}
            c.shown[key] = open
            t:SetActorHiddenInGame(not open)
            t:SetActorEnableCollision(open)
        end
    end)
    if c.open ~= open then
        c.open = open
        log("Bends: the cellar's workers are %s", open and "at their hatches" or "away (the area is not unlocked)")
    end
end

-- What every passage is (open or shut) is noted twice a second, so that a payment, which
-- opens them all at once, can be taken back for the ones it was not made at.
Core.every(0.5, function()
    if not live() or not S.active or not S.cellar or not S.cellar.list then return end
    local c = S.cellar
    for _, p in ipairs(c.list) do
        if valid(p.actor) then pcall(function() c.was[p.actor:GetAddress()] = p.actor.passageUnlocked == true end) end
    end
end)

Core.Hooks.add(PASSAGE_TALK .. ":openHatch", function(ctx)
    if not live() or not S.active or not S.cellar then return end
    local d = ctx:get()
    if not valid(d) then return end
    S.cellar.listAt = 0
    local list = passages()
    local at = d:K2_GetActorLocation()
    local paidMine = nearMine(list, at.X, at.Y)
    local open = Bends.unlocked(Bends.CELLAR.zone)
    for _, p in ipairs(list) do
        if not valid(p.actor) then
            -- (gone since the list was made)
        elseif p.mine ~= paidMine then
            local was = S.cellar.was[p.actor:GetAddress()] == true
            pcall(function() p.actor.passageUnlocked = was end)
        elseif p.mine and not open then
            pcall(function() p.actor.passageUnlocked = false end)
        end
    end
    log("Bends: a passage worker was paid (%s): the other hatches stay as they were", paidMine and "the cellar's" or "the game's")
end)

-- The map on M names every area: a marker of the map's "area" kind stands in each (its name
-- is green once the area is unlocked). The Bends' two get theirs here; nothing of them is
-- written into a save.
Bends.MAP_NAMES = { { id = "BENDS_SOUTH", name = "SOUTH BENDS", at = { 19500, 18300, 245 } },
    { id = "BENDS_NORTH", name = "NORTH BENDS", at = { 29600, 20600, 245 } } }
local MAP_MARKER = "/Game/GUI/WorldMap/worldMapMarker.worldMapMarker_C"
local AREA_KIND = 7
local function mapNames(player)
    S.mapNames = S.mapNames or {}
    local class = nil
    for _, n in ipairs(Bends.MAP_NAMES) do
        local a = nil
        if S.areas[n.id] and not S.mapNames[n.id] then
            class = class or asset(MAP_MARKER)
            if not class then return end
            a = player:GetWorld():SpawnActor(class, { X = n.at[1], Y = n.at[2], Z = n.at[3] }, { Pitch = 0, Yaw = 0, Roll = 0 })
        end
        if a and valid(a) then
            pcall(function() if valid(a.RamaSave) then a.RamaSave:K2_DestroyComponent(a) end end)
            Repl.import(a, { MarkerName = '"' .. n.name .. '"', MarkerTooltip = '""', markerCategory = "0", taskRelated = "False",
                relatedAreaString = '"' .. n.id .. '"', dealer = "False" })
            S.mapNames[n.id] = a
            -- (a marker takes itself away if it starts out as one of the kinds the game makes
            -- itself: it becomes an area's a moment later)
            Core.after(1.5, function()
                pcall(function() if Core.alive(a) then a.markerCategory = AREA_KIND end end)
            end)
        end
    end
end

---------------------------------------------------------------- the checkpoint on the way in

-- The road in from sector B passes the map's old east checkpoint. Its two officers stand there,
-- but the map has no checkpoint for them to guard (the road was shut), so they stop nobody.
-- While the Bends are in the world one of the game's own checkpoints stands across the road
-- between them, open as sector C's are, and ONE officer is told it is his, as every checkpoint
-- of the game has one guard: who walks through is stopped and searched once. The other officer
-- is out of sight and does nothing while the checkpoint stands. Nothing of it is in a save.
-- (`id`: a number none of the game's checkpoints or road blocks has, nor the Kowloon addon's.)
Bends.CHECKPOINT = { id = 43, x = 9950, y = 13900, z = 267, yaw = 90, reach = 900 }
local WALL_CLASS = "/Game/WorldControlers/wallCheckpoint.wallCheckpoint_C"
local OFFICER_CLASS = "/Game/Skeletal/NPC/Policeman/PM_CheckpointGuard.PM_CheckpointGuard_C"
local function checkpointOff()
    local c = S.checkpoint
    S.checkpoint = nil
    if c and Core.alive(c.wall) then pcall(function() c.wall:K2_DestroyActor() end) end
end
local function checkpoint(player)
    local C = Bends.CHECKPOINT
    if type(C) ~= "table" then return checkpointOff() end
    local c = S.checkpoint
    if c and not Core.alive(c.wall) then c, S.checkpoint = nil, nil end
    local now = os.clock()
    if not c then
        local class = asset(WALL_CLASS)
        if not class then return end
        local w = player:GetWorld():SpawnActor(class, { X = C.x, Y = C.y, Z = C.z }, { Pitch = 0, Yaw = C.yaw, Roll = 0 })
        if not valid(w) then return end
        w.checkPointID = C.id
        w.SectorC = true
        for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
            pcall(function() local comp = w[k] if valid(comp) then comp:K2_DestroyComponent(w) end end)
        end
        c = { wall = w, openAt = now + 4, linkAt = 0 }
        S.checkpoint = c
        log("Bends: the checkpoint on the way in stands")
    end
    -- (a checkpoint opens itself a moment after it appears; one that has not is opened)
    if c.openAt and now >= c.openAt then
        c.openAt = nil
        pcall(function() if c.wall.checkPointActive ~= true then c.wall:openCheckpoint() end end)
    end
    -- the officers who stand there are its own (looked for again now and then: a loaded save makes them anew)
    if now >= c.linkAt then
        c.linkAt = now + 10
        local n = 0
        local there = {}
        for _, a in ipairs(Core.actors(OFFICER_CLASS) or {}) do
            pcall(function()
                local l = a:K2_GetActorLocation()
                if math.abs(l.X - C.x) > C.reach or math.abs(l.Y - C.y) > C.reach then return end
                there[#there + 1] = { a = a, d = (l.X - C.x) ^ 2 + (l.Y - C.y) ^ 2, x = l.X }
            end)
        end
        -- (the same one in every game and after every load: the nearer, then the one further west)
        table.sort(there, function(p, q) if p.d ~= q.d then return p.d < q.d end return p.x < q.x end)
        for i, t in ipairs(there) do
            pcall(function()
                local a = t.a
                if i == 1 then
                    n = 1
                    if a.checkpointID ~= C.id then a.checkpointID = C.id end
                    local ref = a.checkpointRef
                    if not valid(ref) or ref:GetAddress() ~= c.wall:GetAddress() then a.checkpointRef = c.wall end
                else
                    a:SetActorHiddenInGame(true)
                    a:SetActorEnableCollision(false)
                    a:SetActorTickEnabled(false)
                    local ctl = a:GetController()
                    if valid(ctl) and valid(ctl.BrainComponent) and ctl.BrainComponent:IsRunning() then ctl.BrainComponent:StopLogic("coop") end
                    pcall(function() a.AIPerception:SetActive(false, false) end)
                end
            end)
        end
        if c.officers ~= n then
            c.officers = n
            log("Bends: checkpoint on the way in: %d officer%s", n, n == 1 and "" or "s")
        end
    end
end

local function tick()
    local player = Core.player()
    if not player then
        S.active, S.areas, S.given, S.restored, S.world, S.people = false, {}, {}, {}, nil, {}
        S.cellar, S.mapNames = nil, nil
        S.checkpoint = nil
        return
    end
    local address = player:GetAddress()
    -- (a save is being loaded in the running game: nothing is put in for the old player)
    if S.stale and S.stale.address == address and os.clock() - S.stale.at < 90 then return end
    S.stale = nil
    if S.world ~= address then
        S.world, S.active, S.areas, S.given, S.restored, S.lookAt, S.since, S.people = address, false, {}, {}, {}, 0, os.clock(), {}
        S.hides, S.hideSet, S.hideDone, S.hideAt, S.hideTries, S.hideOpen = nil, nil, false, 0, 0, nil
        S.musicDone, S.musicAt, S.music = false, 0, nil
        S.cellar, S.mapNames = nil, nil
        S.checkpoint = nil
        S.nextClient = nil
        for k in pairs(ADDS) do ADDS[k] = nil end
    end
    local now = os.clock()
    if not S.active then
        -- (looking through the world's objects is slow: often at first, while the sector comes up, then seldom)
        if now >= S.lookAt then
            S.lookAt = now + ((now - (S.since or now)) < 120 and 4 or 20)
            local found = findAreas()
            local all = true
            for _, z in ipairs(Bends.ZONES) do if ofBends(z) and not found[z.id] then all = false end end
            if all then
                for _, z in ipairs(Bends.ZONES) do
                    if ofBends(z) then S.areas[z.id] = found[z.id] end
                end
                S.active = true
                S.hideDone, S.hideTries = false, 0
                log("Bends: both sale areas are in the world")
            end
        end
    else
        local gone = false
        for _, z in ipairs(Bends.ZONES) do
            if ofBends(z) and not valid(S.areas[z.id]) then gone = true end
        end
        if gone then
            for _, z in ipairs(Bends.ZONES) do
                if ofBends(z) then S.areas[z.id], S.restored[z.id] = nil, nil end
            end
            S.active = false
            checkpointOff()
            log("Bends: the sale areas are gone")
        end
    end
    -- (an area of another part of the mod whose actor has left the world)
    for id, a in pairs(S.areas) do
        if not valid(a) then S.areas[id], S.given[id], S.restored[id] = nil, nil, nil end
    end
    -- (a hideout another part has handed in does not wait for a sale area to come into the
    -- world: who loads a save in it has it rented from the start)
    if S.hides and not S.hideDone and next(S.areas) == nil then
        local okh, eh = pcall(hideout)
        if not okh then log("Bends: hideout: %s", tostring(eh)) end
    end
    if next(S.areas) == nil then return end
    local sam = manager()
    if not valid(sam) or S.cut then return end
    local okr, rows = Core.timed("  bends rows", ensureRows)
    if not okr then error(rows, 0) end
    if not rows then return end
    local oke, entries = Core.timed("  bends entries", ensureEntries, sam)
    if not oke then error(entries, 0) end
    if not entries then return end
    -- an area that has just come into the world is given what the save's record holds of it
    local fresh = nil
    for _, z in ipairs(here()) do
        if not S.restored[z.id] then
            fresh = fresh or {}
            fresh[z.id], S.restored[z.id] = true, true
        end
    end
    if fresh then restore(sam, sales(), fresh) end
    local oku, eu = Core.timed("  bends unlock", unlock, sam)
    if not oku then error(eu, 0) end
    local okn, en = Core.timed("  bends clients", clients, sam)
    if not okn then log("Bends: clients: %s", tostring(en)) end
    if now >= (S.awardAt or 0) then
        S.awardAt = now + 30
        Core.timed("  bends award", award, sam)
    end
    local ok, e = true, nil
    if S.active then
        local okp, ep = Core.timed("  bends checkpoint", checkpoint, player)
        if not okp then log("Bends: checkpoint: %s", tostring(ep)) end
        Core.timed("  bends people", people, player)
        local okc, ec = Core.timed("  bends cellar", cellar)
        if not okc then log("Bends: cellar: %s", tostring(ec)) end
        ok, e = Core.timed("  bends music", music, player)
        if not ok then log("Bends: music: %s", tostring(e)) end
    end
    ok, e = Core.timed("  bends hideout", hideout)
    if not ok then log("Bends: hideout: %s", tostring(e)) end
    ok, e = Core.timed("  bends hideouts by area", gateHideouts, sam)
    if not ok then log("Bends: hideouts by area: %s", tostring(e)) end
    ok, e = Core.timed("  bends map names", mapNames, player)
    if not ok then log("Bends: the map's names: %s", tostring(e)) end
end

Core.every(2, function()
    if not live() then return end
    local ok, e = pcall(tick)
    if not ok then log("Bends: %s", tostring(e)) end
end)

-- A save loaded from inside the game keeps the level and replaces the player: the people,
-- music, map names and checkpoint put in for the old player are still standing and would be
-- put in a second time for the new one. They are taken away now, while the old player is here.
local function gone(a) pcall(function() if Core.alive(a) then a:K2_DestroyActor() end end) end
World.listen("loading", function()
    if not live() or World.gone then return end
    local player = Core.player()
    if not player or player:GetAddress() ~= S.world then return end
    local Avatar = require("coop.avatar")
    local n = 0
    for _, p in pairs(S.people or {}) do
        pcall(Avatar.destroyStandIn, p)
        n = n + 1
    end
    S.people = {}
    for _, m in ipairs(S.music or {}) do
        for _, sp in ipairs(m.speakers or {}) do gone(sp) end
        gone(m.actor)
    end
    S.music, S.musicDone, S.musicAt = nil, false, 0
    for _, a in pairs(S.mapNames or {}) do gone(a) end
    S.mapNames = nil
    checkpointOff()
    -- (what it was handed of the world, the Kowloon addon's areas and rooms among it, goes too)
    S.active, S.areas, S.given, S.restored = false, {}, {}, {}
    S.hides, S.hideSet, S.hideDone = nil, nil, false
    S.stale = { address = S.world, at = os.clock() }
    log("Bends: a save is loaded in the running game: %d people and what was put in taken away", n)
end)

-- The game goes through its table at the end of every load and adds the areas it does not
-- find in the save's lists: the two are in again then, as new ones.
Core.Hooks.add(SAM .. ":VerifyNewAreas", function(ctx)
    if not live() then return end
    pcall(function()
        local sam = ctx:get()
        if not valid(sam) then return end
        local at = places(sam)
        local any = false
        for _, z in ipairs(Bends.ZONES) do
            if at[z.id] then any = true end
        end
        if any then afterGameAdded(sam) end
        S.restored = {}
    end)
end)

-- The rows are in the table before a load ends, so that the game's own pass finds them.
pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_LoadFromFile", function()
    if not live() then return end
    S.restored = {}
end)

---------------------------------------------------------------- the maps

-- The game's two map pictures do not reach the Bends: the map on M (worldMapWidget) and
-- Shady's map (saleAreaManagementWidget). While the Bends are in the world each shows the
-- mod's picture instead: the game's own with the Bends painted on (assets/bends, made by
-- mapext/maps/paint.py from the sector's streets and blocks).
local PICTURES = Core.MOD_DIR .. "/assets/bends/"
local pictures = {}
local function picture(name)
    local have = pictures[name]
    if have and valid(have) then return have end
    local ok, made = pcall(function()
        local KRL = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        return KRL:ImportFileAsTexture2D(World.player() or KRL, PICTURES .. name .. ".png")
    end)
    if ok and valid(made) then
        pictures[name] = made
        return made
    end
    if not S.told["picture " .. name] then
        S.told["picture " .. name] = true
        log("Bends: the map picture %s could not be loaded: %s", name, tostring(made))
    end
    return nil
end

-- Which picture a map shows: the Bends' while the Bends are in the world; another part of
-- the mod that brings an area may name its own (Bends.mapPicture(base, the Bends are in) ->
-- a name under assets/bends, or nil).
local function pictureFor(base)
    local name = S.active and base or nil
    if Bends.mapPicture then
        local ok, other = pcall(Bends.mapPicture, base, S.active)
        if ok and other then name = other end
    end
    return name
end

local function mapHook(path, image, base)
    Core.Hooks.add(path .. ":Construct", function(ctx)
        if not live() then return end
        local name = pictureFor(base)
        if not name then return end
        pcall(function()
            local w = ctx:get()
            local t = picture(name)
            if valid(w) and t and valid(w[image]) then w[image]:SetBrushFromTexture(t, false) end
        end)
    end)
end
mapHook("/Game/GUI/WorldMap/worldMapWidget.worldMapWidget_C", "worldMapImage", "worldmap")
Bends.picture = picture

---------------------------------------------------------------- Shady's map: the two areas

-- On the game's area screen every area has an outline picture and a marker (its name, the
-- respect bar, the unlock button), each placed by hand in the widget, and the widget's two
-- functions that colour an outline and swap its picture know the numbers 1 to 20 only. The
-- Bends' two get theirs each time the screen is made: an outline (assets/bends/zone_*, cut
-- to its own box by mapext/maps/zonecrop.py) and one of the game's own markers, numbered 21
-- and 22, and what the two functions do is done here for those numbers.
local SHADY = "/Game/GUI/shadyComm/saleAreaManagementWidget.saleAreaManagementWidget_C"
local MARKER = "/Game/GUI/shadyComm/saleAreaManageMarker.saleAreaManageMarker_C"
local NO_HIT = 3
-- `at`: the outline picture's top left corner on the map picture, `pin`: the marker's middle
Bends.SHADY = {
    { id = "BENDS_SOUTH", index = 21, picture = "zone_south", at = { 1383, 183 }, pin = { 1497, 276 } },
    { id = "BENDS_NORTH", index = 22, picture = "zone_north", at = { 1397, 71 }, pin = { 1512, 138 } },
}
local screens = {}          -- per screen (the computer and every mirror of it have their own): its outlines
local markersOf = {}        -- per screen: its two markers
refreshShady = function()
    for key, ms in pairs(markersOf) do
        local alive = false
        for _, m in ipairs(ms) do
            if valid(m) then
                alive = true
                pcall(function()
                    m:reInitiate()
                    -- (an area taken back from "available": the game's marker has no way back
                    -- from there, its button and name stay as they were)
                    if m.areaAvailable ~= true then
                        m.btnUnlockArea:SetVisibility(1)
                        m.lockIcon:SetVisibility(0)
                        m.txtAreaNam:SetVisibility(2)
                        m.respectProgress:SetVisibility(2)
                        m.progressBarBorder:SetVisibility(2)
                        m.parentWidget:markerHoverAction(m.areaImageID, m.inactiveImage)
                    end
                end)
            end
        end
        if not alive then markersOf[key] = nil end
    end
end

local function outline(w, index)
    local set = valid(w) and screens[tostring(w:GetAddress())]
    local img = set and set[index]
    if img and valid(img) then return img end
    return nil
end

-- What the mod adds to the map's canvas hangs from the canvas's middle (512 rows down): a
-- child hung from its top edge makes the canvas as high as that child reaches, and one below
-- the picture's last row would make the whole map smaller in its box.
local MIDDLE = { Minimum = { X = 0, Y = 0.5 }, Maximum = { X = 0, Y = 0.5 } }

-- The screen's "Change spray symbol" button lies on the sheet that scrolls with the map, over
-- the map's top. It is moved on that sheet (the game's slot: its right edge 500 left of the
-- sheet's right edge, 100 down) to the left of the "AVERAGE DELIVERY TIME" line at the screen's
-- top right, on that line's level, where it lies while the sheet is not scrolled.
local function sprayButton(w)
    local button = w.btnChangeSpray
    local slot = valid(button) and button.Slot
    if not valid(slot) then return end
    slot:SetPosition({ X = -440, Y = -102 })
end

local function dressShady(w)
    -- (the canvas the map picture, the outlines and the markers lie in; it is no variable of the screen)
    local holder = valid(w.mainMap) and w.mainMap:GetParent()
    if not valid(holder) then error("the screen has no map holder") end
    local key = tostring(w:GetAddress())
    -- (the areas that are in the world and have no outline on this screen yet)
    local set = screens[key] or {}
    local zones = {}
    for _, z in ipairs(Bends.SHADY) do
        local img = set[z.index]
        if S.areas[z.id] and not (img and valid(img) and valid(img:GetParent()) and img:GetParent():GetAddress() == holder:GetAddress()) then
            zones[#zones + 1] = z
        end
    end
    if #zones == 0 then return end
    for k, old in pairs(screens) do          -- (screens of worlds gone by)
        local alive = false
        for _, img in pairs(old) do if valid(img) then alive = true end end
        if not alive then screens[k] = nil end
    end
    local markerClass = StaticFindObject(MARKER)
    if not valid(markerClass) then error("the marker's class is not loaded") end
    local size = { X = 25, Y = 25 }          -- (the game's own markers' slots)
    local imageClass = StaticFindObject("/Script/UMG.Image")
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local player = World.player()
    for _, z in ipairs(zones) do
        local normal, selected = picture(z.picture), picture(z.picture .. "_sel")
        if not (normal and selected) then error("no outline picture for " .. z.id) end
        local img = StaticConstructObject(imageClass, w.WidgetTree)
        img:SetBrushFromTexture(normal, true)
        img:SetVisibility(NO_HIT)
        img:SetRenderOpacity(0.4)
        local slot = holder:AddChildToCanvas(img)
        slot:SetAnchors(MIDDLE)
        slot:SetAutoSize(true)
        slot:SetPosition({ X = z.at[1], Y = z.at[2] - 512 })
        set[z.index] = img
    end
    screens[key] = set
    markersOf[key] = markersOf[key] or {}
    for _, z in ipairs(zones) do
        local m = lib:Create(player, markerClass, nil)
        markersOf[key][#markersOf[key] + 1] = m
        m.areaStringID = z.id
        m.areaImageID = z.index
        m.inactiveImage = picture(z.picture)
        m.activeImage = picture(z.picture .. "_sel")
        local slot = holder:AddChildToCanvas(m)
        slot:SetAnchors(MIDDLE)
        slot:SetSize(size)
        slot:SetPosition({ X = z.pin[1] - size.X / 2, Y = z.pin[2] - size.Y / 2 - 512 })
        -- (the marker finds its screen through the computer the player sits at)
        if not valid(m.parentWidget) then
            m.parentWidget = w
            m:reInitiate()
        end
    end
end

Core.Hooks.add(SHADY .. ":Construct", function(ctx)
    if not live() then return end
    local w = ctx:get()
    if not valid(w) then return end
    local moved, how = pcall(sprayButton, w)
    if not moved and not S.told.sprayButton then
        S.told.sprayButton = true
        log("Bends: Shady's map: the spray symbol button stays where it was: %s", tostring(how))
    end
    if next(S.areas) == nil then
        -- (a part of the mod whose area has left the world puts the screen back as it was)
        if Bends.shadyExtra then pcall(Bends.shadyExtra, w) end
        return
    end
    pcall(function()
        local name = pictureFor("shady")
        local t = name and picture(name)
        if t and valid(w.mainMap) then w.mainMap:SetBrushFromTexture(t, false) end
    end)
    -- (an area the story holds back is not shown as open by the markers made now)
    pcall(function() local sam = manager() if valid(sam) and not S.cut then unlock(sam) end end)
    -- (another part of the mod may lay something of its own under the outlines first)
    if Bends.shadyExtra then
        local fine, why = pcall(Bends.shadyExtra, w)
        if not fine and not S.told.shadyExtra then
            S.told.shadyExtra = true
            log("Bends: Shady's map: %s", tostring(why))
        end
    end
    local ok, e = pcall(dressShady, w)
    S.shadyFailed = not ok
    if not ok and not S.told.shady then
        S.told.shady = true
        log("Bends: the areas could not be put on Shady's map: %s", tostring(e))
    end
end)

Core.Hooks.add(SHADY .. ":markerSetAreaVisuals", function(ctx, opacity, color, index)
    if not live() then return end
    local i = index:get()
    if i <= 20 then return end
    local img = outline(ctx:get(), i)
    if not img then return end
    local c = color:get().SpecifiedColor
    img:SetBrushTintColor({ SpecifiedColor = { R = c.R, G = c.G, B = c.B, A = c.A }, ColorUseRule = 0 })
    img:SetRenderOpacity(opacity:get())
end)

Core.Hooks.add(SHADY .. ":markerHoverAction", function(ctx, index, image)
    if not live() then return end
    local i = index:get()
    if i <= 20 then return end
    local img = outline(ctx:get(), i)
    local t = image:get()
    if img and valid(t) then img:SetBrushFromTexture(t, false) end
end)

-- An area of another part of the mod (coop/kowloon.lua): `z` as an entry of Bends.ZONES, with
-- a `group` of its own; `extra.mapName` as an entry of Bends.MAP_NAMES, `extra.shady` as one
-- of Bends.SHADY (its number: 23 or more). It is looked after like the two of the Bends while
-- its DrugSaleArea is in the world, which that part says with Bends.present.
function Bends.addZone(z, extra)
    local function put(l, e)
        for i, o in ipairs(l) do
            if o.id == e.id then l[i] = e return end
        end
        l[#l + 1] = e
    end
    put(Bends.ZONES, z)
    BY_ID[z.id] = z
    if extra and extra.mapName then put(Bends.MAP_NAMES, extra.mapName) end
    if extra and extra.shady then put(Bends.SHADY, extra.shady) end
end

-- The DrugSaleArea of such an area is in the world (or, with nil, has left it).
function Bends.present(id, area)
    if not BY_ID[id] then return end
    local address = nil
    if area and valid(area) then address = area:GetAddress() end
    if S.given[id] == address then return end
    S.given[id], S.areas[id], S.restored[id] = address, address and area or nil, nil
end

Bends.state = function() return S end
Bends.capture = capture

return Bends
