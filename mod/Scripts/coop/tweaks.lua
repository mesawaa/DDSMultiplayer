-- TWEAKS: what the switches of the TWEAKS page of MOD OPTIONS do to the game itself (the
-- switches are in the list of coop/experimental.lua; the delivery list and the client marks
-- have modules of their own).
--
-- Hide offer messages ("NoOfferHints"): a client who would have ordered a drug that is not
-- on offer is counted by the game's sales manager, drug by drug (ClientWishlist), and at
-- the fourth for one drug the game says "Word says that people are asking around for ...
-- Consider expanding your offer!" and starts counting again. The count is for nothing but
-- that message. With the switch on it is put back to nothing after every time the game has
-- counted, so the fourth never comes. Counts in the game that runs the sales.
--
-- Hide low respect messages ("NoRespectHints"): on a timer of its own (checkAreaStatuses, every
-- 1000 seconds) the game's sale area manager takes the average respect of the unlocked areas
-- (checkAreaRespect) and, below 350, shows its low respect message. With the switch on the answer of that check is "not low". The
-- check is for nothing but that message.

local Core = require("core")

local log = Core.log

local GEN = (rawget(_G, "DDSMP_TWEAKS_GEN") or 0) + 1
_G.DDSMP_TWEAKS_GEN = GEN
local function live() return rawget(_G, "DDSMP_TWEAKS_GEN") == GEN end

local Tweaks = { cleared = 0 }

local SALES = "/Game/WorldControlers/salesManager.salesManager_C"

-- Puts the sales manager's count of wished-for drugs back to nothing. Returns how many
-- drugs had a count.
function Tweaks.forgetWishes(manager)
    local had = 0
    manager.ClientWishlist:ForEach(function(_, item)
        local n = item:get()
        if type(n) == "number" and n ~= 0 then
            had = had + 1
            item:set(0)
        end
    end)
    return had
end

Core.Hooks.add(SALES .. ":AddDrugWishlist", function(context)
    if not live() or not Core.experimental("NoOfferHints") then return end
    local ok, e = pcall(function()
        local manager = context:get()
        if not Core.valid(manager) then return end
        if Tweaks.forgetWishes(manager) > 0 then Tweaks.cleared = Tweaks.cleared + 1 end
    end)
    if not ok then log("Tweaks: offer messages: %s", tostring(e)) end
end)

local AREAS = "/Game/TerritorySpraying/saleAreaManager.saleAreaManager_C"

Core.Hooks.add(AREAS .. ":checkAreaRespect", function(_, low)
    if not live() or not Core.experimental("NoRespectHints") then return end
    local ok, e = pcall(function()
        if low:get() == true then
            low:set(false)
            Tweaks.hushed = (Tweaks.hushed or 0) + 1
        end
    end)
    if not ok and not Tweaks.respectFailed then
        Tweaks.respectFailed = true
        log("Tweaks: low respect messages: %s", tostring(e))
    end
end)

---------------------------------------------------------------- phone notifications

-- Phone notifications ("PhoneNotifications" in config.lua, the row on the TWEAKS page): which
-- messages of Shady Comm ring the phone and count on the screen's phone badge.
--   3  all of them (the game as it is)
--   2  not the clients'
--   1  only the story's: Eddie, the gangs, the market, everybody who is neither a client nor
--      a dealer. Those always ring.
-- A message that does not ring is in Shady Comm all the same, with its unread mark there.
--
-- The game tells its player of a message in telephoneBP.pushNotification: the sound (played
-- there and then), a line in the phone's own list of the last three, and one more on the
-- badge. All of that has happened when this hears of it, so it is taken back: the count and
-- the line at once, and the sound by its loudness. While anything is silenced the sound's
-- own loudness is kept at nothing (a sound that starts with none is not played at all) and
-- given back, in the same frame, for a message that may ring.
local PHONE = "/Game/Player/Telephone/telephoneBP.telephoneBP_C"
local RING = "/Game/Audio/Telephone/phoneNotification-01.phoneNotification-01"
local COMPUTER = "/Game/Interactive/mainComputer.mainComputer_C"
local Repl = require("coop.repl")

Tweaks.NOTIFY = { STORY = 1, BUSINESS = 2, ALL = 3 }
Tweaks.notify = { rung = 0, silenced = 0, last = nil }
local NEEDS = { story = 1, business = 2, client = 3 }
local ring = { was = nil, loudUntil = 0 }

function Tweaks.notifyLevel()
    local n = tonumber(Core.config.PhoneNotifications) or 3
    if n < 1 or n > 3 then n = 3 end
    return math.floor(n)
end

local function count(array)
    local ok, n = pcall(function() return array:GetArrayNum() end)
    return ok and type(n) == "number" and n or 0
end

local function last(array)
    local n = count(array)
    if n < 1 then return nil end
    return array[n]
end

-- Whose message the phone has just told of: "client", "business" (a dealer, a lab's crew,
-- money that came in) or "story" (anybody else).
function Tweaks.notifyKind(icon)
    local name = ""
    pcall(function() name = icon:get():GetFName():ToString() end)
    if name == "newIncomeIcon" then return "business", "transfer" end
    local computer = Core.find("mainComputer_C")
    local sales = Core.find("salesManager_C")
    if not computer or not sales then return "story", "?" end
    local sender = nil
    pcall(function() sender = last(computer.messagesUsers) end)
    if type(sender) ~= "number" then return "story", "?" end
    local kind = "story"
    pcall(function()
        local clients, dealers = sales.clientsAvailable, sales.clientIsDealer
        local nDealers = count(dealers)
        for i = 1, count(clients) do
            if clients[i] == sender then
                kind = (i <= nDealers and dealers[i] == true) and "business" or "client"
                return
            end
        end
    end)
    return kind, sender
end

-- (looking the sound up takes over ten milliseconds: once for each world. It is a part of
-- the phone's class and stays for as long as the world does.)
local function ringSound()
    local player = Core.player()
    local owner = player and player:GetAddress() or 0
    if ring.owner ~= owner then ring.owner, ring.sound = owner, nil end
    if ring.sound == nil then
        local s = StaticFindObject(RING)
        ring.sound = Core.valid(s) and s or false
    end
    return ring.sound or nil
end

-- The sound's loudness: nothing while a level under ALL is set, its own otherwise and for
-- the length of a ring that may be heard.
local function tendRing()
    local s = ringSound()
    if not s then return end
    local now = s.Volume
    if type(now) ~= "number" then return end
    if ring.was == nil then ring.was = now > 0 and now or 1 end
    local want = (Tweaks.notifyLevel() >= 3 or os.clock() < ring.loudUntil) and ring.was or 0
    if math.abs(now - want) > 0.001 then s.Volume = want end
end
Tweaks.tendRing = tendRing

local function letRing()
    local s = ringSound()
    local length = 1.5
    pcall(function() if s and type(s.Duration) == "number" and s.Duration > 0 then length = s.Duration end end)
    ring.loudUntil = os.clock() + length + 0.3
    tendRing()
end

-- Takes the last line out of the phone's list of notifications again, and one off the badge.
local function takeBack(phone)
    pcall(function()
        local e = Repl.export(phone, { "notificationIcons", "notificationMessages" })
        local icons, texts = Repl.splitArray(e.notificationIcons or "()"), Repl.splitArray(e.notificationMessages or "()")
        if #icons == 0 or #icons ~= #texts then return end
        icons[#icons], texts[#texts] = nil, nil
        Repl.import(phone, { notificationIcons = Repl.joinArray(icons), notificationMessages = Repl.joinArray(texts) })
        phone.phoneUI:renderNotifications()
    end)
    local player = phone.player
    if not Core.valid(player) then player = Core.player() end
    if not Core.valid(player) then return end
    local n = tonumber(player.newNotifications) or 0
    if n > 0 then player.newNotifications = n - 1 end
    player:updateNotifyIcons()
end

Core.Hooks.add(PHONE .. ":pushNotification", function(context, icon)
    if not live() then return end
    local level = Tweaks.notifyLevel()
    if level >= 3 and ring.was == nil then return end
    local ok, e = pcall(function()
        local phone = context:get()
        if not Core.valid(phone) then return end
        local kind, from = Tweaks.notifyKind(icon)
        local rings = level >= (NEEDS[kind] or 1)
        Tweaks.notify.last = { kind = kind, from = from, rings = rings }
        if rings then
            Tweaks.notify.rung = Tweaks.notify.rung + 1
            if level < 3 then letRing() end
        else
            Tweaks.notify.silenced = Tweaks.notify.silenced + 1
            if os.clock() >= ring.loudUntil then tendRing() end
            takeBack(phone)
        end
    end)
    if not ok and not Tweaks.notifyFailed then
        Tweaks.notifyFailed = true
        log("Tweaks: phone notifications: %s", tostring(e))
    end
end)

Core.every(0.5, function()
    if not live() then return end
    if Tweaks.notifyLevel() >= 3 and ring.was == nil then return end
    if not Core.player() then return end
    pcall(tendRing)
end)

return Tweaks
