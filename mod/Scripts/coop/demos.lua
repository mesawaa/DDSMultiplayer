-- DEMOS: a dark-net market inside Shady Comm.
--
--   * Shady Comm's contact list gets a group DARKNET with one row, DEMOS, from the level in
--     config.lua (DemosLevel). Picking it shows the market's site where the messages are.
--   * Four vendors sell there, each with their own goods, prices, honesty and speed, one to
--     three listings each a day, rolled from the world's own number and the date, so every
--     game in a world sees the same ones and a reload cannot roll them again. A listing has a
--     stock; what is bought is gone for the day.
--   * Listings go into a cart. Placing the order makes one order per vendor: one package, one
--     dead drop and one shipping fee ($10 in PTC) each. Payment is in PTC from the wallet
--     (mainComputer.playerCryptoCount), nothing else, and the market never reaches into the
--     wallet: placing an order gives it an address of its own and its sum, it waits on the
--     orders page, and the wallet's Send PTC (coop/wallet.lua) pays the one whose address is
--     chosen there. What is sent above the sum comes back; a payment below it comes back
--     whole. An order not paid within six game hours is gone. One that is paid after the
--     day's listings have changed is taken as it was placed, at its price; one whose
--     listing sold out meanwhile, on the same day, is not taken and paid back. A package takes 18 to 30 game hours,
--     more the bigger it is, and is then put into a free dead drop the way the game puts
--     Eddie's packages there: the stacks, the game's own "Dead drop package" task and its map
--     marker. A cut listing delivers stacks whose real mix holds the filler.
--   * In co-op the host's game keeps the orders and makes the deliveries; a guest's order
--     takes the PTC in the guest's game (the wallet is everybody's while the computers are
--     exchanged, Sync.Money; otherwise each player pays from their own) and goes to the
--     host. The host works out the price itself from its own listings and takes the order
--     or turns it down; an order that is turned down, or that the host never answers, is
--     paid back in the guest's game. The orders are kept with the host's save
--     (coop/guests.lua, Guests.worldData).
--   * What the listings are rolled from and priced with (the drugs open to the player,
--     Eddie's prices, the price of a PTC) is the host's for everybody in its world, so all
--     games show the same market whether or not the computers are exchanged.

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Repl = require("coop.repl")
local Hud = require("coop.hud")
local Guests = require("coop.guests")

local log, vlog, valid = Core.log, Core.vlog, Core.valid

local GEN = (rawget(_G, "DDSMP_DEMOS_GEN") or 0) + 1
_G.DDSMP_DEMOS_GEN = GEN
local function live() return rawget(_G, "DDSMP_DEMOS_GEN") == GEN end

local Demos = { stats = { bought = 0, delivered = 0, refused = 0 } }

local INTERFACE = "/Game/GUI/shadyCommInterface.shadyCommInterface_C"
local CONTACT = "/Game/GUI/shadyCommContactWidget.shadyCommContactWidget_C"
local GROUP = "/Game/GUI/shadyCommContactGroupTitle.shadyCommContactGroupTitle_C"
local TAB = "/Game/GUI/EquipmentShopping/EquipmentShopCatFilter.EquipmentShopCatFilter_C"
local MARKER = "/Game/GUI/WorldMap/worldMapMarker.worldMapMarker_C"
local TASKS = "/Game/StringTables/strTable_questTasks.strTable_questTasks"
local FIGURE = "/Game/GUI/shadyComm/playerAvatar.playerAvatar"
local ICON = "/Game/StaticMeshes/DrugPackages/Icons/%s_Icon.%s_Icon"
local FONT = "/Game/GUI/Fonts/shadyComm/%s.%s"
local K_CONTENTS, K_PROPS = "MixContents_4_087C32B1445FBB5223EDA2A1A88D5B16", "MixProportions_7_B6CEC0E14F7E77A2F3CFCEB78B49F4C0"
local K_FORM, K_HUM, K_NAME = "SubstanceForm_10_C925520C4AB9EFE7114FA789E8C6ED6A", "Humidity_13_89BE6EF14389F8190C5A7FA273040A2B", "SubstanceName_16_B4DFC395423C963522E86AA3E95B2CFB"
local COLLAPSED, VISIBLE, NO_HIT, SELF_NO_HIT = 1, 0, 3, 4

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() LoadAsset((path:gsub("%.[^%.]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function enabled() return Core.config.Demos ~= false and Core.expansion("Bends") end
local function unlockLevel() return math.max(1, math.floor(tonumber(Core.config.DemosLevel) or 20)) end

---------------------------------------------------------------- goods and vendors

-- The game's weed strains (weedStrain_*_C: their strainName is what a grown stack is called).
local STRAINS = { "AK-420", "Bong Breaker", "Brainfuck", "Dubai Sativa", "Firecracker", "Ghetto Kush", "Skyscrapper", "Stoner Haze" }

-- A product: the item delivered, its form (the drugForm value the game keeps with a stack),
-- the name the stack carries, the category on the site, the package picture, the price it
-- is measured against (`eddie`: the drug's place in Eddie's offer; `buy`: the drug table's
-- BuyPrice for a drug Eddie does not sell) and the filler a cut is made with.
local PRODUCTS = {
    amph = { item = "DRUG-AMPHETAMINE", form = 0, sub = "Amphetamine", cat = "Stimulants", icon = "Powder", bricks = 1, eddie = "DRUG-AMPHETAMINE",
        filler = "ITEM-BAKING-SODA", titles = { "Amphetamine | 70% paste", "Speed | lab grade", "Amphetamine | pink paste" } },
    meth = { item = "DRUG-METH", form = 1, sub = "Meth", cat = "Stimulants", icon = "Crystal", bricks = 1, eddie = "DRUG-METH",
        filler = "ITEM-BAKING-SODA", titles = { "Ice | crystal meth", "Crystal | glass shards", "Meth | straight from the cook" } },
    xtc = { item = "DRUG-ECSTASY", form = 2, sub = "Ecstasy", cat = "Ecstasy", icon = "Pills", eddie = "DRUG-ECSTASY",
        titles = { "MDMA pills | 180 mg", "Ecstasy | press of the week", "XTC | blue dolphins" } },
    coke = { item = "DRUG-COCAINE", form = 0, sub = "Cocaine", cat = "Stimulants", icon = "Powder", bricks = 1, eddie = "DRUG-COCAINE",
        filler = "ITEM-BAKING-SODA", titles = { "Cocaine | Bolivian flake", "Cocaine | fish scale", "Coke | uncut brick" } },
    hero = { item = "DRUG-HEROIN", form = 0, sub = "Heroin", cat = "Opioids", icon = "Powder", bricks = 0.3, eddie = "DRUG-HEROIN",
        filler = "ITEM-BAKING-SODA", titles = { "Heroin | no. 4", "Heroin | brown", "H | white lotus" } },
    lsd = { item = "DRUG-LSD", form = 0, sub = "LSD", cat = "Psychedelics", icon = "LSD", buy = 4,
        titles = { "LSD blotters | Hofmann print", "LSD | needlepoint", "Acid | 200 ug tabs" } },
    mush = { item = "DRUG-MUSHROOMS", form = 9, sub = "Mushrooms", cat = "Psychedelics", icon = "Shrooms", buy = 4,
        titles = { "Golden Teacher mushrooms", "Psilocybe cubensis | dried", "Magic mushrooms | B+" } },
    dmt = { item = "DRUG-DMT", form = 3, sub = "DMT", cat = "Psychedelics", icon = "Crystal", buy = 5,
        titles = { "DMT | crystal extract", "DMT | freebase", "Spirit molecule | yellow" } },
}
local STRAIN_TITLES = { "%s | indoor buds", "%s | top shelf", "%s | cured buds", "%s | sticky nugs" }
for i, name in ipairs(STRAINS) do
    PRODUCTS["w" .. i] = { item = "DRUG-MARIHUANA", form = 3, sub = name, cat = "Cannabis", icon = "Weed", eddie = "DRUG-MARIHUANA",
        filler = "ITEM-SUGAR", strain = i }
end
local WEED = {}
for i = 1, #STRAINS do WEED[#WEED + 1] = "w" .. i end

-- kinds: what a vendor deals in, and how much they lean to each ("weed": one of the
-- strains); price: times the product's own price (priceOf: for one kind); cut: chance per
-- listing, and its smallest and largest share; slow: how much slower than the standard
-- delivery time they are, at most (within 18 to 30 game hours all the same); band: the rating
-- the site gives them, which moves a little from day to day inside it; orders: what the
-- site counts for them; fent: the chance that a day's heroin is laced with fentanyl, and its
-- share; says: what they put under their name (one a day).
--   demosthenes sells anything, and picks last: mostly what nobody else has that day.
--   fractalgarden: psychedelics, and ecstasy as a convenience (never cut, never below Eddie).
--   kushkingdom: weed, now and then something else.
--   whitelotus: heroin above all, cocaine and meth.
-- Amphetamine, the drug of the first levels, is on the market every day: when no specialist
-- has it, demosthenes does.
Demos.VENDORS = {
    { key = "demosthenes", kinds = { weed = 1, amph = 1, meth = 1, xtc = 1, coke = 1, hero = 1, lsd = 1, mush = 1, dmt = 1 },
        price = { 0.7, 1.3 }, cut = { 1 / 12, 0.08, 0.20 }, slow = { 1.0, 1.12 }, band = { 4.4, 4.6 }, orders = 1284,
        says = { "If anyone has it, I have it.", "Ask for anything. Receive it quietly.", "When the others run dry, I don't.",
            "Speech is silver. Silence ships." } },
    { key = "fractalgarden", kinds = { lsd = 1, mush = 1, dmt = 1, xtc = 0.8 }, price = { 0.9, 1.4 }, priceOf = { xtc = { 1.0, 1.25 } },
        slow = { 0.95, 1.05 }, band = { 4.7, 4.9 }, orders = 612,
        says = { "Grown with love. Never cut. Ever.", "Open your mind, not your wallet.", "Clean trips only.", "Garden fresh, lab honest." } },
    { key = "kushkingdom", kinds = { weed = 1, amph = 0.08, xtc = 0.08 }, price = { 0.6, 0.9 },
        cut = { 0.4, 0.04, 0.10 }, slow = { 0.97, 1.08 }, band = { 3.7, 4.1 }, orders = 2940,
        says = { "Long live the kush.", "Top shelf at bottom prices.", "Fresh crop every week.", "Your plug's plug." } },
    { key = "whitelotus", kinds = { hero = 1, coke = 0.45, meth = 0.35 }, price = { 1.1, 1.4 },
        cut = { 0.03, 0.05, 0.10 }, slow = { 1.05, 1.2 }, band = { 4.1, 4.5 }, orders = 377, fent = { 1 / 40, 0.05, 0.15 },
        says = { "Pure as the name.", "For the serious buyer.", "White, clean, discreet.", "Purity you can trust." } },
}
-- (every product a vendor can have, for their feedback history)
for _, v in ipairs(Demos.VENDORS) do
    v.sells = {}
    for _, kind in ipairs({ "weed", "amph", "meth", "xtc", "coke", "hero", "lsd", "mush", "dmt" }) do
        if v.kinds[kind] then
            if kind == "weed" then for _, w in ipairs(WEED) do v.sells[#v.sells + 1] = w end else v.sells[#v.sells + 1] = kind end
        end
    end
end
local VENDORS = Demos.VENDORS
for i, v in ipairs(VENDORS) do v.index, v.rating = i, (v.band[1] + v.band[2]) / 2 end
local CATEGORIES = { "Cannabis", "Stimulants", "Psychedelics", "Ecstasy", "Opioids" }

-- What buyers write. Short, like the feedback on a real market: mostly good, now and then
-- bad. `bad` goes with one or two stars, `fent` with a laced batch.
local REVIEWS = {
    high = { "fast drop, clean", "exactly as listed", "weighed it twice, spot on", "best on here", "smooth deal, will buy again",
        "drop was where they said", "quality never drops", "my clients keep asking for more", "solid as always", "five stars, no notes",
        "A+++", "legit. will reorder", "top vendor", "bang on weight", "came in heavy, much love", "fire", "fast and discreet",
        "spot was perfect, no heat", "in and out", "10/10 would cop again", "my go-to now", "trusted, 20+ orders", "never let me down",
        "potent af", "clean product, clean drop", "real deal", "best price for this quality", "packed tight, no smell",
        "repeat customer, never disappoints", "my clients went crazy for it", "threw in a sample, respect", "quick prep this time",
        "zero issues", "stealth on point" },
    mid = { "good stuff, drop took a while", "decent, not the best batch", "ok product, fair price", "arrived fine, a little slow",
        "solid, nothing special", "would buy again at this price", "a bit light but fine", "good, not great", "solid but slow",
        "decent for the price", "took forever but worth it", "a gram short, no big deal", "ok batch, had better", "drop spot was sketchy",
        "does the job", "4/5, would be 5 if faster", "fine. nothing to write home about", "prep time is a joke but the product is good",
        "bit dry", "came heavy but took ages" },
    low = { "a bit weak this time", "felt stepped on", "lighter than it should be", "not what it used to be",
        "my clients noticed. meh", "cut, but still sells", "meh", "mid at best", "short again", "clients complained",
        "not worth the wait", "underweight. again", "used to be good", "drop was in plain sight. careful", "average at best",
        "took two days for average product" },
    bad = { "this is baking soda", "bunk. avoid", "half of it was filler", "way light. scam", "garbage, dumped it",
        "worst batch yet", "cops were sitting on the drop spot", "never again", "clients threw it back at me", "1 star. don't" },
    fent = { "dude this shit killed one of my customers not cool", "LACED. stay away", "someone OD'd on this, there's fent in it",
        "lost two clients to this batch", "test your shit, this is fent", "who cuts H with fent?? 1 star", "my guy nearly died",
        "fent in the H. done with this vendor" },
}

---------------------------------------------------------------- numbers that every game rolls alike

local function hash(text)
    local h = 2166136261
    for i = 1, #text do h = ((h ~ text:byte(i)) * 16777619) & 0xffffffff end
    return h
end

local seed = nil          -- the world's number (host: Guests.world.id; guest: from the host)

local function worldSeed()
    if World.role == "guest" and World.active then return seed or "?" end
    local ok, id = pcall(function() Guests.worldData("demos") return Guests.world.id end)
    return ok and tostring(id) or "solo"
end

local function rnd(...)
    local parts = { worldSeed() }
    for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
    return (hash(table.concat(parts, "|")) % 1000003) / 1000003
end

local function lerp(range, r) return range[1] + (range[2] - range[1]) * r end
local function round(x, n) local m = 10 ^ (n or 0) return math.floor(x * m + 0.5) / m end

local function clock() return Core.find("BP_WorldTimeAndConditions_C") end

-- The day of the world's calendar (the market changes with it).
local function today()
    local d = 0
    pcall(function()
        local c = clock()
        d = tonumber(c:GetCurrentIntDay()) or 0
        pcall(function() d = d + (tonumber(c:GetCurrentIntMonth()) or 0) * 32 end)
        pcall(function() d = d + (tonumber(c:GetCurrentIntYear()) or 0) * 400 end)
    end)
    return d
end

local function computer() return Core.find("mainComputer_C") end

-- A guest in a shared world goes by what the host's computer says (sent with the world's
-- number, "dmkt"): { price = { [drug] = $ }, open = { [drug] = true }, rate }. Its own
-- computer says the same only while the computers are exchanged (Sync.Money); rolled from
-- its own, the listings and prices would be other ones than the host's.
local hostFacts = nil
local function asGuest() return World.role == "guest" and World.active end

-- Eddie's price and whether the drug is open to the player yet, from the computer.
local eddieCache = { at = -10 }
local function eddie()
    if hostFacts and asGuest() then return hostFacts end
    if os.clock() - eddieCache.at < 2 then return eddieCache end
    local out = { at = os.clock(), price = {}, open = {} }
    pcall(function()
        local c = computer()
        local v = Repl.export(c, { "drugsAvailableIDs", "drugsUnlocked", "drugPrices" })
        local ids = Repl.splitArray(v.drugsAvailableIDs or "()")
        local open, price = Repl.splitArray(v.drugsUnlocked or "()"), Repl.splitArray(v.drugPrices or "()")
        for i, id in ipairs(ids) do
            id = id:gsub('"', "")
            out.price[id] = tonumber(price[i])
            out.open[id] = open[i] == "True"
        end
    end)
    eddieCache = out
    return out
end

local function basePrice(p)
    if p.eddie then return eddie().price[p.eddie] or 5 end
    return p.buy or 5
end

local function productOpen(p)
    if not p.eddie or Demos.openAll then return true end
    return eddie().open[p.eddie] == true
end

local function rate()
    if hostFacts and hostFacts.rate and asGuest() then return hostFacts.rate end
    local r = 18
    pcall(function() r = tonumber(computer().cryptoCurrencyPrice) or 18 end)
    return r > 0 and r or 18
end

local function wallet()
    local w = 0
    pcall(function() w = tonumber(computer().playerCryptoCount) or 0 end)
    return w
end

local function titleOf(p, key, day)
    if p.strain then
        local t = STRAIN_TITLES[math.floor(rnd("t", day, key) * #STRAIN_TITLES) + 1]
        return string.format(t, STRAINS[p.strain])
    end
    return p.titles[math.floor(rnd("t", day, key) * #p.titles) + 1]
end

-- The listings of a day: { v (vendor index), p (product key), key, title, f (price
-- factor), cut, stars, n (reviews), stock (grams), reviews = { { s, text, buyer, age } } }.
local rolled = {}          -- day -> its listings, for the world number they were rolled with
local rolledFor = nil

-- Lists one after the other in one list.
local function joined(...)
    local out = {}
    for _, list in ipairs({ ... }) do for _, x in ipairs(list) do out[#out + 1] = x end end
    return out
end

-- What a vendor puts under their name today.
local function tagline(v, day)
    return v.says[math.floor(rnd("say", day, v.key) * #v.says) + 1]
end

local KIND_ORDER = { "weed", "amph", "meth", "xtc", "coke", "hero", "lsd", "mush", "dmt" }

local function kindOpen(kind) return productOpen(PRODUCTS[kind == "weed" and "w1" or kind]) end

-- One listing of vendor `vi` for product `pk` on `day`.
-- The pictures a listing can have, by the product's picture kind: the game's own package
-- icons ("tex:") and pictures of the game's package models made for the mod (assets/demos/pkg,
-- "png:"), each with a weight. Bricks go with some stimulants (`bricks` on the product).
local PICS = {
    Powder = { { "tex:bagPowder", 1 }, { "png:pkg/dragPackagePowderBig", 1 }, { "png:pkg/drugPackagePowderSmall", 1 } },
    Crystal = { { "tex:bagCrystal", 1 }, { "png:pkg/dragPackageCrystalBig", 1 }, { "png:pkg/drugPackageCrystalSmall", 1 } },
    Pills = { { "tex:bagPills", 1 }, { "png:pkg/dragPackagePillsBig", 1 }, { "png:pkg/drugPackagePillsSmall", 1 } },
    LSD = { { "tex:bagLSD", 1 } },
    Weed = { { "tex:bagWeed", 1 }, { "png:pkg/drugPackageWeedBig", 1 }, { "png:pkg/drugPackageWeedSmall", 1 } },
    Shrooms = { { "png:pkg/mushroomBagLarge", 1 }, { "png:pkg/mushroomBagSmall", 1 } },
}
local BRICKS = { { "tex:brickBig", 0.7 }, { "tex:brickSmall", 0.7 } }

local function pictureFor(p, day, key)
    local pool = {}
    for _, e in ipairs(PICS[p.icon] or PICS.Powder) do pool[#pool + 1] = e end
    if p.bricks then for _, e in ipairs(BRICKS) do pool[#pool + 1] = { e[1], e[2] * p.bricks } end end
    local total = 0
    for _, e in ipairs(pool) do total = total + e[2] end
    local x = rnd("pic", day, key) * total
    for _, e in ipairs(pool) do
        x = x - e[2]
        if x <= 0 then return e[1] end
    end
    return pool[#pool][1]
end

local function makeListing(day, vi, pk)
    local v, p = VENDORS[vi], PRODUCTS[pk]
    local key = v.key .. ":" .. pk
    local kind = p.strain and "weed" or pk
    local cut = 0
    if v.cut and p.filler and rnd("c", day, key) < v.cut[1] then cut = round(lerp({ v.cut[2], v.cut[3] }, rnd("cv", day, key)), 2) end
    -- (fentanyl in the heroin does not show in the listing's stars: nobody has had it yet)
    local fent = 0
    if v.fent and pk == "hero" and rnd("f", day, key) < v.fent[1] then fent = round(lerp({ v.fent[2], v.fent[3] }, rnd("fv", day, key)), 2) end
    local stars = round(math.max(3.0, math.min(5.0, 4.65 - cut * 7.5 + (rnd("s", day, key) - 0.5) * 0.7)), 1)
    local range = v.priceOf and v.priceOf[kind] or v.price
    local l = { v = vi, p = pk, key = key, title = titleOf(p, key, day), f = round(lerp(range, rnd("p", day, key)), 3), pic = pictureFor(p, day, key),
        cut = cut, fent = fent, stars = stars, n = 20 + math.floor(rnd("n", day, key) * 400),
        stock = 100 * (2 + math.floor(rnd("k", day, key) * 14)), reviews = {} }
    local band = stars >= 4.4 and "high" or (stars >= 3.7 and "mid" or "low")
    local used = {}
    for r = 1, 3 do
        local pool = REVIEWS[r == 3 and (stars >= 4 and "high" or "mid") or band]
        local pick = math.floor(rnd("rv", day, key, r) * #pool) + 1
        while used[pool[pick]] do pick = pick % #pool + 1 end
        local text = pool[pick]
        used[text] = true
        local st = r == 3 and math.min(5, math.floor(stars + 0.6)) or math.max(3, math.min(5, math.floor(stars + rnd("rs", day, key, r) - 0.2 + 0.5)))
        local buyer = string.format("%04x", math.floor(rnd("b", day, key, r) * 65535))
        local age = ({ "today", "today", "yesterday", "2 days ago", "3 days ago" })[math.min(5, r + math.floor(rnd("a", day, key, r) * 2))]
        l.reviews[r] = { s = st, text = text, buyer = buyer, age = age }
    end
    return l
end

-- Picks up to `n` different kinds from `weights` ({ kind = weight }), rolled with `tag`;
-- `fill`: all `n` of them while there are any.
local function pickKinds(weights, n, tag, day, fill)
    local left, out = {}, {}
    for _, kind in ipairs(KIND_ORDER) do if weights[kind] and weights[kind] > 0 then left[#left + 1] = kind end end
    local whole = nil
    for j = 1, n do
        if #left == 0 then break end
        local total = 0
        for _, kind in ipairs(left) do total = total + weights[kind] end
        -- (a further pick only as often as what is left weighs against the whole: a vendor
        -- who mostly deals in one thing has a second listing now and then, not every time)
        whole = whole or total
        if j > 1 and not fill and rnd("more", day, tag, j) > total / whole then break end
        local x = rnd("pick", day, tag, j) * total
        for i, kind in ipairs(left) do
            x = x - weights[kind]
            if x <= 0 or i == #left then
                out[#out + 1] = kind
                table.remove(left, i)
                break
            end
        end
    end
    return out
end

local function rollDayFresh(day)
    local chosen, covered = {}, {}
    local function product(kind, vkey)
        if kind ~= "weed" then return kind end
        return WEED[math.floor(rnd("strain", day, vkey) * #WEED) + 1]
    end
    -- every vendor has one to three listings (of what is open to the player); the
    -- specialists list first, a second and third only as often as their other goods weigh
    for vi = 2, #VENDORS do
        local v = VENDORS[vi]
        local weights = {}
        for kind, w in pairs(v.kinds) do if kindOpen(kind) then weights[kind] = w end end
        for _, kind in ipairs(pickKinds(weights, 3, v.key, day)) do
            chosen[#chosen + 1] = { vi = vi, pk = product(kind, v.key) }
            covered[kind] = true
        end
    end
    -- demosthenes: mostly what nobody else has today
    local d = VENDORS[1]
    local weights = {}
    for kind, w in pairs(d.kinds) do if kindOpen(kind) then weights[kind] = covered[kind] and w * 0.1 or w end end
    local count = 1 + math.floor(rnd("many", day, d.key) * 3)
    if weights.amph and not covered.amph then
        chosen[#chosen + 1] = { vi = 1, pk = "amph" }
        weights.amph, count = nil, count - 1
    end
    for _, kind in ipairs(pickKinds(weights, count, d.key, day, true)) do
        chosen[#chosen + 1] = { vi = 1, pk = product(kind, d.key) }
    end
    local out = {}
    for _, c in ipairs(chosen) do out[#out + 1] = makeListing(day, c.vi, c.pk) end
    -- the site lists them in the order of their categories
    local rank = {}
    for i, c in ipairs(CATEGORIES) do rank[c] = i end
    table.sort(out, function(a, b)
        local ca, cb = rank[PRODUCTS[a.p].cat] or 9, rank[PRODUCTS[b.p].cat] or 9
        if ca ~= cb then return ca < cb end
        return a.key < b.key
    end)
    return out
end

local function rollDay(day)
    -- (a drug opened to the player since changes what can be listed)
    local open = {}
    for _, pk in ipairs({ "amph", "meth", "xtc", "coke", "hero", "w1" }) do open[#open + 1] = productOpen(PRODUCTS[pk]) and "1" or "0" end
    local w = worldSeed() .. table.concat(open)
    if rolledFor ~= w then rolled, rolledFor = {}, w end
    if not rolled[day] then rolled[day] = rollDayFresh(day) end
    return rolled[day]
end

-- A vendor's latest reviews, newest first: { s, text, item, buyer, age }. Each past day has
-- its own reviews (none to two), so the history moves on a day at a time.
local AGES = { [0] = "today", [1] = "yesterday" }
local SIZES_SOLD = { 10, 20, 50, 50, 100, 100, 250, 500 }
-- The share of fentanyl in vendor `vi`'s heroin on `day` (0 when there was none).
local function lacedOn(vi, day)
    for _, l in ipairs(rollDay(day)) do
        if l.v == vi and (l.fent or 0) > 0 then return l.fent, l end
    end
    return 0
end

local function history(vi, day, count)
    local v = VENDORS[vi]
    local goods = {}
    for _, pk in ipairs(v.sells) do if productOpen(PRODUCTS[pk]) then goods[#goods + 1] = pk end end
    if #goods == 0 then goods = v.sells end
    local out = {}
    local function add(back, r) if #out < count then r.age = AGES[back] or (back .. " days ago") out[#out + 1] = r end end
    for back = 0, 40 do
        local d = day - back
        -- a laced batch one or two days before: the buyers say so
        if v.fent then
            for ago = 1, 2 do
                local fent, l = lacedOn(vi, d - ago)
                if fent > 0 then
                    for i = 1, 1 + math.floor(rnd("fr", d, v.key, ago) * 2) do
                        local pool = REVIEWS.fent
                        add(back, { s = 1, text = pool[math.floor(rnd("ft", d, v.key, ago, i) * #pool) + 1],
                            item = l.title .. " · " .. SIZES_SOLD[math.floor(rnd("fg", d, v.key, ago, i) * #SIZES_SOLD) + 1] .. " g",
                            buyer = string.format("%04x", math.floor(rnd("fb", d, v.key, ago, i) * 65535)) })
                    end
                end
            end
        end
        local n = math.floor(rnd("hn", d, v.key) * 3)
        for i = 1, n do
            local pk = goods[math.floor(rnd("hp", d, v.key, i) * #goods) + 1]
            local rating = v.rating
            local stars = math.max(3, math.min(5, math.floor(rating + (rnd("hs", d, v.key, i) - 0.5) * 1.8 + 0.5)))
            local band = stars >= 5 and "high" or (stars >= 4 and "mid") or "low"
            -- (now and then somebody is unhappy, more often with the less careful vendors)
            if rnd("hx", d, v.key, i) < math.max(0.01, (4.9 - rating) * 0.05) then stars, band = rnd("hy", d, v.key, i) < 0.5 and 1 or 2, "bad" end
            local pool = REVIEWS[band]
            local grams = SIZES_SOLD[math.floor(rnd("hg", d, v.key, i) * #SIZES_SOLD) + 1]
            add(back, { s = stars, text = pool[math.floor(rnd("ht", d, v.key, i) * #pool) + 1],
                item = titleOf(PRODUCTS[pk], v.key .. ":" .. pk, d) .. " · " .. grams .. " g",
                buyer = string.format("%04x", math.floor(rnd("hb", d, v.key, i) * 65535)) })
        end
        if #out >= count then break end
    end
    return out
end

local market = { day = nil, seed = nil, list = {}, before = {} }

local function listings()
    local day, s = today(), worldSeed()
    if market.day ~= day or market.seed ~= s or market.stale then
        market.day, market.seed, market.stale = day, s, nil
        for i, v in ipairs(VENDORS) do
            local r = lerp(v.band, rnd("vr", day, v.key))
            if v.fent then
                for ago = 1, 3 do if lacedOn(i, day - ago) > 0 then r = r - 0.4 end end
            end
            v.rating = round(math.max(3.0, r), 1)
        end
        market.list = rollDay(day)
        market.before = {}
        for _, l in ipairs(rollDay(day - 1)) do market.before[l.key] = true end
    end
    return market.list, day
end

-- PTC per gram of a listing, and dollars.
local function unitPrice(l)
    local usd = basePrice(PRODUCTS[l.p]) * l.f
    return round(usd / rate(), 3), usd
end

---------------------------------------------------------------- orders (kept by the host)

-- The host's record: { seq, sold = { day, g = { [listing key] = grams } }, orders = { ... } }.
-- An order is everything bought from one vendor at once, in one package: { n, by (player
-- id), who (name), v, lines = { { key, p, title, g (grams bought), dg (grams in the
-- package), cut, fent } }, g (grams in all), ptc (paid, shipping in it), ship, sample,
-- left (seconds), tot, st ("prep" / "wait" / "done"), dn (drop name), dk (drop key), task,
-- x, y, z }. (Orders of an older version have one line's fields on the order itself.)
local mirror = { orders = {}, sold = { g = {} } }      -- a guest's copy of the host's record

local function hosting() return World.role ~= "guest" or not World.active end

local function record()
    if not hosting() then return mirror end
    local r = Guests.worldData("demos")
    r.seq = r.seq or 0
    r.orders = r.orders or {}
    r.sold = r.sold or { day = 0, g = {} }
    return r
end

local function soldOf(key)
    local r, day = record(), today()
    if (r.sold.day or 0) ~= day then return 0 end
    return tonumber(r.sold.g[key]) or 0
end

local function myId() return tostring(Net.S.me or "me") end

-- Shipping per package, paid in PTC.
local SHIP_USD = 10
-- (Demos.freeShipping: another module may waive the fee, as the Bends' story does for the
-- first order of an invited player)
local function shipUsd()
    local free = false
    if Demos.freeShipping then pcall(function() free = Demos.freeShipping() == true end) end
    return free and 0 or SHIP_USD
end
local function shipPtc() return round(shipUsd() / rate(), 2) end

-- A package may be asked into a part of town of the buyer's choosing, for a dearer shipping.
-- The parts of town have no borders, only selling spots: a dead drop is in the part whose
-- spot is nearest. Every game works the parts out for itself (the town is the same in all).
Demos.SHIP_AREA_USD = 50
-- (in a block of its own: the file's main part is near its limit of local names)
do
local SALE_AREA = "/Game/Interactive/DrugSale/DrugSaleArea.DrugSaleArea_C"
local DEAD_DROP = "/Game/LocationMarkers/smug_DeadDrop.smug_DeadDrop_C"
local areaSpots, areaSpotsFor = nil, nil
local function areaAt(x, y)
    local player = World.player()
    if not player then return nil end
    local key = player:GetAddress()
    if areaSpotsFor ~= key or not areaSpots or #areaSpots == 0 then
        areaSpots, areaSpotsFor = {}, key
        for _, area in ipairs(Core.actors(SALE_AREA) or {}) do
            pcall(function()
                local id = area.AreaID:ToString()
                area.salePoints:ForEach(function(_, v)
                    local spot = v:get()
                    if valid(spot) then
                        local l = spot:K2_GetActorLocation()
                        areaSpots[#areaSpots + 1] = { x = l.X, y = l.Y, id = id }
                    end
                end)
            end)
        end
    end
    local best, least = nil, math.huge
    for _, sp in ipairs(areaSpots) do
        local d = (sp.x - x) ^ 2 + (sp.y - y) ^ 2
        if d < least then best, least = sp.id, d end
    end
    return best
end

function Demos.dropArea(d)
    local id = nil
    pcall(function()
        local l = d:K2_GetActorLocation()
        id = areaAt(l.X, l.Y)
    end)
    return id
end

local function deadDrops() return Core.actors(DEAD_DROP) or FindAllOf("smug_DeadDrop_C") or {} end

-- The parts of town a package can be asked into: { { id, name, n (dead drops) } }, by name.
local dropAreaList, dropAreasAt = nil, 0
function Demos.dropAreas()
    if dropAreaList and os.clock() - dropAreasAt < 20 then return dropAreaList end
    local names, wide = {}, false
    pcall(function()
        local m = Repl.singleton("saleAreaManager_C")
        for i = 1, m.saleAreaStrings:GetArrayNum() do
            names[m.saleAreaStrings[i]:ToString()] = m.saleAreaDisplayName[i]:ToString()
        end
    end)
    pcall(function() wide = Core.find("questManager_C").secondMapZoneUnlocked == true end)
    local by, list = {}, {}
    for _, d in ipairs(deadDrops()) do
        pcall(function()
            if not Core.alive(d) or not valid(d.dropContainer) or (not wide and d.secondSide == true) then return end
            local id = Demos.dropArea(d)
            if not id then return end
            if not by[id] then
                by[id] = { id = id, name = (names[id] and names[id] ~= "") and names[id] or id, n = 0 }
                list[#list + 1] = by[id]
            end
            by[id].n = by[id].n + 1
        end)
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    if #list > 0 then dropAreaList, dropAreasAt = list, os.clock() end
    return list
end

function Demos.dropAreaOf(id)
    if type(id) ~= "string" then return nil end
    for _, a in ipairs(Demos.dropAreas()) do if a.id == id then return a end end
    return nil
end

end
function Demos.shipAreaPtc() return round(Demos.SHIP_AREA_USD / rate(), 2) end

-- The game time a package takes: about 18 hours for a small one, rising to 30 for 1,000 g
-- and more, a little slower with some vendors, never outside 18 to 30 hours.
local function deliveryHours(vi, grams, n)
    local v = VENDORS[vi]
    local h = (18 + 12 * math.min(1, grams / 1000)) * lerp(v.slow, rnd("d", today(), v.key, n))
    return math.max(18, math.min(30, h))
end

local function gameRate()
    local mult = 0
    pcall(function() mult = tonumber(clock().standardGametimeMultiplier) or 0 end)
    return mult > 0 and mult or 1
end

-- The lines of an order (an order of an older version has one, on itself).
local function linesOf(o)
    if type(o.lines) == "table" then return o.lines end
    return { { key = o.key, p = o.p, title = o.title, g = o.g, dg = o.dg, cut = o.cut, fent = o.fent } }
end

local function titleOfOrder(o)
    local lines = linesOf(o)
    local t = tostring(lines[1] and lines[1].title or o.title or "")
    if #lines > 1 then t = t .. string.format(" +%d more", #lines - 1) end
    return t
end

-- The host's record goes to the guests in pieces ("dmst"), none of them near the size of a
-- frame: the net layer sends a message of up to 2,400 characters as one frame
-- (coop/repl.lua; the bridge's own frames end at 3,900 bytes), and seven or eight orders in
-- one message were more than that.
--   * the orders themselves, a few to a message, and only those that are new or have
--     changed since the guests were last sent them: { o = { order, ... }, hs = { number,
--     ... } }, `hs` being a number per order that changes when the order does;
--   * then the head: { q (orders so far), sd, sg (what is sold today), ns = { order number,
--     its number as above, ... }, lf = { order number, seconds left, ... } }. A guest drops
--     the orders the head no longer names, and asks ("dmq") for those it does not have as
--     the head describes them: a message that went missing is made up for with the next
--     head, which goes out every few seconds.
local FRAME = 1800         -- characters of orders in one message
local sentSig = {}         -- host: order number -> the number of the copy the guests have
local lastSent = 0         -- host: when a head last went out

-- (an order changes only in where it stands: prepared, waiting at a drop, picked up)
local function orderSig(o)
    return hash(table.concat({ tostring(o.n), tostring(o.st), tostring(o.task), tostring(o.dn), tostring(o.by), tostring(o.ref) }, "|"))
end

local function sendOrders(list, targets)
    local out, sigs, size = {}, {}, 0
    local function flush()
        if #out == 0 then return end
        local data = { o = out, hs = sigs }
        for _, id in ipairs(targets) do Repl.send("dmst", data, id) end
        out, sigs, size = {}, {}, 0
    end
    for _, o in ipairs(list) do
        local ok, text = pcall(Net.json.encode, o)
        local chars = ok and #text or 600
        if #out > 0 and size + chars > FRAME then flush() end
        out[#out + 1], sigs[#sigs + 1] = o, orderSig(o)
        size = size + chars + 16
    end
    flush()
end

local function sendHead(r, shown, targets)
    local ns, lf = {}, {}
    for _, o in ipairs(shown) do
        ns[#ns + 1], ns[#ns + 2] = o.n, orderSig(o)
        if o.st == "prep" then lf[#lf + 1], lf[#lf + 2] = o.n, math.floor(tonumber(o.left) or 0) end
    end
    local data = { q = r.seq, sd = r.sold.day, sg = r.sold.g, ns = ns, lf = lf }
    for _, id in ipairs(targets) do Net.send("dmst", data, id) end
end

-- The orders the guests are shown: the latest twenty.
local function shownOrders(r)
    local out = {}
    for i = math.max(1, #r.orders - 19), #r.orders do out[#out + 1] = r.orders[i] end
    return out
end

-- To everybody: what has changed, and the head. To one player (`to`): all of it, or only
-- the orders with the numbers in `only`.
local function broadcast(to, only)
    if not hosting() or not World.shared() then return end
    local r = record()
    local shown = shownOrders(r)
    if to then
        local list = shown
        if only then
            list = {}
            for _, o in ipairs(shown) do if only[o.n] then list[#list + 1] = o end end
        end
        sendOrders(list, { to })
        sendHead(r, shown, { to })
        return
    end
    local targets = World.targets()
    local changed, now = {}, {}
    for _, o in ipairs(shown) do
        local sig = orderSig(o)
        now[o.n] = sig
        if sentSig[o.n] ~= sig then changed[#changed + 1] = o end
    end
    sentSig = now
    sendOrders(changed, targets)
    sendHead(r, shown, targets)
    lastSent = os.clock()
end

local function trim(r)
    local done = 0
    for _, o in ipairs(r.orders) do if o.st == "done" then done = done + 1 end end
    while done > 12 do
        for i, o in ipairs(r.orders) do
            if o.st == "done" then
                table.remove(r.orders, i)
                done = done - 1
                break
            end
        end
    end
end

-- What the package really holds. About a third of the lines weigh off, by up to a tenth
-- either way. And now and then a vendor adds a sample of another of the day's own listings
-- (one not in the order): a gram or two, more only on bulk orders (up to five grams from
-- 500 g in all), and more often the bigger the order.
local function weighed(key, grams, n)
    if rnd("w", n, key) >= 0.35 then return grams end
    local off = (rnd("wa", n, key) * 2 - 1) * 0.10
    return math.max(1, math.floor(grams * (1 + off) + 0.5))
end

local function sampleFor(vi, keys, grams, n)
    local others = {}
    for _, x in ipairs(listings()) do
        if x.v == vi and not keys[x.key] then others[#others + 1] = x end
    end
    if #others == 0 or rnd("sc", n, vi) >= 0.15 + 0.25 * math.min(1, grams / 500) then return nil end
    local x = others[math.floor(rnd("sp", n, vi) * #others) + 1]
    local cap = grams < 100 and 2 or (2 + 3 * math.min(1, (grams - 100) / 400))
    local g = math.max(1, math.floor(cap * (0.5 + 0.5 * rnd("sg", n, vi)) + 0.5))
    return { p = x.p, key = x.key, cut = x.cut, fent = x.fent, g = g }
end

-- The host takes an order from vendor `vi`: `wanted` = { { l (listing), g } } with every
-- listing once, `ptc` paid in all, `ship` of it for the shipping; `ref` is the name a
-- guest's game gave the order (it asks again under that name when it hears nothing).
-- `held`: the order was placed on an earlier day, its listings are that day's: nothing of
-- today's stock is asked for or taken. Returns true, or false with the reason.
local function place(vi, wanted, ptc, ship, by, who, ref, held, area)
    local r = record()
    local day = today()
    if (r.sold.day or 0) ~= day then r.sold = { day = day, g = {} } end
    local total = 0
    for _, w in ipairs(wanted) do
        if w.l.v ~= vi or w.g < 1 then return false, "stock" end
        if not held and w.g > w.l.stock - (tonumber(r.sold.g[w.l.key]) or 0) then return false, "stock" end
        total = total + w.g
    end
    if total < 1 then return false, "stock" end
    r.seq = r.seq + 1
    local n = r.seq
    local lines, keys = {}, {}
    for _, w in ipairs(wanted) do
        if not held then r.sold.g[w.l.key] = (tonumber(r.sold.g[w.l.key]) or 0) + w.g end
        keys[w.l.key] = true
        lines[#lines + 1] = { key = w.l.key, p = w.l.p, title = w.l.title, g = w.g, dg = weighed(w.l.key, w.g, n), cut = w.l.cut, fent = w.l.fent }
    end
    local hours = deliveryHours(vi, total, n)
    local secs = hours * 3600 / gameRate()
    local sample = sampleFor(vi, keys, total, n)
    r.orders[#r.orders + 1] = { n = n, by = by, who = who, v = vi, lines = lines, g = total, ptc = ptc, ship = ship,
        left = secs, tot = secs, st = "prep", sample = sample, ref = ref, area = area and area.id or nil, an = area and area.name or nil }
    trim(r)
    Demos.stats.bought = Demos.stats.bought + 1
    local parts = {}
    for _, l in ipairs(lines) do parts[#parts + 1] = string.format("%d g of '%s' (%d g in the package)", l.g, l.title, l.dg) end
    log("DEMOS: order D-%04d from %s for %.2f PTC (%s): %s; ready in %.1f game hours%s", n, VENDORS[vi].key, ptc, tostring(who),
        table.concat(parts, ", "), hours, sample and string.format("; %d g sample of %s", sample.g, sample.key) or "")
    if Demos.onPlaced then pcall(Demos.onPlaced, r.orders[#r.orders]) end
    broadcast()
    return true
end

---------------------------------------------------------------- delivery

local function questManager() return Core.find("questManager_C") end

local function closed(task)
    local done = false
    pcall(function()
        local q = questManager()
        done = q.taskCompleted[task + 1] == true or q.taskFailed[task + 1] == true
    end)
    return done
end

local function tableText(key, fallback)
    local t = nil
    pcall(function()
        t = StaticFindObject("/Script/Engine.Default__KismetTextLibrary"):TextFromStringTable(FName(TASKS), key):ToString()
    end)
    if type(t) ~= "string" or t == "" or t == key then return fallback end
    return t
end

local function taskTexts(dropName)
    local name = tableText("TASK-PACKAGE-NAM", "Dead drop package")
    local desc = tableText("TASK-PACKAGE-DESC-FORMAT", "Retrieve package from {ddnam}"):gsub("{ddnam}", function() return dropName end)
    return name, desc
end

-- A free dead drop, as the game picks one for Eddie (the far side of town once it is open).
-- (Demos.dropFor(order, free drops): another module may pick the one, or leave it to chance)
local function freeDrop(o)
    local wide = false
    pcall(function() wide = questManager().secondMapZoneUnlocked == true end)
    local free = {}
    for _, d in ipairs(Core.actors("/Game/LocationMarkers/smug_DeadDrop.smug_DeadDrop_C") or FindAllOf("smug_DeadDrop_C") or {}) do
        pcall(function()
            if Core.alive(d) and valid(d.dropContainer) and d.dropContainer.retrieveTaskID == 0 and (wide or d.secondSide ~= true) then
                free[#free + 1] = d
            end
        end)
    end
    -- (a package asked into a part of town goes there, and waits while nothing is free there)
    if o and o.area then
        local there = {}
        for _, d in ipairs(free) do if Demos.dropArea(d) == o.area then there[#there + 1] = d end end
        if #there == 0 then return nil end
        return there[math.random(1, #there)]
    end
    if #free == 0 then return nil end
    if Demos.dropFor then
        local picked = nil
        pcall(function() picked = Demos.dropFor(o, free) end)
        if picked then return picked end
    end
    return free[math.random(1, #free)]
end

local SIZES = { 1000, 500, 100, 50, 20, 10 }

-- The stacks of `grams`, the way the game packs Eddie's orders: { { units, grams each } }.
local function stacksOf(grams)
    local out, left = {}, grams
    for _, size in ipairs(SIZES) do
        if left >= size then
            out[#out + 1] = { math.floor(left / size), size }
            left = left % size
        end
        if left == 0 then break end
    end
    if left > 0 then out[#out + 1] = { 1, left } end
    return out
end

local function mixText(p, cut, fent)
    cut, fent = (p.filler and cut or 0) or 0, fent or 0
    local names, shares = { '"' .. p.item .. '"' }, { 1 - cut - fent }
    if cut > 0 then names[#names + 1], shares[#shares + 1] = '"' .. p.filler .. '"', cut end
    if fent > 0 then names[#names + 1], shares[#shares + 1] = '"DRUG-FENTANYL"', fent end
    local parts = {}
    for i, x in ipairs(shares) do parts[i] = string.format("%.3f", x) end
    return string.format('(%s=(%s),%s=(%s),%s=%d,%s=0,%s="%s")', K_CONTENTS, table.concat(names, ","), K_PROPS, table.concat(parts, ","),
        K_FORM, p.form, K_HUM, K_NAME, p.sub)
end

local function guidKey(g) return tostring(g) end

-- Puts `grams` of product `p` into a drop's box in the game's package sizes, with the real
-- mix (the add call cannot carry the mix's two lists: it is written into the new rows after).
local function addStacks(box, p, cut, grams, fent)
    local inv = box.InventoryComponent
    local G, K = "InventoryComponent.ItemLocalGuids", "InventoryComponent.ItemMixProportions"
    local before = {}
    for _, g in ipairs(Repl.splitArray(Repl.export(box, { G })[G] or "()")) do before[guidKey(g)] = true end
    local mix = { [K_FORM] = p.form, [K_HUM] = 0.0, [K_NAME] = FText(p.sub) }
    for _, st in ipairs(stacksOf(grams)) do
        local a, b, c = {}, {}, {}
        inv:AddItem(FName(p.item), FText(""), st[1], st[2], mix, { A = 0, B = 0, C = 0, D = 0 }, true, false, -1, false, false, a, b, c)
    end
    local v = Repl.export(box, { G, K })
    local guids, mixes = Repl.splitArray(v[G] or "()"), Repl.splitArray(v[K] or "()")
    local text = mixText(p, cut or 0, fent)
    for i, g in ipairs(guids) do
        if not before[guidKey(g)] then mixes[i] = text end
    end
    Repl.import(box, { [K] = Repl.joinArray(mixes) })
end

local function deliver(o)
    local drop = freeDrop(o)
    if not drop then return false end
    local box = drop.dropContainer
    -- the task and the order's state before the stacks: whatever fails after this, the order is not delivered twice
    local dropName = drop.DeadDropName:ToString()
    local name, desc = taskTexts(dropName)
    local out = {}
    questManager():createNewTask(FText(name), FText(desc), 50.0, "", false, { X = 0, Y = 0, Z = 0 }, FText(""), FText(""), false, -1, true, out)
    local task = tonumber(out.AssignedID) or 0
    local l = drop:K2_GetActorLocation()
    o.st, o.left, o.dn, o.dk, o.task, o.x, o.y, o.z = "wait", 0, dropName, Repl.key(box), task, l.X, l.Y, l.Z
    local sizes = {}          -- item -> { [grams of a stack] = true }, of what is in the package
    for _, line in ipairs(linesOf(o)) do
        local p = PRODUCTS[line.p]
        if p then
            local grams = math.max(1, math.floor(tonumber(line.dg) or tonumber(line.g) or 1))
            addStacks(box, p, line.cut, grams, line.fent)
            sizes[p.item] = sizes[p.item] or {}
            for _, st in ipairs(stacksOf(grams)) do sizes[p.item][st[2]] = true end
        end
    end
    local sp = type(o.sample) == "table" and PRODUCTS[o.sample.p] or nil
    if sp then
        local g = math.max(1, math.floor(tonumber(o.sample.g) or 1))
        -- (a stack of the same item and size would be put onto one of the order's own)
        while sizes[sp.item] and sizes[sp.item][g] do g = g + 1 end
        addStacks(box, sp, o.sample.cut, g, o.sample.fent)
    end
    box.retrieveTaskID = task
    Demos.stats.delivered = Demos.stats.delivered + 1
    log("DEMOS: order D-%04d is in '%s' (task %d)", o.n, dropName, task)
    -- (the package reaches the other games only while containers are exchanged)
    if World.shared() and Core.enabled("Objects") then
        pcall(function()
            local Story = package.loaded["coop.story"]
            if Story and Story.shareDrop then Story.shareDrop(o.dk) end
            require("coop.sync").pushObject(box)
        end)
    end
    broadcast()
    return true
end

local GS = nil
local function worldSeconds()
    GS = GS or StaticFindObject("/Script/Engine.Default__GameplayStatics")
    local t = nil
    pcall(function() t = GS:GetTimeSeconds(World.player()) end)
    return tonumber(t)
end

local lastTime, lastFor = nil, nil
local sendFacts            -- (below: the host's facts, to the guests when they change)

Core.every(1, function()
    if not live() or not hosting() then return end
    local player = World.player()
    if not player or World.joining or World.gone then
        lastTime = nil
        return
    end
    local now = worldSeconds()
    if not now then return end
    local owner = player:GetAddress()
    local dt = 0
    if lastTime and lastFor == owner and now >= lastTime then dt = math.min(600, now - lastTime) end
    lastTime, lastFor = now, owner
    local ok, e = pcall(function()
        local r = record()
        local changed, preparing = false, false
        for _, o in ipairs(r.orders) do
            if o.st == "prep" then
                preparing = true
                o.left = math.max(0, (tonumber(o.left) or 0) - dt)
                if o.left <= 0 then
                    local done, err = pcall(deliver, o)
                    if not done then log("DEMOS: delivery of D-%04d failed: %s", o.n, tostring(err)) end
                    -- (no free dead drop: it waits, and nothing is sent until one is)
                    if not done or err == true or o.st ~= "prep" then changed = true end
                end
            elseif o.st == "wait" and o.task and o.task > 0 and closed(o.task) then
                o.st = "done"
                changed = true
                if Demos.onPicked then pcall(Demos.onPicked, o) end
            end
        end
        -- (the head again every few seconds: the time left of what is being prepared, and
        -- what a guest needs to notice that a message never reached it)
        if changed or os.clock() - lastSent > (preparing and 10 or 30) then broadcast() end
        sendFacts()
    end)
    if not ok then log("DEMOS: %s", tostring(e)) end
end)

---------------------------------------------------------------- markers and notes, in every game

local markers = {}        -- order number -> marker
local told = {}           -- order number -> true once this game has said it is waiting
local toldFor = nil       -- the player's character the told list is for

local function forgetMarkers()
    if not World.gone then
        for _, m in pairs(markers) do pcall(function() if valid(m) then m:K2_DestroyActor() end end) end
    end
    markers = {}
end

-- `task`: the number of the order's task in this game's task table, or -1 when this game
-- does not have that task (the marker then goes when the order is picked up, not with a task).
local function makeMarker(o, task)
    local player = World.player()
    local class = asset(MARKER)
    if not player or not class then return nil end
    local name, desc = taskTexts(o.dn or "")
    if o.tn then name, desc = o.tn, o.td or "" end          -- (another module's marker, with its own words)
    local m = player:GetWorld():SpawnActor(class, { X = o.x, Y = o.y, Z = o.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(m) then return nil end
    -- (the mod's markers are never written into a save)
    pcall(function() local s = m.RamaSave if valid(s) then s:K2_DestroyComponent(m) end end)
    m:Setup(5, FText(name), FText(desc), false, task)
    return m
end

Core.every(2, function()
    if not live() then return end
    local player = World.player()
    if not player or World.joining or World.gone then
        markers, told = {}, {}
        return
    end
    pcall(function()
        local r = record()
        local want = {}
        -- packages already waiting when this world was loaded or joined are not news
        if toldFor ~= player:GetAddress() then
            toldFor = player:GetAddress()
            for _, o in ipairs(r.orders) do if o.st == "wait" then told[o.n] = true end end
        end
        -- The order's task number is the host's. A guest has that task under the same
        -- number only while the task table is exchanged (Sync.Orders): without that the
        -- number names another task here, or none, and is not looked at. And a guest has
        -- the package in its copy of the dead drop only while containers are exchanged
        -- (Sync.Objects): without that there is nothing to lead its player to.
        local own = hosting()
        local tasks = own or Core.enabled("Orders")
        local packages = own or Core.enabled("Objects")
        for _, o in ipairs(r.orders) do
            local task = tasks and tonumber(o.task) or nil
            local waiting = o.st == "wait" and tonumber(o.x) ~= nil and packages
            if waiting and tasks then waiting = task ~= nil and task > 0 and not closed(task) end
            if waiting then
                want[o.n] = true
                if not Core.alive(markers[o.n]) then
                    markers[o.n] = makeMarker(o, task or -1)
                    pcall(function() player.HUD:refreshCompass() end)
                end
                -- the drop is everybody's (this game may hold it as its own first-package drop)
                if not hosting() and not told[o.n] then
                    pcall(function()
                        local Story = package.loaded["coop.story"]
                        if Story and Story.shareDrop and o.dk then Story.shareDrop(o.dk) end
                    end)
                end
                if o.by == myId() and not told[o.n] then
                    local name, desc = taskTexts(o.dn or "")
                    pcall(function() questManager():quickHint(FText(name .. " - " .. desc), 1) end)
                end
                told[o.n] = true
            end
        end
        for n, m in pairs(markers) do
            if not want[n] then
                pcall(function() if valid(m) then m:K2_DestroyActor() end end)
                markers[n] = nil
            end
        end
    end)
end)

---------------------------------------------------------------- buying

-- A guest's orders that are paid for here and not yet in the host's record: { i (the name
-- this game gave it), v, title, g, ptc, at, sentAt, tries, msg (what was sent) }.
local pending = {}
local gaveUp = {}         -- guest: name of an order paid back because the host never answered -> its PTC
local refSeq = 0
local cart = {}           -- this game's cart: { { key, g } } of today's listings
Demos.dropWish = {}       -- vendor -> the part of town its package is asked into (none: any dead drop)
local RESEND, TRIES = 8, 5 -- a guest asks again after this many seconds, this many times in all

local function addToWallet(ptc)
    pcall(function() computer().playerCryptoCount = round(wallet() + ptc, 4) end)
    Core.touched("mainComputer_C")
end

local function listingOf(key)
    for _, l in ipairs(listings()) do if l.key == key then return l end end
    return nil
end

local function cartGrams(key)
    for _, c in ipairs(cart) do if c.key == key then return c.g end end
    return 0
end

-- Puts `grams` of listing `l` into the cart (on top of what is there of it).
function Demos.cartAdd(l, grams)
    grams = math.floor(tonumber(grams) or 0)
    if grams < 1 then return false end
    local room = l.stock - soldOf(l.key) - cartGrams(l.key)
    if grams > room then return false, "stock" end
    for _, c in ipairs(cart) do
        if c.key == l.key then
            c.g = c.g + grams
            return true
        end
    end
    cart[#cart + 1] = { key = l.key, g = grams }
    return true
end

function Demos.cartRemove(key)
    for i, c in ipairs(cart) do if c.key == key then table.remove(cart, i) return end end
end

-- The cart by vendor (one package each): { { vi, lines = { { l, g, ptc } }, grams, goods,
-- ship, total, hours } }, and the sum of all. Lines of listings that are gone (another day)
-- leave the cart.
local function cartGroups()
    local byV, out, sum = {}, {}, 0
    for i = #cart, 1, -1 do
        local c = cart[i]
        local l = listingOf(c.key)
        if not l then table.remove(cart, i)
        else
            c.g = math.min(c.g, math.max(0, l.stock - soldOf(l.key)))
            if c.g < 1 then table.remove(cart, i) end
        end
    end
    local r = record()
    for _, c in ipairs(cart) do
        local l = listingOf(c.key)
        local gr = byV[l.v]
        if not gr then
            gr = { vi = l.v, lines = {}, grams = 0, goods = 0 }
            byV[l.v] = gr
            out[#out + 1] = gr
        end
        local ptc = round(unitPrice(l) * c.g, 2)
        gr.lines[#gr.lines + 1] = { l = l, g = c.g, ptc = ptc }
        gr.grams, gr.goods = gr.grams + c.g, gr.goods + ptc
    end
    table.sort(out, function(a, b) return a.vi < b.vi end)
    for i, gr in ipairs(out) do
        local area = Demos.dropAreaOf(Demos.dropWish[gr.vi])
        gr.area, gr.areaName = area and area.id or nil, area and area.name or nil
        gr.shipUsd = area and Demos.SHIP_AREA_USD or shipUsd()
        gr.ship = area and Demos.shipAreaPtc() or shipPtc()
        gr.total = round(gr.goods + gr.ship, 2)
        gr.hours = deliveryHours(gr.vi, gr.grams, (r.seq or 0) + #pending + i)
        sum = sum + gr.total
    end
    return out, round(sum, 2)
end

-- Orders everything in the cart: one order (one package, one dead drop, one shipping) per
-- vendor. Returns true, or false and what went wrong.
-- Placing the order: what is in the cart waits for its payment, under an address of its own
-- (Demos.invoices: { { addr, total, left, groups }, ... }, the groups as cartGroups gives
-- them, their prices as they were then, `left` the seconds it still waits).
Demos.invoices = {}
Demos.PAY_HOURS = 6

function Demos.checkout()
    local groups, sum = cartGroups()
    if #groups == 0 then return false, "empty" end
    local mult = 1
    pcall(function() mult = tonumber(clock().standardGametimeMultiplier) or 1 end)
    Demos.invoices[#Demos.invoices + 1] = { addr = Demos.pages.address(), total = round(sum, 2), groups = groups, day = today(),
        left = Demos.PAY_HOURS * 3600 / math.max(0.01, mult) }
    cart, Demos.dropWish = {}, {}
    return true
end

function Demos.askDrop(vi, id) Demos.dropWish[vi] = Demos.dropAreaOf(id) and id or nil end

-- The payments the market waits for, the oldest first.
function Demos.dues()
    if not enabled() then Demos.invoices = {} end
    return Demos.invoices
end
function Demos.due() return Demos.dues()[1] end

-- `amount` PTC sent from the wallet to the address `addr` of an order that waits (to the
-- oldest one's without it). Returns true and what came back
-- of it, or false and the reason ("none": nothing waits, "wallet": more than the wallet
-- holds, "low": less than the sum, nothing taken). A vendor that turns its part down (the
-- stock went meanwhile) pays that part back.
function Demos.pay(amount, addr)
    local inv, at = nil, nil
    for i, x in ipairs(Demos.dues()) do
        if addr == nil or x.addr == addr then inv, at = x, i break end
    end
    if not inv then return false, "none" end
    amount = tonumber(amount) or 0
    local have = wallet()
    if amount > have + 1e-6 then return false, "wallet" end
    if amount < inv.total - 0.005 then
        Demos.flash = string.format("Payment of %.2f PTC returned", amount)
        Demos.redraw()
        return false, "low"
    end
    local groups, sum = inv.groups, inv.total
    local held = inv.day ~= today()
    local back = round(math.max(0, amount - sum), 2)
    table.remove(Demos.invoices, at)
    pcall(function() computer().playerCryptoCount = round(have - sum, 4) end)
    Core.touched("mainComputer_C")
    local failed = nil
    for _, gr in ipairs(groups) do
        local wanted = {}
        for _, line in ipairs(gr.lines) do wanted[#wanted + 1] = { l = line.l, g = line.g } end
        if hosting() then
            local ok, why = place(gr.vi, wanted, gr.total, gr.ship, myId(), Net.S.myName or "you", nil, held, Demos.dropAreaOf(gr.area))
            if not ok then
                failed = why
                pcall(function() computer().playerCryptoCount = round(wallet() + gr.total, 4) end)
                Core.touched("mainComputer_C")
            end
        else
            local l = {}
            for _, line in ipairs(gr.lines) do
                l[#l + 1] = { k = line.l.key, g = line.g }
                -- (the stock left in this game until the host's record says otherwise)
                if not held then mirror.sold.g[line.l.key] = (tonumber(mirror.sold.g[line.l.key]) or 0) + line.g end
            end
            if not held then mirror.sold.day = today() end
            refSeq = refSeq + 1
            local ref = string.format("%x-%d", os.time(), refSeq)
            local msg = { d = held and inv.day or market.day, v = gr.vi, l = l, c = gr.total, s = gr.ship, i = ref, a = gr.area }
            pending[#pending + 1] = { i = ref, v = gr.vi, title = gr.lines[1].l.title .. (#gr.lines > 1 and string.format(" +%d more", #gr.lines - 1) or ""),
                g = gr.grams, ptc = gr.total, at = os.clock(), sentAt = os.clock(), tries = 1, msg = msg }
            Net.send("dmbuy", msg, World.host or Net.S.owner)
        end
    end
    log("DEMOS: %.2f PTC sent to %s for %d package%s%s", amount, tostring(inv.addr), #groups, #groups == 1 and "" or "s",
        back > 0 and string.format("; %.2f PTC came back", back) or "")
    Demos.flash = failed and (failed == "stock" and "Sold out" or "Order not taken") or (back > 0 and string.format("%.2f PTC returned", back) or nil)
    Demos.redraw()
    return true, back
end

-- The host takes a guest's order, or turns it down. Nothing a guest says about the order
-- is taken as it comes: the listings are looked up here, lines that name the same listing
-- count as one (each alone could stay under what is left of it), the amounts must be whole
-- grams, and the price is worked out here, from this game's listings. A guest that paid
-- less than that is turned down; one that paid more (its prices were a moment old) sees the
-- price in the order and gives itself the difference back. An order that names an earlier
-- day (placed then, paid now) is looked up in that day's listings and keeps the price paid,
-- which must be within what a PTC's price can have moved since. Whoever asks is answered: an
-- order nobody answers stays paid for in the guest's game until it gives up.
Net.on("dmbuy", function(sender, data)
    if not live() then return end
    local ref = (type(data.i) == "string" or type(data.i) == "number") and tostring(data.i) or nil
    local function refuse(why)
        Demos.stats.refused = Demos.stats.refused + 1
        Net.send("dmno", { i = ref, c = data.c, v = data.v, w = why }, sender)
    end
    if World.role ~= "host" or not World.inWorld[sender] then
        if Net.isHost() then refuse("closed") end
        return
    end
    local ok, err = pcall(function()
        if not enabled() then return refuse("closed") end
        -- an order taken already (the guest heard nothing and asks again): told once more
        if ref then
            for _, o in ipairs(record().orders) do
                if o.by == tostring(sender) and o.ref == ref then return broadcast(sender, { [o.n] = true }) end
            end
        end
        listings()
        local day = tonumber(data.d) or -1
        local held = day < market.day and market.day - day <= 40 and day == math.floor(day)
        if (day ~= market.day and not held) or type(data.l) ~= "table" or #data.l > 40 then return refuse("gone") end
        local earlier = held and rollDay(day) or nil
        local function find(key)
            if not earlier then return listingOf(key) end
            for _, l in ipairs(earlier) do if l.key == key then return l end end
            return nil
        end
        local vi = math.floor(tonumber(data.v) or 0)
        if not VENDORS[vi] then return refuse("gone") end
        local wanted, byListing, goods = {}, {}, 0
        for _, x in ipairs(data.l) do
            local l = type(x) == "table" and find(tostring(x.k)) or nil
            local g = l and tonumber(x.g) or nil
            if not l or l.v ~= vi or not g or g ~= math.floor(g) or g < 1 or g > 100000 then return refuse("gone") end
            g = math.floor(g)
            local w = byListing[l.key]
            if w then
                w.g = w.g + g
            else
                w = { l = l, g = g }
                byListing[l.key] = w
                wanted[#wanted + 1] = w
            end
        end
        if #wanted == 0 then return refuse("gone") end
        for _, w in ipairs(wanted) do goods = goods + round(unitPrice(w.l) * w.g, 2) end
        local area = nil
        if data.a ~= nil then
            area = Demos.dropAreaOf(data.a)
            if not area then return refuse("gone") end
        end
        local ship = area and Demos.shipAreaPtc() or shipPtc()
        local price = round(goods + ship, 2)
        -- (a cent for the rounding, and what six digits of a number in a message can be off)
        local paid = tonumber(data.c) or 0
        if held then
            -- (a PTC's price moves a tenth a day at most, and the shipping with it)
            if paid < price * 0.8 or paid > price * 1.25 then return refuse("price") end
            price = round(paid, 2)
        elseif paid < price - 0.011 - price * 1e-5 then return refuse("price") end
        local taken, why = place(vi, wanted, price, ship, tostring(sender), Net.name(sender), ref, held, area)
        if not taken then refuse(why) end
    end)
    if not ok then
        log("DEMOS: an order of %s could not be looked at: %s", Net.name(sender), tostring(err))
        refuse("error")
    end
end)

-- A guest's order the host turned down: paid back, once (the order must be one this game
-- still waits for; what it paid is known here).
Net.on("dmno", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    local ref = data.i ~= nil and tostring(data.i) or nil
    local at = nil
    for i, p in ipairs(pending) do
        -- (a host without names for orders says which vendor's it was)
        if (ref and p.i == ref) or (not ref and p.v == tonumber(data.v)) then at = i break end
    end
    if not at then return end
    local p = table.remove(pending, at)
    addToWallet(p.ptc)
    log("DEMOS: the host turned an order down (%s); %.2f PTC back", tostring(data.w), p.ptc)
    Demos.flash = data.w == "stock" and "Sold out" or "Order not taken"
end)

-- Guest: an order still waiting for the host is asked for again every few seconds under
-- its name (the host takes an order of one name once). After the last try it is given up:
-- paid back here, and should the host have it after all, paid for again when it shows.
Core.every(2, function()
    if not live() or #pending == 0 then return end
    if not asGuest() then
        pending = {}
        return
    end
    local now = os.clock()
    for i = #pending, 1, -1 do
        local p = pending[i]
        if now - (p.sentAt or p.at) >= RESEND then
            if (p.tries or 1) >= TRIES then
                table.remove(pending, i)
                addToWallet(p.ptc)
                gaveUp[p.i] = p.ptc
                log("DEMOS: the host did not answer an order; %.2f PTC back", p.ptc)
                Demos.flash = "Order not taken"
            else
                p.sentAt, p.tries = now, (p.tries or 1) + 1
                Net.send("dmbuy", p.msg, World.host or Net.S.owner)
            end
        end
    end
end)

local mirrorSig = {}      -- guest: order number -> the number the host gave the copy held here
local askedAt = -100      -- guest: when the host was last asked for orders

-- Guest: an order of this player's own has arrived from the host: it waits here no more.
local function settle(o)
    if o.by ~= myId() or o.ref == nil then return end
    local ref = tostring(o.ref)
    for i, p in ipairs(pending) do
        if p.i == ref then
            table.remove(pending, i)
            -- the host's price was lower than what was paid here
            local over = p.ptc - (tonumber(o.ptc) or p.ptc)
            if over > 0.005 + p.ptc * 2e-5 then addToWallet(over) end
            return
        end
    end
    if gaveUp[ref] then
        addToWallet(-(tonumber(o.ptc) or gaveUp[ref]))
        gaveUp[ref] = nil
        log("DEMOS: the host has order D-%04d after all; paid for again", tonumber(o.n) or 0)
    end
end

Repl.on("dmst", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    local byNumber = {}
    for _, o in ipairs(mirror.orders) do byNumber[o.n] = o end
    local now = worldSeconds()
    if type(data.o) == "table" then
        if data.ns == nil and data.sd ~= nil then
            -- (a host that sends its whole record in one message)
            byNumber, mirrorSig = {}, {}
            mirror.sold = { day = tonumber(data.sd) or 0, g = type(data.sg) == "table" and data.sg or {} }
            mirror.seq = tonumber(data.q) or 0
        end
        for i, o in ipairs(data.o) do
            local number = type(o) == "table" and tonumber(o.n) or nil
            if number then
                o.n, o.at = number, now
                byNumber[number] = o
                mirrorSig[number] = type(data.hs) == "table" and data.hs[i] or nil
                settle(o)
            end
        end
    end
    if type(data.ns) == "table" then
        mirror.sold = { day = tonumber(data.sd) or 0, g = type(data.sg) == "table" and data.sg or {} }
        mirror.seq = tonumber(data.q) or 0
        local named, missing = {}, {}
        for i = 1, #data.ns, 2 do
            local number, sig = tonumber(data.ns[i]), data.ns[i + 1]
            if number then
                named[number] = true
                if not byNumber[number] or mirrorSig[number] ~= sig then missing[#missing + 1] = number end
            end
        end
        for number in pairs(byNumber) do
            if not named[number] then byNumber[number], mirrorSig[number] = nil, nil end
        end
        if type(data.lf) == "table" then
            for i = 1, #data.lf, 2 do
                local o = byNumber[tonumber(data.lf[i]) or -1]
                if o then o.left, o.at = tonumber(data.lf[i + 1]) or 0, now end
            end
        end
        -- orders this game does not have as the host describes them: a message went missing
        if #missing > 0 and os.clock() - askedAt > 2 then
            askedAt = os.clock()
            Net.send("dmq", { n = missing }, sender)
        end
    end
    local list = {}
    for _, o in pairs(byNumber) do list[#list + 1] = o end
    table.sort(list, function(a, b) return a.n < b.n end)
    mirror.orders = list
end)

-- Host: a guest asks for orders (those with the numbers it names, or all of them).
Net.on("dmq", function(sender, data)
    if not live() or World.role ~= "host" or not World.inWorld[sender] then return end
    local only = nil
    if type(data.n) == "table" then
        only = {}
        for _, number in ipairs(data.n) do
            if tonumber(number) then only[tonumber(number)] = true end
        end
    end
    local ok, err = pcall(broadcast, sender, only)
    if not ok then log("DEMOS: %s", tostring(err)) end
end)

Net.on("dmkt", function(sender, data)
    if not live() or World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    if type(data.w) == "string" and data.w ~= seed then
        seed = data.w
        market.stale = true
    end
    -- what the host's computer says: p = { drug, $, ... }, o = { drug open to the player, ... }, r = $ per PTC
    if type(data.p) == "table" and type(data.o) == "table" then
        local facts = { price = {}, open = {}, rate = nil }
        for i = 1, #data.p, 2 do
            local price = tonumber(data.p[i + 1])
            if type(data.p[i]) == "string" and price then facts.price[data.p[i]] = price end
        end
        for _, id in ipairs(data.o) do
            if type(id) == "string" then facts.open[id] = true end
        end
        local r = tonumber(data.r)
        if r and r > 0 then facts.rate = r end
        hostFacts = facts
        market.stale = true
    end
end)

-- Host: the world's number and what this game's computer says, in one message.
local factsSent = nil     -- the text last sent to everybody

local function marketFacts()
    local ids, have = {}, {}
    for _, p in pairs(PRODUCTS) do
        if p.eddie and not have[p.eddie] then
            have[p.eddie] = true
            ids[#ids + 1] = p.eddie
        end
    end
    table.sort(ids)
    local e = eddie()
    local prices, open = {}, {}
    for _, id in ipairs(ids) do
        if e.price[id] then prices[#prices + 1], prices[#prices + 2] = id, e.price[id] end
        if Demos.openAll or e.open[id] == true then open[#open + 1] = id end
    end
    return { w = worldSeed(), p = prices, o = open, r = rate() }
end

local function sendMarket(id)
    if World.role ~= "host" then return end
    local data = marketFacts()
    if id then
        Net.send("dmkt", data, id)
        return
    end
    for _, t in ipairs(World.targets()) do Net.send("dmkt", data, t) end
end

sendFacts = function()
    if World.role ~= "host" or not World.shared() then return end
    local ok, text = pcall(function() return Net.json.encode(marketFacts()) end)
    if not ok or text == factsSent then return end
    factsSent = text
    sendMarket()
end

World.listen("peer", function(id)
    if not live() then return end
    sendMarket(id)
    Core.after(1, function()
        local ok, err = pcall(broadcast, id)
        if not ok then log("DEMOS: %s", tostring(err)) end
    end)
end)

local function forget()
    seed, mirror, pending, market.stale = nil, { orders = {}, sold = { g = {} } }, {}, true
    hostFacts, factsSent, sentSig, mirrorSig, gaveUp, askedAt = nil, nil, {}, {}, {}, -100
    forgetMarkers()
    told = {}
end
World.listen("start", function()
    if live() then forget() end
end)
World.listen("stop", function()
    if live() then forget() end
end)

---------------------------------------------------------------- the site's pieces

-- Colours of the site, written as on a web page (sRGB hex) and turned into the linear
-- colours the engine takes.
local function hex(h, alpha)
    local function ch(i)
        local v = tonumber(h:sub(i, i + 1), 16) / 255
        return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    return { R = ch(2), G = ch(4), B = ch(6), A = alpha or 1 }
end

local C = {
    clear = { R = 0, G = 0, B = 0, A = 0 },
    page = hex("#26282d"), head = hex("#1e2024"), bar = hex("#1d1f23"), url = hex("#2b2d33"), card = hex("#2f3238"),
    line = hex("#3f424a"), pic = hex("#3a3d44"), field = hex("#26282d"), hover = hex("#383b42"),
    orange = hex("#e07a2b"), orangeText = hex("#e88a3e"), orangeHover = hex("#f08d40"),
    white = hex("#f1f1f3"), text = hex("#c8cacf"), soft = hex("#8d9096"), dim = hex("#6d7076"),
    star = hex("#e8a317"), green = hex("#8fd05a"), greenBg = hex("#2f4a22"), amber = hex("#f0a865"), amberBg = hex("#4a3220"),
    red = hex("#e05a4a"),
}

local FONTS = {
    regular = "EncodeSansCondensed-Regular_Font", light = "EncodeSansCondensed-Light_Font",
    semi = "EncodeSansCondensed-SemiBold_Font", bold = "EncodeSansCondensed-Bold_Font", brand = "Arsenal-Bold_Font",
}

-- Frames and dividing lines (the mockup's 1 px at its two-thirds scale).
local LINE = 1.5

local STAR, HOLLOW = "\226\152\133", "\226\152\134"
local function starText(r)
    local full = math.max(0, math.min(5, math.floor((tonumber(r) or 0) + 0.5)))
    return STAR:rep(full) .. HOLLOW:rep(5 - full)
end

local function money(x)
    local s = string.format("%.0f", x)
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function duration(seconds)
    local mult = 1
    pcall(function() mult = tonumber(clock().standardGametimeMultiplier) or 1 end)
    local mins = math.max(1, math.floor(seconds * mult / 60 + 0.5))
    if mins < 60 then return string.format("%d min", mins) end
    local h, m = math.floor(mins / 60), mins % 60
    if m == 0 then return string.format("%d h", h) end
    return string.format("%d h %d min", h, m)
end

local site = nil          -- { ui, address, panel, root, kit, keep, ... } while it is on screen

-- What the site's drawings are made of (the pictures read from files, the game's icons,
-- its fonts, the class of the buttons) is looked up once per opening of the site and used
-- again by every later drawing: looking an object up by its path takes milliseconds,
-- reading a picture from its file more, and one drawing asked for dozens of them.
-- An object that nothing of the game's holds is thrown away by the engine at its next
-- clean-up, while a pointer kept here still looks valid. So each one is held by a widget of
-- its own in a hidden box inside the screen for as long as the site is open, and the list
-- is forgotten with the site (closeSite). Without the site on screen, or when the box
-- cannot be made, nothing is kept and everything is looked up as it is asked for.
local function keepBox()
    local s = site
    if not s or not valid(s.ui) or not valid(s.panel) then return nil end
    if s.keep and valid(s.keep.box) then return s.keep end
    s.keep = nil
    local box = StaticConstructObject(StaticFindObject("/Script/UMG.VerticalBox"), s.ui.WidgetTree)
    if not valid(box) then return nil end
    s.panel:AddChildToCanvas(box)
    box:SetVisibility(COLLAPSED)
    s.keep = { box = box, held = {} }
    return s.keep
end

-- `key`'s object from the list, or made with `make` and put into it; `hold(object)` gives a
-- widget that holds the object (it goes into the hidden box).
local function kept(key, make, hold)
    local ok, hit = pcall(function()
        local k = keepBox()
        return k and k.held[key] or nil
    end)
    if ok and valid(hit) then return hit end
    local made = make()
    if made == nil then return nil end
    pcall(function()
        local k = keepBox()
        if not k then return end
        local w = hold(made)
        if not valid(w) then return end
        k.box:AddChildToVerticalBox(w)
        k.held[key] = made
    end)
    return made
end

local function holdTexture(tex)
    local img = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), site.ui.WidgetTree)
    img:SetBrushFromTexture(tex, false)
    return img
end

-- Widgets made in the Shady Comm screen's own tree. A `kit` lives as long as one drawing of
-- the site: its buttons are asked every tick whether they are held down.
local function newKit(ui)
    local tree = ui.WidgetTree
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local player = World.player()
    local pc = player:GetController()
    -- (held by a button of its own, never shown)
    local tabClass = kept("class:tab", function() return asset(TAB) end, function(class) return lib:Create(player, class, pc) end)
    local kit = { buttons = {}, ui = ui, live = {} }
    -- (the fonts are set on copies of one of the screen's own text blocks' font)
    local proto = nil
    pcall(function() proto = ui.txtCurUserHeading end)
    if not valid(proto) then
        local function firstText(w, depth)
            if w:GetClass():GetFName():ToString() == "TextBlock" then return w end
            if depth > 12 then return nil end
            local n = 0
            pcall(function() n = w:GetChildrenCount() end)
            for i = 0, (n or 0) - 1 do
                local hit = firstText(w:GetChildAt(i), depth + 1)
                if hit then return hit end
            end
            return nil
        end
        proto = firstText(tree.RootWidget, 0)
    end
    local fontCache = {}

    function kit.new(kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end

    -- (held by a text of its own in that font)
    local function fontObject(name)
        return kept("font:" .. name, function() return asset(string.format(FONT, name, name)) end, function(object)
            local t = kit.new("TextBlock")
            local f = proto.Font
            f.FontObject = object
            t:SetFont(f)
            return t
        end)
    end

    function kit.text(str, size, color, font, center)
        local t = kit.new("TextBlock")
        pcall(function()
            local f = proto.Font
            local name = FONTS[font or "regular"] or FONTS.regular
            if fontCache[name] == nil then fontCache[name] = fontObject(name) or false end
            if fontCache[name] then f.FontObject = fontCache[name] end
            f.Size = math.floor(size + 0.5)
            t:SetFont(f)
        end)
        t:SetColorAndOpacity({ SpecifiedColor = color or C.text, ColorUseRule = 0 })
        t:SetText(FText(str))
        if center then pcall(function() t:SetJustification(1) end) end
        t:SetVisibility(NO_HIT)
        return t
    end

    function kit.box(color, child, l, t, r, b)
        local x = kit.new("Border")
        x:SetBrushColor(color)
        if l then x:SetPadding({ Left = l, Top = t or l, Right = r or l, Bottom = b or t or l }) end
        if child then x:AddChild(child) end
        return x
    end

    function kit.sized(child, w, h)
        local s = kit.new("SizeBox")
        if w then s:SetWidthOverride(w) end
        if h then s:SetHeightOverride(h) end
        if child then s:AddChild(child) end
        return s
    end

    -- A picture fitted into w x h with its own proportions, in the middle of that room.
    function kit.image(res, w, h, tint)
        local img = kit.new("Image")
        local iw, ih = w, h
        pcall(function()
            local sx, sy = res:Blueprint_GetSizeX(), res:Blueprint_GetSizeY()
            if sx > 0 and sy > 0 then
                local f = math.min(w / sx, h / sy)
                iw, ih = math.floor(sx * f + 0.5), math.floor(sy * f + 0.5)
            end
        end)
        pcall(function()
            img:SetBrushFromTexture(res, false)
            img.Brush.ImageSize = { X = iw, Y = ih }
        end)
        if tint then pcall(function() img:SetColorAndOpacity(tint) end) end
        img:SetVisibility(NO_HIT)
        local over = kit.new("Overlay")
        local slot = over:AddChildToOverlay(kit.sized(img, iw, ih))
        slot:SetHorizontalAlignment(2)
        slot:SetVerticalAlignment(2)
        return kit.sized(over, w, h)
    end

    -- Children into a box: `kind` "V" or "H"; each item is a widget or { widget, pad = {l,t,r,b}, fill = n, align = {h, v} }.
    function kit.stack(kind, items)
        local box = kit.new(kind == "V" and "VerticalBox" or "HorizontalBox")
        for _, entry in ipairs(items) do
            -- (a widget itself, or a Lua table around one: asking a widget for a field it does
            -- not have gives back an empty object, not nil)
            local it = type(entry) == "table" and entry or { widget = entry }
            local w = it.widget
            if w then
                local slot = kind == "V" and box:AddChildToVerticalBox(w) or box:AddChildToHorizontalBox(w)
                if it.pad then slot:SetPadding({ Left = it.pad[1], Top = it.pad[2], Right = it.pad[3], Bottom = it.pad[4] }) end
                if it.fill then slot:SetSize({ SizeRule = 1, Value = it.fill }) end
                if it.align then
                    if it.align[1] then slot:SetHorizontalAlignment(it.align[1]) end
                    if it.align[2] then slot:SetVerticalAlignment(it.align[2]) end
                end
            end
        end
        return box
    end

    -- An invisible button over `visual`; `onClick`. Hover changes `hoverBox` to `hoverColor`.
    function kit.click(visual, onClick, hoverBox, hoverColor, label)
        local over = kit.new("Overlay")
        local vs = over:AddChildToOverlay(visual)
        vs:SetHorizontalAlignment(0)
        vs:SetVerticalAlignment(0)
        local w = lib:Create(player, tabClass, pc)
        pcall(function() w.txtBtnName:SetVisibility(COLLAPSED) end)
        pcall(function() w.btnShow:SetRenderOpacity(0) end)
        pcall(function()
            local slot = w.btnShow.Slot
            slot:SetSize({ SizeRule = 1, Value = 1 })
            slot:SetHorizontalAlignment(0)
            slot:SetVerticalAlignment(0)
            slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        pcall(function()
            local rowSlot = w.btnShow:GetParent().Slot
            rowSlot:SetAutoSize(false)
            rowSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            rowSlot:SetAlignment({ X = 0, Y = 0 })
            rowSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        local s = over:AddChildToOverlay(w)
        s:SetHorizontalAlignment(0)
        s:SetVerticalAlignment(0)
        local base = nil
        if hoverBox then pcall(function() base = hoverBox.BrushColor end) end
        kit.buttons[#kit.buttons + 1] = { w = w, fn = onClick, box = hoverBox, hover = hoverColor, base = base, label = label }
        return over
    end

    -- A button in the site's look: orange frame (filled when `strong`), label.
    function kit.button(label, onClick, strong, size, enabledFlag)
        local on = enabledFlag ~= false
        local fg = strong and C.white or (on and C.orangeText or C.dim)
        local inner = kit.box(strong and (on and C.orange or C.line) or C.card, kit.text(label, size or 15, fg, "semi", true), 18, 5, 18, 5)
        local frame = kit.box(on and C.orange or C.line, inner, LINE)
        if not on then return frame end
        return kit.click(frame, onClick, inner, strong and C.orangeHover or C.hover, "btn:" .. label)
    end

    return kit
end

local picture   -- (below)

-- The picture of listing `l` (its rolled one; a game icon or a picture of the mod).
local function iconOf(l)
    local pic = tostring(l.pic or "tex:bagPowder")
    local kind, name = pic:match("^(%a+):(.+)$")
    if kind == "png" then return picture(name) end
    name = name or "bagPowder"
    return kept("tex:" .. name, function() return asset(string.format(ICON, name, name)) end, holdTexture)
end

-- The market's and the vendors' pictures (assets/demos/<name>.png). The engine throws a
-- loaded picture away once nothing of the game's holds it, and a pointer kept here would
-- still look valid afterwards (see coop/lotto.lua): while the site is open a picture is
-- read once and held there (see `kept`); otherwise it is read from its file every time.
local PICTURES = Core.MOD_DIR .. "/assets/demos/"
local function readPicture(name)
    local ok, made = pcall(function()
        local KRL = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        return KRL:ImportFileAsTexture2D(World.player() or KRL, PICTURES .. name .. ".png")
    end)
    if ok and valid(made) then return made end
    return nil
end
picture = function(name)
    return kept("png:" .. name, function() return readPicture(name) end, holdTexture) or asset(FIGURE)
end

local function vendorPic(v) return picture(v.key) end

---------------------------------------------------------------- the site

local view = { page = "list", qty = 50 }

local function myLevel()
    local l = 1
    pcall(function() l = tonumber(Core.find("statisticsManager_C").playerLevel) or 1 end)
    return l
end

-- From the level in the options on; Demos.gate, where a module sets it, decides instead
-- (true or false; nil leaves it to the level): in the Bends the market is reached by an invite.
local function open()
    if not enabled() then return false end
    local by = nil
    if Demos.gate then pcall(function() by = Demos.gate() end) end
    if by ~= nil then return by == true end
    return myLevel() >= unlockLevel()
end
-- True while the market is open to this player (its row is in Shady Comm's contact list).
Demos.isOpen = open
-- The world's number the market is rolled from (nil while a guest has not been told it).
function Demos.worldId()
    local s = worldSeed()
    if s == "?" or s == "solo" then return nil end
    return s
end

local function ordersShown()
    local r = record()
    local out = {}
    for _, o in ipairs(r.orders or {}) do out[#out + 1] = o end
    for _, p in ipairs(pending) do
        out[#out + 1] = { n = 0, by = myId(), v = p.v, lines = { { title = p.title, g = p.g } }, g = p.g, ptc = p.ptc, st = "sent" }
    end
    for _, inv in ipairs(Demos.dues()) do
        for _, gr in ipairs(inv.groups) do
            local lines = {}
            for _, ln in ipairs(gr.lines) do lines[#lines + 1] = { title = ln.l.title, g = ln.g } end
            out[#out + 1] = { n = 0, by = myId(), v = gr.vi, lines = lines, g = gr.grams, ptc = gr.total, st = "pay" }
        end
    end
    return out
end

-- (a guest counts on from when it was last told the time left of that order)
local function leftNow(o)
    local left = tonumber(o.left) or 0
    if not hosting() and o.at then
        local now = worldSeconds()
        if now and now >= o.at then left = math.max(0, left - (now - o.at)) end
    end
    return left
end

local draw   -- (below)

-- (`extra` names the category, vendor or listing; the listings page shows only the
-- category it is given, and every listing without one)
local function go(page, extra)
    extra = extra or {}
    view.page = page
    if page == "list" then view.cat = extra.cat end
    if extra.vendor then view.vendor = extra.vendor end
    if extra.item then view.item = extra.item end
    if page == "item" then view.qty = 50 end
    if page == "vendor" and view.vendor then view.fb = view.vendor end
    Demos.flash = nil
    if site then site.dirty = true end
end

---------------------------------------------------------------- the account

-- The name a player has on the market. It is asked for once, the first time the market is
-- opened, and kept on this computer (beside the player's file of looks and tags), so it is
-- the same in every world and every session.
Demos.NAME = { min = 3, max = 16 }
Demos.signup = { text = "", note = nil, done = nil, typing = false }
Demos.pages = {}
do
local account = nil
local function accountPath()
    local base = os.getenv("LOCALAPPDATA")
    local dir = base and (base:gsub("\\", "/") .. "/DrugDealerSimulator/Saved/SaveGames") or Core.MOD_DIR
    return string.format("%s/ddsmp_market%s.json", dir, Core.instance and ("_" .. Core.instance) or "")
end
local function loadAccount()
    if account then return account end
    account = {}
    local f = io.open(accountPath(), "rb")
    if f then
        local ok, data = pcall(Net.json.decode, f:read("a"))
        f:close()
        if ok and type(data) == "table" then account = data end
    end
    return account
end
local function saveAccount()
    local f = io.open(accountPath(), "wb")
    if not f then return false end
    f:write(Net.json.encode(account or {}))
    f:close()
    return true
end
function Demos.name()
    local n = loadAccount().name
    return type(n) == "string" and n ~= "" and n or nil
end
local function goodName(text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #text < Demos.NAME.min or #text > Demos.NAME.max or not text:match("^[%w_%-]+$") then return nil end
    return text
end
function Demos.setName(text)
    local n = goodName(text)
    if not n then return false end
    loadAccount().name = n
    saveAccount()
    return true
end
-- The member's picture: one of the market's own (assets/demos/avatar1..9.png) or, the tenth,
-- the player's tag. Kept with the name.
Demos.PICTURES = 9
function Demos.pictureIndex()
    local n = tonumber(loadAccount().pic) or 1
    return (n >= 1 and n <= Demos.PICTURES + 1) and math.floor(n) or 1
end
function Demos.setPicture(n)
    n = tonumber(n)
    if not n or n < 1 or n > Demos.PICTURES + 1 then return false end
    loadAccount().pic = math.floor(n)
    saveAccount()
    return true
end
function Demos.since(day)
    local a = loadAccount()
    if day and not a.day then
        a.day = day
        saveAccount()
    end
    return tonumber(a.day)
end
function Demos.forgetName()
    loadAccount().name = nil
    saveAccount()
    Demos.signup.text, Demos.signup.done, Demos.signup.note = "", nil, nil
end
end

local function header(k, bare)
    local tabs = { { "Listings", "list" }, { "Vendors", "vendors" }, { "Cart", "cart" }, { "Your orders", "orders" }, { "Feedback", "feedback" } }
    if bare then
        -- (the welcome page: the name alone)
        local name = k.stack("H", {
            k.text("DEM", 40, C.white, "brand"), k.text("O", 40, C.orangeText, "brand"), k.text("S", 40, C.white, "brand"),
            { widget = k.text("market", 16, C.soft), pad = { 16, 18, 0, 0 } },
        })
        return k.stack("V", { k.box(C.head, k.stack("V", { { widget = name, pad = { 28, 10, 0, 14 } } })), k.box(C.line, k.sized(nil, nil, 1)) })
    end
    local mine = 0
    for _, o in ipairs(ordersShown()) do if o.by == myId() and o.st ~= "done" then mine = mine + 1 end end
    local items = {}
    for _, t in ipairs(tabs) do
        local on = view.page == t[2] or (t[2] == "list" and view.page == "item") or (t[2] == "vendors" and view.page == "vendor")
        local off = t[2] == "feedback" and not VENDORS[view.fb or 0]
        local label = k.stack("H", {
            k.text(t[1], 17, on and C.orangeText or (off and C.dim or C.text), on and "semi" or "regular"),
            (t[2] == "orders" and mine > 0) and { widget = k.text(tostring(mine), 17, C.orangeText, "semi"), pad = { 5, 0, 0, 0 } }
                or ((t[2] == "cart" and #cart > 0) and { widget = k.text(tostring(#cart), 17, C.orangeText, "semi"), pad = { 5, 0, 0, 0 } } or nil),
        })
        local under = k.box(on and C.orange or C.head, k.sized(nil, nil, 3))
        local col = k.stack("V", { { widget = label, pad = { 18, 8, 18, 8 } }, { widget = under } })
        local bg = k.box(C.head, col)
        items[#items + 1] = off and bg or k.click(bg, function() go(t[2]) end, nil, nil, "tab:" .. t[2])
    end
    -- (at the right edge: who is logged in beside the name of the market, the wallet beside the tabs)
    items[#items + 1] = { widget = k.sized(nil, 1, 1), fill = 1 }
    items[#items + 1] = { widget = k.stack("H", {
        k.text("Wallet ", 16, C.text),
        k.text(string.format("%.2f PTC", wallet()), 16, C.white, "semi"),
        { widget = k.text(string.format("(1 PTC = $%s)", money(rate())), 14, C.soft), pad = { 6, 1, 0, 0 } },
    }), pad = { 30, 9, 28, 0 } }
    local who = Demos.name()
    local brand = k.stack("H", {
        k.text("DEM", 40, C.white, "brand"), k.text("O", 40, C.orangeText, "brand"), k.text("S", 40, C.white, "brand"),
        { widget = k.text("market", 16, C.soft), pad = { 16, 18, 0, 0 } },
        { widget = k.sized(nil, 1, 1), fill = 1 },
        -- (kept at the top of the tall row, as high as its own line: the picture sits at the middle of the name)
        who and { widget = k.click(k.stack("H", { { widget = k.text("Logged in as ", 16, C.text), align = { nil, 2 } },
            { widget = k.text(who, 16, view.page == "profile" and C.orangeText or C.white, "semi"), align = { nil, 2 } },
            { widget = Demos.pages.picture(k, Demos.pictureIndex(), 24), pad = { 10, 0, 0, 0 }, align = { nil, 2 } } }), function() go("profile") end, nil, nil, "profile"),
            pad = { 0, 16, 28, 0 }, align = { nil, 1 } } or nil,
    })
    local col = k.stack("V", { { widget = brand, pad = { 28, 10, 0, 0 } }, { widget = k.stack("H", items), pad = { 12, 4, 0, 0 } } })
    return k.stack("V", { k.box(C.head, col), k.box(C.line, k.sized(nil, nil, 1)) })
end

-- Every vendor has a code of their own in the market's addresses (and every listing one), the
-- same for everybody in a world.
local function code(...)
    local h = hash(table.concat({ worldSeed(), ... }, "|"))
    local out = {}
    for _ = 1, 6 do
        local d = h % 36
        out[#out + 1] = string.sub("0123456789abcdefghijklmnopqrstuvwxyz", d + 1, d + 1)
        h = h // 36 + (d + 7) * 1103
    end
    return table.concat(out)
end

local function addressBar(k)
    local path = ({ list = "listings", vendors = "vendors", orders = "orders", cart = "cart", register = "register" })[view.page] or ""
    if view.page == "profile" then path = "u/" .. tostring(Demos.name() or "") end
    if view.page == "vendor" and VENDORS[view.vendor or 0] then path = code("v", VENDORS[view.vendor].key)
    elseif view.page == "feedback" and VENDORS[view.fb or 0] then path = code("v", VENDORS[view.fb].key) .. "/feedback"
    elseif view.page == "item" then
        local l = listingOf(view.item or "")
        path = l and (code("v", VENDORS[l.v].key) .. "/listing/" .. code("l", l.key, market.day)) or "listing"
    end
    local url = k.box(C.url, k.text("demos3kq7vbxwz.onion/" .. path, 13, C.text, "light"), 12, 3, 12, 3)
    return k.box(C.bar, url, 14, 5, 14, 5)
end

local function sidebar(k, list)
    local counts, byVendor = {}, {}
    for _, l in ipairs(list) do
        local c = PRODUCTS[l.p].cat
        counts[c] = (counts[c] or 0) + 1
    end
    local rows = { k.box(C.orange, k.text("Categories", 18, C.white, "semi"), 14, 8, 14, 8) }
    for _, c in ipairs(CATEGORIES) do
        local n = counts[c] or 0
        local on = view.cat == c
        local row = k.stack("H", { k.text(c, 16, n > 0 and C.orangeText or C.dim, (on or n > 0) and "semi" or "regular"),
            { widget = k.text(tostring(n), 15, C.soft), pad = { 9, 1, 0, 0 } } })
        local bg = k.box(on and C.line or C.card, row, 14, 6, 14, 6)
        rows[#rows + 1] = n > 0 and k.click(bg, function() go("list", { cat = c }) end, bg, C.hover, "cat:" .. c) or bg
    end
    local cats = k.box(C.line, k.box(C.card, k.stack("V", rows), 0, 0, 0, 6), LINE)
    local vrows = { k.box(C.orange, k.text("Vendors", 18, C.white, "semi"), 14, 8, 14, 8) }
    for i, v in ipairs(VENDORS) do
        local row = k.stack("H", { k.image(vendorPic(v), 24, 24), { widget = k.text(v.key, 16, C.orangeText), pad = { 9, 1, 0, 0 } },
            { widget = k.text(string.format("%.1f", v.rating), 14, C.soft), pad = { 7, 3, 0, 0 } } })
        local bg = k.box(C.card, row, 14, 5, 14, 5)
        vrows[#vrows + 1] = k.click(bg, function() go("vendor", { vendor = i }) end, bg, C.hover, "vendor:" .. v.key)
    end
    local vends = k.box(C.line, k.box(C.card, k.stack("V", vrows), 0, 0, 0, 6), LINE)
    return k.sized(k.stack("V", { cats, { widget = vends, pad = { 0, 14, 0, 0 } } }), 270, nil)
end

local function card(k, l, idx)
    local p, v = PRODUCTS[l.p], VENDORS[l.v]
    local unit, usd = unitPrice(l)
    local left = l.stock - soldOf(l.key)
    local tag = nil
    if left <= 0 then tag = { "sold out", C.line, C.soft }
    elseif left <= 300 then tag = { "few left", C.amberBg, C.amber }
    elseif not market.before[l.key] then tag = { "new", C.greenBg, C.green } end
    local catRow = k.stack("H", { k.text(p.cat, 15, C.text),
        tag and { widget = k.box(tag[2], k.text(tag[1], 12, tag[3]), 6, 1, 6, 1), pad = { 6, 1, 0, 0 } } or nil })
    -- (three areas over the card, top to bottom: the listing, its vendor, the listing; the
    -- whole card lights up over any of them)
    local inner = k.box(C.card, nil, 12, 10, 12, 12)
    local function area(items, fn, label)
        local box = k.box(C.clear, k.stack("V", items))
        return k.click(box, fn, inner, C.hover, label)
    end
    local open = function() go("item", { item = l.key }) end
    local top = area({
        { widget = k.text(l.title, 17, C.white, "semi", true), align = { 2 } },
        { widget = k.box(C.pic, k.image(iconOf(l), 72, 72), 18, 9, 18, 9), pad = { 0, 7, 0, 5 }, align = { 2 } },
        { widget = catRow, align = { 2 } },
    }, open, "card:" .. idx)
    local who = area({ { widget = k.text(v.key, 15, C.orangeText, nil, true), align = { 2 } } }, function() go("vendor", { vendor = l.v }) end, "cardvendor:" .. idx)
    local bottom = area({
        { widget = k.stack("H", { k.text(starText(l.stars), 13, C.star), { widget = k.text(string.format("(%d)", l.n), 13, C.soft), pad = { 4, 0, 0, 0 } } }), align = { 2 } },
        { widget = k.text(string.format("%.2f PTC / g", unit), 19, C.white, nil, true), pad = { 0, 4, 0, 0 }, align = { 2 } },
        { widget = k.text(string.format("$%.2f / g", usd), 13, C.soft, nil, true), align = { 2 } },
        { widget = k.button("Buy now", open, false, 15, left > 0), pad = { 0, 8, 0, 0 }, align = { 2 } },
    }, open, "cardbuy:" .. idx)
    inner:AddChild(k.stack("V", { top, who, bottom }))
    return k.box(C.line, inner, LINE)
end

-- A window too narrow for the pages as they are drawn for 16:9 and 16:10 (4:3, 5:4).
function Demos.pages.narrow() return (require("coop.screen").units()) < 1560 end

local function grid(k, list)
    local rows = {}
    local n = Demos.pages.narrow() and 2 or 3
    for r = 0, math.ceil(#list / n) - 1 do
        local cells = {}
        for c = 1, n do
            local l = list[r * n + c]
            cells[#cells + 1] = { widget = l and card(k, l, r * n + c) or k.new("Spacer"), fill = 1, pad = { c > 1 and 16 or 0, 0, 0, 0 } }
        end
        if list[r * n + 1] then rows[#rows + 1] = { widget = k.stack("H", cells), pad = { 0, r > 0 and 16 or 0, 0, 0 } } end
    end
    return k.stack("V", rows)
end

local function feedbackOf(vi)
    view.fb = vi
    go("feedback")
end

-- A vendor's stars and rating: opens their feedback.
local function vendorStars(k, vi, starSize, size, after, color, label)
    local v = VENDORS[vi]
    local row = k.stack("H", { k.text(starText(v.rating), starSize, C.star),
        { widget = k.text(string.format("%.1f", v.rating) .. (after or ""), size, color or C.text), pad = { 6, 0, 0, 0 } } })
    return k.click(row, function() feedbackOf(vi) end, nil, nil, (label or "vstars:") .. v.key)
end

local function vendorLink(k, vi, size, label)
    local v = VENDORS[vi]
    if not v then return k.text("?", size, C.orangeText) end
    return k.click(k.text(v.key, size, C.orangeText), function() go("vendor", { vendor = vi }) end, nil, nil, (label or "vlink:") .. v.key)
end

local function pageTitle(k, text) return { widget = k.text(text, 27, C.white, "semi"), pad = { 0, 0, 0, 12 } } end

local function listPage(k, list)
    local shown = {}
    for _, l in ipairs(list) do
        if not view.cat or PRODUCTS[l.p].cat == view.cat then shown[#shown + 1] = l end
    end
    local items = { pageTitle(k, view.cat or "Listings") }
    if Demos.welcome and Demos.name() then table.insert(items, 1, Demos.pages.strip(k)) end
    if #shown == 0 then items[#items + 1] = k.text("Nothing listed.", 16, C.soft)
    else items[#items + 1] = grid(k, shown) end
    return k.stack("V", items)
end

local function reviewRows(k, reviews, withTitle)
    local rows = {}
    for _, r in ipairs(reviews) do
        local cells = { k.sized(k.text(starText(r.s), 14, C.star), 96, nil) }
        cells[#cells + 1] = { widget = k.text('"' .. r.text .. '"', 15, C.text), fill = 1 }
        if r.item then cells[#cells + 1] = k.sized(k.text(r.item, 14, C.soft), Demos.pages.narrow() and 285 or 330, nil) end
        cells[#cells + 1] = k.sized(k.text("buyer " .. r.buyer .. " · " .. r.age, 14, C.soft), 190, nil)
        local row = k.box(C.card, k.stack("H", cells), 16, 7, 16, 7)
        rows[#rows + 1] = { widget = k.box(C.line, row, 0, 0, 0, 1) }
    end
    return rows
end

local function feedbackBox(k, reviews, withTitle, noHeading)
    local items = {}
    if not noHeading then items = { k.box(C.card, k.text("Feedback", 17, C.white, "semi"), 16, 9, 16, 9), k.box(C.line, k.sized(nil, nil, 1)) } end
    for _, r in ipairs(reviewRows(k, reviews, withTitle)) do items[#items + 1] = r end
    return k.box(C.line, k.stack("V", items), LINE)
end

local function itemPage(k, list)
    local l = nil
    for _, x in ipairs(list) do if x.key == view.item then l = x end end
    if not l then
        view.page = "list"
        return listPage(k, list)
    end
    local p, v = PRODUCTS[l.p], VENDORS[l.v]
    view.fb = l.v
    local unit, usd = unitPrice(l)
    local stockLeft = math.max(0, l.stock - soldOf(l.key))
    view.qty = math.max(1, math.min(math.max(1, stockLeft), math.floor(view.qty or 50)))
    local inCart = cartGrams(l.key)
    local room = math.max(0, stockLeft - inCart)
    local total = round(unit * view.qty, 2)
    local have = wallet()
    local canAdd = room >= view.qty
    local r = record()
    local already = 0
    for _, c in ipairs(cart) do
        local x = listingOf(c.key)
        if x and x.v == l.v then already = already + c.g end
    end
    local hours = deliveryHours(l.v, already + view.qty, (r.seq or 0) + #pending + 1)
    local function kv(label, value)
        local row = k.stack("H", { k.sized(k.text(label, 16, C.soft), 150, nil), { widget = value, fill = 1 } })
        return { widget = k.stack("V", { { widget = row, pad = { 0, 6, 0, 6 } }, k.box(C.line, k.sized(nil, nil, 1)) }) }
    end
    local function step(label, delta)
        local b = k.box(C.pic, k.text(label, 16, C.white, "semi", true), 12, 2, 12, 2)
        return k.click(k.box(C.line, b, LINE), function() view.qty = view.qty + delta if site then site.dirty = true end end, b, C.hover, "qty:" .. label)
    end
    local presets = {}
    for _, g in ipairs({ 10, 50, 100, 250 }) do
        local t = k.text(g .. " g", 14, view.qty == g and C.white or C.orangeText)
        presets[#presets + 1] = { widget = k.click(t, function() view.qty = g if site then site.dirty = true end end, nil, nil, "preset:" .. g), pad = { 10, 2, 0, 0 } }
    end
    -- (the amount can be typed: while the field has the keyboard nothing is drawn anew, and
    -- when the typing ends it is brought within what is left)
    local edit = k.new("EditableText")
    pcall(function()
        local style = edit.WidgetStyle
        style.Font = k.text("0", 16, C.white, "semi").Font
        style.ColorAndOpacity = { SpecifiedColor = C.white, ColorUseRule = 0 }
    end)
    pcall(function() edit.SelectAllTextWhenFocused = true end)
    pcall(function() edit.Justification = 1 end)
    edit:SetText(FText(tostring(view.qty)))
    local field = k.stack("H", { { widget = k.sized(edit, 46, nil), align = { nil, 2 } }, { widget = k.text("g", 16, C.white, "semi"), align = { nil, 2 }, pad = { 2, 0, 0, 0 } } })
    local qtyRow = k.stack("H", joined(
        { step("-", view.qty >= 100 and -10 or -1), { widget = k.box(C.line, k.box(C.field, k.sized(field, 80, nil), 8, 2, 8, 2), LINE), pad = { 6, 0, 6, 0 } },
            step("+", view.qty >= 100 and 10 or (view.qty >= 10 and 5 or 1)) }, presets))
    local price = k.stack("H", { k.text(string.format("%.2f PTC / g", unit), 16, C.white), { widget = k.text(string.format("($%.2f)", usd), 16, C.soft), pad = { 8, 0, 0, 0 } } })
    local totalText = k.text(string.format("%.2f PTC", total), 16, total <= have + 1e-6 and C.white or C.red, "semi")
    local totalRest = k.text(string.format("($%s) · wallet %.2f PTC", money(total * rate()), have), 16, C.soft)
    local totalRow = k.stack("H", { totalText, { widget = totalRest, pad = { 8, 0, 0, 0 } } })
    k.qty = { edit = edit, max = math.max(1, room), unit = unit, total = totalText, rest = totalRest }
    local buyLabel = stockLeft <= 0 and "Sold out" or "Add to cart"
    local info = k.stack("V", {
        k.text(l.title, 27, C.white, "semi"),
        { widget = k.stack("H", { k.text("sold by ", 14, C.soft), vendorLink(k, l.v, 14), { widget = vendorStars(k, l.v, 13, 14, nil, C.soft, "itemvstars:"), pad = { 6, 1, 0, 0 } },
            { widget = k.text("· listing", 14, C.soft), pad = { 4, 0, 0, 0 } }, { widget = k.text(starText(l.stars), 13, C.star), pad = { 6, 1, 0, 0 } },
            { widget = k.text(string.format("%.1f (%d)", l.stars, l.n), 14, C.soft), pad = { 4, 0, 0, 0 } } }), pad = { 0, 2, 0, 10 } },
        kv("Price", price),
        kv("Quantity", qtyRow),
        kv("Delivery", k.text(string.format("dead drop, ready in about %d h · shipping $%d", math.floor(hours + 0.5), shipUsd()), 16, C.text)),
        kv("Total", totalRow),
        { widget = k.stack("H", { k.button(buyLabel, function()
            local ok = Demos.cartAdd(l, view.qty)
            Demos.flash = not ok and "Not that much left" or nil
            if site then site.dirty = true end
        end, true, 16, canAdd and stockLeft > 0),
            inCart > 0 and { widget = k.text(string.format("%d g in your cart", inCart), 15, C.green), pad = { 14, 5, 0, 0 } } or nil,
            inCart > 0 and { widget = k.click(k.text("View cart", 15, C.orangeText), function() go("cart") end, nil, nil, "viewcart"), pad = { 12, 5, 0, 0 } } or nil,
            Demos.flash and { widget = k.text(Demos.flash, 15, C.red), pad = { 14, 5, 0, 0 } } or nil }), pad = { 0, 14, 0, 0 } },
    })
    local pic = k.box(C.line, k.box(C.pic, k.image(iconOf(l), 150, 150), 30, 30, 30, 30), LINE)
    local crumbs = k.stack("H", { k.click(k.text("Listings", 14, C.orangeText), function() go("list") end, nil, nil, "crumb"),
        k.text(" › " .. p.cat .. " › " .. (p.strain and STRAINS[p.strain] or p.sub), 14, C.soft) })
    return k.stack("V", {
        { widget = crumbs, pad = { 0, 0, 0, 10 } },
        k.stack("H", { pic, { widget = k.box(C.line, k.box(C.card, info, 22, 16, 22, 18), LINE), fill = 1, pad = { 18, 0, 0, 0 } } }),
        { widget = feedbackBox(k, l.reviews), pad = { 0, 16, 0, 0 } },
    })
end

local function vendorOrders(v, day)
    return v.orders + math.max(0, day % 400) * 3
end

local function vendorPage(k, list, day)
    local v = VENDORS[view.vendor or 1] or VENDORS[1]
    local mine = {}
    for _, l in ipairs(list) do
        if VENDORS[l.v] == v then mine[#mine + 1] = l end
    end
    local stat = function(n, label) return k.stack("V", { { widget = k.text(n, 23, C.white, "semi"), align = { 2 } }, { widget = k.text(label, 13, C.soft), align = { 2 } } }) end
    local prof = k.stack("H", {
        k.image(vendorPic(v), 84, 84),
        { widget = k.stack("V", { k.text(v.key, 29, C.orangeText, "semi"),
            k.stack("H", { vendorStars(k, v.index, 15, 16, nil, C.text, "profstars:"), { widget = k.text("· PGP verified", 16, C.text), pad = { 4, 0, 0, 0 } } }),
            { widget = k.text(tagline(v, day), 15, C.soft), pad = { 0, 2, 0, 0 } } }),
            pad = { 18, 6, 0, 0 } },
        { widget = stat(money(vendorOrders(v, day)), "orders"), pad = { 48, 10, 0, 0 } },
        { widget = stat(tostring(#mine), "listings"), pad = { 34, 10, 0, 0 } },
        { widget = stat(string.format("%d%%", math.floor(60 + (v.rating - 3) * 19.5)), "positive"), pad = { 34, 10, 0, 0 } },
    })
    local items = { { widget = k.box(C.line, k.box(C.card, prof, 18, 14, 18, 14), LINE), pad = { 0, 0, 0, 16 } } }
    if #mine > 0 then items[#items + 1] = grid(k, mine) end
    items[#items + 1] = { widget = feedbackBox(k, history(view.vendor or 1, day, 5)), pad = { 0, 16, 0, 0 } }
    return k.stack("V", items)
end

local function vendorsPage(k, day)
    local rows = { pageTitle(k, "Vendors") }
    for r = 0, 1 do
        local cells = {}
        for c = 1, 2 do
            local i = r * 2 + c
            local v = VENDORS[i]
            -- (the card opens the vendor's page; their stars open their feedback)
            local inner = k.box(C.card, nil, 16, 13, 16, 13)
            local open = function() go("vendor", { vendor = i }) end
            local function area(widget, fn, label) return k.click(k.box(C.clear, widget), fn, inner, C.hover, label) end
            local col = k.stack("V", {
                area(k.text(v.key, 21, C.orangeText, "semi"), open, "vrow:" .. v.key),
                area(vendorStars(k, i, 13, 15, string.format(" · %s orders", money(vendorOrders(v, day))), C.text, "vrowstars:"), function() feedbackOf(i) end, "vrowfb:" .. v.key),
                area(k.text(tagline(v, day), 15, C.soft), open, "vrowtag:" .. v.key),
            })
            inner:AddChild(k.stack("H", { area(k.image(vendorPic(v), 64, 64), open, "vrowpic:" .. v.key), { widget = col, fill = 1, pad = { 16, 0, 0, 0 } } }))
            cells[#cells + 1] = { widget = k.box(C.line, inner, LINE), fill = 1, pad = { c > 1 and 16 or 0, 0, 0, 0 } }
        end
        rows[#rows + 1] = { widget = k.stack("H", cells), pad = { 0, r > 0 and 16 or 0, 0, 0 } }
    end
    return k.stack("V", rows)
end

local function cartPage(k)
    local groups, sum = cartGroups()
    local items = { pageTitle(k, "Cart") }
    if #groups == 0 then
        items[#items + 1] = k.text("Your cart is empty.", 16, C.soft)
        return k.stack("V", items)
    end
    local function line(cells)
        return k.box(C.card, k.stack("H", cells), 16, 7, 16, 7)
    end
    for gi, gr in ipairs(groups) do
        local v = VENDORS[gr.vi]
        local rows = { k.box(C.card, k.stack("H", { k.image(vendorPic(v), 30, 30), { widget = vendorLink(k, gr.vi, 19, "cartvendor:"), pad = { 12, 3, 0, 0 } } }), 16, 9, 16, 9),
            k.box(C.line, k.sized(nil, nil, 1)) }
        for _, ln in ipairs(gr.lines) do
            rows[#rows + 1] = line({
                { widget = k.click(k.text(ln.l.title, 16, C.text), function() go("item", { item = ln.l.key }) end, nil, nil, "cartitem:" .. ln.l.key), fill = 1 },
                k.sized(k.text(ln.g .. " g", 16, C.text), 110, nil),
                k.sized(k.text(string.format("%.2f PTC", ln.ptc), 16, C.white), 140, nil),
                k.click(k.text("Remove", 15, C.orangeText), function() Demos.cartRemove(ln.l.key) if site then site.dirty = true end end, nil, nil, "remove:" .. ln.l.key),
            })
        end
        rows[#rows + 1] = line({ { widget = k.text(string.format("Shipping · dead drop%s, ready in about %d h", gr.areaName and (" in " .. gr.areaName) or "", math.floor(gr.hours + 0.5)), 16, C.soft), fill = 1 },
            k.sized(k.text(string.format("$%d", gr.ship > 0 and gr.shipUsd or 0), 16, C.soft), 110, nil), k.sized(k.text(string.format("%.2f PTC", gr.ship), 16, C.white), 140, nil),
            k.sized(nil, 62, nil) })
        -- where the package goes: any dead drop, or one in a part of town (a few names to a row)
        local areas = Demos.dropAreas()
        if #areas > 0 then
            local function choice(label, id)
                local on = gr.area == id
                return { widget = k.click(k.text(label, 15, on and C.white or C.orangeText, on and "semi" or "regular"), function()
                    Demos.askDrop(gr.vi, id)
                    if site then site.dirty = true end
                end, nil, nil, "drop:" .. gr.vi .. ":" .. tostring(id or "any")), pad = { 0, 0, 22, 0 } }
            end
            local cells = { choice("Any", nil) }
            for _, a in ipairs(areas) do cells[#cells + 1] = choice(a.name, a.id) end
            for at = 1, #cells, 7 do
                local part = {}
                for i = at, math.min(#cells, at + 6) do part[#part + 1] = cells[i] end
                rows[#rows + 1] = k.box(C.card, k.stack("H", part), 16, at == 1 and 4 or 0, 16, 7)
            end
        end
        rows[#rows + 1] = k.box(C.line, k.sized(nil, nil, 1))
        rows[#rows + 1] = line({ { widget = k.text("Subtotal", 16, C.white, "semi"), fill = 1 }, k.sized(k.text(gr.grams .. " g", 16, C.text), 110, nil),
            k.sized(k.text(string.format("%.2f PTC", gr.total), 16, C.white, "semi"), 140, nil), k.sized(nil, 62, nil) })
        items[#items + 1] = { widget = k.box(C.line, k.stack("V", rows), LINE), pad = { 0, gi > 1 and 16 or 0, 0, 0 } }
    end
    local have = wallet()
    local enough = sum <= have + 1e-6
    items[#items + 1] = { widget = k.stack("H", {
        k.text(string.format("Total %.2f PTC", sum), 19, enough and C.white or C.red, "semi"),
        { widget = k.text(string.format("($%s) · wallet %.2f PTC", money(sum * rate()), have), 16, C.soft), pad = { 10, 3, 0, 0 } },
    }), pad = { 0, 18, 0, 0 } }
    items[#items + 1] = { widget = k.stack("H", {
        k.button("Place order", function()
            local ok, why = Demos.checkout()
            if ok then go("orders") else Demos.flash = why == "stock" and "Sold out" or "Order not taken" end
            if site then site.dirty = true end
        end, true, 16, true),
        Demos.flash and { widget = k.text(Demos.flash, 15, C.red), pad = { 14, 5, 0, 0 } } or nil,
    }), pad = { 0, 12, 0, 0 } }
    return k.stack("V", items)
end

local function ordersPage(k, mine)
    local cols = { { "#", 120 }, { "Vendor", 180 }, { "Item", 300 }, { "Quantity", 120 }, { "Total", 140 }, { "Status", nil } }
    -- (on the member's page the list has the cards beside it: the status keeps the room it needs)
    if mine or Demos.pages.narrow() then cols = { { "#", 108 }, { "Vendor", 130 }, { "Item", 235 }, { "Quantity", 95 }, { "Total", 110 }, { "Status", nil } } end
    local function row(cells, bg, bottom)
        local items = {}
        for i, c in ipairs(cells) do
            items[#items + 1] = cols[i][2] and k.sized(c, cols[i][2], nil) or { widget = c, fill = 1 }
        end
        return { widget = k.box(C.line, k.box(bg, k.stack("H", items), 14, 8, 14, 8), 0, 0, 0, bottom and 1 or 0) }
    end
    local head = {}
    for _, c in ipairs(cols) do head[#head + 1] = k.text(c[1], 16, C.white, "semi") end
    local rows = { row(head, C.orange) }
    local list = ordersShown()
    local Colours = package.loaded["coop.colours"]
    local shown = 0
    for i = #list, 1, -1 do
        local o = list[i]
        if shown >= (mine and 14 or 9) then break end
        if not mine or o.by == myId() then
        shown = shown + 1
        local status, color = "", C.text
        if o.st == "pay" then status, color = "Waiting for payment", C.amber
        elseif o.st == "sent" then status, color = "Sent", C.amber
        elseif o.st == "prep" then status, color = "Being prepared · ready in about " .. duration(leftNow(o)), C.amber
        elseif o.st == "wait" then status, color = "Waiting at " .. tostring(o.dn or "a dead drop"), C.green
        else status, color = "Picked up", C.soft end
        local dot = C.soft
        pcall(function() if Colours then dot = Colours.of(o.by ~= myId() and o.by or nil) end end)
        local num = k.stack("H", { { widget = k.box(dot, k.sized(nil, 11, 11)), pad = { 0, 4, 8, 0 } },
            k.text(o.n > 0 and string.format("D-%04d", o.n) or "...", 15, C.text) })
        local statusText = k.text(status, 15, color, o.st == "wait" and "semi" or "regular")
        pcall(function() statusText.AutoWrapText = true end)
        pcall(function() statusText:SetAutoWrapText(true) end)
        if o.st == "prep" then k.live[#k.live + 1] = { text = statusText, order = o } end
        rows[#rows + 1] = row({ num, vendorLink(k, o.v, 15, "ordervendor:" .. i .. ":"), k.text(titleOfOrder(o), 15, C.text), k.text((o.g or 0) .. " g", 15, C.text),
            k.text(string.format("%.2f PTC", o.ptc or 0), 15, C.text), statusText }, C.card, true)
        end
    end
    local items = { pageTitle(k, mine and "Order history" or "Your orders") }
    if not mine then
        for _, inv in ipairs(Demos.dues()) do items[#items + 1] = Demos.pages.payment(k, inv) end
        if Demos.flash then items[#items + 1] = { widget = k.text(Demos.flash, 15, C.text), pad = { 0, 0, 0, 12 } } end
    end
    if shown == 0 then items[#items + 1] = k.text("No orders yet.", 16, C.soft)
    else items[#items + 1] = k.box(C.line, k.stack("V", rows), 1, 0, 1, 0) end
    return k.stack("V", items)
end

local function feedbackPage(k, list, day)
    local v = VENDORS[view.fb or 0]
    if not v then return k.stack("V", { pageTitle(k, "Feedback") }) end
    local who = k.stack("H", { k.image(vendorPic(v), 40, 40), { widget = k.text(v.key, 21, C.orangeText, "semi"), pad = { 12, 6, 0, 0 } },
        { widget = k.text(starText(v.rating), 15, C.star), pad = { 10, 10, 0, 0 } }, { widget = k.text(string.format("%.1f", v.rating), 16, C.text), pad = { 6, 9, 0, 0 } } })
    return k.stack("V", { pageTitle(k, "Feedback"), { widget = who, pad = { 0, 0, 0, 12 } }, feedbackBox(k, history(view.fb, day, 10), false, true) })
end

local function find(w, name, depth)
    if w:GetFName():ToString() == name then return w end
    if depth > 14 then return nil end
    local n = 0
    pcall(function() n = w:GetChildrenCount() end)
    for i = 0, (n or 0) - 1 do
        local hit = find(w:GetChildAt(i), name, depth + 1)
        if hit then return hit end
    end
    return nil
end

local function interface()
    local c = computer()
    local ui = nil
    pcall(function() ui = c and c.interface end)
    if not valid(ui) then return nil end
    local shown = false
    pcall(function() shown = ui:IsInViewport() end)
    return shown and ui or nil
end

-- The market asks a newcomer for an account, once: a name is typed, and a click on the
-- password field fills it in and makes the account. (Demos.welcome is set by whoever
-- invites: the page then says so, and the listings greet the new member.)
function Demos.pages.register(k)
    local signup = Demos.signup
    local edit = k.new("EditableText")
    pcall(function()
        local style = edit.WidgetStyle
        style.Font = k.text("0", 20, C.white).Font
        style.ColorAndOpacity = { SpecifiedColor = C.white, ColorUseRule = 0 }
    end)
    pcall(function() edit:SetHintText(FText("pick a name")) end)
    edit:SetText(FText(signup.text or ""))
    local function field(inner, on)
        return k.box(on and C.orange or C.line, k.box(C.field, k.sized(inner, 400, 28), 12, 8, 12, 8), LINE)
    end
    local dots = k.text(signup.done and string.rep("\226\128\162", 9) or "", 20, C.white)
    local pw = field(dots, signup.done ~= nil)
    local make = function()
        if signup.done then return end
        local typed = signup.text
        pcall(function() typed = edit:GetText():ToString() end)
        signup.text = typed
        if not Demos.setName(typed) then
            signup.note = string.format("%d to %d letters, digits, _ or -", Demos.NAME.min, Demos.NAME.max)
        else
            signup.note, signup.done = nil, os.clock()
            pcall(function() Demos.since(market.day) end)
        end
        if site then site.dirty = true end
    end
    local rows = {
        Demos.welcome and k.text("INVITE ACCEPTED", 15, C.soft, "light") or nil,
        { widget = k.text("Create your account", 36, C.white, "semi"), pad = { 0, 6, 0, 0 } },
        { widget = k.text("USERNAME", 14, C.soft, "light"), pad = { 0, 18, 0, 6 } },
        signup.done and field(k.text(Demos.name() or "", 20, C.white), false) or field(edit, true),
        { widget = k.text("PASSWORD", 14, C.soft, "light"), pad = { 0, 16, 0, 6 } },
        signup.done and pw or k.click(pw, make, nil, nil, "password"),
        { widget = k.stack("H", {
            k.button("Create account", make, signup.done ~= nil, 17, true),
            signup.done and { widget = k.text("logging in...", 15, C.soft), pad = { 14, 8, 0, 0 } } or nil,
            signup.note and { widget = k.text(signup.note, 15, C.red or C.amber), pad = { 14, 8, 0, 0 } } or nil,
        }), pad = { 0, 24, 0, 0 } },
    }
    local list = {}
    for _, r in ipairs(rows) do if r then list[#list + 1] = r end end
    k.signup = { edit = edit }
    local box = k.box(C.line, k.box(C.card, k.stack("V", list), 44, 36, 44, 38), LINE)
    return k.stack("H", { { widget = k.sized(nil, 1, 1), fill = 1 }, { widget = box, pad = { 0, 60, 0, 0 } }, { widget = k.sized(nil, 1, 1), fill = 1 } })
end

-- A member's picture as a widget, `size` across (the tenth is the player's tag).
function Demos.pages.picture(k, n, size)
    if n <= Demos.PICTURES then return k.image(picture("avatar" .. n), size, size) end
    -- (the tag: its round picture, as Shady's screens show a player)
    local res = nil
    pcall(function() res = package.loaded["coop.tags"].pictureOf() end)
    return k.image(res or picture("avatar1"), size, size)
end

-- The member's own page: picture and name, the pictures to pick from, the way to becoming a
-- vendor (not open yet), and every order the member has made.
function Demos.pages.profile(k)
    local INNER, PAD, CELL, GAP = 312, 24, 56, 8          -- 5 cells and 4 gaps are as wide as the card's inside
    local function card(inner)
        return { widget = k.box(C.line, k.box(C.card, k.sized(inner, INNER, nil), PAD, PAD, PAD, PAD), LINE), pad = { 0, 0, 0, 16 } }
    end
    local mine, spent = 0, 0
    for _, o in ipairs(ordersShown()) do
        if o.by == myId() and o.st ~= "pay" then mine, spent = mine + 1, spent + (tonumber(o.ptc) or 0) end
    end
    local since = Demos.since()
    local line = string.format("%d order%s \194\183 %.2f PTC spent", mine, mine == 1 and "" or "s", spent)
    local chosen = Demos.pictureIndex()
    local facts = {
        k.stack("H", { k.box(C.orange, Demos.pages.picture(k, chosen, 136), 2, 2, 2, 2) }),
        { widget = k.text(Demos.name() or "", 30, C.white, "semi"), pad = { 0, 12, 0, 0 } },
    }
    if since then facts[#facts + 1] = { widget = k.text("member since day " .. since, 14, C.soft), pad = { 0, 2, 0, 0 } } end
    facts[#facts + 1] = { widget = k.text(line, 14, C.soft), pad = { 0, 2, 0, 0 } }
    local who = card(k.stack("V", facts))
    -- (the tag last, and only when the player has one that can be shown)
    local count = Demos.PICTURES
    local hasTag = false
    pcall(function() hasTag = package.loaded["coop.tags"].pictureOf() ~= nil end)
    if hasTag then count = count + 1 end
    local rows = {}
    for r = 0, math.ceil(count / 5) - 1 do
        local cells = {}
        for c = 1, 5 do
            local n = r * 5 + c
            if n <= count then
                local on = n == chosen
                -- (a box without a padding of its own has the engine's: every one here is given its own)
                local cell = k.sized(k.box(on and C.orange or C.line, k.box(C.field, Demos.pages.picture(k, n, CELL - 4), 0, 0, 0, 0), 2, 2, 2, 2), CELL, CELL)
                cells[#cells + 1] = { widget = k.click(cell, function()
                    Demos.setPicture(n)
                    if site then site.dirty = true end
                end, nil, nil, "pic:" .. n), pad = { c > 1 and GAP or 0, 0, 0, 0 } }
            end
        end
        rows[#rows + 1] = { widget = k.stack("H", cells), pad = { 0, r > 0 and GAP or 0, 0, 0 } }
    end
    local pick = card(k.stack("V", { { widget = k.text("PROFILE PICTURE", 14, C.soft, "light"), pad = { 0, 0, 0, 10 } }, k.stack("V", rows) }))
    local vendor = card(k.stack("H", { k.button("Become a vendor", function() end, false, 17, false) }))
    local left = k.stack("V", { who, pick, vendor })
    if Demos.pages.narrow() then return k.stack("V", { left, { widget = ordersPage(k, true), pad = { 0, 12, 0, 0 } } }) end
    return k.stack("H", { left, { widget = ordersPage(k, true), fill = 1, pad = { 28, 0, 0, 0 } } })
end

-- An address for one payment, as the market would make one up.
function Demos.pages.address()
    local set = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
    local out = { "PT" }
    for _ = 1, 32 do
        local i = math.random(#set)
        out[#out + 1] = set:sub(i, i)
    end
    return table.concat(out)
end

-- Above the orders, one for every order that waits for its payment: the sum, how long it
-- still waits, and where to send it.
function Demos.pages.payment(k, inv)
    local sum = k.stack("H", {
        k.text(string.format("%.2f PTC", inv.total), 29, C.white, "semi"),
        { widget = k.text(string.format("($%s)", money(inv.total * rate())), 16, C.soft), pad = { 10, 0, 0, 5 }, align = { nil, 3 } },
    })
    local wait = k.text(duration(inv.left), 15, C.soft)
    k.due = k.due or {}
    k.due[#k.due + 1] = { inv = inv, text = wait, shown = duration(inv.left) }
    local head = k.stack("H", { k.text("Waiting for payment", 16, C.amber, "semi"), { widget = wait, pad = { 12, 0, 0, 0 }, align = { nil, 3 } } })
    local left = k.stack("V", { head, sum })
    local address = k.box(C.line, k.box(C.page, k.text(inv.addr, 17, C.white), 16, 6, 16, 7), 1)
    local right = k.stack("V", { k.text("Pay to", 15, C.soft), { widget = address, pad = { 0, 6, 0, 0 } } })
    local row = k.stack("H", { left, { widget = right, pad = { 90, 0, 0, 0 } } })
    return { widget = k.box(C.line, k.box(C.card, row, 22, 14, 22, 16), LINE), pad = { 0, 0, 0, 16 } }
end

-- The greeting above the listings, until Enter is pressed.
function Demos.pages.strip(k)
    local words = k.stack("V", {
        k.text("ACCOUNT CREATED", 14, C.soft, "light"),
        { widget = k.text("Welcome to DEMOS, " .. (Demos.name() or ""), 30, C.white, "semi"), pad = { 0, 2, 0, 2 } },
        k.text(Demos.welcomeLine or "Your first package ships free.", 17, C.text),
    })
    local row = k.stack("H", { { widget = words, fill = 1 }, { widget = k.button("Enter", function()
        Demos.welcome = nil
        if Demos.onWelcomed then pcall(Demos.onWelcomed) end
        if site then site.dirty = true end
    end, true, 17, true), align = { nil, 2 } } })
    return { widget = k.stack("H", { k.box(C.orange, k.sized(nil, 4, nil)), { widget = k.box(C.line, k.box(C.card, row, 24, 16, 24, 16), LINE), fill = 1 } }), pad = { 0, 0, 0, 16 } }
end

draw = function()
    local s = site
    if not s then return end
    local k = newKit(s.ui)
    local list, day = listings()
    local body
    -- (no account yet: nothing of the market before there is one; just made: a moment, then in)
    local signup = Demos.signup
    if not Demos.name() or (signup.done and os.clock() - signup.done < 0.9) then view.page = "register"
    elseif view.page == "register" then view.page, signup.done = "list", nil end
    if view.page == "register" then body = Demos.pages.register(k)
    elseif view.page == "profile" then body = Demos.pages.profile(k)
    elseif view.page == "item" then body = itemPage(k, list)
    elseif view.page == "vendors" then body = vendorsPage(k, day)
    elseif view.page == "vendor" then body = vendorPage(k, list, day)
    elseif view.page == "orders" then body = ordersPage(k)
    elseif view.page == "cart" then body = cartPage(k)
    elseif view.page == "feedback" then body = feedbackPage(k, list, day)
    else body = listPage(k, list) end
    local withSide = view.page == "list" or (not Demos.pages.narrow() and (view.page == "item" or view.page == "vendor"))
    local main = withSide and k.stack("H", { sidebar(k, list), { widget = body, fill = 1, pad = { 24, 0, 0, 0 } } }) or body
    local scroll = k.new("ScrollBox")
    scroll:AddChild(k.box(C.page, main, 30, 20, 30, 24))
    local page = k.stack("V", { addressBar(k), header(k, view.page == "register"), { widget = k.box(C.page, scroll), fill = 1 } })
    local root = k.box(C.page, page)
    -- (the new drawing goes in over the old one before that is taken out: no frame without either)
    local slot = s.panel:AddChildToCanvas(root)
    slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
    slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    slot:SetZOrder(100)
    if s.root then pcall(function() s.root:RemoveFromParent() end) end
    s.root, s.kit, s.dirty = root, k, false
    -- (what was drawn, to tell when it is no longer so: a change that comes right after
    -- the drawing is seen as well)
    s.sig = Demos.pages.signature()
end

local function signature()
    local parts = { view.page, tostring(view.fb), tostring(view.item), tostring(view.cat), tostring(view.vendor), tostring(view.qty), string.format("%.3f", wallet()),
        tostring(market.day), tostring(market.seed), tostring(Demos.flash), tostring(rate()),
        tostring(#Demos.invoices) }
    for _, inv in ipairs(Demos.invoices) do parts[#parts + 1] = inv.addr end
    for _, o in ipairs(ordersShown()) do
        parts[#parts + 1] = string.format("%s:%s", tostring(o.n), tostring(o.st))
    end
    for _, c in ipairs(cart) do parts[#parts + 1] = c.key .. "*" .. tostring(c.g) end
    local r = record()
    for key, g in pairs(r.sold and r.sold.g or {}) do parts[#parts + 1] = key .. "=" .. tostring(g) end
    return table.concat(parts, "|")
end
Demos.pages.signature = signature

-- An order that waits for its payment waits six game hours, then it is gone.
Demos.pages.dueClock = {}
Core.every(1, function()
    if not live() then return end
    local t = Demos.pages.dueClock
    local now = World.player() and not World.joining and not World.gone and worldSeconds() or nil
    if not now then
        t.at = nil
        return
    end
    local dt = (t.at and now >= t.at) and math.min(600, now - t.at) or 0
    t.at = now
    for i = #Demos.invoices, 1, -1 do
        local inv = Demos.invoices[i]
        inv.left = inv.left - dt
        if inv.left <= 0 then
            table.remove(Demos.invoices, i)
            log("DEMOS: an order of %.2f PTC was not paid in time", inv.total)
        end
    end
    pcall(function()
        for _, e in ipairs(site and site.kit and site.kit.due or {}) do
            local text = duration(e.inv.left)
            if text ~= e.shown then
                e.shown = text
                e.text:SetText(FText(text))
            end
        end
    end)
end)

local suppressSwitch = false
local typingQty = false   -- the amount on a listing's page has the keyboard (Core.typing is ours)

local function stopTyping()
    if typingQty then typingQty, Core.typing = false, nil end
end

-- The amount field of a listing's page: while it has the keyboard the total follows what
-- is typed; when it loses it (Enter, a click elsewhere) the amount is taken, within 1 and
-- what is left.
local function tendQuantity(k)
    local q = k and k.qty
    if not q or not valid(q.edit) then
        stopTyping()
        return
    end
    local focused = false
    pcall(function() focused = q.edit:HasKeyboardFocus() == true end)
    local digits = nil
    pcall(function() digits = (q.edit:GetText():ToString():gsub("%D", "")) end)
    local n = tonumber(digits or "")
    if focused then
        if not typingQty then typingQty, Core.typing = true, true end
        if n ~= q.n then
            q.n = n
            local g = math.max(1, math.min(q.max, n or 1))
            local total = round(q.unit * g, 2)
            local have = wallet()
            pcall(function()
                q.total:SetText(FText(string.format("%.2f PTC", total)))
                q.total:SetColorAndOpacity({ SpecifiedColor = total <= have + 1e-6 and C.white or C.red, ColorUseRule = 0 })
                q.rest:SetText(FText(string.format("($%s) · wallet %.2f PTC", money(total * rate()), have)))
            end)
        end
        return
    end
    if typingQty then
        stopTyping()
        view.qty = math.max(1, math.min(q.max, n or view.qty))
        if site then site.dirty = true end
    end
end

function Demos.pages.tend(k)
    local signup = Demos.signup
    local e = k and k.signup and k.signup.edit
    local focused = false
    if e and valid(e) then
        pcall(function() focused = e:HasKeyboardFocus() == true end)
        pcall(function() signup.text = e:GetText():ToString() end)
    end
    if focused and not signup.typing then signup.typing, Core.typing = true, true end
    if not focused and signup.typing then
        signup.typing = false
        if not typingQty then Core.typing = nil end
    end
    -- (the account was just made: the page turns to the listings by itself)
    if signup.done and os.clock() - signup.done >= 0.9 and site then site.dirty = true end
end

local function closeSite()
    local s = site
    site = nil
    stopTyping()
    if Demos.signup.typing then Demos.signup.typing, Core.typing = false, nil end
    if not s then return end
    pcall(function() if valid(s.root) then s.root:RemoveFromParent() end end)
    -- (what was held for the drawings goes with them)
    pcall(function() if s.keep and valid(s.keep.box) then s.keep.box:RemoveFromParent() end end)
    s.keep = nil
    pcall(function() if valid(s.row) then s.row.userBgActive:SetRenderOpacity(0) end end)
end

local function openSite(ui)
    if not open() then return end
    local panel = find(ui.WidgetTree.RootWidget, "middlePanel", 0)
    if not panel then
        log("DEMOS: Shady Comm has no middle panel")
        return
    end
    -- the desktop below the site (no contact picked, so none of theirs looks open)
    suppressSwitch = true
    pcall(function() ui["BndEvt__btnDesktop_K2Node_ComponentBoundEvent_22_OnButtonClickedEvent__DelegateSignature"](ui) end)
    suppressSwitch = false
    site = { ui = ui, address = ui:GetAddress(), panel = panel, row = Demos.row }
    pcall(function() if valid(Demos.row) then Demos.row.userBgActive:SetRenderOpacity(1) end end)
    view.page, view.cat, view.vendor = "list", nil, nil
    local ok, e = xpcall(draw, debug.traceback)
    if not ok then
        log("DEMOS: the site: %s", tostring(e))
        closeSite()
    end
end
Demos.openSite, Demos.closeSite = openSite, closeSite

-- Another contact or the desktop takes the place of the site.
Core.Hooks.add({ INTERFACE .. ":switchContact", INTERFACE .. ":Switch Contact" }, function()
    if live() and site and not suppressSwitch then closeSite() end
end)
Core.Hooks.add(INTERFACE .. ":BndEvt__btnDesktop_K2Node_ComponentBoundEvent_22_OnButtonClickedEvent__DelegateSignature", function()
    if live() and site and not suppressSwitch then closeSite() end
end)

-- DEMOS's row in the contact list: picking it opens the site.
Core.Hooks.add(CONTACT .. ":OnMouseButtonDown", function(ctx)
    if not live() then return end
    local w = ctx:get()
    if not valid(w) or not valid(Demos.row) or w:GetAddress() ~= Demos.row:GetAddress() then return end
    local ui = interface()
    if ui then Core.after(0.05, function() if not site then openSite(ui) end end) end
end)

local made = {}           -- addresses of the title and row this module put into the list

local function addRow(ui)
    Demos.row = nil
    if not open() then
        pcall(function()
            for i = ui.contactList:GetChildrenCount() - 1, 0, -1 do
                local w = ui.contactList:GetChildAt(i)
                if valid(w) and made[w:GetAddress()] then w:RemoveFromParent() end
            end
        end)
        made = {}
        return
    end
    local list = ui.contactList
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local groupClass, rowClass = asset(GROUP), asset(CONTACT)
    if not valid(list) or not groupClass or not rowClass then return end
    local title = lib:Create(ui, groupClass, nil)
    local row = lib:Create(ui, rowClass, nil)
    if not valid(title) or not valid(row) then return end
    pcall(function() title.txtHeading:SetText(FText("DARKNET")) end)
    pcall(function() row.txtUsername:SetText(FText("DEMOS")) end)
    pcall(function() row.txtUsername:SetColorAndOpacity({ SpecifiedColor = C.white, ColorUseRule = 0 }) end)
    pcall(function() row.txtAreaNam:SetVisibility(COLLAPSED) end)
    pcall(function()
        row.avatar:SetBrushFromTexture(picture("demos"), false)
    end)
    -- (the row's background is what takes the mouse over the whole row, as in the game's own
    -- rows: shown through its opacity, a little while the pointer is over it, fully while the
    -- site is open)
    pcall(function() row.userBgActive:SetRenderOpacity(site and 1 or 0) end)
    pcall(function() row:SetVisibility(VISIBLE) end)
    for _, name in ipairs({ "txtNewMessages", "unreadMarker", "arrestCover", "blackRibon", "expProgress", "dealerLevelPanel" }) do
        pcall(function() row[name]:SetVisibility(COLLAPSED) end)
    end
    -- after the cartel (the list only adds at its end: what it holds is taken out and put back;
    -- a title and row of ours from an earlier drawing stay out)
    local kids = {}
    for i = 0, list:GetChildrenCount() - 1 do
        local w = list:GetChildAt(i)
        if valid(w) and not made[w:GetAddress()] then kids[#kids + 1] = w end
    end
    made = { [title:GetAddress()] = true, [row:GetAddress()] = true }
    local at = #kids + 1
    local cartel = nil
    for i, w in ipairs(kids) do
        local heading = nil
        pcall(function() heading = w.txtHeading:GetText():ToString() end)
        if heading then
            if cartel then at = i break end
            if heading:upper():find("CARTEL", 1, true) then cartel = i end
        end
    end
    list:ClearChildren()
    for i, w in ipairs(kids) do
        if i == at then list:AddChild(title) list:AddChild(row) end
        if valid(w) then list:AddChild(w) end
    end
    if at > #kids then list:AddChild(title) list:AddChild(row) end
    Demos.row = row
    if site then site.row = row end
end

Core.Hooks.add({ INTERFACE .. ":renderContacts", INTERFACE .. ":Render Contacts" }, function(ctx)
    if not live() then return end
    local ok, e = pcall(function()
        local ui = ctx:get()
        if valid(ui) then addRow(ui) end
    end)
    if not ok then log("DEMOS: the contact row: %s", tostring(e)) end
end)

local shownFor = nil

Core.onTick(function()
    if not live() then return end
    local s = site
    if not s then return end
    local ui = interface()
    if not ui or ui:GetAddress() ~= s.address or not open() then
        closeSite()
        return
    end
    if s.dirty then
        local ok, e = xpcall(draw, debug.traceback)
        if not ok then
            log("DEMOS: the site: %s", tostring(e))
            closeSite()
            return
        end
    end
    -- (leaving the row with the pointer takes its light away, as for the game's rows)
    pcall(function() if valid(s.row) and s.row.userBgActive.RenderOpacity < 1 then s.row.userBgActive:SetRenderOpacity(1) end end)
    local k = s.kit
    if not k then return end
    pcall(tendQuantity, k)
    pcall(Demos.pages.tend, k)
    local fire = nil
    for _, b in ipairs(k.buttons) do
        local down, hover = false, false
        pcall(function() down = b.w.btnShow:IsPressed() hover = b.w.btnShow:IsHovered() end)
        if down and not b.down then fire = fire or b end
        b.down = down
        if b.box and b.hover and hover ~= b.hovered then
            b.hovered = hover
            pcall(function() b.box:SetBrushColor(hover and b.hover or b.base) end)
        end
    end
    if fire and fire.fn then
        local ok, e = xpcall(fire.fn, debug.traceback)
        if not ok then log("DEMOS: %s: %s", tostring(fire.label), tostring(e)) end
    end
end)

Core.every(0.5, function()
    if not live() then return end
    local ui = interface()
    if not ui then
        if site then closeSite() end
        shownFor = nil
        return
    end
    -- the contact list as it stands was drawn before the market was open to this player
    local want = open()
    if shownFor ~= tostring(ui:GetAddress()) .. tostring(want) then
        shownFor = tostring(ui:GetAddress()) .. tostring(want)
        pcall(Core.callFirst, ui, { "renderContacts", "Render Contacts" })
    end
    if site then
        -- (the amount is being typed: the page stays as it is)
        if typingQty or Demos.signup.typing then return end
        -- the time left of orders being prepared, without drawing the page again
        pcall(function()
            for _, e in ipairs(site.kit and site.kit.live or {}) do
                local text = "Being prepared · ready in about " .. duration(leftNow(e.order))
                if text ~= e.shown then
                    e.shown = text
                    e.text:SetText(FText(text))
                end
            end
        end)
        local sig = signature()
        if sig ~= site.sig then
            if site.sig ~= nil then site.dirty = true end
            site.sig = sig
        end
    end
end)

function Demos.shutdown() closeSite() forgetMarkers() end
Demos.PRODUCTS = PRODUCTS
-- Puts `units` of a thing (a shop's goods, `amount` in each) into a box, as it comes.
function Demos.addThing(box, item, units, amount)
    local a, b, c = {}, {}, {}
    box.InventoryComponent:AddItem(FName(item), FText(""), units, amount, { [K_FORM] = 0, [K_HUM] = 0.0, [K_NAME] = FText("") },
        { A = 0, B = 0, C = 0, D = 0 }, true, false, -1, false, false, a, b, c)
end
Demos.addStacks = addStacks
Demos.taskClosed = closed
Demos.makeMarker = makeMarker
Demos.enabled = enabled

-- (for the test scripts in tools/rig; Demos.openAll, read above, is theirs as well)
Demos.listings, Demos.record, Demos.unitPrice, Demos.view, Demos.go = listings, record, unitPrice, view, go
Demos.PRODUCTS, Demos.deliver, Demos.cartGroups = PRODUCTS, deliver, cartGroups
Demos.iconOf = function(l) return iconOf(l) end
Demos.mixText, Demos.history, Demos.lacedOn, Demos.rollDay, Demos.today = mixText, history, lacedOn, rollDay, today
function Demos.reroll() market.stale, rolled = true, {} end
Demos.site = function() return site end
function Demos.redraw() if site then site.dirty = true end end


return Demos
