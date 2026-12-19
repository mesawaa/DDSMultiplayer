-- Dead letters: the first part of the Bends' story (coop/bends.lua brings the Bends).
--
-- A runner was picked up at the checkpoint, and what he carried still lies in three dead
-- drops of the Bends. The owner of the general store in South Bends, whose shop took the
-- runner's parcels, wants those drops empty before a patrol finds them:
--
--   * Talking to him (the game's own dialogue screen, as with the mod's other people:
--     coop/edwin.lua) once North Bends is unlocked puts the first parcel into the drop by
--     the checkpoint road, with the game's own package task and map marker. (North Bends
--     itself is unlocked the game's way, by level and South Bends' respect: the story holds
--     nothing of the map back, it begins there.)
--   * That parcel holds sugared weed, which goes back to him.
--
-- Before all that, the market finds the player: once an area of the Bends is unlocked, the
-- next package of Eddie's that lands in a dead drop of the Bends has a USB stick in it (and
-- while it is due, Eddie's packages are sent to the Bends' drops more often). The stick is
-- an item (a row added to the game's item table, with the game's flash drive picture). The
-- next time Shady Comm is opened with it in the pockets it is used up: the dark-net market
-- (coop/demos.lua) is in the contact list from then on, and its first order ships free and
-- comes to a dead drop of the Bends.
--   * Told about the first parcel, the store owner pays and names the other two; told about
--     those, he pays again and the first part ends (`trust` 1).
--   * From then on the print shop's driver stands by his truck in the depot after dark. His
--     first job, the paper run: a box out of the depot's container into the crate beside the
--     cellar hatch at the farm in sector A, and what waits in that crate back into the
--     container. The box holds LSD and what comes back is acetone, both things of the
--     game's: whoever keeps the box cannot finish the job.
--
-- Nobody who sells on the market is met: the store owner knows runners and drivers, not
-- the people they work for.
--
-- While the Bends are not in the world (or with BendsStory = false in config.lua) none of
-- this runs: the market opens by level as before. A world that has ordered at the market
-- before the story reached it keeps the market.
--
-- The story is the host's: its state is kept with the host's save (coop/guests.lua,
-- Guests.worldData) and the host's game moves it on. A guest is told what its market and
-- map need (invited, free shipping, North Bends); talking to the store owner moves
-- nothing on in a guest's game.

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Avatar = require("coop.avatar")
local Hud = require("coop.hud")
local Look = require("coop.look")
local Repl = require("coop.repl")
local Guests = require("coop.guests")
local Bends = require("coop.bends")
local Demos = require("coop.demos")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_LETTERS_GEN") or 0) + 1
_G.DDSMP_LETTERS_GEN = GEN
local function live() return rawget(_G, "DDSMP_LETTERS_GEN") == GEN end

local Letters = { NAME = "Jako", DRIVER = "Driver" }
Letters.STARTS_WITH = "BENDS_NORTH"      -- the area whose unlocking starts the story

local INTERFACE = "/Game/GUI/shadyCommInterface.shadyCommInterface_C"
local DIALOGUE = "/Game/Interactive/dialogueInstance.dialogueInstance_C"
local DROP = "/Game/LocationMarkers/smug_DeadDrop.smug_DeadDrop_C"

-- The three parcels: the drop (its locationIDNam, mapext/npc.py), what lies in it (a
-- product of the market's, grams, share of filler) and what the store owner pays once
-- he hears of it.
Letters.PARCELS = {
    { drop = "DEAD-MX-105", product = "w6", grams = 25, cut = 0.10 },
    { drop = "DEAD-MX-102", product = "amph", grams = 30, cut = 0 },
    { drop = "DEAD-MX-101", product = "lsd", grams = 10, cut = 0 },
}
Letters.PAY = { first = 150, rest = 400 }
Letters.TASK = "Dead letters"
-- Experience, in line with the game's own story steps (200 to 600 for an errand, 500 for a
-- gang's job): for the task of each parcel, of the stick and of each leg of a job (paid by
-- the game when the task is done), and for what the store owner and the driver are told
-- (`told`, `cleared`, `job`).
Letters.XP = { parcel = 250, stick = 300, leg = 200, told = 250, cleared = 600, job = 500 }
-- `redirect`: while the stick is due, the share of Eddie's orders sent to a free drop of an
-- unlocked area of the Bends (the game's own pick may land there too).
Letters.STICK = { name = "A USB stick", desc = "Plug it in at your laptop", id = "ITEM-BENDS-USB-STICK", item = "USB stick", redirect = 0.5,
    text = "A cheap USB stick. Someone drew a small orange O on it.", icon = "/Game/PsychedelicGang/flashDrive_icon.flashDrive_icon" }
-- The driver's first job. `from`: the depot's container (a dead drop); `crate`: the farm crate's
-- number (mapext/npc.py); `out`: what the box holds; `back`: what waits in the crate.
Letters.JOB = { name = "Paper run", from = "DEAD-MX-101", crate = 110, out = { product = "lsd", grams = 50 },
    back = { item = "ITEM-ACETHONE", units = 5, amount = 100 }, pay = 700 }
-- He is at the depot from this hour to that one.
Letters.NIGHT = { from = 20, to = 6 }

-- What is said at each point: the store owner's line, the player's answer.
local LINES = {
    closed = { "Not today.", "Fine" },
    start = { "New face. Good. I have parcels lying where they should not, and nobody to fetch them.", "Where?" },
    first = { "The can by the checkpoint road. Before a patrol looks into it.", "On it" },
    stick = { "Sugared weed. That goes back to its owner, and he will want it all.", "Were there more?" },
    stick_gone = { "The weed is gone? Then that parcel paid you already.", "Were there more?" },
    rest = { "Two more. The bin by the court, and the container in the depot.", "On it" },
    paper = { "Paper for the print shop. So that is whose runner he was.", "Whose?" },
    after = { "The print shop's driver was in. Asked who cleared the drops. He loads at the depot after dark.", "Good" },
    d_offer = { "You cleared the drops. Then you can fill one. A box goes from the container here to the farm past the wall.", "Where at the farm?" },
    d_box = { "The box is in the container. It goes into the crate by the farm's cellar hatch.", "On it" },
    d_farm = { "The crate by the cellar hatch, at the farm past the wall. The cellar is our way in and out.", "On it" },
    d_back = { "Something waits in that crate. It comes back here, into the container.", "On it" },
    d_paid = { "It is all there. Somebody is pleased with you.", "Who?" },
    d_none = { "I drive. I do not ask. We are square, you and the shop.", "Fine" },
    guest = { "I talk to whoever runs your crew.", "Fine" },
}

-- What he says as a shopkeeper, once he has nothing of the story to tell: one of these, and
-- the answer opens his shop (coop/bstore.lua).
local VENDOR = { "What will it be?", "Take your time. It is all on the rack.", "Jackets, glasses, the usual.", "Looking costs nothing.",
    "You know where the rack is.", "Good cloth. Try it on." }
local VENDOR_ANSWER = "Show me what you have"

local function authority() return not World.shared() or World.role == "host" end
local function on()
    if Core.config.BendsStory == false or not Demos.enabled() then return false end
    local s = Bends.state()
    return s ~= nil and s.active == true
end

---------------------------------------------------------------- the story's record

local mirror = {}        -- a guest's: what the host told it

local function record()
    if not authority() then return mirror end
    local r = Guests.worldData("letters")
    r.step = r.step or 0
    r.l = r.l or {}
    -- a world that ordered at the market before the story reached it
    if r.step == 0 and not r.invited then
        local d = Guests.worldData("demos")
        if (tonumber(d.seq) or 0) > 0 then r.invited, r.north = true, true end
    end
    return r
end
Letters.record = record

local lastTold = nil
local function tell(to)
    if not authority() or not World.shared() then return end
    local r = record()
    local driver = (tonumber(r.step) or 0) >= 3
    local sig = string.format("%s %s %s %s", tostring(r.invited), tostring(r.free), tostring(r.north), tostring(driver))
    if not to and sig == lastTold then return end
    if not to then lastTold = sig end
    Net.send("ltst", { i = r.invited == true, f = r.free == true, n = r.north == true, d = driver }, to)
end

Net.on("ltst", function(sender, data)
    if not live() or authority() then return end
    if sender ~= (World.host or Net.S.owner) then return end
    mirror.invited, mirror.free, mirror.north = data.i == true, data.f == true, data.n == true
    mirror.step = data.d == true and 3 or 0
end)

-- The market's door, its first shipping, the drop of the first order; North Bends on the map.
Demos.gate = function()
    if not live() or not on() then return nil end
    return record().invited == true
end
Demos.freeShipping = function() return live() and on() and record().free == true end
Demos.onPlaced = function(o)
    if not live() or not on() or not authority() then return end
    local r = record()
    if r.free then
        r.free, r.first = false, o.n
        log("Letters: the first order (D-%04d) ships free, to the Bends", o.n)
        tell()
    end
end

local function dropId(d)
    local id = nil
    pcall(function() id = d.locationIDNam:ToString() end)
    return id
end

Demos.dropFor = function(o, free)
    if not live() or not on() or not o or o.n ~= record().first then return nil end
    -- (South Bends' own while North Bends is not open, then any of the Bends')
    local south, any = nil, {}
    for _, d in ipairs(free) do
        local id = dropId(d) or ""
        if id == Letters.PARCELS[1].drop then south = d end
        if id:find("^DEAD%-MX%-") then any[#any + 1] = d end
    end
    return south or any[1]
end
Demos.onPicked = function(o)
    if not live() or not on() or not authority() then return end
    local r = record()
    if o.n == r.first and not r.north then
        r.north = true
        log("Letters: the first package is picked up")
        tell()
    end
end
-- (no area is held back by the story: North Bends is unlocked by level and respect, and the
-- story starts once it is)
Bends.gate = nil

local function hour()
    local h = 12
    pcall(function() h = tonumber(Core.find("dayTimeControler_C").curHour) or 12 end)
    return h
end
-- The driver is at the depot after dark, once the store owner has spoken of him.
Bends.shown = function(key)
    if key ~= "driver" then return true end
    if not live() or not on() then return false end
    if (tonumber(record().step) or 0) < 3 then return false end
    local h = hour()
    return h >= Letters.NIGHT.from or h < Letters.NIGHT.to
end

---------------------------------------------------------------- the stick as an item

-- The item row's fields (the game's NewItemStructure).
local IR = {
    name = "Name_2_FF6B1B3640DC8500F30969AD1A856723", desc = "Description_4_35628C2940A2D525609C95B5117627A9",
    icon = "Icon_7_9183F95946ADBF277F39248EA95CF966", size = "Size_11_DA41073149E4068109A8AB8E696904F9",
    weight = "Weight_13_021ECC0A46EA3F14A02418AA4DB9743B", actor = "ActorClass_16_F5DFA0B44AED17EA1ACCD6BAA11A44E6",
    cat = "Category_20_4D582CF747C56D9FA5FEB3BB8E3352EF", stack = "CanStack_23_F3E61B4F4566F31AF4248FAAF5A8CA86",
    stackMax = "StackMaxSize_26_8F7C50134A1C333C95AC528E9B2D8226", defAmount = "DefaultAmount_28_92DC36D146C4C881302ADB822BE4DA16",
    maxAmount = "MaxAmount_30_A9F0786545866BB36EC0868C59DA7E92",
}
local ITEM_DB = "/Game/DataTables/ItemDatabase.ItemDatabase"
local CARRIER = "/Game/Interactive/pickupItemBase.pickupItemBase_C"
local stickRowAt = nil
local function loaded(path)
    local o = nil
    pcall(function() o = LoadAsset(path) end)
    if valid(o) then return o end
    o = StaticFindObject(path)
    return valid(o) and o or nil
end
-- The stick's row in the game's item table (once per table object). It is of the keys' kind:
-- one use, and the game's inventory does not drop it.
local function ensureStick()
    local db = Core.class(ITEM_DB) or loaded(ITEM_DB)
    if not db then return false end
    if stickRowAt == db:GetAddress() then
        local ok, row = pcall(function() return db:FindRow(Letters.STICK.id) end)
        if ok and row ~= nil then return true end
    end
    local ok, e = pcall(function()
        local row = { [IR.name] = FText(Letters.STICK.item), [IR.desc] = FText(Letters.STICK.text), [IR.size] = 0.1, [IR.weight] = 0.02,
            [IR.actor] = loaded(CARRIER), [IR.cat] = 9, [IR.stack] = false, [IR.stackMax] = 1, [IR.defAmount] = 1, [IR.maxAmount] = 1 }
        local icon = loaded(Letters.STICK.icon)
        if icon then row[IR.icon] = icon end
        db:AddRow(Letters.STICK.id, row)
    end)
    if not ok then
        log("Letters: the stick's item could not be made: %s", tostring(e))
        return false
    end
    stickRowAt = db:GetAddress()
    return true
end
Letters.ensureStick = ensureStick

-- How many of an item an inventory holds, and (for a drug of the market's) how many grams.
local function countOf(inv, id)
    local n = 0
    pcall(function()
        inv.ItemNames:ForEach(function(_, el) if el:get():ToString() == id then n = n + 1 end end)
    end)
    return n
end
local function takeItem(inv, id)
    local guid = nil
    pcall(function()
        inv.ItemNames:ForEach(function(i, el)
            if not guid and el:get():ToString() == id then guid = inv.ItemLocalGuids[i] end
        end)
    end)
    if not guid then return false end
    pcall(function() inv:RemoveItem(guid, 1) end)
    return true
end

-- The first parcel's weed in the player's pockets: its stacks { guid, units, grams } and
-- the grams of all of them. It is known by its kind and by the name its mix has.
local function parcelWeed(player)
    local def = Letters.PARCELS[1]
    local product = Demos.PRODUCTS[def.product]
    local out, grams = {}, 0
    if not product then return out, 0 end
    pcall(function()
        local inv = player.InventoryComponent
        local K = "InventoryComponent.ItemMixProportions"
        local mixes = Repl.splitArray(Repl.export(player, { K })[K] or "()")
        inv.ItemNames:ForEach(function(i, el)
            if el:get():ToString() == product.item and tostring(mixes[i] or ""):find(product.sub, 1, true) then
                local units, amount = tonumber(inv.ItemQuantities[i]) or 1, tonumber(inv.ItemCurAmount[i]) or 0
                out[#out + 1] = { guid = inv.ItemLocalGuids[i], units = units, grams = units * amount }
                grams = grams + units * amount
            end
        end)
    end)
    return out, grams
end
Letters.parcelWeed = function() return select(2, parcelWeed(World.player())) end

---------------------------------------------------------------- parcels

local function questManager() return Core.find("questManager_C") end

local function dropNamed(id)
    for _, d in ipairs(Core.actors(DROP) or FindAllOf("smug_DeadDrop_C") or {}) do
        if Core.alive(d) and dropId(d) == id then return d end
    end
    return nil
end

local function newTask(name, desc, xp)
    local out = {}
    questManager():createNewTask(FText(name), FText(desc), xp or 50.0, "", false, { X = 0, Y = 0, Z = 0 }, FText(""), FText(""), false, -1, true, out)
    return tonumber(out.AssignedID) or 0
end

-- Puts parcel `i` into its drop. False while the drop is not there or holds a package.
local function put(i)
    local def = Letters.PARCELS[i]
    local drop = dropNamed(def.drop)
    if not drop or not valid(drop.dropContainer) then return false end
    local box = drop.dropContainer
    if box.retrieveTaskID ~= 0 or Letters.reserved(def.drop) then return false end
    local product = Demos.PRODUCTS[def.product]
    if not product then return false end
    local r = record()
    local name = drop.DeadDropName:ToString()
    local task = newTask(Letters.TASK, "Retrieve package from " .. name, Letters.XP.parcel)
    local l = drop:K2_GetActorLocation()
    -- (the record first: whatever fails after this, the parcel is not put twice)
    r.l[tostring(i)] = { st = "out", task = task, dn = name, x = l.X, y = l.Y, z = l.Z }
    Demos.addStacks(box, product, def.cut, def.grams, nil)
    box.retrieveTaskID = task
    log("Letters: parcel %d is in '%s' (task %d)", i, name, task)
    return true
end

local function parcel(i) return record().l[tostring(i)] end

---------------------------------------------------------------- the stick in Eddie's package

local ORDER = "/Game/Interactive/orderInstance.orderInstance_C"
-- The Bends' drops by area (their locationIDNam), for the packages sent there.
Letters.AREA_DROPS = { BENDS_SOUTH = { "DEAD-MX-105" }, BENDS_NORTH = { "DEAD-MX-101", "DEAD-MX-102", "DEAD-MX-103", "DEAD-MX-104" } }

-- Is a drop the one an order of Eddie's (not yet arrived) is bound for?
function Letters.reserved(id)
    for _, o in ipairs(Core.actors(ORDER) or {}) do
        local bound = nil
        pcall(function() bound = o.smuggleLocationStringID:ToString() end)
        if bound == id then return true end
    end
    return false
end

local function stickDue()
    if not on() or not authority() then return false end
    local r = record()
    if r.invited or r.stickSent then return false end
    return Bends.unlocked and (Bends.unlocked("BENDS_SOUTH") or Bends.unlocked("BENDS_NORTH")) or false
end
Letters.stickDue = stickDue

-- A new order of Eddie's: while the stick is due, sometimes sent to a free drop of the Bends.
local seenOrders = {}
Core.Hooks.add(ORDER .. ":SetupOrder", function(ctx)
    if not live() or not stickDue() then return end
    local o = ctx:get()
    if not valid(o) then return end
    local address = o:GetAddress()
    if seenOrders[address] then return end            -- (a merged order keeps its drop)
    seenOrders[address] = true
    local now = ""
    pcall(function() now = o.smuggleLocationStringID:ToString() end)
    if now:find("^DEAD%-MX%-") or math.random() >= Letters.STICK.redirect then return end
    local free = {}
    for area, ids in pairs(Letters.AREA_DROPS) do
        if Bends.unlocked(area) then
            for _, id in ipairs(ids) do
                local d = dropNamed(id)
                if d and valid(d.dropContainer) and d.dropContainer.retrieveTaskID == 0 then free[#free + 1] = d end
            end
        end
    end
    if #free == 0 then return end
    local d = free[math.random(#free)]
    pcall(function()
        o.orderSmuggleLocation = d
        o.smuggleLocationStringID = d.locationIDNam
    end)
    log("Letters: Eddie's order goes to '%s' (the stick is due)", tostring(dropId(d)))
end)

-- Eddie's package has just landed: in a drop of the Bends while the stick is due, the stick
-- goes in with it.
Core.Hooks.add(ORDER .. ":spawnOrderPackage", function(ctx)
    if not live() or not stickDue() then return end
    local o = ctx:get()
    if not valid(o) then return end
    local d = nil
    pcall(function() d = o.orderSmuggleLocation end)
    if not valid(d) or not (dropId(d) or ""):find("^DEAD%-MX%-") then return end
    local box = d.dropContainer
    if not valid(box) or box.retrieveTaskID == 0 or not ensureStick() then return end
    local before = countOf(box.InventoryComponent, Letters.STICK.id)
    pcall(function()
        box.InventoryComponent:AddItem(FName(Letters.STICK.id), FText(""), 1, 1, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, false, {}, {}, {})
    end)
    if countOf(box.InventoryComponent, Letters.STICK.id) > before then
        local r = record()
        r.stickSent, r.stick, r.stickItem = dropId(d), true, true
        log("Letters: the stick went into Eddie's package in '%s'", tostring(dropId(d)))
    end
end)

-- The stick found in the pockets: its task, once.
local function stickTask(player)
    local r = record()
    if not r.stickSent or r.invited or (r.stickTask or 0) > 0 then return end
    if countOf(player.InventoryComponent, Letters.STICK.id) > 0 then
        r.stickTask = newTask(Letters.STICK.name, Letters.STICK.desc, Letters.XP.stick)
    end
end
local function taken(i) local p = parcel(i) return p ~= nil and p.st == "taken" end

-- A world where no package of Eddie's brings the stick (he is no longer ordered from, or
-- his packages never land in the Bends): some days after it fell due the stick waits in a
-- free drop of the Bends as a package of its own, with the game's package task.
Letters.STICK.days = 3
local function stickAlone()
    if not stickDue() then return end
    local r = record()
    local day = Demos.today()
    r.stickFrom = r.stickFrom or day
    -- (the day's number starts again with a new month: any other distance is far enough)
    if math.abs(day - r.stickFrom) < Letters.STICK.days or day == r.stickTried then return end
    r.stickTried = day
    if not ensureStick() then return end
    for area, ids in pairs(Letters.AREA_DROPS) do
        if Bends.unlocked(area) then
            for _, id in ipairs(ids) do
                local d = dropNamed(id)
                local box = d and d.dropContainer
                if box and valid(box) and box.retrieveTaskID == 0 and not Letters.reserved(id) then
                    local before = countOf(box.InventoryComponent, Letters.STICK.id)
                    pcall(function()
                        box.InventoryComponent:AddItem(FName(Letters.STICK.id), FText(""), 1, 1, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, false, {}, {}, {})
                    end)
                    if countOf(box.InventoryComponent, Letters.STICK.id) > before then
                        local name = d.DeadDropName:ToString()
                        box.retrieveTaskID = newTask("A package", "Retrieve package from " .. name)
                        r.stickSent, r.stick, r.stickItem = id, true, true
                        log("Letters: the stick waits in '%s' (no package of Eddie's brought it)", name)
                        return
                    end
                end
            end
        end
    end
end
Letters.stickAlone = stickAlone

-- The stick straight into the pockets (MOD OPTIONS, FIXES), for a world where no package of
-- Eddie's can bring it. Only while it has not been plugged in.
function Letters.canGiveStick()
    if not live() or not on() or not authority() then return false end
    local r = record()
    if r.invited then return false end
    local player = World.player()
    return player ~= nil and countOf(player.InventoryComponent, Letters.STICK.id) == 0
end
function Letters.giveStick()
    if not Letters.canGiveStick() or not ensureStick() then return false end
    local player = World.player()
    local inv = player.InventoryComponent
    pcall(function()
        inv:AddItem(FName(Letters.STICK.id), FText(""), 1, 1, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, false, {}, {}, {})
    end)
    if countOf(inv, Letters.STICK.id) == 0 then
        log("Letters: the stick could not be put into the pockets")
        return false
    end
    local r = record()
    r.stickSent, r.stick, r.stickItem = r.stickSent or "given", true, true
    pcall(function() player.InventoryWidget:RefreshInventory() end)
    log("Letters: the stick was put into the pockets")
    tell()
    return true
end

local markers, markersFor = {}, nil

local function parcels(player)
    local r = record()
    -- parcels asked for whose drop was not free
    for i in ipairs(Letters.PARCELS) do
        if r.due and r.due[tostring(i)] and not parcel(i) then
            local ok, done = pcall(put, i)
            if ok and done then r.due[tostring(i)] = nil end
            if not ok then log("Letters: parcel %d: %s", i, tostring(done)) end
        end
    end
    if markersFor ~= player:GetAddress() then markers, markersFor = {}, player:GetAddress() end
    for i in ipairs(Letters.PARCELS) do
        local p = parcel(i)
        if p and p.st == "out" then
            if p.task > 0 and Demos.taskClosed(p.task) then
                p.st = "taken"
                log("Letters: parcel %d is taken", i)
                pcall(function() if valid(markers[i]) then markers[i]:K2_DestroyActor() end end)
                markers[i] = nil
            elseif not Core.alive(markers[i]) then
                markers[i] = Demos.makeMarker(p, p.task)
                pcall(function() player.HUD:refreshCompass() end)
            end
        end
    end
end

local function ask(i)
    local r = record()
    r.due = r.due or {}
    r.due[tostring(i)] = true
end

---------------------------------------------------------------- the paper run

local SPOT_CLASS = "/Game/Interactive/Containers/DeadDrops/dd_CustomSpot.dd_CustomSpot_C"
local INV = { "InventoryComponent.ItemNames", "InventoryComponent.ItemCurAmount", "InventoryComponent.ItemQuantities" }

local function crate()
    for _, c in ipairs(Core.actors(SPOT_CLASS) or FindAllOf("dd_CustomSpot_C") or {}) do
        local ok, id = pcall(function() return c.deadDropID end)
        if ok and id == Letters.JOB.crate and Core.alive(c) then return c end
    end
    return nil
end
Letters.crate = crate

-- How much of `item` a box holds, and the rows it lies in (the last first).
local function holds(box, item)
    local v = Repl.export(box, INV)
    local names, amounts, counts = Repl.splitArray(v[INV[1]] or "()"), Repl.splitArray(v[INV[2]] or "()"), Repl.splitArray(v[INV[3]] or "()")
    local sum, rows = 0, {}
    for i, n in ipairs(names) do
        if (n:gsub('"', "")) == item then
            sum = sum + (tonumber(amounts[i]) or 0) * (tonumber(counts[i]) or 0)
            table.insert(rows, 1, i)
        end
    end
    return sum, rows
end
Letters.holds = holds

local function takeOut(box, rows)
    local inv = box.InventoryComponent
    for _, i in ipairs(rows) do
        pcall(function() inv:RemoveItem(inv.ItemLocalGuids[i], inv.ItemQuantities[i]) end)
    end
end

local function done(task)
    pcall(function() if (task or 0) > 0 then questManager():markTaskStatus(task, 1) end end)
end

local jobMarker, jobMarkerFor = nil, nil

-- The job's legs: 0 the box is to be put into the container, 1 it lies there, 2 it is on
-- its way to the crate, 3 what waited in the crate is on its way back, 4 the driver pays.
local function job(player)
    local r = record()
    local j = r.job
    local J = Letters.JOB
    if j then
        local function leg(n, desc, at, name)
            done(j.task)
            j.leg, j.task, j.tn, j.td = n, newTask(J.name, desc, Letters.XP.leg), J.name, desc
            j.dn, j.x, j.y, j.z = name, at.X, at.Y, at.Z
            log("Letters: paper run, leg %d (%s)", n, desc)
        end
        local drop = dropNamed(J.from)
        local box = drop and valid(drop.dropContainer) and drop.dropContainer or nil
        local product = Demos.PRODUCTS[J.out.product]
        if j.leg == 0 and box and box.retrieveTaskID == 0 then
            local name = drop.DeadDropName:ToString()
            leg(1, "Retrieve package from " .. name, drop:K2_GetActorLocation(), name)
            Demos.addStacks(box, product, 0, J.out.grams, nil)
            box.retrieveTaskID = j.task
        elseif j.leg == 1 and j.task > 0 and Demos.taskClosed(j.task) then
            local c = crate()
            if c then
                j.task = 0
                leg(2, "Leave the box in the crate at the farm's cellar", c:K2_GetActorLocation(), "crate")
            end
        elseif j.leg == 2 then
            local c = crate()
            if c then
                local sum, rows = holds(c, product.item)
                if sum >= J.out.grams * 0.9 then
                    takeOut(c, rows)
                    Demos.addThing(c, J.back.item, J.back.units, J.back.amount)
                    leg(3, "Bring what waits in the crate to the depot's container", drop and drop:K2_GetActorLocation() or { X = j.x, Y = j.y, Z = j.z }, "container")
                end
            end
        elseif j.leg == 3 and box then
            local sum, rows = holds(box, J.back.item)
            if sum >= J.back.units * J.back.amount * 0.9 then
                takeOut(box, rows)
                local at = { X = j.x, Y = j.y, Z = j.z }
                for _, who in ipairs(Bends.PEOPLE) do if who.key == "driver" then at = { X = who.x, Y = who.y, Z = j.z } end end
                leg(4, "See the driver", at, "driver")
            end
        end
    end
    -- the marker of the leg the job is on
    j = r.job
    local want = j and j.leg >= 1 and (j.task or 0) > 0 and not Demos.taskClosed(j.task) and j.task or nil
    if jobMarkerFor ~= want or (want and not Core.alive(jobMarker)) then
        pcall(function() if valid(jobMarker) then jobMarker:K2_DestroyActor() end end)
        jobMarker, jobMarkerFor = nil, want
        if want then
            jobMarker = Demos.makeMarker(j, j.task)
            pcall(function() player.HUD:refreshCompass() end)
        end
    end
end

-- The stick is used when Shady Comm comes up.
Core.Hooks.add(INTERFACE .. ":Construct", function()
    if not live() or not on() or not authority() then return end
    local r = record()
    if not r.stick or r.invited then return end
    -- (the stick as an item: it has to be in the pockets, and is used up)
    if r.stickItem then
        local player = World.player()
        if not player or not takeItem(player.InventoryComponent, Letters.STICK.id) then return end
        pcall(function() player.InventoryWidget:RefreshInventory() end)
    end
    r.invited, r.free = true, true
    Demos.welcome = true
    Demos.onWelcomed = function() record().welcomed = true end
    pcall(function() if (r.stickTask or 0) > 0 then questManager():markTaskStatus(r.stickTask, 1) end end)
    log("Letters: the stick is plugged in: the market is open, its first order ships free")
    tell()
end)

---------------------------------------------------------------- the store owner

local SPOT = nil
for _, who in ipairs(Bends.PEOPLE) do if who.key == "store" then SPOT = who end end

-- Where the job stands, as the driver sees it.
local function driverPoint()
    if not authority() then return "guest" end
    local r = record()
    local j = r.job
    if not j then return (tonumber(r.jobs) or 0) < 1 and "d_offer" or "d_none" end
    if j.leg <= 1 then return "d_box" end
    if j.leg == 2 then return "d_farm" end
    if j.leg == 3 then return "d_back" end
    return "d_paid"
end
Letters.driverPoint = driverPoint

-- Where the story stands, as the store owner sees it.
local function point()
    if not authority() then return "guest" end
    local r = record()
    if r.step == 0 then return Bends.unlocked and Bends.unlocked(Letters.STARTS_WITH) and "start" or "closed" end
    if r.step == 1 then return taken(1) and "stick" or "first" end
    if r.step == 2 then return (taken(2) and taken(3)) and "paper" or "rest" end
    return "after"
end
Letters.point = point

-- Whom the player is to see next, as a task of the story's in the organizer with its marker:
-- the store owner once there is something to tell him, the driver once the store owner spoke
-- of him (his own job has its own tasks). The task is done once that talk is over.
Letters.SEE = {
    store = { who = "store", desc = "See Jako at the general store on the main street" },
    driver = { who = "driver", desc = "See the driver at the depot after dark" },
}
local function seeWanted()
    local r = record()
    local at = point()
    if at == "stick" or at == "paper" then return "store", at end
    if at == "after" and not r.job and (tonumber(r.jobs) or 0) < 1 then return "driver", "d_offer" end
    return nil
end

local seeMarker, seeMarkerFor = nil, nil
local function see(player)
    local r = record()
    local key, at = seeWanted()
    local s = r.see
    if s and (s.k ~= key or s.at ~= at) then
        done(s.task)
        log("Letters: '%s' is done", tostring(s.td))
        r.see, s = nil, nil
    end
    if key and not s then
        local S = Letters.SEE[key]
        local spot = nil
        for _, who in ipairs(Bends.PEOPLE) do if who.key == S.who then spot = who end end
        local z = 250
        pcall(function()
            local p = Bends.state().people[S.who]
            if valid(p.body) then z = p.body:K2_GetActorLocation().Z end
        end)
        s = { k = key, at = at, tn = Letters.TASK, td = S.desc, dn = S.who, x = spot and spot.x or 0, y = spot and spot.y or 0, z = z }
        s.task = newTask(Letters.TASK, S.desc, 0)
        r.see = s
        log("Letters: '%s' (task %d)", S.desc, s.task)
    end
    local want = s and (s.task or 0) > 0 and not Demos.taskClosed(s.task) and s.task or nil
    if seeMarkerFor ~= want or (want and not Core.alive(seeMarker)) then
        pcall(function() if valid(seeMarker) then seeMarker:K2_DestroyActor() end end)
        seeMarker, seeMarkerFor = nil, want
        if want then
            seeMarker = Demos.makeMarker(s, s.task)
            pcall(function() player.HUD:refreshCompass() end)
        end
    end
end

local function cash()
    local out = {}
    local ok = pcall(function() World.player():countAllMoney(out) end)
    if ok and type(out.allMoneyCount) == "number" then return out.allMoneyCount end
    return 0
end
Letters.cash = cash

-- Into the pockets; what does not fit goes to the bank account.
local function pay(amount)
    local before = cash()
    pcall(function() World.player():addMoney(amount, true, {}) end)
    local missing = amount - (cash() - before)
    if missing > 0 and not Hud.bankTransfer(true, missing, "Store", "SOUTH BENDS") then
        log("Letters: could not pay out $%d", missing)
    end
end

-- Experience for a step that is no task of the game's (something told to one of the story's people).
local function earn(amount)
    if not amount or amount <= 0 then return end
    pcall(function() Core.find("statisticsManager_C"):addExp(amount) end)
end

-- The player's answer was given at `at`.
local function answered(at)
    local r = record()
    if at == "start" then
        r.step = 1
        ask(1)
    elseif at == "stick" or at == "stick_gone" then
        r.step = 2
        -- (the weed goes back to him; a parcel that was sold or smoked is not paid for)
        if at == "stick" then
            local player = World.player()
            local stacks = player and parcelWeed(player) or {}
            local left = Letters.PARCELS[1].grams
            for _, st in ipairs(stacks) do
                if left > 0 then
                    pcall(function() player.InventoryComponent:RemoveItem(st.guid, st.units) end)
                    left = left - st.grams
                end
            end
            pcall(function() player.InventoryWidget:RefreshInventory() end)
            pay(Letters.PAY.first)
        end
        earn(Letters.XP.told)
        ask(2)
        ask(3)
    elseif at == "paper" then
        r.step = 3
        r.trust = math.max(tonumber(r.trust) or 0, 1)
        pay(Letters.PAY.rest)
        earn(Letters.XP.cleared)
    elseif at == "after" then
        -- (said once: from now on he is a shopkeeper like any other)
        r.told = true
    elseif at == "d_offer" then
        r.job = { n = 1, leg = 0, task = 0 }
    elseif at == "d_paid" then
        pcall(function() if (r.job.task or 0) > 0 then questManager():markTaskStatus(r.job.task, 1) end end)
        r.job = nil
        r.jobs = (tonumber(r.jobs) or 0) + 1
        if r.jobs >= 2 then r.trust = math.max(tonumber(r.trust) or 0, 2) end
        pay(Letters.JOB.pay)
        earn(Letters.XP.job)
    end
    log("Letters: answered at '%s': step %d", at, r.step)
end
Letters.answer = function() answered(point()) end
Letters.answerDriver = function() answered(driverPoint()) end

local fig = nil          -- { owner, dialogue, template }
local talking, talkedAt = 0, nil

local function swap(text, old, new)
    local out, from = {}, 1
    while true do
        local a, b = text:find(old, from, true)
        if not a then break end
        out[#out + 1] = text:sub(from, a - 1) .. new
        from = b + 1
    end
    out[#out + 1] = text:sub(from)
    return table.concat(out)
end

-- The dialogue: the furniture shopkeeper's own lines with other words. The first answer
-- ends the talk and has the dialogue actor's (empty) DialogueLoaded event called.
local function dialogueText(template, line, answer)
    local t = swap(template, '"How can I help you?"', '"' .. line .. '"')
    local a, b = t:find('ResponseText_2_3DC4585B4FB4F1C79DACFAA7F3A5BBD7="Show me your products"', 1, true)
    if not a then return nil end
    local close = t:find(")", b, true)
    local changed = t:sub(a, close)
    changed = swap(changed, '"Show me your products"', '"' .. answer .. '"')
    changed = changed:gsub("(ExitsDialogue_8_%x+=)%a+", "%1True", 1)
    changed = changed:gsub("(EntersSale_10_%x+=)%a+", "%1False", 1)
    changed = changed:gsub('(questEventName_14_%x+=)"[^"]*"', '%1"DialogueLoaded"', 1)
    changed = changed:gsub("(LocalFunction_19_%x+=)%a+", "%1True", 1)
    t = t:sub(1, a - 1) .. changed .. t:sub(close + 1)
    return swap(t, '"Just passing, sorry"', '"Later"')
end

local function clear()
    if fig and not World.gone then
        pcall(function() if valid(fig.dialogue) then fig.dialogue:K2_DestroyActor() end end)
    end
    fig = nil
end

local function ensure(player)
    if fig and fig.owner ~= player:GetAddress() then fig = nil end
    if fig then return end
    fig = { owner = player:GetAddress() }
    for _, d in ipairs(Core.actors(DIALOGUE) or {}) do
        if not fig.template and Core.alive(d) then
            local v = Repl.export(d, { "dialogueLines" }).dialogueLines
            if type(v) == "string" and v:find('"Show me your products"', 1, true) and v:find('"How can I help you?"', 1, true) then fig.template = v end
        end
    end
    pcall(function()
        local class = StaticFindObject(DIALOGUE)
        if not fig.template or not valid(class) then return end
        local d = player:GetWorld():SpawnActor(class, { X = SPOT.x, Y = SPOT.y, Z = 200 }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if not valid(d) then return end
        -- this copy is ours alone: it must not be written into anybody's save
        pcall(function() if valid(d.RamaSave) then d.RamaSave:K2_DestroyComponent(d) end end)
        fig.dialogue = d
    end)
    log("Letters: the store owner can be talked to (dialogue %s)", tostring(fig.dialogue ~= nil))
end

local function body(key)
    local s = Bends.state()
    local p = s and s.people and s.people[key]
    return p and valid(p.body) and p.body or nil
end

local function turnedFrom(player, l, x, y)
    local at = nil
    pcall(function() at = player:GetController():GetControlRotation().Yaw end)
    if not at then return 0 end
    return math.abs(((math.deg(math.atan(y - l.Y, x - l.X)) - at + 180) % 360) - 180)
end

-- Whom the player stands with, turned his way ("store", "driver"); nil: nobody.
local function nearWhom()
    local player = World.player()
    if not player or not on() then return nil end
    local busy = false
    pcall(function() busy = player.inDialogue == true or player.inventoryOpen == true end)
    if busy then return nil end
    local l = player:K2_GetActorLocation()
    for _, key in ipairs({ "store", "driver" }) do
        local b = body(key)
        if b then
            local at = b:K2_GetActorLocation()
            local d = (l.X - at.X) ^ 2 + (l.Y - at.Y) ^ 2
            if math.abs(l.Z - at.Z) <= 130 and d <= 260 * 260 and (d < 110 * 110 or turnedFrom(player, l, at.X, at.Y) < 60) then return key end
        end
    end
    return nil
end
local function nearHim() return nearWhom() ~= nil end
Letters.near = nearHim
Letters.nearWhom = nearWhom

-- What somebody has said already at a point of the story, in this session. The store owner
-- keeps a shop (coop/bstore.lua): once he has said what there is to say, the key opens it.
local heard = {}

-- He has nothing of the story to say: before it starts, to a guest, and once the last of
-- his part was said.
local function vendor()
    local at = point()
    return at == "closed" or at == "guest" or (at == "after" and record().told == true)
end
Letters.vendor = vendor

local function shopFirst()
    local store = package.loaded["coop.bstore"]
    if not store or nearWhom() ~= "store" or not store.near() then return false end
    return vendor() or heard["store:" .. point()] == true
end
Letters.shopFirst = shopFirst

-- Starts the talk with him; without the game's dialogue the answer counts as given.
function Letters.talk(whom)
    local player = World.player()
    if not player then return end
    whom = whom or nearWhom() or "store"
    local at = whom == "driver" and driverPoint() or point()
    if at == "stick" and select(2, parcelWeed(player)) < Letters.PARCELS[1].grams * 0.8 then at = "stick_gone" end
    local line = LINES[at] or LINES.closed
    local ok, why = false, "no dialogue"
    if fig and valid(fig.dialogue) and fig.template then
        ok, why = pcall(function()
            local text = dialogueText(fig.template, line[1], line[2])
            if not text or not Repl.importRaw(fig.dialogue, "dialogueLines", text) then error("no lines") end
            talking, talkedAt = os.clock(), at
            heard[whom .. ":" .. (whom == "driver" and at or point())] = true
            player:startDialogue(fig.dialogue)
            player.focusCamera = false
            player.dialogueWidget.txtTalkerName:SetText(FText(whom == "driver" and Letters.DRIVER or Letters.NAME))
        end)
    end
    if not ok then
        log("Letters: no dialogue screen (%s): said as a note", tostring(why))
        talking = 0
        pcall(Hud.toast, line[1], 5)
        if authority() then answered(at) end
    end
end

-- The shopkeeper's own talk (asked for by his shop, coop/bstore.lua): a line of a shopkeeper's
-- and an answer that opens the shop. False: he has more to say first, or cannot talk; the
-- shop then opens by itself.
function Letters.shopTalk()
    local player = World.player()
    if not player or not live() or not on() or not vendor() then return false end
    if not (fig and valid(fig.dialogue) and fig.template) then return false end
    local ok = pcall(function()
        local text = dialogueText(fig.template, VENDOR[math.random(#VENDOR)], VENDOR_ANSWER)
        if not text or not Repl.importRaw(fig.dialogue, "dialogueLines", text) then error("no lines") end
        talking, talkedAt = os.clock(), "shop"
        player:startDialogue(fig.dialogue)
        player.focusCamera = false
        player.dialogueWidget.txtTalkerName:SetText(FText(Letters.NAME))
    end)
    if not ok then talking, talkedAt = 0, nil end
    return ok
end

Core.Hooks.add(DIALOGUE .. ":DialogueLoaded", function(ctx)
    if not live() or not fig or not fig.dialogue or os.clock() - talking > 600 then return end
    local ok, mine = pcall(function() return ctx:get():GetAddress() == fig.dialogue:GetAddress() end)
    if not ok or not mine then return end
    talking = 0
    if Core.crumb then Core.crumb("store owner: answered (%s)", tostring(talkedAt)) end
    if talkedAt == "shop" then
        -- (the shop's screen a moment later: the talk's own screen is still going)
        talkedAt = nil
        Core.after(0.4, function()
            if not live() then return end
            local store = package.loaded["coop.bstore"]
            if store and store.near() then pcall(Look.openShop, store) end
        end)
        return
    end
    if authority() and talkedAt then answered(talkedAt) end
    talkedAt = nil
end)

-- The mod's key talks to him where he stands; anywhere else it does what it did.
local UNDER = rawget(_G, "DDSMP_LETTERS_UNDER") or Look.takeover
_G.DDSMP_LETTERS_UNDER = UNDER
local function key(name) return tostring(Core.config[name] or "?") end
Letters.takeover = {
    isOpen = function() return UNDER.isOpen() end,
    -- (with the shop's turn first he does not answer the key at all: what comes after him in
    -- the row is asked only when it is near by its own word)
    near = function() return (live() and not UNDER.isOpen() and nearHim() and not shopFirst()) or UNDER.near() end,
    prompt = function()
        if live() and nearHim() and not shopFirst() then return key("WardrobeKey"), "Talk" end
        return UNDER.prompt()
    end,
    toggle = function()
        if live() and not UNDER.isOpen() and nearHim() and not shopFirst() then Letters.talk() else UNDER.toggle() end
    end,
    move = function(...) if UNDER.move then return UNDER.move(...) end end,
    choose = function(...) if UNDER.choose then return UNDER.choose(...) end end,
}
Look.takeover = Letters.takeover

---------------------------------------------------------------- keeping it all in order

Core.every(2, function()
    if not live() then return end
    local player = World.player()
    if not player or World.joining or World.gone or not on() then return end
    ensure(player)
    if authority() then
        -- (invited by the stick and the market not yet entered: its welcome page still waits,
        -- also after a load)
        local r = record()
        if r.invited and r.stickItem and not r.welcomed and not Demos.welcome then
            Demos.welcome = true
            Demos.onWelcomed = function() record().welcomed = true end
        end
        pcall(stickTask, player)
        pcall(stickAlone)
        local ok, e = pcall(parcels, player)
        if not ok then log("Letters: %s", tostring(e)) end
        ok, e = pcall(job, player)
        if not ok then log("Letters: the paper run: %s", tostring(e)) end
        ok, e = pcall(see, player)
        if not ok then log("Letters: whom to see: %s", tostring(e)) end
        tell()
    end
end)

-- (a guest that has just come in is told where the story stands)
Core.every(30, function()
    if live() and on() and authority() and World.shared() then lastTold = nil end
end)

World.listen("loading", function()
    if not live() then return end
    clear()
    markers, markersFor = {}, nil
    jobMarker, jobMarkerFor = nil, nil
    seeMarker, seeMarkerFor = nil, nil
end)

function Letters.shutdown()
    clear()
    for _, m in pairs(markers) do pcall(function() if valid(m) then m:K2_DestroyActor() end end) end
    markers = {}
    if Look.takeover == Letters.takeover then Look.takeover = UNDER end
    pcall(function() if valid(jobMarker) then jobMarker:K2_DestroyActor() end end)
    pcall(function() if valid(seeMarker) then seeMarker:K2_DestroyActor() end end)
    Demos.gate, Demos.freeShipping, Demos.onPlaced, Demos.dropFor, Demos.onPicked, Bends.gate, Bends.shown = nil, nil, nil, nil, nil, nil, nil
end

Letters.state = function() return fig end
return Letters
