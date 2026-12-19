-- KOWLOON TRADES: the people of the Kowloon city addon's rooms deal. The addon makes the
-- rooms and puts a local at each place while the player is near: behind every store counter,
-- in the dens, the clinics, the eateries, and a boss in every gang room. This module gives
-- each of them a name, a trade and a talk on the game's own dialogue screen:
--
--   store keepers   general goods, a chemist's shelf, a ticket kiosk, second-hand furniture,
--                   herbs, powders, a hair dyer, a rag-and-bottle man, a pawnbroker, a key man
--   den keepers     powders in small bags, three dice (big or small), a fence, blackjack,
--                   hold'em against the keeper (coop/kden.lua)
--   gang bosses     powders, keys, dice, blackjack and hold'em at higher stakes
--   the barber      in a room of his own (coop/kbarber.lua puts him there): the hair screen
--   clinic keepers  pills and painkillers
--   eatery keepers  the kitchen's dry goods
--
-- A place keeps its trade for good (its number is the seed). What it has and what it asks is
-- made anew every game day (the day and the number are the seed, so every game of a co-op
-- session sees the same shelves), in small numbers: what is bought is gone for the day.
--
-- Selling goes through the game's BUY window: every place has a row of its own in the
-- game's shop table (SHOP-KOWLOON-<place>). Furniture goes through the game's furniture
-- screen. Buying from the player (tickets, bottles, valuables) goes through the game's trade
-- window laid out for a sale. Services (hair dye, dice) are answers of the talk.
--
-- Nothing of it is on any map, nothing of it is saved with the game. Whom the player has
-- dealt with before and what was sold today is kept in a file of the mod's own.
--
-- The addon takes its people away and makes them anew as the player moves. So no keeper is
-- ever kept here: every time one is needed, the local standing at the place is looked up
-- again in the world's own list. The talk and shop actors are this module's: made once per
-- world, kept in a pool and handed from keeper to keeper.

local Core = require("core")
local World = require("coop.world")
local Repl = require("coop.repl")
local Hud = require("coop.hud")
local json = require("json")

local log = Core.log
local valid = Core.valid

local GEN = (rawget(_G, "DDSMP_KSHOP_GEN") or 0) + 1
_G.DDSMP_KSHOP_GEN = GEN
local function live() return rawget(_G, "DDSMP_KSHOP_GEN") == GEN end

local KShop = { stats = { sold = 0, paid = 0, dyed = 0, thrown = 0 } }

local SHOP_DB = "/Game/DataTables/ShopDatabase.ShopDatabase"
local ITEM_DB = "/Game/DataTables/ItemDatabase.ItemDatabase"
KShop.ROW = "SHOP-KOWLOON-"
local FROM = "SHOP-LAUNDRY-BACK"
-- (the rows of the game's shops that sell things for the pockets: their prices are the base)
local VANILLA = { "SHOP-LAUNDRY-BACK", "SHOP-JAY", "SHOP-AMY", "SHOP-PHARMACY", "SHOP-PAWN", "SHOP-WEED-SEED" }
local FURNITURE_ROWS = { "EQ-SHOP-DONALD", "EQ-SHOP-TRASH", "EQ-SHOP-DECORATION", "EQ-SHOP-SEC-C" }
local P = { list = "ShopProducts_9_7832D5B44318B6677AC337AC9D3E48C9", id = "ProductID_2_61D18C814F9413C4177AA3B03A69AE14",
    price = "ProductPrice_5_328C964B4BE6AF79ACFB95BA8AA2E907" }
local ITEM_AMOUNT = "DefaultAmount_28_92DC36D146C4C881302ADB822BE4DA16"

local SHOP_CLASS = "/Game/Economic/shopInstance.shopInstance_C"
local EQ_CLASS = "/Game/Skeletal/NPC/ShopOwners/SectorCFurnitureShop/eqShopSectorC.eqShopSectorC_C"
local DIALOGUE = "/Game/Interactive/dialogueInstance.dialogueInstance_C"
local NPC = "/Game/Skeletal/NPC/baseNPC.baseNPC_C"
local PLAYER = "/Game/Player/playerCharacterBP.playerCharacterBP_C"
local OURS = "DDSMP-KSHOP"

KShop.NEAR = 2500          -- keepers this near the player (and on about their floor) deal
KShop.FAR = 3500           -- and stop when they are this far

local function active() return World.extras() and Core.config.KowloonShop ~= false end

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() LoadAsset(path) end)
    o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    if valid(o) then return o end
    return nil
end

local function today()
    local d = 0
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) or 0 end)
    return d
end

-- (a small generator of its own: the same seed gives the same numbers in every game)
local function rng(seed)
    local s = (seed * 2654435761 + 12345) % 4294967296
    return function()
        s = (s * 1103515245 + 12345) % 2147483648
        return s / 2147483648
    end
end
local function between(r, a, b) return a + math.floor(r() * (b - a + 1)) end
local function oneOf(r, list) return list[1 + math.floor(r() * #list)] end
local function shuffled(r, list)
    local t = {}
    for i, v in ipairs(list) do t[i] = v end
    for i = #t, 2, -1 do
        local j = 1 + math.floor(r() * i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end
-- What a thing costs today against its usual price: mostly near it, often up to half as
-- much again, rarely about a quarter off.
local function factor(r)
    local x = r()
    if x < 0.08 then return 0.72 + r() * 0.08 end
    if x < 0.34 then return 1.3 + r() * 0.2 end
    return 0.9 + r() * 0.35
end

---------------------------------------------------------------- the mod's own records

-- met: places the player has dealt with; day + sold: what each place has sold today
local rec, recLoaded = { met = {}, day = -1, sold = {} }, false
local function recPath()
    local base = os.getenv("LOCALAPPDATA")
    local dir = base and (base:gsub("\\", "/") .. "/DrugDealerSimulator/Saved/SaveGames") or Core.MOD_DIR
    return string.format("%s/ddsmp_kshop%s.json", dir, Core.instance and ("_" .. Core.instance) or "")
end
local function recLoad()
    if recLoaded then return end
    recLoaded = true
    local f = io.open(recPath(), "rb")
    if not f then return end
    local text = f:read("a")
    f:close()
    local ok, data = pcall(json.decode, text)
    if not ok or type(data) ~= "table" then return end
    if type(data.met) == "table" then rec.met = data.met end
    if type(data.sold) == "table" then rec.sold = data.sold end
    rec.day = tonumber(data.day) or -1
end
local function recSave()
    -- (places that sold nothing are left out)
    local sold = {}
    for k, v in pairs(rec.sold) do if next(v) ~= nil then sold[k] = v end end
    local ok, text = pcall(json.encode, { met = rec.met, day = rec.day, sold = sold })
    if not ok then return end
    local f = io.open(recPath(), "wb")
    if not f then return end
    f:write(text)
    f:close()
end
local function soldToday(key)
    recLoad()
    local d = today()
    if rec.day ~= d then rec.day, rec.sold = d, {} end
    local k = tostring(key)
    rec.sold[k] = rec.sold[k] or {}
    return rec.sold[k]
end
-- What the drug buyers have bought today is one count for the whole world: every gram a
-- player sells to a buyer is off that buyer's day for everybody. The host keeps it with the
-- world and tells the guests; a guest tells the host what they sold.
local Net = require("net")
local Guests = require("coop.guests")
local guestBought = { day = -1, b = {} }
local function boughtTable()
    local t = guestBought
    if World.role ~= "guest" then
        local d = Guests.worldData("kshop")
        if type(d.bought) ~= "table" then d.bought = { day = -1, b = {} } end
        t = d.bought
    end
    local day = today()
    if t.day ~= day or type(t.b) ~= "table" then t.day, t.b = day, {} end
    return t
end
local function boughtToday(key) return tonumber(boughtTable().b[tostring(key)]) or 0 end
local function sendBought(target)
    if World.role ~= "host" then return end
    local t = boughtTable()
    local list = {}
    for k, g in pairs(t.b) do list[#list + 1] = { tonumber(k), g } end
    Net.send("ksb", { d = t.day, l = list }, target)
end
local function addBought(key, grams)
    local t = boughtTable()
    t.b[tostring(key)] = boughtToday(key) + grams
    if World.role == "guest" then Net.send("kss", { k = key, g = grams }) else sendBought() end
end
KShop.addBought, KShop.boughtToday = addBought, boughtToday
local function met(key) recLoad() return rec.met[tostring(key)] == true end
local function setMet(key)
    recLoad()
    if rec.met[tostring(key)] then return false end
    rec.met[tostring(key)] = true
    return true
end
KShop.records = function() recLoad() return rec end

---------------------------------------------------------------- where the places are

-- { key, use, kind, level, x, y, z, yaw, sit } ; stores keep the numbers they always had
-- (their order in the file), the other uses are numbered after them
local BASE = { store = 0, den = 1000, clinic = 2000, eatery = 3000, gang = 4000 }
local places, byKey = {}, {}

local function readPlaces(dir)
    local f = io.open(dir .. "/city.walk", "rb")
    if not f then return {} end
    local out, Z0, LH, n = {}, nil, nil, {}
    for l in f:lines() do
        local c1 = l:sub(1, 1)
        if c1 == "D" and not Z0 then
            local v = {}
            for x in l:gmatch("%-?%d+%.?%d*") do v[#v + 1] = tonumber(x) end
            Z0, LH = v[6], v[8]
        elseif c1 == "P" then
            local lv, x, y, h, sit, kind, use = l:match("^P (%d+) (%-?%d+) (%-?%d+) (%-?%d+) (%d) (%S+) (%S+)")
            if lv and Z0 and BASE[use] and ((kind == "keeper") or (kind == "boss" and use == "gang")) then
                n[use] = (n[use] or 0) + 1
                out[#out + 1] = { key = BASE[use] + n[use], use = use, level = tonumber(lv), x = tonumber(x), y = tonumber(y),
                    z = Z0 + tonumber(lv) * LH + 90, yaw = tonumber(h), sit = tonumber(sit) > 0 }
            end
        end
    end
    f:close()
    return out
end

---------------------------------------------------------------- the trades

local MEN = { "Vasily", "Lev", "Wing", "Oleg", "Kwok", "Pavel", "Chung", "Arkady", "Fai", "Yuri", "Lam", "Boris", "Ah Keung", "Grisha",
    "Tak", "Misha", "Hung", "Kolya", "Sum", "Anatoly", "Chiu", "Tolya", "Ming", "Zhenya", "Old Pang", "Kostya", "Wai", "Fedya" }
local WOMEN = { "Zoya", "Mei", "Galina", "Siu", "Nadia", "Ling", "Ho", "Tamara", "Yan", "Lyuba", "Fong", "Raisa", "Auntie Lau", "Klava",
    "Wan", "Dusya", "Ping", "Marfa", "Kam", "Sveta" }

-- What each trade says: `first` to somebody they have not dealt with, `again` to a customer,
-- `more` after a deal, `buy` / `bye` the player's words.
local TALK = {
    general = {
        first = { "New face. What do you need?", "Look, don't touch. What is it?", "You're not from this block. Buying?", "Cash only. No credit for strangers.",
            "Prices are today's. Tomorrow, who knows.", "Everything here fell off something. What do you want?", "Yes? Speak up, the pipes are loud." },
        again = { "You again. Good. What is it today?", "Back already? The shelf changed.", "My customer. Come, look.", "Same as last time, or something new?",
            "I kept nothing for you, but look anyway.", "You found the way back. Most don't." },
        more = { "Anything else?", "That all?", "More?" }, buy = "Show me what you have", bye = "Nothing, thanks" },
    chemist = {
        first = { "No prescriptions here. What hurts?", "I'm not a pharmacist. I just have the shelf.", "Pills are pills. Which ones?", "Whisper it. What do you need?" },
        again = { "Still alive, then. What now?", "You again. Headache or business?", "The usual shelf. Look.", "Back for more? Your liver, not mine." },
        more = { "Anything else?", "Take them with water.", "More?" }, buy = "What's on the shelf?", bye = "Nothing, thanks" },
    kiosk = {
        first = { "Feeling lucky, stranger?", "Tickets, small things. Luck costs twenty.", "Everybody wins here. Sometimes.", "A ticket? The last man won big. They say." },
        again = { "My lucky customer. Another?", "Back to try again? Good.", "Today is your day. I can smell it.", "You again. The tickets missed you." },
        more = { "Anything else?", "Luck comes in threes.", "More?" }, buy = "Show me what you have", bye = "Not today" },
    furniture = {
        first = { "All good pieces. Don't ask where from.", "One of each, no more. Look.", "You have a place to put things? Then look.", "Second hand, first quality. Mostly." },
        again = { "You again. I got new pieces in.", "Back for another piece?", "Did the last one fit through the door?", "Come, come. Fresh from a moving day." },
        more = { "Anything else?", "I deliver. Don't ask how.", "More?" }, buy = "What have you got?", bye = "Just looking" },
    labshop = {
        first = { "Glass, burners, scales. I don't ask what you cook.", "Laboratory goods. For schools. You are a school?", "No pills here. Equipment only.",
            "Everything a chemist needs but the chemistry." },
        again = { "The teacher is back. What broke?", "You again. More glass?", "Back. The big pieces are still here.", "My best school. Look." },
        more = { "Anything else?", "Careful with it on the stairs.", "More?" }, buy = "What have you got?", bye = "Just looking" },
    herbs = {
        first = { "Tea, mostly. You look like you want the other shelf.", "Dried things. For the nerves.", "Who sent you? Never mind. Look.", "Herbs. Nothing a policeman would walk in here for." },
        again = { "My friend. The good jar is open.", "You again. It worked, then.", "Back for the nerves?", "Sit. No, don't sit. Just buy." },
        more = { "Anything else?", "Go easy with it.", "More?" }, buy = "What's in the jars?", bye = "Nothing, thanks" },
    powder = {
        first = { "I don't know you. Small bags only.", "You lost? No? Then be quick.", "Who let you up here? Fine. Small amounts.", "Money first. Then we talk.",
            "Keep your voice down. What do you want?" },
        again = { "You again. Same rules, small bags.", "Back. Good. Be quick.", "My customer. Today's is clean.", "You came back alone? Good.", "Quiet today. I have a little." },
        more = { "That's it for you today?", "Anything else? Quick.", "More?" }, buy = "What do you have?", bye = "Forget it" },
    doctor = {
        first = { "No licence, no questions. What do you need?", "I trained across the border. Sit, or buy.", "Teeth or pills? Pills are quicker.", "The clinic is open when I am awake." },
        again = { "My patient. Still breathing.", "You again. What hurts now?", "Back. The same medicine?", "You look worse. Good for business." },
        more = { "Anything else?", "Twice a day. Or don't.", "More?" }, buy = "What do you have?", bye = "Nothing, thanks" },
    cook = {
        first = { "Kitchen's closed to strangers. The shelf isn't.", "No tables. I sell what the kitchen has spare.", "Hungry? Wrong hour. Need salt?", "Fish balls are finished. Dry goods only." },
        again = { "You again. Still no fish balls.", "Back for more? Take it.", "My regular. The usual shelf.", "The noodles were good, you missed them. Again." },
        more = { "Anything else?", "That all?", "More?" }, buy = "What can you spare?", bye = "Nothing, thanks" },
    dyer = {
        first = { "Hair. I do colour. One hundred, I pick the bottle.", "You want to look different? A hundred.", "Sit still and it's a hundred. Move and it's also a hundred.", "Colour. The bottle decides, not you." },
        again = { "You again. The colour held?", "Back for another colour? A hundred.", "Tired of it already?", "My best head. Sit." },
        more = { "Anything else?" }, bye = "No, thanks" },
    landlord = {
        first = { "Rooms. I have the keys to a few. One comes free a day.", "You need a door that locks? Buy the key, find the room.", "A room here is cheap. Ask why later.",
            "No papers, no questions, money first. The key is the contract." },
        again = { "My tenant. Another room?", "You again. The roof still holds?", "Back. Another key came free.", "You pay on time. I like that. Look." },
        more = { "Anything else?", "Find one nobody sleeps in.", "More?" }, buy = "Which key today?", bye = "Not now" },
    tailor = {
        first = { "Cloth. I dye it. The vat decides the colour.", "You want that in another colour? Take it off. No, keep it on.", "One vat today. Whatever is in it, you get.",
            "I dye what you wear. It dries on you." },
        again = { "You again. Did it run in the rain?", "Back. Tired of the colour?", "My walking sign board. Come.", "The vat is a new one today." },
        more = { "Anything else?" }, bye = "No, thanks" },
    buyer = {
        first = { "You sell? I buy. One thing only.", "They said somebody would come up. Show me.", "I move one thing. Bring it clean.", "No names. What do you carry?" },
        again = { "My supplier. What did you bring?", "You again. Good. The floor is dry.", "Back. Same as before?", "Good. They ask for it every night." },
        more = { "Anything else?", "Bring more tomorrow.", "More?" }, bye = "Nothing today" },
    rags = {
        first = { "I buy what people throw away. Got any?", "Bottles, cans. I pay coins. Show me.", "Empty your pockets. The rubbish, I mean.", "Everything is worth something. Not much." },
        again = { "The collector's friend. What did you find?", "You again. Good bottles last time.", "Back with more? Show me.", "Still picking up after others? Good." },
        more = { "Anything else?", "Bring more.", "More?" }, bye = "Nothing today" },
    pawn = {
        first = { "I buy. I don't ask. Show me.", "Gold, watches, phones. No stories.", "If it shines, I look at it.", "Put it on the cloth. Slowly." },
        again = { "You again. You find nice things.", "Back. What fell into your pocket?", "My supplier. Show me.", "Good. I sold the last piece already." },
        more = { "Anything else?", "Bring more.", "More?" }, bye = "Nothing today" },
    keys = {
        first = { "Doors. I open them, or I sell what opens them.", "One key a day. Cheaper than outside.", "A key is a small thing. The door is the big thing.", "You need to get in somewhere? Look." },
        again = { "You again. Did it fit?", "Back. Another door?", "Today's key is a good one.", "My customer. Still locked out?" },
        more = { "Anything else?", "Don't lose it.", "More?" }, buy = "What opens today?", bye = "Nothing, thanks" },
    barber = {
        first = { "A chair, a mirror, scissors. Sit down or go.", "New head. I cut everything the same price.", "I cut hair. I don't talk football.",
            "You walked past three times. Come in.", "Hair, beard. The rest you take to the clinic." },
        again = { "You again. It grew back?", "My customer. Same as before, or braver?", "Back in the chair. Good.", "I remember that head. Sit.",
            "The mirror missed you." },
        more = { "Anything else?" }, bye = "No, thanks" },
    dice = {
        first = { "Three dice. Big or small. You know it?", "Stranger's luck is the best luck. Sit.", "No cards here. Dice. Quick money.", "You play? Then play. Don't watch." },
        again = { "The lucky one is back.", "You again. The dice remember you.", "Back to win it back?", "Sit. The cup is warm." },
        more = { "Again?" }, bye = "Not today" },
    blackjack = {
        first = { "Cards. Twenty-one. You know how it goes.", "The deck is fresh. Are you?", "I deal, you lose. Mostly.", "Sit down or move on. The cards don't wait." },
        again = { "Back for the cards.", "You again. The deck missed you.", "Come to win it back?", "Same deck, new luck." },
        more = { "Another hand?" }, bye = "Not today" },
    holdem = {
        first = { "Hold'em. Just you and me.", "You play cards? Then sit. Two each, five on the table.", "No dealer here. Me against you.",
            "Chips first. Then we see who blinks." },
        again = { "You again. Brought more money?", "Back for another beating?", "My favourite opponent.", "Sit. I kept your chair warm." },
        more = { "Another game?" }, bye = "Not today" },
}
KShop.TALK = TALK

-- Which trade a place has: its use and floor, then a draw on its own number.
local WEIGHTS = {
    ground = { { "general", 26 }, { "chemist", 9 }, { "kiosk", 10 }, { "furniture", 12 }, { "herbs", 10 }, { "dyer", 7 }, { "rags", 9 }, { "pawn", 5 }, { "keys", 3 }, { "tailor", 7 }, { "landlord", 3 } },
    upper = { { "general", 15 }, { "chemist", 7 }, { "kiosk", 7 }, { "furniture", 10 }, { "herbs", 10 }, { "powder", 21 }, { "dyer", 7 }, { "rags", 6 }, { "pawn", 8 }, { "keys", 5 }, { "tailor", 6 }, { "landlord", 2 } },
    den = { { "powder", 30 }, { "dice", 55 }, { "pawn", 15 } },
    gang = { { "powder", 65 }, { "keys", 20 }, { "dice", 15 } },
}
local function tradeOf(pl)
    if pl.trade then return pl.trade end
    if pl.use == "clinic" then return "doctor" end
    if pl.use == "eatery" then return "cook" end
    -- (the buyers are drawn by themselves, so that every other place keeps its trade)
    if KShop.BUYER_SHARE[pl.use] and (pl.level or 0) >= KShop.BUYER_FLOOR and rng(pl.key * 4409 + 77)() < KShop.BUYER_SHARE[pl.use] then return "buyer" end
    -- (the card players too: a share of the dens and gang rooms, half blackjack, half hold'em)
    if KShop.CARDS_SHARE[pl.use] then
        local r = rng(pl.key * 6151 + 29)
        if r() < KShop.CARDS_SHARE[pl.use] then return r() < 0.5 and "blackjack" or "holdem" end
    end
    local w = WEIGHTS[pl.use == "store" and (pl.level == 0 and "ground" or "upper") or pl.use]
    local r = rng(pl.key * 7919 + 13)
    local total = 0
    for _, e in ipairs(w) do total = total + e[2] end
    local x = r() * total
    for _, e in ipairs(w) do
        x = x - e[2]
        if x < 0 then return e[1] end
    end
    return w[1][1]
end
KShop.tradeOf = tradeOf
-- Places other modules add (coop/kbarber.lua: the barber it puts in his room); each
-- { key (5000 and up), use, trade, level, x, y, z, yaw, sit }.
KShop.EXTRA = {}
-- What other modules add to the keepers' talk (coop/kstall.lua): `talkExt` functions are given
-- (place, offer, answers, add, lines, info) before the parting answer is added and may add
-- lines and answers (a keeper has four answers at most); `actExt[name]` (player, place, o)
-- returns what the keeper says when a line marked with that name comes up; `stampExt`
-- functions (place) return a text, and the talk is written anew when it changes.
KShop.talkExt, KShop.actExt, KShop.stampExt = {}, {}, {}

-- What things cost when no shop of the game sells them (a drug: for a gram).
local OWN_PRICE = {
    ["DRUG-MARIHUANA"] = 9, ["DRUG-AMPHETAMINE"] = 16, ["DRUG-ECSTASY"] = 24, ["DRUG-METH"] = 38, ["DRUG-HEROIN"] = 55, ["DRUG-COCAINE"] = 68,
    ["DRUG-FENTANYL"] = 90, ["DRUG-LSD"] = 4, ["DRUG-MUSHROOMS"] = 4, ["DRUG-DMT"] = 5,
    ["ITEM-FACTORY-KEY"] = 1000, ["ITEM-ELECTRIC-BOX-KEY"] = 250, ["ITEM-APPARTMENT-KEY"] = 180, ["ITEM-BACK-GATE-PASS"] = 1000,
    ["ITEM-LOTTO-FRESH"] = 20, ["ITEM-SPRAYPAINT"] = 25, ["ITEM-WATER-BOTTLE"] = 8, ["ITEM-BOBBY-PINS"] = 5,
}
local GOODS = { "ITEM-BAKING-SODA", "ITEM-WASHING-POWDER", "ITEM-ACETHONE", "ITEM-SALT", "ITEM-SUGAR", "ITEM-WATER-BOTTLE", "ITEM-BOBBY-PINS",
    "ITEM-SPRAYPAINT", "ITEM-IBUPROFEN", "ITEM-PARACETAMOL", "ITEM-SMALL-BACKPACK", "ITEM-MEDIUM-BACKPACK", "ITEM-DUFFLEBAG", "ITEM-LARGE-BACKPACK" }
local BAGS = { ["ITEM-SMALL-BACKPACK"] = true, ["ITEM-MEDIUM-BACKPACK"] = true, ["ITEM-DUFFLEBAG"] = true, ["ITEM-LARGE-BACKPACK"] = true }
local PILLS = { "ITEM-PARACETAMOL", "ITEM-IBUPROFEN", "ITEM-VIAGRA", "ITEM-NEBILANEX", "ITEM-BAKING-SODA", "ITEM-ACETHONE" }
local KITCHEN = { "ITEM-SUGAR", "ITEM-SALT", "ITEM-BAKING-SODA", "ITEM-WATER-BOTTLE" }
local SEEDS = { "ITEM-SEED-AK420", "ITEM-SEED-BONG-BREAKER", "ITEM-SEED-BRAINFUCK", "ITEM-SEED-DUBAI", "ITEM-SEED-FIRECRACKER", "ITEM-SEED-GHETTO-KUSH",
    "ITEM-SEED-SKYSCRAPPER", "ITEM-SEED-STONER-HAZE" }
local SOFT = { "DRUG-MARIHUANA", "DRUG-MUSHROOMS", "DRUG-LSD", "DRUG-ECSTASY" }
local HARD = { "DRUG-COCAINE", "DRUG-HEROIN", "DRUG-METH", "DRUG-AMPHETAMINE", "DRUG-ECSTASY", "DRUG-DMT", "DRUG-FENTANYL" }
-- ("ROOM": a key to a room of the city, of the area the seller is in: coop/kkeys.lua)
local KEYS = { "ITEM-FACTORY-KEY", "ITEM-ELECTRIC-BOX-KEY", "ROOM", "ROOM", "ITEM-BACK-GATE-PASS" }
local KKeys = require("coop.kkeys")
for id, k in pairs(KKeys.ITEMS) do OWN_PRICE[id] = KKeys.PRICE[k.size] end
-- The room key a place has today: of its area, more often a small room's than a large one's.
local function roomKey(r, pl)
    local area = 2
    pcall(function() area = require("coop.kowloon").partOf(pl.y) or 2 end)
    local x = r()
    return KKeys.item(area, (x < 0.5 and 1) or (x < 0.85 and 2) or 3)
end
local TICKET = "ITEM-LOTTO-FRESH"
-- A drug as the game keeps it with a bag: its form and the name on the bag.
local DRUGS = { ["DRUG-AMPHETAMINE"] = { 0, "Amphetamine" }, ["DRUG-METH"] = { 1, "Meth" }, ["DRUG-ECSTASY"] = { 2, "Ecstasy" }, ["DRUG-COCAINE"] = { 0, "Cocaine" },
    ["DRUG-HEROIN"] = { 0, "Heroin" }, ["DRUG-FENTANYL"] = { 0, "Fentanyl" }, ["DRUG-LSD"] = { 0, "LSD" }, ["DRUG-MUSHROOMS"] = { 9, "Mushrooms" },
    ["DRUG-DMT"] = { 3, "DMT" }, ["DRUG-MARIHUANA"] = { 3, nil } }
local STRAINS = { "AK-420", "Bong Breaker", "Brainfuck", "Dubai Sativa", "Firecracker", "Ghetto Kush", "Skyscrapper", "Stoner Haze" }
-- What the buying trades pay: rags by the piece (from, to), a pawnbroker a share of what a
-- valuable is worth in the game (the launder drop's worth).
local RAGS_PAY = { ["ITEM-WATER-BOTTLE"] = { 1, 3 }, ["ITEM-SPRAYPAINT"] = { 3, 6 }, ["ITEM-BOBBY-PINS"] = { 1, 2 }, ["ITEM-LOTTO-USED"] = { 0, 0 } }
local VALUABLES = { ["ITEM-WATCH"] = 90, ["ITEM-PHONE"] = 300, ["ITEM-BRACELET"] = 350, ["ITEM-NECKLACE"] = 550, ["ITEM-GOLD-BAR-SMALL"] = 4900,
    ["ITEM-GOLD-BAR-LARGE"] = 9600 }
local PAWN_SHARE = { 0.4, 0.62 }
local TICKET_WINS = { ["ITEM-LOTTO-WIN-10"] = 10, ["ITEM-LOTTO-WIN-20"] = 20, ["ITEM-LOTTO-WIN-30"] = 30, ["ITEM-LOTTO-WIN-100"] = 100,
    ["ITEM-LOTTO-WIN-500"] = 500, ["ITEM-LOTTO-USED"] = 0 }
KShop.DYE_PRICE = 100
-- The shops of Mid Kowloon that are the same every day and stand on the map.
KShop.FIXED = {
    { trade = "furniture", name = "Kowloon Furniture", mark = "Furniture", text = "Furniture for a hideout" },
    { trade = "labshop", name = "Kowloon Drugstore", mark = "Drugstore", text = "Laboratory equipment" },
}
-- The buyers: keepers high up who take one drug, the same every day, so many grams a day.
KShop.BUYER_FLOOR = 4             -- from this floor up
KShop.BUYER_SHARE = { store = 0.10, den = 0.10, gang = 0.35 }      -- of the places there, by their use
KShop.BUYER_GRAMS = { 10, 80 }    -- a day
KShop.BUYER_PAYS = { 1.3, 1.9 }   -- times Eddie's price of the day for a gram
KShop.BUYER_PURE = 0.5            -- less of the drug in a bag than this: not taken
-- (a gang's room takes much more, wants it cleaner and pays less for a gram)
KShop.BUYER_GANG = { grams = { 100, 300 }, pays = { 1.05, 1.3 }, pure = 0.8 }
local BUYER_DRUGS = { "DRUG-AMPHETAMINE", "DRUG-AMPHETAMINE", "DRUG-MARIHUANA", "DRUG-MARIHUANA", "DRUG-METH", "DRUG-COCAINE", "DRUG-ECSTASY", "DRUG-HEROIN" }
KShop.MARK_APART = 400            -- how far each of the two shops' marks on the map is set from its door
KShop.WANTS_HEIGHT = 330          -- of the rows of what a keeper takes, in the sale window (more: the list scrolls)
KShop.CLOTH_PRICE, KShop.WASH_PRICE = 150, 30
KShop.DICE_STAKES = { 50, 100, 100, 200, 500 }
-- The card players (coop/kden.lua runs the games): which share of the dens and gang rooms
-- deal cards, the bets a blackjack dealer takes and the blinds a hold'em player plays for.
-- Each place has one of the lists for good (its number is the seed).
KShop.CARDS_SHARE = { den = 0.35, gang = 0.2 }
KShop.BLACKJACK_BETS = {
    den = { { 10, 25, 50, 100 }, { 25, 50, 100, 250 }, { 50, 100, 250, 500 } },
    gang = { { 100, 250, 500, 1000 }, { 250, 500, 1000, 2500 } },
}
KShop.HOLDEM_BLINDS = { den = { { 5, 10 }, { 10, 20 }, { 25, 50 } }, gang = { { 50, 100 }, { 100, 200 } } }

-- The day's offer of a place: { trade, sells = { { id, f (price factor), max (pieces; for a
-- drug: grams) } }, furniture = { { id, f } }, wants = { [item] = dollars }, tickets, stake }.
-- A buyer: the grams left of today's, and what a gram of the clean drug is paid.
function KShop.buyLeft(pl, offer) return math.max(0, offer.buys.grams - boughtToday(pl.key)) end
function KShop.buyPrice(offer)
    local id = offer.buys.id
    return math.max(1, math.floor((KShop.eddiePrice(id) or OWN_PRICE[id] or 20) * offer.buys.pays + 0.5))
end

local function offerOf(pl, day)
    local trade = tradeOf(pl)
    local r = rng(day * 7919 + pl.key * 104729 + 7)
    local o = { trade = trade, sells = {}, wants = nil }
    local function sell(id, max, f) o.sells[#o.sells + 1] = { id = id, f = f or factor(r), max = max } end
    -- (a drug: so many grams in all, in small bags; weed has a name)
    local function drug(id, lo, hi)
        local grams = between(r, lo, hi)
        local bag = (grams >= 20 and 10) or (grams >= 10 and 5) or (grams >= 4 and 2) or 1
        o.sells[#o.sells + 1] = { id = id, f = factor(r), max = math.max(1, math.floor(grams / bag)), bag = bag, strain = oneOf(r, STRAINS) }
    end
    local function some(list, a, b, lo, hi)
        local t = shuffled(r, list)
        for i = 1, math.min(#t, between(r, a, b)) do sell(t[i], BAGS[t[i]] and 1 or between(r, lo, hi)) end
    end
    local function tickets()
        o.tickets = true
        sell(TICKET, between(r, 2, 8), 1)
        o.wants = o.wants or {}
        for id, v in pairs(TICKET_WINS) do o.wants[id] = v end
    end
    if trade == "general" then
        some(GOODS, 2, 9, 1, 4)
        if r() < 0.35 then tickets() end
        if r() < 0.12 then sell(oneOf(r, SEEDS), between(r, 1, 2)) end
    elseif trade == "chemist" then
        some(PILLS, 2, 5, 1, 3)
        if pl.level == 0 and r() < 0.5 then drug(oneOf(r, { "DRUG-FENTANYL", "DRUG-MUSHROOMS", "DRUG-LSD" }), 2, 8) end
    elseif trade == "kiosk" then
        tickets()
        some({ "ITEM-WATER-BOTTLE", "ITEM-BOBBY-PINS", "ITEM-SPRAYPAINT", "ITEM-SUGAR" }, 0, 3, 1, 3)
    elseif trade == "herbs" then
        local t = shuffled(r, SOFT)
        for i = 1, between(r, 1, 2) do drug(t[i], 3, 15) end
        if r() < 0.6 then some(SEEDS, 1, 3, 1, 2) end
    elseif trade == "powder" then
        -- (higher up and with the bosses: more kinds and a little more of each, never much)
        local top = (pl.use == "gang" or pl.level >= 7) and 30 or 20
        local t = shuffled(r, HARD)
        for i = 1, between(r, 1, pl.use == "gang" and 3 or 2) do drug(t[i], 5, top) end
    elseif trade == "doctor" then
        some(PILLS, 2, 4, 1, 3)
        if r() < 0.45 then drug("DRUG-FENTANYL", 2, 10) end
    elseif trade == "cook" then
        some(KITCHEN, 2, 4, 1, 5)
        if r() < 0.15 then drug("DRUG-MARIHUANA", 2, 6) end
    elseif trade == "keys" then
        -- (one key a day, well under what it costs elsewhere)
        o.key = true
        local id = oneOf(r, KEYS)
        if id == "ROOM" then id = roomKey(r, pl) end
        sell(id, 1, 0.55 + r() * 0.25)
    elseif trade == "landlord" then
        -- (the key to one room of his area a day, at the full price)
        o.key = true
        sell(roomKey(r, pl), 1, 1)
    elseif trade == "furniture" and pl.fixed then
        -- (the furniture store of Mid Kowloon: all a furniture store of the town has, every day)
        o.furniture = { all = { "EQ-SHOP-DONALD" } }
    elseif trade == "labshop" then
        -- (the drugstore of Mid Kowloon: the town drugstore's equipment and nothing else)
        o.furniture = { all = { "EQ-SHOP-JAMIE" } }
    elseif trade == "furniture" then
        o.furniture = { n = between(r, 3, 7), seed = math.floor(r() * 1000000) }
    elseif trade == "rags" then
        o.wants = {}
        for id, v in pairs(RAGS_PAY) do o.wants[id] = between(r, v[1], v[2]) end
        -- (each collector is after one thing, the same every day, and pays well for it;
        -- "scrap": watches and phones too, for little)
        local kind = oneOf(rng(pl.key * 31337 + 5), { "bottles", "cans", "pins", "scrap", "all" })
        o.collects = kind
        if kind == "bottles" then o.wants["ITEM-WATER-BOTTLE"] = between(r, 5, 8)
        elseif kind == "cans" then o.wants["ITEM-SPRAYPAINT"] = between(r, 10, 15)
        elseif kind == "pins" then o.wants["ITEM-BOBBY-PINS"] = between(r, 3, 5)
        elseif kind == "scrap" then
            for _, id in ipairs({ "ITEM-WATCH", "ITEM-PHONE" }) do o.wants[id] = math.floor(VALUABLES[id] * (0.3 + r() * 0.15)) end
        end
        if kind ~= "scrap" and r() < 0.4 then
            local share = 0.2 + r() * 0.15
            for id, v in pairs(VALUABLES) do o.wants[id] = math.floor(v * share) end
        end
    elseif trade == "pawn" then
        o.wants = {}
        local share = PAWN_SHARE[1] + r() * (PAWN_SHARE[2] - PAWN_SHARE[1])
        for id, v in pairs(VALUABLES) do o.wants[id] = math.floor(v * (share + (r() - 0.5) * 0.1)) end
    elseif trade == "buyer" then
        local id = oneOf(rng(pl.key * 9173 + 3), BUYER_DRUGS)
        local gang = pl.use == "gang" and KShop.BUYER_GANG or nil
        local g, p = gang and gang.grams or KShop.BUYER_GRAMS, gang and gang.pays or KShop.BUYER_PAYS
        local grams = between(r, g[1] / 5, g[2] / 5) * 5
        local pays = p[1] + r() * (p[2] - p[1])
        o.buys = { id = id, grams = grams, pays = pays, pure = gang and gang.pure or KShop.BUYER_PURE }
        o.wants = { [id] = 1 }
    elseif trade == "dice" then
        o.stake = oneOf(r, KShop.DICE_STAKES) * (pl.use == "gang" and 2 or 1)
    elseif trade == "blackjack" then
        o.bets = oneOf(rng(pl.key * 2203 + 41), KShop.BLACKJACK_BETS[pl.use] or KShop.BLACKJACK_BETS.den)
    elseif trade == "holdem" then
        o.blinds = oneOf(rng(pl.key * 2203 + 41), KShop.HOLDEM_BLINDS[pl.use] or KShop.HOLDEM_BLINDS.den)
    end
    return o
end
KShop.offerOf = offerOf

---------------------------------------------------------------- prices and rows

local tablesAt = nil     -- the shop table the lookups below were made for
local basePrice = {}     -- item -> the game's shops' price
local furniturePool = nil
local amountOf = {}      -- item -> the pieces' amount (a drug: grams of one bag)
local rowDay = {}        -- row -> the day it was made for
KShop.stocks = {}        -- place -> { { id, price, max, unit } } as on sale today

local function shopTable()
    local db = Core.class(SHOP_DB) or asset(SHOP_DB)
    if not db then return nil end
    if tablesAt ~= db:GetAddress() then
        tablesAt, rowDay, basePrice, furniturePool = db:GetAddress(), {}, {}, {}
        local function read(key, into)
            pcall(function()
                local row = db:FindRow(key)
                if row == nil then return end
                row[P.list]:ForEach(function(_, el)
                    local e = el:get()
                    local id, price = e[P.id]:ToString(), tonumber(e[P.price]) or 0
                    if id ~= "" and id ~= "None" and price > 0 then into(id, price) end
                end)
            end)
        end
        for _, key in ipairs(VANILLA) do read(key, function(id, price) if not basePrice[id] then basePrice[id] = price end end) end
        local seen = {}
        for _, key in ipairs(FURNITURE_ROWS) do
            read(key, function(id, price)
                if not seen[id] and price <= 6000 then
                    seen[id] = true
                    furniturePool[#furniturePool + 1] = { id = id, price = price }
                end
            end)
        end
        table.sort(furniturePool, function(a, b) return a.id < b.id end)
    end
    return db
end

local function unitOf(id)
    if amountOf[id] ~= nil then return amountOf[id] end
    local n = 1
    pcall(function()
        local row = (Core.class(ITEM_DB) or asset(ITEM_DB)):FindRow(id)
        if row == nil then n = false return end
        n = math.max(1, math.floor(tonumber(row[ITEM_AMOUNT]) or 1))
    end)
    amountOf[id] = n
    return n
end

-- Eddie's price of the day for a gram, where he has the drug.
local function eddiePrice(id)
    local price = nil
    pcall(function()
        local c = Core.find("mainComputer_C")
        local v = Repl.export(c, { "drugsAvailableIDs", "drugPrices" })
        local ids, prices = Repl.splitArray(v.drugsAvailableIDs or "()"), Repl.splitArray(v.drugPrices or "()")
        for i, raw in ipairs(ids) do
            if raw:gsub('"', "") == id then price = tonumber(prices[i]) end
        end
    end)
    return price and price > 0 and price or nil
end

KShop.eddiePrice = eddiePrice

-- The products of a place today: prices worked out, what was sold today taken off.
local function stockOf(pl, offer)
    local sold = soldToday(pl.key)
    local out = {}
    for _, s in ipairs(offer.sells) do
        local unit = unitOf(s.id)
        if unit then
            local drug = s.bag ~= nil
            if drug then unit = s.bag end
            local base = drug and ((eddiePrice(s.id) or OWN_PRICE[s.id] or 20) * unit) or basePrice[s.id] or OWN_PRICE[s.id]
            if base then
                local left = s.max - (sold[s.id] or 0)
                if left > 0 then
                    out[#out + 1] = { id = s.id, price = math.max(1, math.floor(base * s.f + 0.5)), max = left, unit = unit, bag = s.bag, strain = s.strain }
                end
            end
        end
    end
    return out
end

local function furnitureOf(pl, offer)
    local f = offer.furniture
    if f and f.all then
        -- (a whole shop of the game, at its prices, never sold out)
        local out, db = {}, shopTable()
        for _, key in ipairs(f.all) do
            pcall(function()
                db:FindRow(key)[P.list]:ForEach(function(_, el)
                    local e = el:get()
                    local id, price = e[P.id]:ToString(), tonumber(e[P.price]) or 0
                    if id ~= "" and id ~= "None" and price > 0 then out[#out + 1] = { id = id, price = price, max = 1, unit = 1 } end
                end)
            end)
        end
        return out
    end
    if not f or not furniturePool or #furniturePool == 0 then return {} end
    local r = rng(f.seed)
    local sold = soldToday(pl.key)
    local out = {}
    for i, e in ipairs(shuffled(r, furniturePool)) do
        if i > f.n then break end
        local price = math.max(5, math.floor(e.price * factor(r) / 5 + 0.5) * 5)
        if not sold[e.id] then out[#out + 1] = { id = e.id, price = price, max = 1, unit = 1 } end
    end
    return out
end

-- Writes a row of the shop table (made when it is not there) with these products.
local function writeRow(db, id, products)
    local have = nil
    pcall(function() have = db:FindRow(id) end)
    if have == nil then db:AddRow(id, db:FindRow(FROM)) end
    local list = db:FindRow(id)[P.list]
    pcall(function() list:Empty() end)
    local n = list:GetArrayNum()
    for i, p in ipairs(products) do
        if i <= n then
            list[i][P.id] = FName(p.id)
            list[i][P.price] = p.price + 0.0
        else
            list[i] = { [P.id] = FName(p.id), [P.price] = p.price + 0.0 }
        end
    end
    -- (an array that did not empty keeps its length: what is left over repeats the last product)
    for i = #products + 1, n do
        local p = products[#products]
        if p then
            list[i][P.id] = FName(p.id)
            list[i][P.price] = p.price + 0.0
        end
    end
end

-- Makes (or makes again: a new day, something sold, a table loaded anew) a place's rows.
local function ensureRows(pl, force)
    local db = shopTable()
    if not db then return false end
    local day = today()
    local id = KShop.ROW .. pl.key
    if rowDay[id] == day and not force then return true end
    local offer = offerOf(pl, day)
    local ok, e = pcall(function()
        local stock = offer.furniture and furnitureOf(pl, offer) or stockOf(pl, offer)
        writeRow(db, id, stock)
        KShop.stocks[pl.key] = stock
    end)
    if not ok then
        log("Kowloon trades: the stock of place %d could not be made: %s", pl.key, tostring(e))
        return false
    end
    rowDay[id] = day
    return true
end
KShop.ensureRows = function(key, force) return byKey[key] and ensureRows(byKey[key], force) end

---------------------------------------------------------------- the talk

local F = {
    line = "DialogueLine_2_8B15268449F65976C471C581FC5582DB", audio = "DialogueAudio_5_AB869F204D883555C2EB44AEBCEA4839",
    r = { "Response01_23_59E9B44C445C519843261E8243697FED", "Response02_25_88B8209D400E5A6FFF8607B5AEC1A21B",
        "Response03_27_3943CC4D4027A576FA194B9BC91D3965", "Response04_29_19AF821E40CCD72AB3556489E54859CB" },
    text = "ResponseText_2_3DC4585B4FB4F1C79DACFAA7F3A5BBD7", next = "ResponseNextID_5_B03F1ECB41D0DA0A004B2094CBDB92BE",
    exits = "ExitsDialogue_8_F9D0948C4212613C0EB7A99AE04781AB", sale = "EntersSale_10_5F69660840FE1C4711AEEE9A575B671C",
    event = "questEventName_14_5EE56CC74B5A697A833062903B51783A", onEnd = "runQuestOnEnd_17_865977E34D8EC2A2492838B4D89C5623",
    localFn = "LocalFunction_19_E42951F74D03145CE7173680C32D5F10",
}
local EVENT = "DialogueLoaded"
local function clean(s) return (tostring(s):gsub('[\\"()]', "")) end

-- An answer: { text } ends the talk; { text, to = line } goes on at that line; with
-- act = true the dialogue's own (empty) function is called first, which this module hears;
-- sale = "shop" opens the BUY window (or the trade window), sale = "rooms" the furniture screen.
local function answerText(a)
    if not a then
        return string.format('(%s="",%s=-1,%s=False,%s=False,%s="",%s=False,%s=False)', F.text, F.next, F.exits, F.sale, F.event, F.onEnd, F.localFn)
    end
    if a.sale then
        return string.format('(%s="%s",%s=%d,%s=False,%s=True,%s="",%s=False,%s=False)', F.text, clean(a[1]), F.next, a.sale == "rooms" and -1 or -2,
            F.exits, F.sale, F.event, F.onEnd, F.localFn)
    end
    return string.format('(%s="%s",%s=%d,%s=%s,%s=False,%s="%s",%s=False,%s=%s)', F.text, clean(a[1]), F.next, a.to or -1, F.exits, a.to and "False" or "True",
        F.sale, F.event, a.act and EVENT or "", F.onEnd, F.localFn, a.act and "True" or "False")
end
local function lineText(l)
    return string.format('(%s="%s",%s=None,%s=%s,%s=%s,%s=%s,%s=%s)', F.line, clean(l[1]), F.audio, F.r[1], answerText(l[2]), F.r[2], answerText(l[3]),
        F.r[3], answerText(l[4]), F.r[4], answerText(l[5]))
end

-- The lines the player's choice leads to have no words of their own: what is said there is
-- put in when the choice is heard. Each such line is told from the others by how many
-- blanks it holds.
local function blank(n) return string.rep(" ", n) end
KShop.blank = blank

local SEE = "Let's see."
local PAID, REFUSED, NOTHING, TOO_MUCH = 1, 2, 3, 4

-- Builds a place's talk. Returns the lines' text and what the lines are:
-- { see = number of the "let's see" line, acts = { [blank text] = what was chosen } }.
-- (the cloth dyers' vats: a place has one colour a day, see `cloth` below)
-- A vat's colour is any hue: mixed from the place and the day, so every game has the same.
-- One in nine is no colour at all (black to white). The name says roughly what it is.
local HUES = { { 12, "red" }, { 24, "vermilion" }, { 38, "orange" }, { 50, "amber" }, { 64, "yellow" }, { 82, "lime" }, { 140, "green" },
    { 165, "emerald" }, { 188, "teal" }, { 205, "cyan" }, { 225, "azure" }, { 250, "blue" }, { 268, "indigo" }, { 288, "violet" },
    { 310, "purple" }, { 330, "magenta" }, { 348, "rose" }, { 361, "red" } }
local GREYS = { { 0.10, "Black" }, { 0.24, "Charcoal" }, { 0.42, "Slate" }, { 0.62, "Ash" }, { 0.82, "Bone" }, { 2, "White" } }
local function vatMix(seed)
    -- (numbers that have nothing to do with each other for seeds that are near each other)
    local n = 0
    local function r()
        n = n + 1
        local k = (math.floor(seed) * 2654435761 + n * 0x9e3779b9) & 0xffffffff
        k = ((k ~ (k >> 16)) * 0x45d9f3b) & 0xffffffff
        k = ((k ~ (k >> 16)) * 0x45d9f3b) & 0xffffffff
        k = k ~ (k >> 16)
        return k / 4294967296
    end
    local function hex(R, G, B)
        return string.format("%02x%02x%02x", math.floor(R * 255 + 0.5), math.floor(G * 255 + 0.5), math.floor(B * 255 + 0.5))
    end
    if r() < 1 / 9 then
        local v = 0.06 + r() * 0.9
        for _, g in ipairs(GREYS) do
            if v < g[1] then return { g[2], hex(v, v, v * 1.03 > 1 and 1 or v * 1.03) } end
        end
    end
    local h, sat, v = r() * 360, 0.3 + r() * 0.7, 0.16 + r() * 0.8
    local c = v * sat
    local x = c * (1 - math.abs((h / 60) % 2 - 1))
    local m = v - c
    local R, G, B = 0, 0, 0
    if h < 60 then R, G = c, x elseif h < 120 then R, G = x, c elseif h < 180 then G, B = c, x
    elseif h < 240 then G, B = x, c elseif h < 300 then R, B = x, c else R, B = c, x end
    local name = "red"
    for _, e in ipairs(HUES) do if h < e[1] then name = e[2] break end end
    -- (a dark orange is a brown, a dark yellow an olive)
    if v < 0.5 and (name == "vermilion" or name == "orange" or name == "amber") then name = "brown" end
    if v < 0.5 and (name == "yellow" or name == "lime") then name = "olive" end
    local word = (v < 0.3 and "Dark ") or (v < 0.5 and "Deep ") or (sat < 0.5 and (v > 0.75 and "Pale " or "Dusty ")) or (v > 0.8 and sat > 0.8 and "Bright ") or ""
    name = word .. name
    return { name:sub(1, 1):upper() .. name:sub(2), hex(R + m, G + m, B + m) }
end
KShop.vatMix = vatMix
local function vatOf(pl) return vatMix(today() * 613 + pl.key * 389) end
local function talkOf(pl, offer, stock)
    local t = TALK[offer.trade] or TALK.general
    local r = rng(today() * 31 + pl.key * 977)
    local hello = oneOf(r, met(pl.key) and t.again or t.first)
    local full = false
    if offer.buys then
        -- (what he takes, how much of it is left of today's, and what he pays)
        local left = KShop.buyLeft(pl, offer)
        full = left <= 0
        if not full then
            hello = string.format("%s. %d grams today, $%d a gram. %s", (DRUGS[offer.buys.id] or {})[2] or "Weed", left, KShop.buyPrice(offer),
                offer.buys.pure > KShop.BUYER_PURE and "Clean, or take it back down." or "Nothing cut to dust.")
        end
    end
    if offer.collects and offer.collects ~= "all" and not met(pl.key) then
        hello = ({ bottles = "Bottles. I pay best for bottles. The rest, coins.", cans = "Spray cans. Full, half, I pay. The rest, coins.",
            pins = "Pins, wire, small metal. I pay for that. The rest, coins.", scrap = "Rubbish, and dead watches and phones. Show me." })[offer.collects]
    end
    local lines, info = {}, { acts = {} }
    local top = { hello }
    local function add(l) lines[#lines + 1] = l return #lines - 1 end
    add(top)                                  -- 0: the greeting
    local after = { oneOf(r, t.more) }
    add(after)                                -- 1: after a deal
    local answers = {}
    if offer.furniture then
        if #stock > 0 then answers[#answers + 1] = { t.buy, sale = "rooms" } end
    elseif #offer.sells > 0 then
        if #stock > 0 then answers[#answers + 1] = { t.buy, sale = "shop" } end
    end
    if offer.wants and not full then
        local see = add({ SEE, { "Here", sale = "shop" }, { "Never mind", to = 1 } })
        add({ offer.tickets and "There you go. Don't spend it all in one place." or "Good. Here's your money.", { "Thanks", to = 1 } })
        add({ offer.tickets and "I only take scratched tickets." or "Not that. I don't buy that.", { "Fine", to = 1 } })
        add({ offer.tickets and "No luck, huh. I'll bin those for you." or "That's worth nothing. Leave it, I'll throw it out.", { "Thanks", to = 1 } })
        add({ "That's more than I can move today.", { "Fine", to = 1 } })
        info.see = see
        answers[#answers + 1] = { offer.tickets and "I've got scratch tickets" or "I've got something to sell", to = see }
    end
    if offer.trade == "dyer" then
        -- (the bottle he reaches for is named, and the player sees themself with it beside the talk before paying)
        local ask = add({ blank(3) })
        local done = add({ blank(1), { "Right", to = 1 } })
        lines[ask + 1][2], lines[ask + 1][3] = { "Go on", to = done, act = true }, { "No", to = 1 }
        info.acts[blank(1)], info.acts[blank(3)] = "dye", "bottle"
        answers[#answers + 1] = { "Colour my hair", to = ask, act = true }
    elseif offer.trade == "tailor" then
        -- (the colour is named, and the player sees themself in it beside the talk before paying)
        local ask = add({ string.format("Today's vat is %s. $%d and what you have on comes out like that.", vatOf(pl)[1]:lower(), KShop.CLOTH_PRICE) })
        info.acts[lines[ask + 1][1]] = "vat"
        local done = add({ blank(1), { "Right", to = 1 } })
        local washed = add({ blank(2), { "Right", to = 1 } })
        lines[ask + 1][2], lines[ask + 1][3] = { "Go on", to = done, act = true }, { "No", to = 1 }
        info.acts[blank(1)], info.acts[blank(2)] = "cloth", "wash"
        answers[#answers + 1] = { "Dye what I'm wearing", to = ask, act = true }
        answers[#answers + 1] = { string.format("Wash the dye out ($%d)", KShop.WASH_PRICE), to = washed, act = true }
    elseif offer.trade == "barber" then
        -- (ends the talk; coop/kbarber.lua opens the hair screen)
        answers[#answers + 1] = { "I want a new look", act = true }
    elseif offer.trade == "dice" then
        local ask = add({ string.format("Three dice under the cup. Big or small. $%d a throw.", offer.stake) })
        local big = add({ blank(1) })
        local small = add({ blank(2) })
        lines[ask + 1][2], lines[ask + 1][3], lines[ask + 1][4] = { "Big", to = big, act = true }, { "Small", to = small, act = true }, { "Enough", to = 1 }
        for _, n in ipairs({ big, small }) do
            lines[n + 1][2], lines[n + 1][3], lines[n + 1][4] = { "Big", to = big, act = true }, { "Small", to = small, act = true }, { "Enough" }
        end
        info.acts[blank(1)], info.acts[blank(2)] = "big", "small"
        answers[#answers + 1] = { "Throw the dice", to = ask }
    elseif offer.trade == "blackjack" or offer.trade == "holdem" then
        -- (the stakes are named; dealing ends the talk and coop/kden.lua opens the card screen)
        local say = offer.bets and string.format("Bets from $%d to $%d.", offer.bets[1], offer.bets[#offer.bets])
            or string.format("Blinds $%d and $%d. Chips for cash.", offer.blinds[1], offer.blinds[2])
        local ask = add({ say })
        lines[ask + 1][2], lines[ask + 1][3] = { "Deal", act = true }, { "Not now", to = 1 }
        answers[#answers + 1] = { offer.bets and "Deal me in" or "Let's play", to = ask }
    end
    if #answers == 0 then
        -- (nothing left today)
        top[1] = oneOf(r, { "Sold out. Come back tomorrow.", "Nothing left today.", "Empty. Tomorrow.", "All gone. Try me tomorrow." })
        if offer.buys then top[1] = oneOf(r, { "Enough for today. Come tomorrow.", "I have what I can move. Tomorrow.", "Full for today." }) end
    end
    for _, ext in ipairs(KShop.talkExt) do
        local ok, e = pcall(ext, pl, offer, answers, add, lines, info)
        if not ok then log("Kowloon trades: an added answer at place %d: %s", pl.key, tostring(e)) end
    end
    answers[#answers + 1] = { t.bye }
    for i, a in ipairs(answers) do top[i + 1], after[i + 1] = a, a end
    local texts = {}
    for i, l in ipairs(lines) do texts[i] = lineText(l) end
    return "(" .. table.concat(texts, ",") .. ")", info
end

---------------------------------------------------------------- the pool of talks and shops

-- The actors of this module's own: made once per world, never saved, parked under the city
-- while nobody has them. A keeper who goes hands his back.
local pool = { owner = 0, free = {}, made = 0 }

local function unsaved(a)
    pcall(function() if valid(a.RamaSave) then a.RamaSave:K2_DestroyComponent(a) end end)
end

local function make(player, class, x, y, z)
    local c = Core.class(class) or asset(class)
    if not c then return nil end
    local a = player:GetWorld():SpawnActor(c, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then return nil end
    unsaved(a)
    return a
end

-- A set of { dialogue, shop, eq } for one keeper.
local function take(player, pl)
    if pool.owner ~= player:GetAddress() then pool = { owner = player:GetAddress(), free = {}, made = 0 } end
    local set = table.remove(pool.free)
    if set and not (Core.alive(set.dialogue) and Core.alive(set.shop)) then set = nil end
    local x, y, z = pl.x, pl.y, pl.z - 300
    if not set then
        set = { dialogue = make(player, DIALOGUE, x, y, z), shop = make(player, SHOP_CLASS, x, y, z) }
        if not set.dialogue or not set.shop then return nil end
        pcall(function() set.dialogue.DialogueID = FName(OURS) end)
        -- (never on the map)
        pcall(function() set.shop.DisableMap = true end)
        pool.made = pool.made + 1
    else
        pcall(function() set.dialogue:K2_SetActorLocation({ X = x, Y = y, Z = z }, false, {}, true) end)
        pcall(function() set.shop:K2_SetActorLocation({ X = x, Y = y, Z = z }, false, {}, true) end)
    end
    return set
end

local function furnitureShop(player, set, pl)
    if Core.alive(set.eq) then return set.eq end
    set.eq = make(player, EQ_CLASS, pl.x, pl.y, pl.z - 300)
    if set.eq then pcall(function() set.eq.DisableFromMap = true end) end
    return set.eq
end

local function give(set)
    if not set or World.gone then return end
    pcall(function() if Core.alive(set.dialogue) then set.dialogue.talkerRef = nil end end)
    pool.free[#pool.free + 1] = set
end

---------------------------------------------------------------- the keepers

local open = {}          -- place key -> { set, at (the keeper's address), info, offer, talkDay, talkMet }

Net.on("kss", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local key, grams = tonumber(data.k), tonumber(data.g)
    if not key or not grams or grams <= 0 or grams > 1000 then return end
    local t = boughtTable()
    t.b[tostring(key)] = boughtToday(key) + grams
    if open[key] then open[key].talkDay = nil end
    sendBought()
end)
Net.on("ksb", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.l) ~= "table" then return end
    local t = { day = tonumber(data.d) or today(), b = {} }
    for _, e in ipairs(data.l) do
        if type(e) == "table" and tonumber(e[1]) and tonumber(e[2]) then t.b[tostring(math.floor(tonumber(e[1])))] = tonumber(e[2]) end
    end
    guestBought = t
    for _, o in pairs(open) do o.talkDay = nil end
end)
World.listen("peer", function(id) if live() then sendBought(id) end end)
local failed = {}        -- place key -> it could not be set up in this world

-- The local at a place, from the world's own list of the living (never from a kept one).
local function keeperAt(pl, npcs)
    local reach = pl.sit and 170 or 75
    local best, bestD = nil, reach * reach
    for _, e in ipairs(npcs) do
        if math.abs(e.z - pl.z) <= 160 then
            local d = (e.x - pl.x) ^ 2 + (e.y - pl.y) ^ 2
            if d < bestD then best, bestD = e.npc, d end
        end
    end
    return best
end

-- The locals about the player: { npc, x, y, z }, each one's place read once.
local function people()
    local out = {}
    local player = World.player()
    if not player then return out end
    local l = player:K2_GetActorLocation()
    local px, py, range = l.X, l.Y, KShop.FAR + 300
    for _, npc in ipairs(Core.actors(NPC) or {}) do
        pcall(function()
            local q = npc:K2_GetActorLocation()
            if math.abs(q.X - px) < range and math.abs(q.Y - py) < range then out[#out + 1] = { npc = npc, x = q.X, y = q.Y, z = q.Z } end
        end)
    end
    return out
end

local function man(npc)
    local name = ""
    pcall(function() name = npc:GetClass():GetFName():ToString() end)
    return name:find("Male", 1, true) ~= nil and name:find("Female", 1, true) == nil
end

local function sameActor(a, b)
    local ok, v = pcall(function() return a:GetAddress() == b:GetAddress() end)
    return ok and v
end

local function talking(player)
    local ok, v = pcall(function() return player.inDialogue == true or player.isTrading == true or player.equipmentShopOpen == true end)
    return ok and v
end

local function extStamp(pl)
    local parts = {}
    for i, fn in ipairs(KShop.stampExt) do
        local ok, v = pcall(fn, pl)
        parts[i] = ok and tostring(v) or ""
    end
    return table.concat(parts, "/")
end

-- Writes the place's talk (again on a new day, after a first deal, when something sold out).
local function writeTalk(pl, o)
    local stock = KShop.stocks[pl.key] or {}
    local text, info = talkOf(pl, o.offer, stock)
    if not Repl.importRaw(o.set.dialogue, "dialogueLines", text) then error("the talk could not be written") end
    pcall(function()
        local d = o.set.dialogue
        d.firstDialougueID, d.startDialogueID, d.tradeReturnID = 0, 0, 1
    end)
    o.info, o.talkDay, o.talkMet, o.talkStock, o.talkExt = info, today(), met(pl.key), #stock, extStamp(pl)
end

local function dress(pl, o, npc)
    local names = man(npc) and MEN or WOMEN
    -- the step shares no factor with the list's length, so every name gets used (7 with 28 men gave only 4)
    local step = names == MEN and 11 or 7
    local name = names[(pl.key * step) % #names + 1]
    pcall(function() npc.characterName = FText(name) end)
    pcall(function() npc.characterSurname = FText("") end)
    pcall(function() npc.characterFullName = FText(name) end)
    o.name = name
    npc.shopOwner = true
    npc.shopReference = o.set.shop
    if o.offer.furniture then
        local eq = furnitureShop(World.player(), o.set, pl)
        if eq then
            pcall(function() eq.ShopID = FName(KShop.ROW .. pl.key) end)
            pcall(function() eq.shopName = FText(string.upper(name)) end)
            pcall(function() npc.eqShopReference = eq end)
        end
    end
    o.set.dialogue.talkerRef = npc
    npc.curDialogue = o.set.dialogue
    o.at = npc:GetAddress()
end

local function attach(pl, npc, player)
    if not ensureRows(pl) then error("no row") end
    local set = take(player, pl)
    if not set then error("no talk or shop actor") end
    local o = { set = set, offer = offerOf(pl, today()) }
    open[pl.key] = o
    set.shop.ShopID = FName(KShop.ROW .. pl.key)
    writeTalk(pl, o)
    dress(pl, o, npc)
end

-- The keeper is a local of the city again (when they are still the one at the place).
local function close(key, npcs)
    local o = open[key]
    if not o then return end
    open[key] = nil
    if World.gone then return end
    local pl = byKey[key]
    local npc = pl and keeperAt(pl, npcs or people())
    if npc and npc:GetAddress() == o.at then
        pcall(function()
            if sameActor(npc.curDialogue, o.set.dialogue) then
                npc.curDialogue = nil
                npc.shopReference = nil
                npc.eqShopReference = nil
                npc.shopOwner = false
            end
        end)
    end
    give(o.set)
end

local function closeAll()
    local npcs = nil
    for key in pairs(open) do
        npcs = npcs or people()
        close(key, npcs)
    end
end
KShop.closeAll = closeAll

local cityAt, cityOk, placesFor = 0, false, nil
local fixedDone, fixedSaid, placesCounted = false, false, nil
local slotsDone = false
local tendAt, tendMore, tendSkipped = nil, false, false

local function tend()
    local player = World.player()
    if not player then return end
    local me = player:GetAddress()
    for key in pairs(open) do
        if pool.owner ~= me then open[key] = nil end      -- another world: its actors went with it
    end
    local K = nil
    pcall(function() K = require("coop.kowloon") end)
    local now = os.clock()
    if now - cityAt > 3 then
        cityAt = now
        cityOk = false
        pcall(function() cityOk = K.inWorld() end)
    end
    if not active() or not cityOk then
        if next(open) ~= nil and not talking(player) then closeAll() end
        return
    end
    if placesFor ~= me then
        places, placesFor, failed, byKey = readPlaces(K.DIR), me, {}, {}
        for _, pl in ipairs(KShop.EXTRA) do places[#places + 1] = pl end
        -- the two shops everybody finds: the ground floor stores nearest the middle of Mid Kowloon
        -- are its furniture store and its drugstore (equipment only), every day, and on the map
        KShop.fixed, fixedDone = {}, false
        slotsDone = false
    end
    -- (asked again until the rooms of the city are known) a den that is a room of slot machines has
    -- no keeper: its place deals nothing
    if not slotsDone then
        pcall(function()
            local list = K.venues("slots_")
            if not list then return end
            for _, pl in ipairs(places) do
                if pl.use == "den" or pl.use == "gang" then
                    for _, e in ipairs(list) do
                        local v = e.v
                        if v.level == pl.level and math.abs(pl.x - v.x) <= v.hx + 8 and math.abs(pl.y - v.y) <= v.hy + 8 then pl.trade = "slots" end
                    end
                end
            end
            slotsDone = true
        end)
    end
    -- (asked again until the areas of the city are known)
    if not fixedDone then
        local good, e = pcall(function()
            local mid, sx, sy = {}, 0, 0
            for _, pl in ipairs(places) do
                if pl.level == 0 and pl.use == "store" and not pl.trade and K.zoneAt(pl.x, pl.y) == "KOWLOON_MID" then
                    mid[#mid + 1] = pl
                    sx, sy = sx + pl.x, sy + pl.y
                end
            end
            if #mid < 2 then return end
            sx, sy = sx / #mid, sy / #mid
            table.sort(mid, function(a, b)
                local da, db = (a.x - sx) ^ 2 + (a.y - sy) ^ 2, (b.x - sx) ^ 2 + (b.y - sy) ^ 2
                if da ~= db then return da < db end
                return a.key < b.key
            end)
            for i, f in ipairs(KShop.FIXED) do
                local pl = mid[i]
                pl.trade, pl.fixed = f.trade, f
                KShop.fixed[#KShop.fixed + 1] = pl
                log("Kowloon trades: %s is place %d at %.0f %.0f", f.name, pl.key, pl.x, pl.y)
            end
            fixedDone = true
            if not talking(player) then closeAll() end       -- (a keeper already at one of them starts again)
        end)
        if not good and not fixedSaid then fixedSaid = true log("Kowloon trades: the two shops of Mid Kowloon: %s", tostring(e)) end
    end
    if placesCounted ~= me and slotsDone then
        placesCounted = me
        local count = {}
        for _, pl in ipairs(places) do
            byKey[pl.key] = pl
            local t = tradeOf(pl)
            count[t] = (count[t] or 0) + 1
        end
        local parts = {}
        for t, n in pairs(count) do parts[#parts + 1] = t .. " " .. n end
        table.sort(parts)
        log("Kowloon trades: %d places in the city (%s)", #places, table.concat(parts, ", "))
    end
    local l = player:K2_GetActorLocation()
    local busy = talking(player)
    -- (standing still with nothing waiting: every second run is left out)
    local moved = not tendAt or math.abs(l.X - tendAt.x) > 100 or math.abs(l.Y - tendAt.y) > 100 or math.abs(l.Z - tendAt.z) > 100
    if not moved and not tendMore and not tendSkipped then
        tendSkipped = true
        return
    end
    tendSkipped, tendMore = false, false
    tendAt = { x = l.X, y = l.Y, z = l.Z }
    local npcs = people()
    local day = today()
    -- those who went, are far now, or were made anew by the addon
    for key, o in pairs(open) do
        local pl = byKey[key]
        local far = not pl or math.abs(pl.x - l.X) > KShop.FAR or math.abs(pl.y - l.Y) > KShop.FAR or math.abs(pl.z - l.Z) > 500
        local npc = pl and keeperAt(pl, npcs)
        if far or not npc or not Core.alive(o.set.dialogue) or not Core.alive(o.set.shop) then
            if not busy then close(key, npcs) end
        elseif npc:GetAddress() ~= o.at or not sameActor(npc.curDialogue, o.set.dialogue) then
            -- (another local stands there now: the set is theirs)
            if not busy then
                local ok, e = pcall(dress, pl, o, npc)
                if not ok then
                    log("Kowloon trades: place %d: %s", key, tostring(e))
                    close(key, npcs)
                end
            end
        elseif not busy then
            if o.talkDay ~= day then
                o.offer = offerOf(pl, day)
                ensureRows(pl)
                pcall(writeTalk, pl, o)
            elseif o.talkMet ~= met(key) or o.talkStock ~= #(KShop.stocks[key] or {}) or o.talkExt ~= extStamp(pl) then
                pcall(writeTalk, pl, o)
            end
        end
    end
    if busy then return end
    -- those who are near and do not deal yet (a few a run; the rest at the next)
    if #npcs == 0 then return end
    local made = 0
    for _, pl in ipairs(places) do
        if not open[pl.key] and not failed[pl.key] and pl.trade ~= "slots" and math.abs(pl.x - l.X) < KShop.NEAR and math.abs(pl.y - l.Y) < KShop.NEAR and math.abs(pl.z - l.Z) < 400 then
            local npc = keeperAt(pl, npcs)
            if npc and made >= 3 then
                tendMore = true
                break
            end
            if npc then
                made = made + 1
                local ok, e = pcall(attach, pl, npc, player)
                if not ok then
                    log("Kowloon trades: the keeper of place %d could not be set up: %s", pl.key, tostring(e))
                    close(pl.key, npcs)
                    failed[pl.key] = true
                else
                    log("Kowloon trades: place %d (%s, floor %d) deals: %s, %d products", pl.key, pl.use, pl.level, open[pl.key].offer.trade,
                        #(KShop.stocks[pl.key] or {}))
                end
            end
        end
    end
end

Core.every(1, function()
    if not live() then return end
    local t0 = os.clock()
    local ok, e = pcall(tend)
    if not ok then log("Kowloon trades: %s", tostring(e)) end
    -- (what the run cost, for test scripts)
    local ms, st = (os.clock() - t0) * 1000, KShop.stats
    st.tendRuns, st.tendMs, st.tendMax = (st.tendRuns or 0) + 1, (st.tendMs or 0) + ms, math.max(st.tendMax or 0, ms)
end)

---------------------------------------------------------------- whom the player deals with

-- The place whose talk this dialogue actor is.
local function placeOfDialogue(d)
    for key, o in pairs(open) do
        if sameActor(o.set.dialogue, d) then return byKey[key], o end
    end
    return nil
end

-- The place the player trades with at the moment (the game's own seller).
local function tradingWith(player)
    local seller = nil
    pcall(function() if player.isTrading == true then seller = player.curSeller end end)
    if not valid(seller) then return nil end
    for key, o in pairs(open) do
        if o.at == seller:GetAddress() and sameActor(seller.curDialogue, o.set.dialogue) then return byKey[key], o, seller end
    end
    return nil
end

local function cash(player)
    local out, n = {}, 0
    pcall(function()
        player:countAllMoney(out)
        n = tonumber(out.allMoneyCount) or 0
    end)
    return n
end

local function pay(player, amount, what)
    if amount <= 0 then return end
    local before = cash(player)
    pcall(function() player:addMoney(amount, true, {}) end)
    local missing = amount - (cash(player) - before)
    if missing > 0 then Hud.bankTransfer(true, missing, what, "KOWLOON") end
end

-- Money into the player's pockets and backpack only, no bank: what found room (the count says it).
local function pocket(player, amount)
    if amount <= 0 then return 0 end
    local before = cash(player)
    pcall(function() player:addMoney(amount, true, {}) end)
    return math.max(0, math.min(amount, math.floor(cash(player) - before + 0.5)))
end

local function say(player, text)
    pcall(function() player.dialogueWidget.txtDialLine:SetText(FText(text)) end)
end

local function dealt(pl)
    if setMet(pl.key) then recSave() end
end

---------------------------------------------------------------- buying: the BUY window

local INV = { "InventoryComponent.ItemNames", "InventoryComponent.ItemQuantities", "InventoryComponent.ItemVendorFlag", "InventoryComponent.ItemLocalGuids" }

-- What of the shop's lies in the player's pockets, not paid for yet: { id, n, guid }.
local function vendorItems(player)
    local v = Repl.export(player, INV)
    local ids, counts = Repl.splitArray(v[INV[1]] or "()"), Repl.splitArray(v[INV[2]] or "()")
    local flags, guids = Repl.splitArray(v[INV[3]] or "()"), Repl.splitArray(v[INV[4]] or "()")
    local out, all = {}, {}
    for i, raw in ipairs(ids) do
        local a, b, c, d = tostring(guids[i] or ""):match("A=(%-?%d+),B=(%-?%d+),C=(%-?%d+),D=(%-?%d+)")
        local g = a and { A = tonumber(a), B = tonumber(b), C = tonumber(c), D = tonumber(d) } or nil
        local e = { id = (raw:gsub('"', "")), n = math.max(1, math.floor(tonumber(counts[i]) or 1)), guid = g, key = tostring(guids[i]) }
        all[e.key] = e
        if flags[i] == "True" then out[#out + 1] = e end
    end
    return out, all
end

local buying = nil       -- { key, before = { [item] = pieces the player had } } while a BUY window of ours is open

-- How many pieces of each thing the player holds (those of the shop's not paid for yet apart).
local function holdings(player)
    local items, all = vendorItems(player)
    local own, shop = {}, {}
    for _, e in pairs(all) do own[e.id] = (own[e.id] or 0) + e.n end
    for _, e in ipairs(items) do
        own[e.id] = own[e.id] - e.n
        shop[e.id] = (shop[e.id] or 0) + e.n
    end
    return own, shop, items
end

-- A drug's tile in the BUY window: the game lays it out as an empty bag (it does so for every
-- shop but the one it knows to sell drugs). It gets its grams and what is in it, the way the
-- game's own drug shop fills its tiles; a bag bought from it is a bag like any other.
local MIX = '(MixContents_4_087C32B1445FBB5223EDA2A1A88D5B16=("%s"),MixProportions_7_B6CEC0E14F7E77A2F3CFCEB78B49F4C0=(1.000),'
    .. 'SubstanceForm_10_C925520C4AB9EFE7114FA789E8C6ED6A=%d,Humidity_13_89BE6EF14389F8190C5A7FA273040A2B=0,SubstanceName_16_B4DFC395423C963522E86AA3E95B2CFB="%s")'
local function fillBags(pl)
    local bags = nil
    for _, s in ipairs(KShop.stocks[pl.key] or {}) do
        if s.bag then
            bags = bags or {}
            bags[s.id] = s
        end
    end
    if not bags then return end
    for _, w in ipairs(Core.widgetsNamed("inventoryItemWidget_C", true)) do
        pcall(function()
            if not valid(w) or w.parentTag:ToString() ~= "VENDOR" or w.CurAmount ~= 0 then return end
            local id = w.ItemID:ToString()
            local s, d = bags[id], DRUGS[id]
            if not s or not d then return end
            Repl.importRaw(w, "MixProportions", MIX:format(id, d[1], d[2] or s.strain or "Weed"))
            w:widgetSetup(s.price, true, true, false, true, s.bag, FText(""))
        end)
    end
end

-- While the BUY window is open: nobody takes more of a thing than the place has today.
local function watchBuying(player, pl, o)
    local own, _, items = holdings(player)
    if not buying or buying.key ~= pl.key then buying = { key = pl.key, before = own } end
    local left = {}
    for _, s in ipairs(KShop.stocks[pl.key] or {}) do left[s.id] = s.max end
    local over = false
    for _, it in ipairs(items) do
        local room = left[it.id] or 0
        if it.n > room then
            -- (more than there is: the rest goes back)
            if it.guid then pcall(function() player.InventoryComponent:RemoveItem(it.guid, it.n - room) end) end
            it.n, over = room, true
        end
        left[it.id] = room - it.n
    end
    if over then
        pcall(function() player.InventoryWidget:RefreshInventory() end)
        pcall(function() player.InventoryWidget:countItemValue({}) end)
    end
end

-- The window closed: what the player has more of than before was bought.
local function settleBuying(player)
    local b = buying
    buying = nil
    if not b then return end
    local pl = byKey[b.key]
    if not pl then return end
    local own = holdings(player)
    local sold, any = soldToday(pl.key), false
    for _, s in ipairs(KShop.stocks[pl.key] or {}) do
        local n = math.min(s.max, (own[s.id] or 0) - (b.before[s.id] or 0))
        if n > 0 then
            sold[s.id] = (sold[s.id] or 0) + n
            KShop.stats.sold = KShop.stats.sold + n
            any = true
            log("Kowloon trades: place %d sold %d x %s", pl.key, n, s.id)
        end
    end
    if any then
        setMet(pl.key)
        recSave()
        ensureRows(pl, true)
    end
end

---------------------------------------------------------------- selling: the trade window

local TRADED = { "tradedItemIDs", "tradedItemQuantities", "tradedItemsAmounts", "TradedItemsMixProportions" }
-- How much of a bag is the drug itself (0 to 1), from the bag's mix as the game writes it.
function KShop.pureOf(mix, id)
    mix = tostring(mix or "")
    local names, parts = mix:match("MixContents[^=]*=%((.-)%)"), mix:match("MixProportions[^=]*=%((.-)%)")
    if not names or not parts then return 1 end
    local shares, i, pure, total = {}, 0, 0, 0
    for p in parts:gmatch("[^,]+") do shares[#shares + 1] = tonumber(p) or 0 end
    for n in names:gmatch("[^,]+") do
        i = i + 1
        total = total + (shares[i] or 0)
        if n:gsub('"', "") == id then pure = pure + (shares[i] or 0) end
    end
    return total > 0 and pure / total or 1
end
local window = nil       -- while the trade window is open for a sale to a keeper

local function saying(player)
    local ok, t = pcall(function() return player.dialogueWidget.txtDialLine:GetText():ToString() end)
    return ok and t or ""
end

local function openWindow(player, pl, o, npc)
    local screen = player.InventoryWidget
    if not valid(screen) or not o.info or not o.info.see then return end
    local was = Repl.export(npc, { "drugsDemandedID", "drugsDemandedQuantity", "drugsExpectedPrices" })
    -- (what the keeper takes stands where a client's wishes do in the game's own window:
    -- the things' pictures, dearest first)
    local ids, ones, prices = {}, {}, {}
    local list = {}
    for id, price in pairs(o.offer.wants or {}) do if price > 0 then list[#list + 1] = { id, price } end end
    table.sort(list, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    for i = 1, #list do
        ids[i], ones[i], prices[i] = '"' .. list[i][1] .. '"', "1", string.format("%.1f", list[i][2])
    end
    local buys = o.offer.buys
    if buys then
        -- (a buyer's window is the game's own for a sale to a client: one drug, so many grams)
        buys = { id = buys.id, left = KShop.buyLeft(pl, o.offer), price = KShop.buyPrice(o.offer), pure = buys.pure, name = (DRUGS[buys.id] or {})[2] or "Weed" }
        ids, ones, prices = { '"' .. buys.id .. '"' }, { tostring(buys.left) }, { string.format("%.1f", buys.price) }
    end
    Repl.import(npc, { drugsDemandedID = "(" .. table.concat(ids, ",") .. ")", drugsDemandedQuantity = "(" .. table.concat(ones, ",") .. ")",
        drugsExpectedPrices = "(" .. table.concat(prices, ",") .. ")" })
    -- (the window is laid out for a sale when its other side keeps no shop: for the moment
    -- of laying it out, the keeper does not)
    local ok, e = pcall(function()
        npc.shopOwner = false
        local done = pcall(function() screen:prepareInventoryMode(player.curContainer, npc, player) end)
        if not done then screen:prepareInventoryMode(nil, npc, player) end
    end)
    pcall(function() npc.shopOwner = true end)
    if not ok then
        log("Kowloon trades: the window could not be laid out: %s", tostring(e))
        pcall(Repl.import, npc, was)
        return
    end
    local tickets = o.offer.tickets
    pcall(function() screen.txtTradeTitle:SetText(FText(tickets and "CASH TICKETS" or "SELL")) end)
    -- (a window for a sale takes only drugs; told it is a shop's, it takes anything)
    if not buys then pcall(function() screen.tradeItemList.declineSale = true end) end
    local labels = {}
    pcall(function()
        local screenAddress = screen:GetAddress()
        for _, t in ipairs(FindAllOf("TextBlock") or {}) do
            pcall(function()
                local s = t:GetText():ToString()
                local new = (s:find("^DROP DRUGS") and (tickets and "DROP SCRATCHED\nTICKETS HERE" or "DROP IT HERE")) or (s == "Drugs expected:" and "") or nil
                if buys then new = s == "Drugs expected:" and s or nil end
                if not new then return end
                local outer = t:GetOuter()
                for _ = 1, 6 do
                    if not valid(outer) then return end
                    if outer:GetAddress() == screenAddress then break end
                    outer = outer:GetOuter()
                end
                if valid(outer) and outer:GetAddress() == screenAddress then
                    labels[#labels + 1] = { widget = t, text = s }
                    t:SetText(FText(new))
                end
            end)
        end
    end)
    window = { buys = buys, cashWas = cash(player), key = pl.key, screen = screen, dialogue = o.set.dialogue, line = o.info.see, was = was, labels = labels, wants = o.offer.wants,
        shown = list }
    for _, l in ipairs(labels) do if l.text == "Drugs expected:" then window.title = l.widget end end
    if buys then
        -- (a buyer's terms are one plain line under his name, what lies in the window a second one;
        -- the game's row for a client's wish, with its dark box, is put away)
        pcall(function()
            local rows = screen.tradeItemList:GetParent():GetChildAt(1)
            window.rows, window.rowsWas = rows, rows:GetVisibility()
            rows:SetVisibility(1)
        end)
    end
    pcall(function() o.set.dialogue.tradeReturnID = o.info.see end)
    log("Kowloon trades: place %d looks at what the player has", pl.key)
end

-- What lies in the window: what it is worth here, whether something in it is not wanted.
local function offered(w)
    if not valid(w.screen) or not valid(w.screen.tradeItemList) then return 0, false, 0 end
    local v = Repl.export(w.screen.tradeItemList, TRADED)
    local ids, counts = Repl.splitArray(v[TRADED[1]] or "()"), Repl.splitArray(v[TRADED[2]] or "()")
    local money, other = 0, false
    if w.buys then
        -- (bags of the one drug: their grams, and how much of each is the drug)
        local amounts, mixes = Repl.splitArray(v[TRADED[3]] or "()"), Repl.splitArray(v[TRADED[4]] or "()")
        local grams = 0
        for i, raw in ipairs(ids) do
            local g = (tonumber(amounts[i]) or 0) * math.max(1, math.floor(tonumber(counts[i]) or 1))
            local pure = KShop.pureOf(mixes[i], w.buys.id)
            if (raw:gsub('"', "")) ~= w.buys.id or pure < (w.buys.pure or KShop.BUYER_PURE) - 0.001 then other = true end
            grams = grams + g
            money = money + g * pure * w.buys.price
        end
        return math.floor(money + 0.5), other, #ids, grams
    end
    for i, raw in ipairs(ids) do
        local price = w.wants[(raw:gsub('"', ""))]
        if price then money = money + price * math.max(1, math.floor(tonumber(counts[i]) or 1)) else other = true end
    end
    return money, other, #ids
end

-- The window's rows of what a client wants are the keeper's here: each thing's picture and
-- what he pays for one; above them what lies in the window is worth to him.
local function dollars(n)
    return "$ " .. tostring(math.floor(n)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end
local ICON = "Icon_7_9183F95946ADBF277F39248EA95CF966"
local function wishes(w)
    local now = os.clock()
    if now - (w.wishAt or -1) < 0.2 then return end
    w.wishAt = now
    if w.buys then
        -- (the game's own rows: the drug and the grams; above them what the bags in the window bring)
        if w.title and valid(w.title) then
            local money, _, _, grams = offered(w)
            local b = w.buys
            local text = string.format("%s    %d g today    $%d a gram%s", b.name, math.floor(b.left + 0.5), math.floor(b.price + 0.5),
                b.pure > KShop.BUYER_PURE and string.format("    %d%% pure or better", math.floor(b.pure * 100 + 0.5)) or "")
            if (grams or 0) > 0 then text = text .. string.format("\n%d g in the window    %s", math.floor(grams + 0.5), dollars(money)) end
            if w.titleText ~= text then
                w.titleText = text
                w.title:SetText(FText(text))
            end
        end
        return
    end
    local rows = w.screen.tradeItemList:GetParent():GetChildAt(1)       -- (the box round the rows)
    local list = rows:GetChildAt(0)
    if not w.sized then
        w.sized = rows
        pcall(function() rows:SetMaxDesiredHeight(KShop.WANTS_HEIGHT) end)
    end
    local db = asset(ITEM_DB)
    for i, it in ipairs(w.shown or {}) do
        local row = list:GetChildAt(i - 1)
        if valid(row) and not (w.rowsDone and w.rowsDone[i] == row:GetAddress()) then
            w.rowsDone = w.rowsDone or {}
            w.rowsDone[i] = row:GetAddress()
            pcall(function() row.drugIcon:SetBrushFromTexture(db:FindRow(it[1])[ICON], false) end)
            pcall(function() row.txtDrugName:SetText(FText("")) end)
            pcall(function() row.TextBlock_0:SetText(FText("")) end)
            pcall(function() row.txtDrugAmount:SetText(FText(dollars(it[2]))) end)
        end
    end
    if w.title and valid(w.title) then
        local text = "Items value:  " .. dollars((offered(w)))
        if w.titleText ~= text then
            w.titleText = text
            w.title:SetText(FText(text))
        end
    end
end

local function closeWindow(player)
    local w = window
    window = nil
    if not w then return end
    pcall(function() if w.sized and valid(w.sized) then w.sized:ClearMaxDesiredHeight() end end)
    pcall(function() if w.rows and valid(w.rows) then w.rows:SetVisibility(w.rowsWas or 0) end end)
    local pl = byKey[w.key]
    local line = nil
    local ok, e = pcall(function()
        local money, other, n, grams = offered(w)
        if n == 0 then return end
        if other or (w.buys and grams > w.buys.left + 0.01) then
            w.screen:clearTradeItems()          -- (the game's own: everything back)
            line = other and REFUSED or TOO_MUCH
            return
        end
        local list = w.screen.tradeItemList
        list:ClearTradedItems()
        list:renderTradeItems()
        if money <= 0 then
            line = NOTHING
            return
        end
        pay(player, money, "Sold in Kowloon")
        pcall(function() Core.sound2D(player, asset("/Game/Audio/GUI/popupCashRecieved_SFX.popupCashRecieved_SFX"), 1, 1) end)
        KShop.stats.paid = KShop.stats.paid + money
        pcall(function()
            local Lotto = package.loaded["coop.lotto"]
            if Lotto and w.wants["ITEM-LOTTO-WIN-10"] then Lotto.stats.cashed = Lotto.stats.cashed + money end
        end)
        log("Kowloon trades: place %d paid $%d", w.key, money)
        if w.buys then
            addBought(w.key, grams)
            if pl and open[w.key] then open[w.key].talkDay = nil end      -- (his next greeting: what is left)
        end
        if pl then dealt(pl) end
        line = PAID
    end)
    if not ok then
        log("Kowloon trades: the window could not be settled: %s", tostring(e))
        pcall(function() w.screen:clearTradeItems() end)
    end
    pcall(function()
        if line and Core.alive(w.dialogue) and player then
            w.dialogue.tradeReturnID = w.line + line
            player.dialogueWidget:returnFromTrade()
        end
    end)
    pcall(function() if Core.alive(w.dialogue) then w.dialogue.tradeReturnID = 1 end end)
    -- (the keeper, when they are still the one who stood there)
    pcall(function()
        local npc = pl and keeperAt(pl, people())
        local o = open[w.key]
        if npc and o and npc:GetAddress() == o.at then Repl.import(npc, w.was) end
    end)
    for _, l in ipairs(w.labels or {}) do
        pcall(function() if valid(l.widget) then l.widget:SetText(FText(l.text)) end end)
    end
end

Core.onTick(function()
    if not live() then return end
    if next(open) == nil and not window and not buying then return end
    local player = World.player()
    if not player then
        window, buying = nil, nil
        return
    end
    if window then
        local on = false
        pcall(function() on = player.isTrading == true and valid(window.screen) end)
        if not on then
            closeWindow(player)
        else
            -- (the game takes ACCEPT away from a shop's window while nothing is being bought)
            pcall(function() window.screen.btnAcceptTrade:SetIsEnabled(true) end)
            pcall(wishes, window)
        end
        return
    end
    local pl, o, seller = tradingWith(player)
    if not pl then
        if buying then
            local ok, e = pcall(settleBuying, player)
            if not ok then log("Kowloon trades: %s", tostring(e)) end
        end
        return
    end
    if saying(player) == SEE and o.offer.wants then
        if os.clock() - (o.seeAt or -10) > 2 then
            o.seeAt = os.clock()
            local ok, e = pcall(openWindow, player, pl, o, seller)
            if not ok then log("Kowloon trades: %s", tostring(e)) end
        end
        return
    end
    local now = os.clock()
    if now - (o.watchAt or -1) < 0.15 then return end
    o.watchAt = now
    local ok, e = pcall(watchBuying, player, pl, o)
    if not ok then log("Kowloon trades: %s", tostring(e)) end
    pcall(fillBags, pl)
end)

---------------------------------------------------------------- furniture: one of each

local EQ_WIDGET = "/Game/GUI/EquipmentShopping/EquipmentShopInterfaceWidget.EquipmentShopInterfaceWidget_C"
local eqOpen = nil       -- { key, widget, bank } while a furniture screen of ours is open

local function bank()
    local n = 0
    pcall(function() n = tonumber(Core.find("mainComputer_C").playerBankMoney) or 0 end)
    return n
end

-- The furniture screen of a keeper of ours, when one is open.
local function furnitureScreen(player)
    local on = false
    pcall(function() on = player.equipmentShopOpen == true end)
    if not on then return nil end
    for _, w in ipairs(Core.widgets(EQ_WIDGET, true) or {}) do
        local key = nil
        pcall(function()
            if not w:IsInViewport() then return end
            local id = w.equipmentShopRef.ShopID:ToString()
            if id:sub(1, #KShop.ROW) == KShop.ROW then key = tonumber(id:sub(#KShop.ROW + 1)) end
        end)
        if key then return w, key end
    end
    return nil
end

local function checkout(w)
    local v = Repl.export(w, { "CheckoutItemNames", "checkoutItemQuantity" })
    local ids, counts = Repl.splitArray(v.CheckoutItemNames or "()"), Repl.splitArray(v.checkoutItemQuantity or "()")
    local out = {}
    for i, raw in ipairs(ids) do out[#out + 1] = { id = (raw:gsub('"', "")), n = math.floor(tonumber(counts[i]) or 1) } end
    return out
end

local eqAt = 0
Core.onTick(function()
    if not live() then return end
    if not eqOpen then
        -- (looked for only while a furniture keeper of ours is about, a few times a second)
        local any = false
        for _, o in pairs(open) do if o.offer.furniture then any = true break end end
        if not any or os.clock() - eqAt < 0.3 then return end
        eqAt = os.clock()
        local player = World.player()
        if not player then return end
        local w, key = furnitureScreen(player)
        if w then eqOpen = { key = key, widget = w, bank = bank(), basket = {} } end
        return
    end
    local player = World.player()
    local on = false
    pcall(function() on = player ~= nil and player.equipmentShopOpen == true and valid(eqOpen.widget) end)
    if on then
        -- one of each: a second one in the basket goes back
        pcall(function()
            local list = eqOpen.widget.checkoutItemQuantity
            local over = false
            for i = 1, list:GetArrayNum() do
                if list[i] > 1 then
                    list[i] = 1
                    over = true
                end
            end
            if over then
                eqOpen.widget:renderCheckoutItems()
                eqOpen.widget:recalcCheckout()
            end
        end)
        local ok, basket = pcall(checkout, eqOpen.widget)
        if ok then
            -- (the basket empties when the order is paid: what was in it before, and the money gone, say what was bought)
            if #basket == 0 and #eqOpen.basket > 0 and bank() < eqOpen.bank then
                local sold = soldToday(eqOpen.key)
                if not (byKey[eqOpen.key] and byKey[eqOpen.key].fixed) then for _, it in ipairs(eqOpen.basket) do sold[it.id] = 1 end end
                KShop.stats.sold = KShop.stats.sold + #eqOpen.basket
                setMet(eqOpen.key)
                recSave()
                log("Kowloon trades: place %d sold %d pieces of furniture", eqOpen.key, #eqOpen.basket)
                eqOpen.bank = bank()
            end
            eqOpen.basket = basket
        end
        return
    end
    -- (the screen closes when the order is paid, the basket still in it: the money gone says so)
    local closed = eqOpen
    local key = closed.key
    eqOpen = nil
    if #closed.basket > 0 and bank() < closed.bank then
        local sold = soldToday(key)
        if not (byKey[key] and byKey[key].fixed) then for _, it in ipairs(closed.basket) do sold[it.id] = 1 end end
        KShop.stats.sold = KShop.stats.sold + #closed.basket
        setMet(key)
        recSave()
        log("Kowloon trades: place %d sold %d pieces of furniture", key, #closed.basket)
    end
    if byKey[key] then ensureRows(byKey[key], true) end
end)

---------------------------------------------------------------- services: answers of the talk

-- Colours the hair dyer's bottles give: a game hair material with other colours.
local ALL_DYES = {
    { id = "MI_hair_dye_green", name = "Green", c = { 0.02, 0.45, 0.08 } }, { id = "MI_hair_dye_pink", name = "Pink", c = { 0.9, 0.12, 0.45 } },
    { id = "MI_hair_dye_purple", name = "Purple", c = { 0.28, 0.03, 0.6 } }, { id = "MI_hair_dye_orange", name = "Orange", c = { 0.95, 0.3, 0.02 } },
    { id = "MI_hair_dye_teal", name = "Teal", c = { 0.0, 0.5, 0.45 } }, { id = "MI_hair_dye_crimson", name = "Crimson", c = { 0.6, 0.0, 0.03 } },
    { id = "MI_hair_dye_yellow", name = "Yellow", c = { 0.9, 0.75, 0.05 } }, { id = "MI_hair_dye_silver", name = "Silver", c = { 0.55, 0.6, 0.68 } },
    { id = "MI_hair_dye_blue", name = "Cobalt", c = { 0.0, 0.17, 0.5 }, kept = true },
}
-- (`kept`: a colour no dyer gives any more, blue hair being the wall's alone, see
-- coop/wallquest.lua. Hair that has it keeps it.)
local DYES = {}
for _, d in ipairs(ALL_DYES) do if not d.kept then DYES[#DYES + 1] = d end end
KShop.DYES = DYES
pcall(function()
    local Avatar = require("coop.avatar")
    for _, d in ipairs(ALL_DYES) do
        local function col(k) return { R = d.c[1] * k, G = d.c[2] * k, B = d.c[3] * k, A = 1 } end
        Avatar.TINTS[d.id] = { from = "MI_ma_hair_03_amy", vectors = { RootColor = col(0.8), TipColor = col(1), Tangent = col(1.05), TangentA = col(1.6),
            TangentB = col(1.2) } }
        if Avatar.HAIR_MATERIALS then Avatar.HAIR_MATERIALS[d.id] = true end
    end
end)

local function dye(player, pl, o)
    local Look = package.loaded["coop.look"]
    local state = Look and Look.state and Look.state()
    if not state or not Look.commit then return "The bottles are empty today." end
    local worn = ""
    pcall(function() worn = tostring(Look.current().hair or "") end)
    if worn == "" then return "Nothing to colour up there. Grow some first." end
    if cash(player) < KShop.DYE_PRICE then return "One hundred. You don't have it." end
    local d = o.bottle
    o.bottle = nil
    if not d or d.id == state.hairColour then return "Ask me again. I put the bottle down." end
    pcall(function() player:chargeMoney(KShop.DYE_PRICE, false) end)
    pcall(function() KShop.sampleOff() end)
    state.hairColour = d.id
    KShop.nextBottle("k" .. tostring(pl.key))
    pcall(Look.commit)
    KShop.stats.dyed = KShop.stats.dyed + 1
    dealt(pl)
    log("Kowloon trades: place %d dyed the player's hair %s", pl.key, d.name)
    return oneOf(math.random, { "%s. It suits you. Don't wash it today.", "%s. Not what I expected either.", "There. %s. No refunds.", "%s. You wanted to look different." })
        :format(d.name)
end

-- The bottle a hair dyer has out: the same however often it is asked for. Once it has been
-- paid for and is in the hair he has another out (KShop.nextBottle); the next day there is
-- a new one by itself. `who` names the dyer (a place of the city, or one of the mod's own).
-- How many were used today is the player's own and kept (coop/colours.lua).

local function bottleTurns()
    local C = package.loaded["coop.colours"]
    local t = C and C.pref("bottles") or nil
    if type(t) ~= "table" or t.day ~= today() or type(t.turns) ~= "table" then t = { day = today(), turns = {} } end
    return t
end

local function nameSeed(who)
    local n = 0
    for i = 1, #who do n = (n * 31 + who:byte(i)) % 1000003 end
    return n
end

-- Returns the entry of DYES (nil: none to be had): never the colour the hair has.
function KShop.bottle(who, hairColour)
    who = tostring(who)
    local order = shuffled(rng(today() * 977 + nameSeed(who) * 131), DYES)
    local open = {}
    for _, d in ipairs(order) do if d.id ~= hairColour then open[#open + 1] = d end end
    if #open == 0 then return nil end
    local turn = tonumber(bottleTurns().turns[who]) or 0
    return open[turn % #open + 1]
end

function KShop.nextBottle(who)
    who = tostring(who)
    local t = bottleTurns()
    local turns = {}
    for k, v in pairs(t.turns) do turns[k] = v end
    turns[who] = (tonumber(turns[who]) or 0) + 1
    local C = package.loaded["coop.colours"]
    if C then C.setPref("bottles", { day = t.day, turns = turns }) end
end

-- The cloth dyers' vats: a place has one colour a day; the outfit worn takes it as its main
-- colour (coop/avatar.lua) until it is washed out or dyed again.
local function sampleOff() end
KShop.sampleOff = sampleOff

local function cloth(player, pl, o, wash)
    local Look = package.loaded["coop.look"]
    local state = Look and Look.state and Look.state()
    if not state or not Look.commit then return "The vat is empty today." end
    pcall(Look.current)
    state.dyes = state.dyes or {}
    local worn = state.outfit
    if wash then
        if not state.dyes[worn] then return "Nothing of mine in that. It is the colour it came in." end
        if cash(player) < KShop.WASH_PRICE then return string.format("$%d for the soap. You don't have it.", KShop.WASH_PRICE) end
        pcall(function() player:chargeMoney(KShop.WASH_PRICE, false) end)
        state.dyes[worn] = nil
        pcall(Look.commit)
        dealt(pl)
        return "Out it goes. As it came from the shop."
    end
    local vat = vatOf(pl)
    if state.dyes[worn] == vat[2] then return string.format("That is %s already. Come back when the vat is another.", vat[1]:lower()) end
    if cash(player) < KShop.CLOTH_PRICE then return string.format("$%d. You don't have it.", KShop.CLOTH_PRICE) end
    pcall(function() player:chargeMoney(KShop.CLOTH_PRICE, false) end)
    state.dyes[worn] = vat[2]
    pcall(Look.commit)
    sampleOff()
    KShop.stats.clothed = (KShop.stats.clothed or 0) + 1
    dealt(pl)
    log("Kowloon trades: place %d dyed the player's outfit %s %s", pl.key, tostring(worn), vat[1])
    return oneOf(math.random, { "%s. Don't sit on anything for an hour.", "%s. It will dry on the way.", "There. %s. Wash it alone.", "%s. Better than it was." }):format(vat[1])
end

local NUMBER = { "One", "Two", "Three", "Four", "Five", "Six" }
local function dice(player, pl, o, call)
    local stake = o.offer.stake or 100
    if cash(player) < stake then return string.format("No money, no dice. $%d.", stake) end
    local a, b, c = math.random(6), math.random(6), math.random(6)
    local sum = a + b + c
    local thrown = string.format("%s, %s, %s.", NUMBER[a], NUMBER[b]:lower(), NUMBER[c]:lower())
    KShop.stats.thrown = KShop.stats.thrown + 1
    dealt(pl)
    if a == b and b == c then
        pcall(function() player:chargeMoney(stake, false) end)
        return thrown .. " Three of a kind. The house takes it."
    end
    local big = sum >= 11
    if big == (call == "big") then
        pay(player, stake, "Dice in Kowloon")
        return string.format("%s %d, %s. Yours.", thrown, sum, big and "big" or "small")
    end
    pcall(function() player:chargeMoney(stake, false) end)
    return string.format("%s %d, %s. Mine.", thrown, sum, big and "big" or "small")
end

Core.Hooks.add(DIALOGUE .. ":" .. EVENT, function(ctx)
    if not live() or next(open) == nil then return end
    local d = ctx:get()
    local pl, o = placeOfDialogue(d)
    if not pl then return end
    local player = World.player()
    if not player then return end
    -- (what another module has added to the talk comes first: a den of cards has it as well)
    local added = o.info and o.info.acts[saying(player)]
    if added and KShop.actExt[added] then
        local ok, text = pcall(KShop.actExt[added], player, pl, o)
        if not ok then
            log("Kowloon trades: %s at place %d: %s", added, pl.key, tostring(text))
            text = "Not now."
        end
        say(player, tostring(text))
        return
    end
    if o.offer.trade == "barber" then
        dealt(pl)
        Core.after(0.25, function() if KShop.onBarber then pcall(KShop.onBarber, pl) end end)
        return
    end
    if o.offer.trade == "blackjack" or o.offer.trade == "holdem" then
        -- (the talk has ended: the card screen of coop/kden.lua, loaded the first time it is wanted)
        dealt(pl)
        Core.after(0.25, function()
            if not live() then return end
            local ok, e = pcall(function() require("coop.kden").open(pl, o) end)
            if not ok then log("Kowloon trades: the cards at place %d: %s", pl.key, tostring(e)) end
        end)
        return
    end
    local what = o.info and o.info.acts[saying(player)]
    if not what then return end
    if what == "vat" then return end
    if what == "bottle" then
        -- (the bottle he has out: any colour but the one the hair has; the same until it is used)
        local worn, state = "", nil
        pcall(function()
            local Look = package.loaded["coop.look"]
            state = Look.state()
            worn = tostring(Look.current().hair or "")
        end)
        if worn == "" or not state then
            o.bottle = nil
            say(player, "Nothing to colour up there. Grow some first.")
            return
        end
        local who = "k" .. tostring(pl.key)
        local d = KShop.bottle(who, state.hairColour)
        o.bottle = d
        if not d then
            say(player, "The bottles are empty today.")
            return
        end
        say(player, string.format("This bottle is %s. $%d and it is yours.", d.name:lower(), KShop.DYE_PRICE))
        return
    end
    local ok, text = pcall(function()
        if what == "dye" then return dye(player, pl, o) end
        if what == "cloth" or what == "wash" then return cloth(player, pl, o, what == "wash") end
        return dice(player, pl, o, what)
    end)
    if not ok then
        log("Kowloon trades: %s at place %d: %s", what, pl.key, tostring(text))
        text = "Not now."
    end
    say(player, text)
end)

---------------------------------------------------------------- the two shops on the map

local fixedMarks = {}        -- place key -> its marker on the map
Core.every(2, function()
    if not live() then return end
    local Hud = package.loaded["coop.hud"]
    if type(Hud) ~= "table" or not Hud.mapMarker then return end
    local on = active() and cityOk and Hud.ready()
    if not on then
        for key, m in pairs(fixedMarks) do
            pcall(Hud.forgetMarker, m)
            fixedMarks[key] = nil
        end
        return
    end
    for _, pl in ipairs(KShop.fixed or {}) do
        local m = fixedMarks[pl.key]
        if not m or not Core.alive(m) then
            -- (the two stand close together: their marks are set a little apart, so the names can be read)
            local mid, n = 0, 0
            for _, o in ipairs(KShop.fixed) do mid, n = mid + o.y, n + 1 end
            local y = pl.y + ((pl.y >= mid / n) and KShop.MARK_APART or -KShop.MARK_APART)
            fixedMarks[pl.key] = Hud.mapMarker(pl.fixed.mark or pl.fixed.name, pl.fixed.text, pl.x, y, pl.z, Hud.MARKER_SHOP)
        end
    end
end)

---------------------------------------------------------------- keeping it all in order

World.listen("loading", function()
    if not live() then return end
    -- (the level stays: the keepers are let go; the pool's actors stay parked)
    closeAll()
    window, buying, eqOpen = nil, nil, nil
end)

pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_LoadFromFile", function()
    if live() then tablesAt = nil end
end)

function KShop.open() return open end
function KShop.places() return places end
function KShop.place(key) return byKey[key] end
-- The keeper standing at a place now (from the world's own list of the living), or nil.
function KShop.keeperOf(key)
    local pl = byKey[key]
    return pl and keeperAt(pl, people()) or nil
end
function KShop.pool() return pool end
function KShop.adopt(pl) byKey[pl.key] = pl end
KShop.cash, KShop.pay, KShop.say, KShop.pocket = cash, pay, say, pocket

return KShop
