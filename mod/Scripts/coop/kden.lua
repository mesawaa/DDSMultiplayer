-- CARDS IN THE KOWLOON DENS: the keepers of some dens and gang rooms deal blackjack or play
-- Texas hold'em against the player (coop/kshop.lua gives a place the trade and its stakes,
-- and calls KDen.open when the player asks to play in the keeper's talk).
--
-- The player plays standing where they talked to the keeper, across the den's bar counter
-- (or the boss's desk), looking at the keeper; the game is on the card table's screens:
-- blackjack as at the club's card room (coop/casino.lua: the dealer draws to 17 and stands
-- on every 17, a blackjack pays 3 to 2, double, split up to four hands), hold'em heads up
-- as at La Ballena's table (coop/poker.lua; the rules and how the keeper plays are
-- coop/holdem.lua's). Every player plays a game of their own against their own game's
-- keeper; nothing of it goes over the network.
--
-- A hold'em keeper puts as much on the table as the player has in chips, from what he has
-- for the day (so many big blinds); when that is gone he plays no more that day.

local Core = require("core")
local World = require("coop.world")
local Hud = require("coop.hud")
local Screen = require("coop.screen")
local Casino = require("coop.casino")
local Holdem = require("coop.holdem")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_KDEN_GEN") or 0) + 1
_G.DDSMP_KDEN_GEN = GEN
local function live() return rawget(_G, "DDSMP_KDEN_GEN") == GEN end

local KDen = { stats = { hands = 0, won = 0, lost = 0 } }

KDen.BUYINS_BB = { 10, 20, 50, 100 }     -- the hold'em buy-ins, in big blinds
KDen.PURSE_BB = 150                      -- what a hold'em keeper has for a day, in big blinds
KDen.PITCH = -12                         -- the view held on the keeper (when it cannot be worked out)
-- The keeper's head: this far above his place (which is 90 over the floor), standing or
-- sitting; the view is held so that it is this far down the screen (0 top, 1 bottom).
KDen.HEAD_STAND, KDen.HEAD_SIT = 72, 38
KDen.HEAD_AT = 0.28
KDen.SEAT_TURN = 50                      -- a sitting keeper turns no further than this from how he sat
KDen.TURN_SPEED = 240                    -- degrees a second the keeper turns to the player

local NPC = "/Game/Skeletal/NPC/baseNPC.baseNPC_C"
local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = { "\226\153\160", "\226\153\165", "\226\153\166", "\226\153\163" }   -- spade heart diamond club
local INK = { R = 0.03, G = 0.03, B = 0.03, A = 1 }
local CARD_RED = { R = 0.72, G = 0.03, B = 0.03, A = 1 }
local PAPER = { R = 0.93, G = 0.92, B = 0.88, A = 1 }
local AMBER = { R = 1, G = 0.78, B = 0.25, A = 1 }

local game = nil         -- { kind, pl, name, offer, owner, spot, yaw, hud }
local scr, shown = nil, {}
local render             -- the screen of the game being played
local LMB, looking = nil, false     -- the left mouse button: held, the player looks around

---------------------------------------------------------------- money

local function cash()
    local out = {}
    local ok = pcall(function() World.player():countAllMoney(out) end)
    if ok and type(out.allMoneyCount) == "number" then return out.allMoneyCount end
    return 0
end

-- Takes a stake out of the pockets. True only if the cash really went down by it.
local function take(amount)
    local before = cash()
    if before < amount then return false end
    local player = World.player()
    pcall(function() player:chargeMoney(amount, true) end)
    if cash() > before - amount then
        pcall(function() player.InventoryComponent:DrawInventoryMoney(amount, {}) end)
    end
    return cash() <= before - amount
end

-- Pays into the pockets; what does not fit goes to the bank account.
local function pay(amount)
    if amount <= 0 then return end
    local before = cash()
    pcall(function() World.player():addMoney(amount, true, {}) end)
    local missing = amount - (cash() - before)
    if missing > 0 then
        local banked = Hud.bankTransfer(true, missing, "Cards in Kowloon", "KOWLOON")
        if banked then Hud.toast(string.format("$%d went to your bank account: your pockets are full", missing), 6) end
    end
end

local function today()
    local d = 0
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) or 0 end)
    return d
end

---------------------------------------------------------------- the screen's pieces

local function card(code, width, faceDown)
    local face
    if faceDown or not code or code == 0 then
        face = scr.box({ R = 0.05, G = 0.1, B = 0.42, A = 1 }, scr.box({ R = 0.1, G = 0.2, B = 0.62, A = 1 }), math.max(3, width / 14))
    else
        local rank, suit = code // 10, code % 10
        local ink = (suit == 2 or suit == 3) and CARD_RED or INK
        local column = scr.new("VerticalBox")
        column:AddChildToVerticalBox(scr.text(RANKS[rank], "hud", width * 0.25, ink))
        column:AddChildToVerticalBox(scr.text(SUITS[suit], "hud", width * 0.2, ink))
        local big = column:AddChildToVerticalBox(scr.text(SUITS[suit], "hud", width * 0.4, ink))
        big:SetHorizontalAlignment(2)
        face = scr.box(PAPER, column)
        local pad = width / 12
        face:SetPadding({ Left = pad, Top = 2, Right = pad, Bottom = 2 })
    end
    return scr.sized(scr.box({ R = 0.04, G = 0.04, B = 0.04, A = 1 }, face, 2), width, width * 1.4)
end

local function put(widget, ax, ay, x, y, alignX)
    scr.place(widget, ax, ay, x, y, alignX)
    shown[#shown + 1] = widget
    return widget
end

local function button(label, scale, ax, ay, x, y, fn)
    local b = scr.button(label, scale, fn)
    put(b.widget, ax, ay, x, y)
    return b
end

local function clearScreen()
    scr.removeAll(shown)
    shown = {}
end

---------------------------------------------------------------- blackjack

-- (cards as at the club's card table: rank * 10 + suit, from a deck without end)
local function draw() return math.random(1, 13) * 10 + math.random(1, 4) end
local function cardsOf(codes)
    local out = {}
    for i, c in ipairs(codes) do out[i] = { rank = c // 10, suit = c % 10 } end
    return out
end
local function total(codes) return Casino.total(cardsOf(codes)) end
local function natural(codes) return Casino.natural(cardsOf(codes)) end

local B = nil            -- the blackjack game: { state, bet, base, hands, active, dealer, shown, note, good, last, lastGood, wasSplit, n }
local MAX_HANDS = 4

local function staked()
    local sum = 0
    for _, hand in ipairs(B.hands or {}) do sum = sum + hand.bet end
    return sum
end

local function clearHand()
    B.last, B.lastGood = B.note, B.good
    B.state, B.hands, B.dealer = "bet", nil, nil
end

local function finish(note, paid, good)
    pay(paid)
    B.state, B.note, B.good = "done", note, good
    render()
    local mine, n = B, B.n
    Core.after(5, function()
        if B ~= mine or not live() or B.state ~= "done" or B.n ~= n then return end
        clearHand()
        render()
    end)
end

-- Every hand against the keeper's cards.
local function settleNow()
    local dealer = B.dealer
    local house, houseNatural = total(dealer), natural(dealer)
    local paid, notes = 0, {}
    for h, hand in ipairs(B.hands) do
        local mine = total(hand.cards)
        local mineNatural = #B.hands == 1 and not B.wasSplit and natural(hand.cards)
        local name = #B.hands > 1 and ("HAND " .. h .. ":  ") or ""
        if mine > 21 then
            notes[#notes + 1] = name .. string.format("BUST, YOU LOSE $%d", hand.bet)
        elseif mineNatural and not houseNatural then
            local win = math.floor(hand.bet * 1.5)
            paid = paid + hand.bet + win
            notes[#notes + 1] = string.format("BLACKJACK!  YOU WIN $%d", win)
        elseif houseNatural and not mineNatural then
            notes[#notes + 1] = name .. string.format("DEALER HAS BLACKJACK, YOU LOSE $%d", hand.bet)
        elseif house > 21 or mine > house then
            paid = paid + hand.bet * 2
            notes[#notes + 1] = name .. (house > 21 and "DEALER BUSTS, " or "") .. string.format("YOU WIN $%d", hand.bet)
        elseif mine == house then
            paid = paid + hand.bet
            notes[#notes + 1] = name .. "PUSH"
        else
            notes[#notes + 1] = name .. string.format("DEALER WINS, YOU LOSE $%d", hand.bet)
        end
    end
    local net = paid - staked()
    local good = nil
    if net > 0 then good = true elseif net < 0 then good = false end
    KDen.stats.hands = KDen.stats.hands + 1
    if net > 0 then KDen.stats.won = KDen.stats.won + net else KDen.stats.lost = KDen.stats.lost - net end
    log("Kowloon cards: blackjack at place %d: staked $%d, paid $%d (%s against %s)", game and game.pl.key or 0, staked(), paid,
        table.concat(notes, "; "), table.concat(dealer, " "))
    finish(table.concat(notes, "      "), paid, good)
end

-- The keeper turns his hidden card and draws to 17 (not when every hand is bust), then the
-- cards are shown one at a time and the hands settled.
local function dealerTurn()
    local alive = false
    for _, hand in ipairs(B.hands) do if total(hand.cards) <= 21 then alive = true end end
    while alive and total(B.dealer) < 17 do B.dealer[#B.dealer + 1] = draw() end
    B.state, B.shown = "showdown", 1
    local mine = B
    local function step()
        if B ~= mine or not live() or B.state ~= "showdown" then return end
        if B.shown < #B.dealer then
            B.shown = B.shown + 1
            render()
            Core.after(0.7, step)
        else
            settleNow()
        end
    end
    render()
    Core.after(0.8, step)
end

local function advance()
    B.active = B.active + 1
    local hand = B.hands[B.active]
    if not hand then
        B.active = #B.hands
        return dealerTurn()
    end
    if total(hand.cards) >= 21 then return advance() end
    render()
end

local function placeBet(bet)
    if not B or (B.state ~= "bet" and B.state ~= "done") then return end
    if not take(bet) then
        Hud.toast(string.format("You need $%d in cash for this bet", bet), 3)
        B.state = "bet"
        render()
        return
    end
    B.n = (B.n or 0) + 1
    B.state, B.bet, B.base, B.note, B.last, B.wasSplit, B.active = "play", bet, bet, nil, nil, false, 1
    B.dealer = { draw(), draw() }
    B.hands = { { cards = { draw(), draw() }, bet = bet } }
    if natural(B.hands[1].cards) or natural(B.dealer) then return dealerTurn() end
    render()
end

local function hit()
    if not B or B.state ~= "play" then return end
    local hand = B.hands[B.active]
    hand.cards[#hand.cards + 1] = draw()
    if total(hand.cards) >= 21 then advance() else render() end
end

local function stand()
    if B and B.state == "play" then advance() end
end

local function double()
    if not B or B.state ~= "play" then return end
    local hand = B.hands[B.active]
    if #hand.cards ~= 2 then return end
    if not take(hand.bet) then
        Hud.toast("Not enough cash to double", 3)
        return
    end
    hand.bet = hand.bet * 2
    hand.cards[#hand.cards + 1] = draw()
    advance()
end

local function canSplit()
    if not B or B.state ~= "play" or #B.hands >= MAX_HANDS then return false end
    local c = B.hands[B.active].cards
    return #c == 2 and math.min(c[1] // 10, 10) == math.min(c[2] // 10, 10)
end

local function split()
    if not canSplit() then return end
    local hand = B.hands[B.active]
    if not take(hand.bet) then
        Hud.toast("Not enough cash to split", 3)
        return
    end
    B.hands[B.active] = { cards = { hand.cards[1], draw() }, bet = hand.bet }
    table.insert(B.hands, B.active + 1, { cards = { hand.cards[2], draw() }, bet = hand.bet })
    B.wasSplit = true
    B.active = B.active - 1
    advance()
end

-- The club card room's screen, with the keeper as the dealer.
local function renderBlackjack()
    clearScreen()
    local money = cash()
    put(scr.text(string.format("CASH  $%d", money), "button", 18), 0.86, 0.47)
    if B.state ~= "bet" then put(scr.text(string.format("BET  $%d", staked()), "price", 24, Screen.GREEN), 0.86, 0.52) end
    -- the keeper's cards: the second lies face down until his turn, then they are turned one at a time
    if B.dealer and B.state ~= "bet" then
        local hide = B.state == "play"
        local upTo = B.state == "showdown" and B.shown or nil
        local count = upTo and math.max(upTo, 2) or #B.dealer
        local known = {}
        for i = 1, count do
            local down = (hide and i == 2) or (upTo ~= nil and i > upTo)
            put(card(B.dealer[i], 84, down), 0.5, 0.55, (i - (count + 1) / 2) * 96, 0)
            if not down then known[#known + 1] = B.dealer[i] end
        end
        put(scr.text(string.format("%s  %d", game.name, total(known)), "button", 18), 0.5, 0.435)
    end
    if B.state == "bet" then
        put(scr.text("PLACE YOUR BET", "button", 30), 0.5, 0.66)
        if B.last then
            local color = B.lastGood == true and Screen.GREEN or (B.lastGood == false and Screen.RED or Screen.WHITE)
            put(scr.text(B.last, "button", 17, color), 0.5, 0.33)
        end
        local list = game.offer.bets
        for i, b in ipairs(list) do
            local btn = button(string.format("$%d", b), 1.7, 0.5, 0.76, (i - (#list + 1) / 2) * 150, 0, function() placeBet(b) end)
            if money < b then scr.enable(btn, false) end
        end
    elseif B.hands then
        local n = #B.hands
        local two = n > 1
        local spacing = ({ 0, 460, 330, 250 })[n] or 250
        local width = ({ 120, 96, 80, 66 })[n] or 66
        for h, hand in ipairs(B.hands) do
            local centre = (h - (n + 1) / 2) * spacing
            local step = width + 12
            if two and #hand.cards > 1 then step = math.min(width + 10, (spacing - 16 - width) / (#hand.cards - 1)) end
            for i, c in ipairs(hand.cards) do
                put(card(c, width), 0.5, 0.82, centre + (i - (#hand.cards + 1) / 2) * step, 0)
            end
            local mine = B.state == "play" and h == B.active
            local label = (two and ("HAND " .. h .. "   ") or "YOU   ") .. total(hand.cards)
            put(scr.text(label, "button", two and 18 or 22, (two and mine) and Screen.GREEN or Screen.WHITE), 0.5, 0.665, centre, 0)
        end
    end
    if B.state == "play" then
        local hand = B.hands[B.active]
        put(scr.text("YOUR TURN", "button", 46, Screen.GREEN), 0.5, 0.325)
        button("HIT", 1.7, 0.86, 0.6, 0, 0, hit)
        button("STAND", 1.7, 0.86, 0.675, 0, 0, stand)
        local d = button(string.format("DOUBLE  ($%d)", hand.bet), 1.7, 0.86, 0.75, 0, 0, double)
        if #hand.cards ~= 2 or money < hand.bet then scr.enable(d, false) end
        local s = button(string.format("SPLIT  ($%d)", hand.bet), 1.7, 0.86, 0.825, 0, 0, split)
        if not canSplit() or money < hand.bet then scr.enable(s, false) end
    elseif B.state == "done" then
        local color = B.good == true and Screen.GREEN or (B.good == false and Screen.RED or Screen.WHITE)
        put(scr.text(B.note or "", "button", ({ 30, 22, 17, 14 })[#B.hands] or 14, color), 0.5, 0.33)
        local again = button(string.format("BET AGAIN  ($%d)", B.base), 1.7, 0.86, 0.62, 0, 0, function() placeBet(B.base) end)
        if money < B.base then scr.enable(again, false) end
        button("CHANGE BET", 1.7, 0.86, 0.7, 0, 0, function()
            clearHand()
            render()
        end)
    end
    if B.state ~= "showdown" then button("LEAVE TABLE", 1.4, 0.86, 0.93, 0, 0, function() KDen.leave() end) end
end

-- Leaving in the middle: a hand in play is stood on and settled.
local function blackjackOut()
    if not B then return end
    if B.state == "play" or B.state == "showdown" then
        local alive = false
        for _, hand in ipairs(B.hands) do if total(hand.cards) <= 21 then alive = true end end
        while alive and total(B.dealer) < 17 do B.dealer[#B.dealer + 1] = draw() end
        local ok, e = pcall(settleNow)
        if not ok then log("Kowloon cards: settling on leaving: %s", tostring(e)) end
        if B.note then Hud.toast(B.note, 5) end
    end
end

---------------------------------------------------------------- hold'em

local HOUSE, ME = 1, 2
local P = nil            -- the hold'em game: { t (coop/holdem.lua's table), state ("buyin", "in"), ctl, raising, wager, slider }
local purses = {}        -- "place:day" -> what the keeper has left of the day's money

local function purseKey() return game.pl.key .. ":" .. today() end
local function purse()
    local k = purseKey()
    if purses[k] == nil then purses[k] = KDen.PURSE_BB * game.offer.blinds[2] end
    return purses[k]
end
KDen.purses = purses

local function nameOf(id)
    if id == "K" then return game.name end
    if id == "me" then return "YOU" end
    return tostring(id)
end

-- The table as the screen shows it (the shape of coop/poker.lua's public state).
local function viewOf()
    local t = P.t
    local v = { n = t.hand, ph = t.phase, bt = t.button, u = t.turn or 0, bd = t.board, pt = t:pot(), cu = t.current, sb = t.sb, bb = t.bb, s = {} }
    if t.phase == "showdown" then v.pt = 0 end
    local showing = t.open or (t.phase == "showdown" and t.result and t.result.showdown)
    for i, s in ipairs(t.seats) do
        local e = { i = s.id or "", k = s.stack, b = s.bet or 0, f = s.folded and 1 or 0, a = s.allin and 1 or 0, h = s.inHand and 1 or 0, l = s.last }
        if showing and s.inHand and not s.folded and s.cards then e.c = { s.cards[1], s.cards[2] } end
        if t.phase == "showdown" then e.w, e.nm = s.won, s.name end
        v.s[i] = e
    end
    if t.turn then
        local legal = t:legal(t.turn)
        v.lg = { c = legal.call, k = legal.check and 1 or 0, r = legal.raise and 1 or 0, lo = legal.minTo, hi = legal.maxTo }
    end
    if t.result and t.phase == "showdown" then v.sd = t.result.showdown and 1 or 0 end
    return v
end

-- The keeper puts as much on the table as the player has (no more than he has left today).
local function matchHouse()
    local t = P.t
    if t.phase ~= "idle" then return false end
    local top = t.seats[ME].id and t.seats[ME].stack or 0
    if top == 0 then return false end
    local want = math.min(purse(), top)
    if t.seats[HOUSE].stack == want then return false end
    t.seats[HOUSE].stack = want
    return true
end

-- What the last hand made or cost the keeper.
local function bookHand()
    local t, ctl = P.t, P.ctl
    if not ctl.houseBefore then return end
    local change = t.seats[HOUSE].stack - ctl.houseBefore
    ctl.houseBefore = nil
    purses[purseKey()] = math.max(0, purse() + change)
    KDen.stats.hands = KDen.stats.hands + 1
    if change < 0 then KDen.stats.won = KDen.stats.won - change else KDen.stats.lost = KDen.stats.lost + change end
    log("Kowloon cards: hold'em at place %d: hand %d, the keeper %s $%d (has $%d left today)", game.pl.key, t.hand, change >= 0 and "won" or "lost",
        math.abs(change), purse())
end

local function act(kind, amount)
    if not P or P.state ~= "in" or P.t.turn ~= ME then return end
    P.raising = false
    if P.t:act(ME, kind, amount) then
        P.ctl.serial = P.ctl.serial + 1
        render()
    end
end

local function buy(amount)
    if not P then return end
    local t = P.t
    if not take(amount) then
        Hud.toast(string.format("You need $%d in cash for these chips", amount), 3)
        return render()
    end
    if P.state == "buyin" then
        t:sit(ME, "me", amount)
        P.state = "in"
    elseif not t:add(ME, amount) then
        pay(amount)
    end
    log("Kowloon cards: hold'em at place %d: $%d in chips bought", game.pl.key, amount)
    render()
end

-- One line for a seat, in the top left corner (as at La Ballena's table).
local function seatLine(v, i, y)
    local s = v.s[i]
    if s.i == "" then return end
    local grey = s.f == 1 or (v.ph ~= "idle" and s.h ~= 1)
    local color = grey and Screen.GREY or Screen.WHITE
    if v.u == i then color = Screen.GREEN end
    local name = nameOf(s.i)
    if v.bt == i and v.ph ~= "idle" then name = name .. "   (D)" end
    local did, didColor = nil, AMBER
    if v.ph == "showdown" and (s.w or 0) > 0 then
        did, didColor = string.format("WINS $%d", s.w), Screen.GREEN
    elseif s.l then
        did = s.l .. ((s.b > 0 and s.l ~= "CHECK" and s.l ~= "FOLD") and string.format(" $%d", s.b) or "")
        if s.l == "FOLD" then didColor = Screen.GREY end
    end
    local row = scr.new("HorizontalBox")
    row:AddChildToHorizontalBox(scr.text(name, "button", 20, color))
    if did then
        local slot = row:AddChildToHorizontalBox(scr.text(did, "button", 20, didColor))
        pcall(function() slot:SetPadding({ Left = 26, Top = 0, Right = 0, Bottom = 0 }) end)
    end
    row:SetVisibility(3)
    put(row, 0.03, 0, 0, y - 15, 0)
    put(scr.text(string.format("$%d", s.k), "button", 15, grey and Screen.GREY or Screen.WHITE), 0.03, 0, 0, y + 12, 0)
    if s.h == 1 and s.f ~= 1 and v.ph ~= "idle" and i ~= ME then
        local codes = (type(s.c) == "table" and #s.c == 2) and s.c or { 0, 0 }
        local w = codes[1] ~= 0 and 54 or 34
        put(card(codes[1], w), 0.03, 0, 470, y, 0)
        put(card(codes[2], w), 0.03, 0, 476 + w, y, 0)
    end
end

local function renderHoldem()
    local v = viewOf()
    -- the slider is being used and nothing it depends on has changed: it stays as it is
    if P.raising and P.slider and P.wager and v.u == ME and v.n == P.wager.n and v.ph == P.wager.ph and v.lg
        and v.lg.lo == P.wager.lo and v.lg.hi == P.wager.hi and v.lg.r == 1 then
        return
    end
    P.slider = nil
    if P.typing then P.typing, Core.typing = false, nil end
    clearScreen()
    local money = cash()
    local s = v.s[ME]
    local inSeat = P.state == "in" and s.i == "me"
    put(scr.text(string.format("CASH  $%d", money), "button", 18), 0.86, 0.47)
    if inSeat then put(scr.text(string.format("CHIPS  $%d", s.k), "price", 24, Screen.GREEN), 0.86, 0.52) end
    local rows = {}
    for i = 1, #v.s do if v.s[i].i ~= "" then rows[#rows + 1] = i end end
    for n, i in ipairs(rows) do seatLine(v, i, 62 + (n - 1) * 96) end

    local board = v.bd or {}
    for i, c in ipairs(board) do put(card(c, 84), 0.5, 0.55, (i - (#board + 1) / 2) * 96, 0) end
    if (v.pt or 0) > 0 then put(scr.text(string.format("POT  $%d", v.pt), "button", 18), 0.5, 0.435) end

    local dealtIn = inSeat and s.h == 1 and v.ph ~= "idle"
    local needChips = P.state == "buyin" or (inSeat and s.k == 0 and not dealtIn)
    if needChips then
        put(scr.text(P.state == "buyin" and "BUY IN" or "BUY MORE CHIPS", "button", 30), 0.5, 0.66)
        put(scr.text(string.format("BLINDS  $%d / $%d", v.sb or 0, v.bb or 0), "button", 18), 0.5, 0.71)
        local list = {}
        for i, n in ipairs(KDen.BUYINS_BB) do list[i] = n * v.bb end
        for i, b in ipairs(list) do
            local btn = button(string.format("$%d", b), 1.7, 0.5, 0.78, (i - (#list + 1) / 2) * 170, 0, function() buy(b) end)
            if money < b then scr.enable(btn, false) end
        end
    elseif dealtIn then
        if s.f == 1 then
            put(scr.text("YOU FOLDED", "button", 22, Screen.GREY), 0.5, 0.8)
        else
            local mine = P.t.seats[ME].cards or {}
            put(card(mine[1], 120), 0.5, 0.82, -66, 0)
            put(card(mine[2], 120), 0.5, 0.82, 66, 0)
            local label = "YOU"
            if #board >= 3 and #mine == 2 then
                local all = { mine[1], mine[2] }
                for _, c in ipairs(board) do all[#all + 1] = c end
                label = "YOU   " .. Holdem.name(all)
            end
            if s.a == 1 then label = label .. "   (ALL IN)" end
            put(scr.text(label, "button", 22), 0.5, 0.665)
        end
    elseif inSeat then
        put(scr.text("THE NEXT HAND IS DEALT IN A MOMENT", "button", 24), 0.5, 0.7)
    end

    if v.ph == "showdown" then
        local parts, iWon, iLost = {}, false, false
        for i = 1, #v.s do
            local e = v.s[i]
            if (e.w or 0) > 0 then
                local who = nameOf(e.i ~= "" and e.i or "?")
                parts[#parts + 1] = string.format("%s %s $%d", who, who == "YOU" and "WIN" or "WINS", e.w) .. ((v.sd == 1 and e.nm) and (" WITH " .. e.nm) or "")
                if i == ME and inSeat then iWon = true end
            end
        end
        if inSeat and s.h == 1 and not iWon then iLost = true end
        local color = iWon and Screen.GREEN or (iLost and Screen.RED or Screen.WHITE)
        put(scr.text(table.concat(parts, "      "), "button", ({ 30, 20, 16 })[#parts] or 16, color), 0.5, 0.33)
    elseif v.u ~= 0 and v.s[v.u] then
        if v.u == ME and inSeat then
            put(scr.text("YOUR TURN", "button", 46, Screen.GREEN), 0.5, 0.325)
            local lg = v.lg or { c = 0, k = 1, r = 0, lo = 0, hi = 0 }
            if P.raising and lg.r == 1 then
                local lo, hi = lg.lo, lg.hi
                local step = math.max(1, v.sb or 25)
                local word = v.cu > 0 and "RAISE" or "BET"
                local w = P.wager
                if not w or w.n ~= v.n or w.ph ~= v.ph or w.lo ~= lo or w.hi ~= hi then
                    w = { n = v.n, ph = v.ph, lo = lo, hi = hi, to = lo }
                    P.wager = w
                end
                local function label(to) return to >= hi and "ALL IN" or word end
                local bar, value = nil, 0
                if hi > lo then
                    bar = scr.new("Slider")
                    value = (w.to - lo) / (hi - lo)
                    pcall(function() bar:SetStepSize(math.min(1, step / (hi - lo))) end)
                    pcall(function() bar:SetSliderBarColor({ R = 0.75, G = 0.75, B = 0.72, A = 1 }) end)
                    pcall(function() bar:SetSliderHandleColor(Screen.GREEN) end)
                    pcall(function() bar.WidgetStyle.BarThickness = 6 end)
                    pcall(function() bar.WidgetStyle.NormalThumbImage.ImageSize = { X = 16, Y = 34 } end)
                    pcall(function() bar.WidgetStyle.HoveredThumbImage.ImageSize = { X = 16, Y = 34 } end)
                    bar:SetValue(value)
                    put(scr.sized(bar, 300, 40), 0.86, 0.6)
                end
                local edit = scr.new("EditableText")
                pcall(function()
                    local style = edit.WidgetStyle
                    style.Font = scr.text("0", "button", 30).Font
                    style.ColorAndOpacity = { SpecifiedColor = Screen.GREEN, ColorUseRule = 0 }
                end)
                pcall(function() edit.SelectAllTextWhenFocused = true end)
                pcall(function() edit.Justification = 1 end)
                edit:SetText(FText(string.format("$%d", w.to)))
                put(scr.sized(edit, 300, 44), 0.86, 0.655)
                local confirm = button(label(w.to), 1.7, 0.86, 0.73, 0, 0, function() act("raise", P.wager.to) end)
                P.slider = { widget = bar, edit = edit, confirm = confirm, value = value, label = label, step = step }
                button("BACK", 1.4, 0.86, 0.8, 0, 0, function() P.raising = false render() end)
            else
                local fold = button("FOLD", 1.7, 0.86, 0.6, 0, 0, function() act("fold") end)
                if lg.k == 1 then
                    scr.enable(fold, false)
                    button("CHECK", 1.7, 0.86, 0.675, 0, 0, function() act("check") end)
                else
                    button(string.format(lg.c >= s.k and "CALL ALL IN  ($%d)" or "CALL  ($%d)", lg.c), 1.7, 0.86, 0.675, 0, 0, function() act("call") end)
                end
                local r = button(v.cu > 0 and "RAISE" or "BET", 1.7, 0.86, 0.75, 0, 0, function() P.raising = true render() end)
                if lg.r ~= 1 then scr.enable(r, false) end
            end
        else
            put(scr.text("WAITING FOR " .. nameOf(v.s[v.u].i), "button", 46), 0.5, 0.325)
        end
    end
    button("LEAVE TABLE", 1.4, 0.86, 0.93, 0, 0, function() KDen.leave() end)
end

-- The slider and the number under it, read while they are on the screen (as at La Ballena's table).
local function showWager(to, keepText)
    local w, sl = P.wager, P.slider
    w.to = to
    if sl.widget and w.hi > w.lo then
        sl.value = (to - w.lo) / (w.hi - w.lo)
        pcall(function() sl.widget:SetValue(sl.value) end)
    end
    if not keepText then pcall(function() sl.edit:SetText(FText(string.format("$%d", to))) end) end
    scr.label(sl.confirm, sl.label(to))
end

Core.onTick(function()
    if not live() then return end
    if not P or not P.slider or not P.raising or not P.wager or not scr or not scr.open then
        if P and P.typing then P.typing, Core.typing = false, nil end
        return
    end
    pcall(function()
        local w, sl = P.wager, P.slider
        local lo, hi = w.lo, w.hi
        if sl.edit:HasKeyboardFocus() == true then
            if not P.typing then P.typing, Core.typing = true, true end
            local n = tonumber((sl.edit:GetText():ToString():gsub("%D", "")))
            if n and n ~= sl.typed then
                sl.typed = n
                if n >= lo and n <= hi then showWager(math.floor(n), true) end
            end
            return
        end
        if P.typing then
            P.typing, Core.typing = false, nil
            local n = sl.typed or w.to
            sl.typed = nil
            showWager(math.max(lo, math.min(hi, math.floor(n))))
            return
        end
        if not sl.widget then return end
        local value = sl.widget:GetValue()
        if math.abs(value - sl.value) < 0.0005 then return end
        sl.value = value
        local to = hi
        if value < 0.999 then
            to = math.floor((lo + (hi - lo) * value) / sl.step + 0.5) * sl.step
            to = math.max(lo, math.min(hi, to))
        end
        if to ~= w.to then
            w.to = to
            pcall(function() sl.edit:SetText(FText(string.format("$%d", to))) end)
            scr.label(sl.confirm, sl.label(to))
        end
    end)
end)

-- The keeper says so and the player gets up with their chips.
local function keeperDone()
    local name = game.name
    KDen.leave()
    Hud.toast(name .. ": That's all I have today. No more cards.", 5)
end

-- The table's clock: dealing, the next cards, the keeper's moves.
Core.every(0.25, function()
    if not live() or not P or not game or not scr then return end
    local ok, e = pcall(function()
        local t, ctl, now = P.t, P.ctl, os.clock()
        if t.phase == "idle" then
            if purse() <= 0 then return keeperDone() end
            if matchHouse() then render() end
            if #t:ready() >= 2 then
                ctl.startAt = ctl.startAt or (now + (t.hand == 0 and 1.5 or 3))
                if now >= ctl.startAt then
                    ctl.startAt = nil
                    ctl.houseBefore = t.seats[HOUSE].stack
                    if t:start() then
                        ctl.serial = ctl.serial + 1
                        render()
                    end
                end
            else
                ctl.startAt = nil
            end
        elseif t.phase == "showdown" then
            ctl.clearAt = ctl.clearAt or (now + (t.result and t.result.showdown and 7 or 3.5))
            if now >= ctl.clearAt then
                ctl.clearAt = nil
                bookHand()
                t:clear()
                render()
            end
        elseif t.pending then
            ctl.stepAt = ctl.stepAt or (now + (t.open and 2.2 or 1.0))
            if now >= ctl.stepAt then
                ctl.stepAt = nil
                t:proceed()
                ctl.serial = ctl.serial + 1
                render()
            end
        elseif t.turn == HOUSE then
            local mark = t.hand * 1000000 + ctl.serial
            if ctl.turnMark ~= mark then
                ctl.turnMark = mark
                ctl.thinkAt = now + 1.3 + math.random() * 2.2
            end
            if now >= ctl.thinkAt then
                local kind, amount = Holdem.decide(t, HOUSE)
                if not (kind and t:act(HOUSE, kind, amount)) then
                    local legal = t:legal(HOUSE)
                    t:act(HOUSE, (legal and legal.check) and "check" or "fold")
                end
                ctl.serial = ctl.serial + 1
                render()
            end
        end
    end)
    if not ok then log("Kowloon cards: the hold'em table: %s", tostring(e)) end
end)

-- Getting up: the chips are cash again (in the middle of a hand that is a fold).
local function holdemOut()
    if not P or P.state ~= "in" then return end
    local t = P.t
    local chips = t:leave(ME)
    if t.phase == "showdown" then bookHand() end
    if chips > 0 then
        pay(chips)
        Hud.toast(string.format("You take $%d from the table", chips), 4)
    end
    log("Kowloon cards: hold'em at place %d: the player gets up with $%d", game.pl.key, chips)
end

---------------------------------------------------------------- playing and getting up

render = function()
    if not scr or not scr.open or not game then return end
    local ok, e = xpcall(game.kind == "blackjack" and renderBlackjack or renderHoldem, debug.traceback)
    if not ok then log("Kowloon cards: the screen: %s", tostring(e)) end
end

---------------------------------------------------------------- the card table

-- Cards are played at a table with a green felt top: it is put between the player and the
-- keeper for as long as the game is open. Where a counter or a desk stands there, the felt
-- lies on it; on bare floor it is a table of its own.
KDen.TABLE = { reach = 112, deep = 72, wide = 128, top = 80, counter = 45, lamp = 140 }
local BAR = "/Game/ModularBarInterior/"
local asset = Core.asset
local function tableDown(g)
    for _, a in ipairs(g and g.table or {}) do pcall(function() if valid(a) then a:K2_DestroyActor() end end) end
    if g then g.table = nil end
end
local function tableUp(g, player)
    local T = KDen.TABLE
    local world = player:GetWorld()
    local l = g.spot
    local floor = g.pl.z - 90            -- (the keeper's place is 90 over the room's floor)
    local dx, dy = g.pl.x - l.X, g.pl.y - l.Y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 1 then return end
    dx, dy = dx / d, dy / d
    -- (no nearer to the keeper than 55: he stands behind it)
    local reach = math.max(70, math.min(T.reach, d - 55 - T.deep / 2))
    local x, y = l.X + dx * reach, l.Y + dy * reach
    local yaw = math.deg(math.atan(dy, dx))
    -- what stands there: the highest thing under five points of the top
    local top = floor
    for _, o in ipairs({ { 0, 0 }, { -0.3, -0.35 }, { -0.3, 0.35 }, { 0.3, -0.35 }, { 0.3, 0.35 } }) do
        local px, py = x + dx * o[1] * T.deep - dy * o[2] * T.wide, y + dy * o[1] * T.deep + dx * o[2] * T.wide
        local hit = {}
        local ok, got = pcall(function()
            return Core.system():LineTraceSingle(player, { X = px, Y = py, Z = floor + 135 }, { X = px, Y = py, Z = floor - 20 }, 0, false, {}, 0, hit, true, {}, {}, 0)
        end)
        if ok and got then
            local z = nil
            pcall(function() z = hit.ImpactPoint.Z end)
            if not z then pcall(function() z = hit.Location.Z end) end
            if z and z > top and z < floor + 130 then top = z end
        end
    end
    local onCounter = top > floor + T.counter
    local h = onCounter and (top + 2.5) or (floor + T.top)
    g.table = {}
    local function spawn(class, px, py, pz, r)
        local a = world:SpawnActor(StaticFindObject(class), { X = px, Y = py, Z = pz }, { Pitch = 0, Yaw = r or 0, Roll = 0 })
        g.table[#g.table + 1] = a
        return a
    end
    local function dyed(parent, params)
        local base = asset(BAR .. "Materials/" .. parent .. "." .. parent:match("[^/]+$"))
        if not base then return nil end
        local m = Core.dynMaterial(player, base)
        for name, v in pairs(params) do
            if type(v) == "table" then m:SetVectorParameterValue(FName(name), v) else m:SetScalarParameterValue(FName(name), v) end
        end
        return m
    end
    local function col(r, gg, b) return { R = r, G = gg, B = b, A = 1 } end
    local felt = dyed("Fabric/MI_Velvet_Blue", { ["Color 1"] = col(0.012, 0.2, 0.06), ["Color 2"] = col(0.018, 0.27, 0.085),
        ["Specular"] = 0, ["Metallic"] = 0, ["Roughness Intensity"] = 6, ["Use Wear"] = 0, ["Use Dirt"] = 0 })
    local wood = dyed("Wood/MI_Wood_4", {})
    local function shape(kind, px, py, pz, sx, sy, sz, mat)
        local a = spawn("/Script/Engine.StaticMeshActor", px, py, pz, yaw)
        a:SetMobility(2)
        a.StaticMeshComponent:SetStaticMesh(asset("/Engine/BasicShapes/" .. kind .. "." .. kind))
        a:SetActorScale3D({ X = sx, Y = sy, Z = sz })
        if mat then a.StaticMeshComponent:SetMaterial(0, mat) end
        a:SetActorEnableCollision(false)
        return a
    end
    -- (a board with a wooden edge and the felt in it; the shapes are 100 wide)
    shape("Cube", x, y, h - 2, T.deep / 100, T.wide / 100, 0.04, wood)
    shape("Cube", x, y, h + 0.3, (T.deep - 8) / 100, (T.wide - 8) / 100, 0.012, felt)
    if not onCounter then
        for _, o in ipairs({ { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }) do
            local ox, oy = o[1] * (T.deep / 2 - 6), o[2] * (T.wide / 2 - 6)
            shape("Cube", x + dx * ox - dy * oy, y + dy * ox + dx * oy, floor + (T.top - 4) / 2, 0.06, 0.06, (T.top - 4) / 100, wood)
        end
    end
    -- the deck, at the keeper's right hand
    local plastic = dyed("Plastic/MI_Plastic_White", { ["Base Color"] = col(0.02, 0.06, 0.4), ["Noise Color"] = col(0.02, 0.06, 0.4), ["Color Intensity"] = 1, ["Dirt Intensity"] = 0 })
    shape("Cube", x + dx * (T.deep / 2 - 16) + dy * (T.wide / 2 - 22), y + dy * (T.deep / 2 - 16) - dx * (T.wide / 2 - 22), h + 1.8, 0.063, 0.088, 0.016, plastic)
    local lamp = spawn("/Script/Engine.PointLight", x, y, h + T.lamp)
    local c = lamp.LightComponent
    c:SetMobility(2)
    c:SetIntensity(900)
    c:SetAttenuationRadius(330)
    c:SetLightColor({ R = 1, G = 0.8, B = 0.5, A = 1 }, true)
    c:SetCastShadows(false)
    g.tableTop, g.tableAt, g.onCounter = h, { x = x, y = y }, onCounter
    log("Kowloon cards: the table at %.0f %.0f, top %.0f (%s)", x, y, h, onCounter and "on what stands there" or "its own legs")
end
KDen.tableUp, KDen.tableDown = tableUp, tableDown

function KDen.open(pl, o)
    if not live() then return false end
    if game then KDen.leave() end
    local player = World.player()
    if not player or not pl or not o or not o.offer then return false end
    local kind = o.offer.trade
    if kind ~= "blackjack" and kind ~= "holdem" then return false end
    local name = string.upper(o.name or "DEALER")
    if kind == "holdem" then
        game = { pl = pl, offer = o.offer }
        local left = purse()
        game = nil
        if left <= 0 then
            Hud.toast((o.name or "Dealer") .. ": No more cards today. Come back tomorrow.", 5)
            return false
        end
    end
    scr = Screen.open()
    if not scr then
        Hud.toast("The cards could not be shown", 3)
        return false
    end
    local l = player:K2_GetActorLocation()
    game = { kind = kind, pl = pl, name = name, offer = o.offer, owner = player:GetAddress(), spot = { X = l.X, Y = l.Y, Z = l.Z },
        yaw = math.deg(math.atan(pl.y - l.Y, pl.x - l.X)), pitch = KDen.PITCH }
    -- the keeper himself, from the world's list (turned to the player while the game is open)
    pcall(function()
        local best, bestD = nil, 200 * 200
        for _, n in ipairs(Core.actors(NPC) or {}) do
            local q = n:K2_GetActorLocation()
            local d = (q.X - pl.x) ^ 2 + (q.Y - pl.y) ^ 2
            if (o.at and n:GetAddress() == o.at) then best, bestD = n, -1 end
            if d < bestD and math.abs(q.Z - pl.z) < 160 then best, bestD = n, d end
        end
        if best then
            game.keeper, game.keeperAt = best, best:GetAddress()
            game.keeperYaw = best:K2_GetActorRotation().Yaw
        end
    end)
    -- (the view is held so that the keeper's head is in the upper middle of the screen, his
    -- chest under it, both above the cards in the middle)
    pcall(function()
        local cm = player:GetController().PlayerCameraManager
        local eye = cm:GetCameraLocation()
        local d = math.sqrt((pl.x - eye.X) ^ 2 + (pl.y - eye.Y) ^ 2)
        if d <= 20 then return end
        local head = pl.z + (pl.sit and KDen.HEAD_SIT or KDen.HEAD_STAND)
        local fov = tonumber(cm:GetFOVAngle()) or 90
        local w, h = scr.units()
        local half = math.atan(math.tan(math.rad(fov / 2)) * h / w)
        local above = math.deg(math.atan((0.5 - KDen.HEAD_AT) * 2 * math.tan(half)))
        game.pitch = math.max(-45, math.min(10, math.deg(math.atan(head - eye.Z, d)) - above))
        -- (the lowest the view may go: the keeper's head stays a tenth of the screen under its top edge)
        game.lowest = math.deg(math.atan(head - eye.Z, d)) - math.deg(math.atan((0.5 - 0.1) * 2 * math.tan(half)))
    end)
    do
        local okTable, e = pcall(tableUp, game, player)
        if not okTable then log("Kowloon cards: the table: %s", tostring(e)) end
    end
    -- (and low enough that the felt is on the screen: its middle no lower than a seventh
    -- of the screen above the bottom edge)
    pcall(function()
        if not game.tableTop then return end
        local cm = player:GetController().PlayerCameraManager
        local eye = cm:GetCameraLocation()
        local d = math.sqrt((game.tableAt.x - eye.X) ^ 2 + (game.tableAt.y - eye.Y) ^ 2)
        local fov = tonumber(cm:GetFOVAngle()) or 90
        local w, h = scr.units()
        local half = math.atan(math.tan(math.rad(fov / 2)) * h / w)
        local down = math.deg(math.atan(eye.Z - game.tableTop, d))
        local below = math.deg(math.atan((0.86 - 0.5) * 2 * math.tan(half)))
        game.pitch = math.max(game.lowest or -30, math.min(game.pitch, -(down - below)))
    end)
    pcall(function() game.hud = player.HUD.Visibility end)
    pcall(function() player.HUD:SetVisibility(1) end)
    pcall(function()
        local pc = player:GetController()
        pc:SetIgnoreMoveInput(true)
        -- (the mouse does not move the view until the left button is held)
        pc:SetIgnoreLookInput(true)
        looking = false
        pc:SetControlRotation({ Pitch = game.pitch, Yaw = game.yaw, Roll = 0 })
    end)
    shown = {}
    if kind == "blackjack" then
        B, P = { state = "bet" }, nil
    else
        local sb, bb = o.offer.blinds[1], o.offer.blinds[2]
        local t = Holdem.new({ seats = 2, sb = sb, bb = bb, random = math.random })
        t:sit(HOUSE, "K", 0)
        B, P = nil, { t = t, state = "buyin", ctl = { serial = 0 }, raising = false }
    end
    scr.onClose = function() if game then KDen.leave() end end
    log("Kowloon cards: %s at place %d with %s", kind, pl.key, name)
    render()
    return true
end

-- The keeper, while he is still one of the world's living (looked up in the world's own
-- list now and then: an actor the addon has taken away is never touched).
local function keeperStill(g)
    if not g.keeper then return false end
    local now = os.clock()
    if now - (g.keeperSeen or 0) > 0.5 then
        g.keeperSeen = now
        local there = false
        for _, n in ipairs(Core.actors(NPC) or {}) do
            if n:GetAddress() == g.keeperAt then there = true break end
        end
        if not there then g.keeper = nil end
    end
    return g.keeper ~= nil
end

local function turnKeeper(g, yaw, step)
    if not keeperStill(g) then return end
    pcall(function()
        local cur = g.keeper:K2_GetActorRotation().Yaw
        local off = (yaw - cur + 180) % 360 - 180
        if math.abs(off) < 1 then return end
        if step then off = math.max(-step, math.min(step, off)) end
        g.keeper:K2_SetActorRotation({ Pitch = 0, Yaw = cur + off, Roll = 0 }, false)
    end)
end

function KDen.leave()
    if not game then return end
    local g = game
    -- (the keeper turns back the way he stood or sat)
    if g.keeperYaw then turnKeeper(g, g.keeperYaw, nil) end
    pcall(blackjackOut)
    pcall(holdemOut)
    tableDown(g)
    game, B = nil, nil
    if P and P.typing then Core.typing = nil end
    P = nil
    local s = scr
    scr, shown = nil, {}
    if s then
        s.onClose = nil
        pcall(s.close)
    end
    local player = World.player()
    if player and player:GetAddress() == g.owner then
        pcall(function()
            local pc = player:GetController()
            pc:ResetIgnoreMoveInput()
            pc:ResetIgnoreLookInput()
        end)
        looking = false
        pcall(function() player.HUD:SetVisibility(g.hud or 4) end)
    end
end

-- A world that is gone: the game is only forgotten (its widgets went with it).
local function forget()
    game, B, P = nil, nil, nil
    local s = scr
    scr, shown = nil, {}
    if s then
        s.onClose = nil
        pcall(s.close)
    end
end

-- The player stays where they stand and looks at the keeper; holding the left mouse button
-- lets them look around, letting go turns the view back.
local function turn(from, to, k) return from + (((to - from + 180) % 360) - 180) * k end

Core.onTick(function()
    if not live() or not game then return end
    local player = World.player()
    if not player or player:GetAddress() ~= game.owner then return forget() end
    -- (taken away from the counter by the game itself, a teleport or an arrest: up from the game)
    local far = false
    pcall(function()
        local l = player:K2_GetActorLocation()
        far = math.abs(l.X - game.spot.X) > 300 or math.abs(l.Y - game.spot.Y) > 300 or math.abs(l.Z - game.spot.Z) > 300
    end)
    if far then return KDen.leave() end
    -- the keeper faces the player (a sitting one only as far as his chair lets him)
    if game.keeperYaw then
        local now = os.clock()
        local dt = math.min(0.1, now - (game.turnedAt or now))
        game.turnedAt = now
        local to = math.deg(math.atan(game.spot.Y - game.pl.y, game.spot.X - game.pl.x))
        if game.pl.sit then
            local off = (to - game.keeperYaw + 180) % 360 - 180
            to = game.keeperYaw + math.max(-KDen.SEAT_TURN, math.min(KDen.SEAT_TURN, off))
        end
        turnKeeper(game, to, math.max(1, KDen.TURN_SPEED * dt))
    end
    pcall(function()
        local l = player:K2_GetActorLocation()
        if math.abs(l.X - game.spot.X) > 4 or math.abs(l.Y - game.spot.Y) > 4 then
            player:K2_SetActorLocation({ X = game.spot.X, Y = game.spot.Y, Z = l.Z }, false, {}, true)
        end
        local pc = player:GetController()
        LMB = LMB or { KeyName = FName("LeftMouseButton") }
        local held = false
        pcall(function() held = pc:IsInputKeyDown(LMB) == true end)
        if held ~= looking then
            looking = held
            pc:SetIgnoreLookInput(not held)
        end
        if not held then
            local r = pc:GetControlRotation()
            local pitch = r.Pitch > 180 and r.Pitch - 360 or r.Pitch
            pc:SetControlRotation({ Pitch = turn(pitch, game.pitch, 0.25), Yaw = turn(r.Yaw, game.yaw, 0.25), Roll = 0 })
        end
    end)
end)

World.listen("loading", function() if live() and game then forget() end end)
World.listen("stop", function() if live() and game then pcall(KDen.leave) end end)

function KDen.state() return game, B, P end
function KDen.shutdown() if game then pcall(KDen.leave) end end

return KDen
