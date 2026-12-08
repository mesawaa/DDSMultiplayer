-- Tutorial tips: the game's own pause tip (questManager:newGameTip, the grey screen with a
-- title and a text) the first time a player meets one of the mod's places or tools:
--
--   kowloon   Mid Kowloon is unlocked on Shady's map
--   demos     the DEMOS market is open to this player (its row in Shady Comm's contacts)
--   ptc       this player buys PTC for the first time (coop/wallet.lua, Wallet.onBought)
--
-- (The tip for slipping past people in Kowloon's corridors is the Kowloon City addon's own.)
--
-- Every player sees each tip once per world: what has been shown is kept on this computer
-- (SaveGames/ddsmp_tips[_instance].json), by the world's id and then the tip, so a guest's
-- tips do not depend on the host's save. A tip whose thing is already so when it is first
-- looked at in a world (an old save) counts as seen without showing, except for a guest:
-- a guest gets it the first time the thing is so in that world for them.
--
-- The game shows a tip only while no cursor is up (Shady's laptop open, an ATM): one asked
-- for then waits and comes up two seconds after the laptop closes. It has one waiting place,
-- so one tip is asked for at a time, and a tip counts as seen once it is on the screen.
-- The file also holds the id of the world being played ("cur"), for the addon.

local Core = require("core")
local Net = require("net")
local World = require("coop.world")
local Repl = require("coop.repl")
local Guests = require("coop.guests")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_TIPS_GEN") or 0) + 1
_G.DDSMP_TIPS_GEN = GEN
local function live() return rawget(_G, "DDSMP_TIPS_GEN") == GEN end

local Tips = {
    SETTLE = 15,         -- seconds a world is played before its tips are looked at
    LIST = {
        { id = "kowloon", title = "KOWLOON",
          text = "Whoa, easy there. Before you go running in, let me tell you about this place. Getting your stuff inside Kowloon? Piece of cake. The cops stop dead at that wall. No raids, no chases, nothing, they just turn around and go home. And once you're in, there's cheap dope on every other floor and rooms going for pocket change. Sounds like heaven, right? Yeah... it ain't. Nobody polices Kowloon because Kowloon polices itself. Keep your eyes open in there, man." },
        { id = "demos", title = "DEMOS",
          text = "DEMOS is a darknet market where several vendors sell their own stock at their own prices. Listings change every day and sell out, and nobody vouches for the goods except the reviews, so read them. Orders can be delivered to a dead drop in an area you choose." },
        -- (`early`: the text while the market is not open to this player yet; it names nothing of it)
        { id = "ptc", title = "PITCOIN",
          text = "Pitcoin (PTC) is the only money accepted on DEMOS. Its price changes every day, sometimes violently, for better or for worse. Every DEMOS order gets its own payment address: pay it with Send PTC. To sell PTC select your withdrawal address.",
          early = "The price of Pitcoin (PTC) changes every day, sometimes violently, for better or for worse. To sell PTC, choose Send PTC and select your withdrawal address." },
    },
}
local BY_ID = {}
for i, t in ipairs(Tips.LIST) do t.order, BY_ID[t.id] = i, t end

---------------------------------------------------------------- the file

local data = nil
local function path()
    local base = os.getenv("LOCALAPPDATA")
    local dir = base and (base:gsub("\\", "/") .. "/DrugDealerSimulator/Saved/SaveGames") or Core.MOD_DIR
    return string.format("%s/ddsmp_tips%s.json", dir, Core.instance and ("_" .. Core.instance) or "")
end
local function load()
    if data then return data end
    data = {}
    local f = io.open(path(), "rb")
    if f then
        local ok, d = pcall(Net.json.decode, f:read("a"))
        f:close()
        if ok and type(d) == "table" then data = d end
    end
    if type(data.w) ~= "table" then data.w = {} end
    return data
end
local function save()
    local ok, text = pcall(Net.json.encode, load())
    if not ok then return end
    local f = io.open(path() .. ".tmp", "wb")
    if not f then return end
    f:write(text)
    f:close()
    os.remove(path())
    os.rename(path() .. ".tmp", path())
end

---------------------------------------------------------------- what is so now

local S = { wid = nil, since = 0, who = nil, wanted = {}, asked = nil, askedAt = 0 }

local function guest() return World.role == "guest" and World.active end

-- The id of the world being played: the host's (its save's) for everybody in it.
local function worldId()
    if guest() then
        local Demos = package.loaded["coop.demos"]
        if type(Demos) == "table" and Demos.worldId then
            local ok, id = pcall(Demos.worldId)
            if ok and id then return tostring(id) end
        end
        return nil
    end
    local w = Guests.world
    return w and w.id and tostring(w.id) or nil
end

local function plain(text) return (tostring(text):gsub('^"', ""):gsub('"$', "")) end

-- true / false, or nil while it cannot be told (the area is not in the game's lists yet)
local STATE = {}
function STATE.kowloon()
    -- (an area just put into the lists is unlocked or not only once the save's record is given to it)
    local Bends = package.loaded["coop.bends"]
    if type(Bends) == "table" and Bends.state then
        local s = Bends.state()
        if type(s) == "table" and type(s.restored) == "table" and s.restored.KOWLOON_MID ~= true then return nil end
    end
    local sam = Core.find("saleAreaManager_C")
    if not valid(sam) then return nil end
    local got = Repl.export(sam, { "saleAreaStrings", "saleAreaUnlocked" })
    local ids = Repl.splitArray(got.saleAreaStrings or "()")
    local open = Repl.splitArray(got.saleAreaUnlocked or "()")
    for i, id in ipairs(ids) do
        if plain(id) == "KOWLOON_MID" then return open[i] == "True" end
    end
    return nil
end
function STATE.demos()
    local Demos = package.loaded["coop.demos"]
    if type(Demos) ~= "table" or not Demos.isOpen then return nil end
    if not valid(Core.find("statisticsManager_C")) then return nil end
    -- (with the Bends in the world the story decides; they are looked for during the first two minutes)
    local Bends = package.loaded["coop.bends"]
    if type(Bends) == "table" and Bends.state and os.clock() - S.since < 150 then
        local s = Bends.state()
        if type(s) == "table" and s.active ~= true then return nil end
    end
    local ok, open = pcall(Demos.isOpen)
    if not ok then return nil end
    return open == true
end
function STATE.ptc()
    local c = Core.find("mainComputer_C")
    if not valid(c) then return nil end
    local n = nil
    pcall(function() n = tonumber(c.playerCryptoCount) end)
    if n == nil then return nil end
    return n > 0
end
-- (the PTC tip comes with a purchase, not with PTC in the wallet)
local EVENT = { ptc = true }

---------------------------------------------------------------- showing one

local function manager()
    local q = Core.find("questManager_C")
    return valid(q) and q or nil
end

local function shownTitle(q)
    local title = nil
    pcall(function()
        if q.tipActive == true and valid(q.curGameTip) then title = q.curGameTip.txtTipTitle:GetText():ToString() end
    end)
    return title
end

local function entry(wid)
    local d = load()
    if type(d.w[wid]) ~= "table" then d.w[wid] = {} end
    return d.w[wid]
end

local function markSeen(wid, id, why)
    local e = entry(wid)
    if e[id] == "seen" then return end
    e[id] = "seen"
    save()
    log("Tips: %s %s", id, why)
end

-- Asks the game for the tip `t` (it comes up when the game can show it).
local function ask(q, t)
    local text = t.text
    if t.early then
        local open = false
        pcall(function() open = STATE.demos() == true end)
        if not open then text = t.early end
    end
    local ok, err = pcall(function() q:newGameTip(FText(t.title), FText(text)) end)
    if not ok then
        log("Tips: the game did not take the tip %s: %s", t.id, tostring(err))
        return false
    end
    S.asked, S.askedAt = t.id, os.clock()
    log("Tips: %s asked for", t.id)
    return true
end

local function want(id) S.wanted[id] = true end

local function tend()
    local p = World.player()
    if not p or World.joining or World.gone then
        S.wid, S.who, S.asked = nil, nil, nil
        return
    end
    local who = nil
    pcall(function() who = p:GetAddress() end)
    local wid = worldId()
    local now = os.clock()
    if wid ~= S.wid or who ~= S.who then
        S.wid, S.who, S.since, S.wanted, S.asked = wid, who, now, {}, nil
        local d = load()
        if d.cur ~= wid then
            d.cur = wid
            save()
        end
    end
    if not wid or now - S.since < Tips.SETTLE then return end
    local q = manager()
    if not q then return end
    local e = entry(wid)

    -- the one asked for: on the screen (seen), or still waiting
    if S.asked then
        local t = BY_ID[S.asked]
        local title = shownTitle(q)
        if title == t.title then
            markSeen(wid, t.id, "shown")
            S.wanted[t.id], S.asked = nil, nil
        elseif now - S.askedAt > 600 then
            -- (another tip took the waiting place: asked for again)
            S.asked = nil
        else
            return
        end
    end

    for _, t in ipairs(Tips.LIST) do
        if e[t.id] ~= "seen" and not EVENT[t.id] then
            local so = STATE[t.id]()
            if so == true then
                if e[t.id] == nil and not guest() then
                    markSeen(wid, t.id, "counted as seen: already so when first looked at in this world")
                else
                    want(t.id)
                end
            elseif so == false and e[t.id] == nil then
                e[t.id] = "no"
                save()
            end
        elseif t.id == "ptc" and e.ptc == nil then
            local so = STATE.ptc()
            if so == true and not guest() then
                markSeen(wid, "ptc", "counted as seen: PTC already in the wallet when first looked at in this world")
            elseif so ~= nil then
                e.ptc = "no"
                save()
            end
        end
    end

    -- one at a time, in the list's order, while no tip is up
    if q.tipActive == true then return end
    for _, t in ipairs(Tips.LIST) do
        if S.wanted[t.id] and e[t.id] ~= "seen" then
            ask(q, t)
            return
        end
    end
end

Core.every(1, function()
    if not live() then return end
    local ok, err = pcall(tend)
    if not ok then log("Tips: %s", tostring(err)) end
end)

-- The first PTC bought in this world by this player.
local Wallet = package.loaded["coop.wallet"]
local function bought()
    if not live() then return end
    local wid = S.wid
    if not wid then return end
    if entry(wid).ptc ~= "seen" then want("ptc") end
end
local function hookWallet()
    Wallet = Wallet or package.loaded["coop.wallet"]
    if type(Wallet) == "table" and Wallet.onBought ~= bought then Wallet.onBought = bought end
end
hookWallet()
Core.every(5, function() if live() then hookWallet() end end)

-- (for tests) what this computer has seen in the world being played; forget it all
function Tips.state() return S.wid and entry(S.wid) or nil, S end
function Tips.forget(id)
    if not S.wid then return end
    local e = entry(S.wid)
    if id then e[id] = nil else load().w[S.wid] = {} end
    save()
end
function Tips.show(id)
    local q, t = manager(), BY_ID[id]
    if q and t then return ask(q, t) end
    return false
end

return Tips
