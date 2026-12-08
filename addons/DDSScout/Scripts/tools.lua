-- DDS Scout: the tool screen (Backspace, with build mode on or off).
--
--   WORLD     the clock (skip hours, skip to an hour), the police on or off, the dealer's
--             level, the bank account, a stack of cash, the respect of every area
--   LAYOUT    save (with a dated copy), save under another name, load, clear, earlier
--             copies, picking single pieces, lock everything
--   OBJECTS   every piece of the layout, nearest first, by kind or found by a search: go
--             to it, lock it, open or shut a door; and new ones into the hand: a point
--             where clients wait, where passers-by come out, where the police walk, and
--             the spot where one of the co-op mod's people stands
--   GROUPS    the groups: go to one, lock it
--
-- The screen is made the way the catalog is (catalog.lua): the game's shop filter tab is
-- the button, the fonts come from a shop item card, every widget is made anew when the
-- screen opens and every reference is dropped in the call that takes it away.

return function(S, B)

local U = S.util
local valid = U.valid

local T = {}
T.config = {
    Key = "BackSpace",     -- opens and closes the screen (engine key name)
    Rows = 20,             -- lines of a list
    Cash = 5000,           -- the stack of cash
    PoliceEvery = 0.3,     -- seconds between calling off officers while the police are off
    Refresh = 0.5,         -- seconds between readings of the clock and the numbers
    -- whose spots can be set (the names the co-op mod looks for in the layout)
    People = { { "store", "STORE OWNER" }, { "furniture", "FURNITURE DEALER" }, { "clothier", "CLOTHIER" }, { "driver", "DRIVER" } },
    -- the keyed gate: two of the game's gate doors, each the other's far side, and the game's guard.
    -- What opens them and what the guard says and sells is the co-op mod's (coop/gate.lua: a pass of
    -- its own). A door's own model is not seen in play (ghost) until its row's button says otherwise:
    -- it goes in front of a door some building has already.
    Gate = {
        { "GATE DOOR, THIS SIDE", { kind = "actor", cls = "/Game/Interactive/Teleports/FactoryGateDoor.FactoryGateDoor_C", name = "mxGateNear", solid = false,
            ghost = true, props = { OtherDoor = { ref = "mxGateFar" } } } },
        { "GATE DOOR, FAR SIDE", { kind = "actor", cls = "/Game/Interactive/Teleports/FactoryGateDoor.FactoryGateDoor_C", name = "mxGateFar", solid = false,
            ghost = true, props = { OtherDoor = { ref = "mxGateNear" } } } },
        { "PASS SELLER", { kind = "actor", cls = "/Game/Skeletal/NPC/ShopOwners/SecurityGuard/SecurityGuardSectorC.SecurityGuardSectorC_C", name = "mxGateGuard", solid = false,
            call = { "SpawnDefaultController" } } },
    },
    -- the game's own wickets, locked and opened with bobby pins as the game's are (their state: the row's DOOR button)
    Wickets = {
        { "CHAIN-LINK GATE", { kind = "actor", cls = "/Game/Interactive/Doors/metalWicket01.metalWicket01_C", solid = false,
            props = { doorLocked = true, neverLock = false, canLockpick = true, resetLockpick = true, canBreach = false } } },
        { "BAR GATE", { kind = "actor", cls = "/Game/Interactive/Doors/metalWicket02.metalWicket02_C", solid = false,
            props = { doorLocked = true, neverLock = false, canLockpick = true, resetLockpick = true, canBreach = false } } },
    },
    -- the game's searchable trash container in its five colours (it fills at 12, 15, 17 and 21 o'clock and is
    -- emptied at 7, as the game's are; nothing of it is written into a save)
    Bins = { { "GREEN", "Green" }, { "WHITE", "White" }, { "ORANGE", "Orange" }, { "BLUE", "Blue" }, { "RED", "Red" } },
    -- the game's jump spots: set on the line of a fence or wall, the arrow across it. { label, half width,
    -- half height, sound (0 a metal fence, 1 a wall) }: the sizes the game itself uses most
    Jumps = { { "OVER A FENCE, 2.4 M", 180, 120, 0 }, { "OVER A FENCE, 2 M", 180, 100, 0 }, { "OVER A WALL, 2.4 M", 180, 120, 1 },
        { "OVER A WALL, 1.6 M", 140, 80, 1 }, { "OVER A LOW WALL, 1 M", 150, 50, 1 } },
}

local TAB = "/Game/GUI/EquipmentShopping/EquipmentShopCatFilter.EquipmentShopCatFilter_C"
local ITEM = "/Game/GUI/EquipmentShopping/equipmentShopItemWidget.equipmentShopItemWidget_C"
local CLICK = TAB .. ":BndEvt__btnShowFunctional_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"
local VISIBLE, COLLAPSED, HIDDEN, NO_HIT, SELF_NO_HIT = 0, 1, 2, 3, 4
local BUTTON_INSET = 10.5

local WHITE = { R = 1, G = 1, B = 1, A = 1 }
local GREY = { R = 0.55, G = 0.55, B = 0.55, A = 1 }
local DIM = { R = 0.3, G = 0.3, B = 0.3, A = 1 }
local GREEN = { R = 0.3, G = 0.85, B = 0.2, A = 1 }
local RED = { R = 0.85, G = 0.1, B = 0.1, A = 1 }
local PANEL = { R = 0, G = 0, B = 0, A = 0.9 }
local BAR = { R = 0, G = 0, B = 0, A = 1 }
local FIELD = { R = 0.025, G = 0.025, B = 0.025, A = 1 }
local ROW_HOVER = { R = 0.12, G = 0.12, B = 0.12, A = 1 }
local ROW_ODD = { R = 0.004, G = 0.004, B = 0.004, A = 1 }
local CLEAR = { R = 0, G = 0, B = 0, A = 0 }
local RULE = { R = 0.25, G = 0.25, B = 0.25, A = 1 }

local TABS = { { id = "world", label = "WORLD" }, { id = "layout", label = "LAYOUT" }, { id = "objects", label = "OBJECTS" }, { id = "groups", label = "GROUPS" }, { id = "place", label = "PLACE" } }
local FILTERS = { { id = "all", label = "ALL PIECES" }, { id = "doors", label = "DOORS" }, { id = "drops", label = "DEAD DROPS" },
    { id = "sale", label = "CLIENT POINTS" }, { id = "home", label = "PASSER-BY POINTS" }, { id = "patrol", label = "PATROL POINTS" },
    { id = "spots", label = "PEOPLE" }, { id = "lamps", label = "LAMPS" }, { id = "actors", label = "OTHER ACTORS" }, { id = "locked", label = "LOCKED" } }

T.tab = "world"
T.filter = "all"
T.query = ""
T.pages = {}               -- list -> page
T.area = nil               -- the area whose respect is set

local ui = nil

---------------------------------------------------------------- what the buttons do

-- (an actor of the world, looked for once per world)
local found = { gen = -1 }
local function one(class)
    if found.gen ~= S.gen then found = { gen = S.gen } end
    local o = found[class]
    if o and valid(o) then return o end
    o = FindFirstOf(class)
    if not valid(o) then return nil end
    found[class] = o
    return o
end

local function money(v)
    local s = string.format("%d", math.floor((tonumber(v) or 0) + 0.5))
    local neg = s:sub(1, 1) == "-"
    if neg then s = s:sub(2) end
    s = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if s:sub(1, 1) == "," then s = s:sub(2) end
    return (neg and "-$" or "$") .. s
end

local function number(str)
    local n = tostring(str or ""):gsub("[%$,%s]", "")
    return tonumber(n)
end

-- The game's clock: day, hour, minute.
function T.clock()
    local d = one("dayTimeControler_C")
    if not d then return nil end
    local day, hour, minute = nil, 0, 0
    pcall(function() day, hour, minute = d.curDayNum, d.curHour, d.curMinute end)
    if not day then return nil end
    return day, math.floor(hour + 0.001), math.floor(minute + 0.001)
end

-- Time goes on by so much, the way the game itself adds time (the day changes with it).
function T.skip(hours, minutes)
    local d = one("dayTimeControler_C")
    if not d then return false end
    local ok, e = pcall(function() d:addTime(hours or 0, minutes or 0) end)
    if not ok then S.log("tools: adding time failed: %s", tostring(e)) end
    return ok
end

-- On to the next time the clock shows this hour.
function T.skipTo(hour)
    local _, h, m = T.clock()
    if not h then return false end
    local mins = (hour * 60 - (h * 60 + m)) % 1440
    if mins == 0 then mins = 1440 end
    return T.skip(math.floor(mins / 60), mins % 60)
end

function T.level()
    local sm = one("statisticsManager_C")
    local n = nil
    pcall(function() n = sm.playerLevel end)
    return n
end

-- The level outright, with the experience a level begins at; going up gives the skill
-- points of the levels passed (going down takes none away).
function T.setLevel(n)
    local sm = one("statisticsManager_C")
    n = tonumber(n)
    if not sm or not n then return false end
    n = math.max(1, math.min(100, math.floor(n)))
    return pcall(function()
        local old = sm.playerLevel
        local first, ratio = sm.levelExpFirstLevel, sm.levelExpRaiseRatio
        sm.playerLevel = n
        sm.playerExp = n * first + (n * first) * (n * ratio)
        if n > old then sm.playerSkillPoints = sm.playerSkillPoints + (n - old) * sm.playerSkillPointsPerLevel end
    end)
end

function T.bank()
    local c = one("mainComputer_C")
    local v = nil
    pcall(function() v = c.playerBankMoney end)
    return v
end

function T.setBank(v)
    local c = one("mainComputer_C")
    v = tonumber(v)
    if not c or not v then return false end
    return pcall(function() c.playerBankMoney = math.max(0, v) end)
end

function T.pockets()
    local out = {}
    local ok = pcall(function() S.player():countAllMoney(out) end)
    return ok and tonumber(out.allMoneyCount) or nil
end

-- A stack of cash into the pockets (not counted as money earned). Returns what went in.
function T.cash(amount)
    local player = S.player()
    if not player then return 0 end
    local before = T.pockets() or 0
    pcall(function() player:addMoney(math.floor(amount or T.config.Cash), true, {}) end)
    return (T.pockets() or before) - before
end

-- The sale areas as the game's manager lists them: { index, id, name, respect, max, unlocked }.
function T.areas()
    local sam = one("saleAreaManager_C")
    local out = {}
    if not sam then return out end
    local max = 1000
    pcall(function() max = sam.exposureMaxLevel end)
    pcall(function()
        sam.saleAreaStrings:ForEach(function(i, el)
            local a = { index = i, id = el:get():ToString(), respect = 0, unlocked = false, max = max }
            a.name = a.id
            pcall(function()
                local n = sam.saleAreaDisplayName[i]:ToString()
                if n and n ~= "" then a.name = n end
            end)
            pcall(function() a.respect = sam.saleAreaExposure[i] end)
            pcall(function() a.unlocked = sam.saleAreaUnlocked[i] == true end)
            out[#out + 1] = a
        end)
    end)
    return out
end

-- One place of one of the manager's lists. (Where a place cannot be set outright, the whole
-- list is put in again as text.)
local function setPlace(sam, list, index, value, text, same)
    pcall(function() sam[list][index] = value end)
    local now = nil
    pcall(function() now = sam[list][index] end)
    if now ~= nil and same(now, value) then return true end
    local all = {}
    local ok = pcall(function()
        sam[list]:ForEach(function(i, el)
            local v = el:get()
            if i == index then v = value end
            all[#all + 1] = text(v)
        end)
    end)
    if not ok or #all < index then return false end
    return B.importText(sam, list, "(" .. table.concat(all, ",") .. ")")
end

function T.setRespect(id, value)
    local sam = one("saleAreaManager_C")
    value = tonumber(value)
    if not sam or not value then return false end
    for _, a in ipairs(T.areas()) do
        if a.id == id then
            value = math.max(0, math.min(a.max, value))
            return setPlace(sam, "saleAreaExposure", a.index, value, function(v) return string.format("%.6f", v) end,
                function(x, y) return math.abs(x - y) < 0.01 end)
        end
    end
    return false
end

-- An area's own switch, as the manager keeps it (the game's unlock button does more: its
-- message, its task; this is the bare switch, for trying things).
function T.setUnlocked(id, on)
    local sam = one("saleAreaManager_C")
    if not sam then return false end
    local function text(v) return v == true and "True" or "False" end
    local function same(x, y) return (x == true) == (y == true) end
    for _, a in ipairs(T.areas()) do
        if a.id == id then
            local ok = setPlace(sam, "saleAreaUnlocked", a.index, on == true, text, same)
            if on then setPlace(sam, "saleAreaAvailable", a.index, true, text, same) end
            return ok
        end
    end
    return false
end

-- The police off: the game's own switch for it (officers who come into the world from then
-- on see and hear nothing), and those already about are called off whenever one takes an
-- interest. Clients and dealers go on as ever. Not kept from one session to the next.
function T.setPolice(off)
    S.policeOff = off == true
    T.policeAt = 0
    if not S.policeOff then
        local pm = one("policeManager_C")
        if pm then pcall(function() pm.CheatPoliceBlinded = false end) end
    end
    return true
end

local function police(player)
    if not S.policeOff or os.clock() < (T.policeAt or 0) then return end
    T.policeAt = os.clock() + T.config.PoliceEvery
    local pm = one("policeManager_C")
    if pm then pcall(function() if pm.CheatPoliceBlinded ~= true then pm.CheatPoliceBlinded = true end end) end
    pcall(S.callOffPolice, player)
end

-- (the switch is not written into a save as set here: the next frame sets it again)
pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_SaveToFile", function()
    if not S.policeOff then return end
    local pm = one("policeManager_C")
    if pm then pcall(function() pm.CheatPoliceBlinded = false end) end
    T.policeAt = 0
end, function() end)

---------------------------------------------------------------- the lists

local function inFilter(id, p)
    if id == "all" then return true end
    if id == "doors" then return B.isDoor(p) or B.isGate(p) end
    if id == "drops" then return B.isDrop(p) end
    if id == "lamps" then return p.kind == "light" end
    if id == "sale" or id == "home" or id == "patrol" then return B.pointKind(p) == id end
    if id == "spots" then return p.kind == "spot" end
    if id == "actors" then return p.kind == "actor" and not B.isDoor(p) and not B.isGate(p) and not B.isDrop(p) and not B.pointKind(p) end
    if id == "locked" then return p.lock == true end
    return false
end

-- The lines of the OBJECTS or GROUPS list, nearest the character first.
local function entries()
    local at = nil
    pcall(function() at = S.player():K2_GetActorLocation() end)
    local out = {}
    if T.tab == "groups" then
        local groups, order = {}, {}
        for _, p in ipairs(B.layout.pieces) do
            if p.grp then
                local g = groups[p.grp]
                if not g then
                    g = { grp = p.grp, list = {}, locked = 0 }
                    groups[p.grp] = g
                    order[#order + 1] = g
                end
                g.list[#g.list + 1] = p
                if p.lock then g.locked = g.locked + 1 end
            end
        end
        for _, g in ipairs(order) do
            local x, y, z, n = 0, 0, 0, #g.list
            for _, p in ipairs(g.list) do x, y, z = x + p.x, y + p.y, z + p.z end
            out[#out + 1] = { piece = g.list[1], group = g, x = x / n, y = y / n, z = z / n, locked = g.locked > 0,
                label = string.format("GROUP %d   %d pieces   %s", g.grp, n, B.shortName(g.list[1])) }
        end
    else
        local q = (T.query or ""):lower()
        -- (a dead drop's container is listed under the name its place on the map has)
        local dropName = {}
        for _, p in ipairs(B.layout.pieces) do
            if p.kind == "actor" and type(p.props) == "table" and type(p.props.dropContainer) == "table" and type(p.imp) == "table" and p.imp.DeadDropName then
                dropName[tostring(p.props.dropContainer.ref)] = tostring(p.imp.DeadDropName)
            end
        end
        for _, p in ipairs(B.layout.pieces) do
            if inFilter(T.filter, p) then
                local label = B.shortName(p)
                if p.name and dropName[p.name] then label = dropName[p.name] .. "   " .. label end
                if B.pointKind(p) == "sale" then label = label .. ((type(p.props) == "table" and p.props.nightTime == true) and "   day and night" or "   day only") end
                if q == "" or label:lower():find(q, 1, true) then
                    out[#out + 1] = { piece = p, x = p.x, y = p.y, z = p.z, label = label, locked = p.lock == true }
                end
            end
        end
    end
    for _, e in ipairs(out) do
        e.d = at and math.sqrt((e.x - at.X) ^ 2 + (e.y - at.Y) ^ 2 + (e.z - at.Z) ^ 2) or 0
    end
    table.sort(out, function(a, b) return a.d < b.d end)
    return out
end
T.entries = entries

local function counts()
    local c = { groups = 0, locked = 0 }
    local seen = {}
    for _, f in ipairs(FILTERS) do c[f.id] = 0 end
    for _, p in ipairs(B.layout.pieces) do
        for _, f in ipairs(FILTERS) do
            if inFilter(f.id, p) then c[f.id] = c[f.id] + 1 end
        end
        if p.grp and not seen[p.grp] then
            seen[p.grp] = true
            c.groups = c.groups + 1
        end
    end
    return c
end

---------------------------------------------------------------- the screen

local function lib() return U.object("/Script/UMG.Default__WidgetBlueprintLibrary") end

local function clip(s, n)
    if #s <= n then return s end
    return s:sub(1, math.max(1, n - 2)) .. ".."
end

local function able(b, on)
    if not b then return end
    b.enabled = on
    pcall(function() b.widget.btnShow:SetRenderOpacity(on and 1 or 0.35) end)
end

local function relabel(b, label)
    if not b or b.shownLabel == label then return end
    b.shownLabel = label
    pcall(function() b.widget.txtBtnName:SetText(FText(label)) end)
end

local function tint(b, color)
    if not b or b.shownColor == color then return end
    b.shownColor = color
    pcall(function() b.widget.txtBtnName:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end)
end

local function see(b, on)
    if not b or b.seen == on then return end
    b.seen = on
    b.enabled = on
    pcall(function() b.box:SetVisibility(on and (b.vis or SELF_NO_HIT) or HIDDEN) end)
end

local function say(t, str, color)
    if not t then return end
    pcall(function()
        t:SetText(FText(tostring(str or "")))
        if color then t:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 }) end
    end)
end

-- A line at the foot of the screen for a few seconds.
local function note(str)
    local u = ui
    if not u then S.say(str, 3) return end
    u.noteUntil, u.noteText = os.clock() + 5, str
    say(u.note, str)
end
T.note = note

local fill, remake      -- (below)

local function fire(b)
    if not b.onClick or b.enabled == false then return end
    local now = os.clock()
    if now - (b.firedAt or 0) < 0.35 then return end
    b.firedAt = now
    local ok, e = xpcall(b.onClick, debug.traceback)
    if not ok then S.log("tools: button %s: %s", tostring(b.label), tostring(e)) end
end

local hookedAt = nil
local function hookClicks()
    local fn = StaticFindObject(CLICK)
    if not valid(fn) then return end
    local address = fn:GetAddress()
    if hookedAt == address then return end
    local ok, e = pcall(RegisterHook, CLICK, function(context)
        local u = ui
        if not u then return end
        local w = nil
        pcall(function() w = context:get() end)
        local b = valid(w) and u.byAddress[w:GetAddress()] or nil
        if b and not b.awaitRelease then fire(b) end
    end, function() end)
    if ok then hookedAt = address else S.log("tools: the click hook failed: %s", tostring(e)) end
end

local function units(player, pc)
    local w, h, scale = {}, {}, 1
    pc:GetViewportSize(w, h)
    pcall(function() scale = U.object("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportScale(player) end)
    if type(scale) ~= "number" or scale <= 0 then scale = 1 end
    return (tonumber(w.SizeX) or 1920) / scale, (tonumber(h.SizeY) or 1080) / scale
end

local function build(player, pc)
    local L = lib()
    local tabClass, itemClass = B.asset(TAB), B.asset(ITEM)
    if not tabClass or not itemClass then error("the game's shop widgets are not there") end
    local W = L:Create(player, tabClass, pc)
    if not valid(W) or not valid(W.WidgetTree) or not valid(W.WidgetTree.RootWidget) then error("no widget") end
    local tree, root = W.WidgetTree, W.WidgetTree.RootWidget
    for k = 0, root:GetChildrenCount() - 1 do root:GetChildAt(k):SetVisibility(COLLAPSED) end
    local u = { owner = player:GetAddress(), widget = W, buttons = {}, byAddress = {}, fields = {}, hits = {}, poll = 0, tab = T.tab }
    local function new(kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end

    local proto = {}
    local item = L:Create(player, itemClass, pc)
    local function keep(name, source)
        local t = new("TextBlock")
        pcall(function() t:SetFont(source.Font) end)
        t:SetVisibility(COLLAPSED)
        root:AddChildToCanvas(t)
        proto[name] = t
    end
    keep("button", item.txtButtonText)
    keep("name", item.txtItemNam)
    keep("small", item.txtDesc)

    local function text(str, font, size, color)
        local t = new("TextBlock")
        t:SetFont((proto[font] or proto.button).Font)
        if size then
            local f = t.Font
            f.Size = math.floor(size + 0.5)
            t:SetFont(f)
        end
        t:SetColorAndOpacity({ SpecifiedColor = color or WHITE, ColorUseRule = 0 })
        t:SetText(FText(str))
        t:SetVisibility(NO_HIT)
        return t
    end
    local function box(color, child, padding)
        local b = new("Border")
        b:SetBrushColor(color)
        if padding then b:SetPadding({ Left = padding, Top = padding, Right = padding, Bottom = padding }) end
        if child then b:AddChild(child) end
        return b
    end
    local function sized(child, w, h)
        local s = new("SizeBox")
        if w then s:SetWidthOverride(w) end
        if h then s:SetHeightOverride(h) end
        if child then s:AddChild(child) end
        return s
    end
    local function scaled(child, scale)
        local s = new("ScaleBox")
        pcall(function()
            s:SetStretch(7)
            s:SetUserSpecifiedScale(scale)
        end)
        s:AddChild(child)
        return s
    end
    local function button(label, scale, onClick)
        local w = L:Create(player, tabClass, pc)
        w.txtBtnName:SetText(FText(label))
        w.btnShow:SetRenderOpacity(1)
        pcall(function() w.txtBtnName:SetColorAndOpacity({ SpecifiedColor = WHITE, ColorUseRule = 0 }) end)
        pcall(function() w.btnShow.IsFocusable = false end)
        local b = { widget = w, onClick = onClick, label = label, shownLabel = label, address = w:GetAddress(), enabled = true, down = true }
        b.box = (scale and scale ~= 1) and scaled(w, scale) or w
        pcall(function() b.vis = b.box.Visibility end)
        u.buttons[#u.buttons + 1] = b
        u.byAddress[b.address] = b
        return b
    end
    -- an invisible button that fills the room it is given
    local function hit(label, onClick)
        local b = button("", nil, onClick)
        b.label = label
        local w = b.widget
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
        b.hit = true
        u.hits[#u.hits + 1] = b
        return b
    end
    local function at(widget, x, y, ax, ay)
        local slot = root:AddChildToCanvas(widget)
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
        slot:SetAlignment({ X = ax or 0, Y = ay or 0 })
        slot:SetAutoSize(true)
        slot:SetPosition({ X = x, Y = y })
        return slot
    end
    -- a field to type in: the text widget and the box to place
    local function field(hint, width, value)
        local e = new("EditableText")
        pcall(function()
            local style = e.WidgetStyle
            style.Font = proto.button.Font
            style.Font.Size = 16
            style.ColorAndOpacity = { SpecifiedColor = WHITE, ColorUseRule = 0 }
        end)
        pcall(function() e:SetHintText(FText(hint)) end)
        if value then pcall(function() e:SetText(FText(value)) end) end
        u.fields[#u.fields + 1] = e
        local f = box(FIELD, e)
        f:SetPadding({ Left = 12, Top = 8, Right = 12, Bottom = 8 })
        return e, sized(f, width, nil)
    end
    -- buttons (and fields) in a row, their middles on one line
    local function line(x, y, parts, inset)
        local h = new("HorizontalBox")
        -- (a part is a button, made here, or a widget)
        for _, part in ipairs(parts) do
            local s = h:AddChildToHorizontalBox(type(part) == "table" and part.box or part)
            pcall(function() s:SetVerticalAlignment(2) end)
        end
        at(h, x - (inset or 0), y, 0, 0.5)
        return h
    end
    -- a line of a list that can be clicked: its texts over an invisible button
    local function row(x, y, w, h, label, onClick)
        local r = {}
        r.back = box(CLEAR)
        r.back:SetVisibility(SELF_NO_HIT)
        r.hit = hit(label, onClick)
        r.hit.row = r
        local stack = new("Overlay")
        stack:AddChildToOverlay(sized(r.hit.widget, w, h))
        local face = sized(r.back, w, h)
        face:SetVisibility(SELF_NO_HIT)
        stack:AddChildToOverlay(face)
        at(stack, x, y, 0, 0.5)
        r.stack = stack
        return r
    end
    local function rule(x, y, w)
        local r = sized(box(RULE), w, 1)
        r:SetVisibility(NO_HIT)
        at(r, x, y, 0, 0.5)
    end
    local function heading(str, x, y)
        local t = text(str, "small", 13, GREY)
        at(t, x, y, 0, 0.5)
        return t
    end

    local UW, UH = units(player, pc)
    local M = math.floor(UW * 0.027 + 0.5)
    local TOP = math.floor(UH * 0.1 + 0.5)
    local y0 = TOP + 40
    local INSET = 35           -- a button's text begins this far in from the button's own edge (at 1.1)
    local LINE = 46

    local back = box(PANEL)
    back:SetVisibility(VISIBLE)
    local bs = root:AddChildToCanvas(back)
    bs:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
    bs:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    local bar = box(BAR)
    bar:SetVisibility(NO_HIT)
    local barSlot = root:AddChildToCanvas(bar)
    barSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 0 } })
    barSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = TOP })

    -- the top bar: the title at the left margin, the tabs, X at the right
    local head = new("VerticalBox")
    head:AddChildToVerticalBox(text("SCOUT TOOLS", "name", 26))
    u.sub = text("", "small", 13, GREY)
    head:AddChildToVerticalBox(u.sub):SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 0 })
    at(head, M, TOP / 2, 0, 0.5)
    local tabs = {}
    for _, t in ipairs(TABS) do
        local b = button(t.label, 1.3, function() T.show(t.id) end)
        if t.id == T.tab then tint(b, GREEN) end
        tabs[#tabs + 1] = b
    end
    line(M + 370, TOP / 2, tabs)
    local close = button("X", 1.5, function() T.close() end)
    tint(close, RED)
    at(close.box, UW - M + BUTTON_INSET * 1.5, TOP / 2, 1, 0.5)
    u.note = text("", "button", 17, GREEN)
    at(u.note, M, UH - M / 2 - 6, 0, 0.5)

    ------------------------------------------------------------ PLACE
    -- new pieces into the hand: the screen closes, the piece is set down like any other
    if T.tab == "place" then
        local STEP = 36
        local function put(label, fn)
            return button(label, 0.95, function()
                T.close()
                fn()
            end)
        end
        local function column(x, y, title, list)
            heading(title, x, y)
            for i, b in ipairs(list) do at(b.box, x - 28, y + i * STEP, 0, 0.5) end
            return y + (#list + 1) * STEP + 14
        end
        local W = math.floor((UW - 2 * M) / 4)
        local y0 = TOP + 60
        local y = column(M, y0, "POINTS", {
            put("CLIENT POINT, DAY", function() B.takePoint("sale", false) end),
            put("CLIENT POINT, DAY AND NIGHT", function() B.takePoint("sale", true) end),
            put("PASSER-BY POINT", function() B.takePoint("home") end),
            put("PATROL POINT", function() B.takePoint("patrol") end),
        })
        local people = {}
        for i, who in ipairs(T.config.People) do people[i] = put(who[2], function() B.takeSpot(who[1]) end) end
        column(M, y, "WHERE SOMEBODY STANDS", people)

        local gate = {}
        for i, g in ipairs(T.config.Gate) do
            gate[i] = put(g[1], function()
                if g[2][1] then B.takeNamedSet(g[2]) else B.takeNamed(g[2]) end
            end)
        end
        y = column(M + W, y0, "THE KEYED GATE", gate)
        local wickets = {}
        for i, g in ipairs(T.config.Wickets) do wickets[i] = put(g[1], function() B.takeNew(g[2]) end) end
        column(M + W, y, "GATES TO LOCKPICK", wickets)

        local bins = {}
        for i, c in ipairs(T.config.Bins) do
            bins[i] = put("BIN TO SEARCH, " .. c[1], function()
                B.takeNew({ kind = "actor", cls = "/Game/Interactive/Containers/TrashBins/TrashBin_LargeContainer.TrashBin_LargeContainer_C", solid = false,
                    parts = { Trash_Container_Green = { mat = "/Game/Environment_Props/Materials/Trash_Container_" .. c[2] .. ".Trash_Container_" .. c[2] } } })
            end)
        end
        y = column(M + 2 * W, y0, "THINGS OF THE GAME", bins)
        column(M + 2 * W, y, "", {
            put("ATM", function()
                B.takeNew({ kind = "actor", cls = "/Game/Interactive/atmMachine.atmMachine_C", solid = false, props = { AutoActivate = true } })
            end),
            put("LAMP AND ITS SWITCH", function() B.takeLight() end),
        })

        local jumps = {}
        for i, j in ipairs(T.config.Jumps) do
            jumps[i] = put(j[1], function()
                B.takeNew({ kind = "actor", cls = "/Game/Interactive/interactiveObstacle.interactiveObstacle_C", solid = false,
                    props = { oneWay = false, obstacleSoundType = j[4] },
                    -- (the reach box 40 deep: a fence or wall thicker than the game's 20 would hide it from the view line)
                    imp = { obstacleSize = string.format("(X=15.0,Y=%d.0,Z=%d.0)", j[2], j[3]), interactionSize = string.format("(X=40.0,Y=%d.0,Z=%d.0)", j[2], math.max(j[3], 120)) },
                    boxes = { { "obstacleBox", 15, j[2], j[3], j[3] }, { "interactionBox", 40, j[2], math.max(j[3], 120), math.max(j[3], 120) } } })
            end)
        end
        column(M + 3 * W, y0, "JUMPING OVER", jumps)
    end

    ------------------------------------------------------------ WORLD
    if T.tab == "world" then
        local xa, xb, xc = M, M + math.floor((UW - 2 * M) * 0.31), M + math.floor((UW - 2 * M) * 0.60)
        -- the clock
        local y = y0
        heading("TIME", xa, y)
        u.clock = text("", "name", 30)
        at(u.clock, xa, y + 42, 0, 0.5)
        local skips = {}
        for _, h in ipairs({ 1, 3, 6, 12 }) do
            skips[#skips + 1] = button("+" .. h .. " H", 1.1, function()
                note(T.skip(h, 0) and string.format("%d hours on.", h) or "The clock could not be moved.")
                fill()
            end)
        end
        line(xa, y + 100, skips, INSET)
        local tos = {}
        for _, h in ipairs({ 6, 12, 20, 0 }) do
            tos[#tos + 1] = button(string.format("%02d:00", h), 1.1, function()
                note(T.skipTo(h) and string.format("On to %02d:00.", h) or "The clock could not be moved.")
                fill()
            end)
        end
        line(xa, y + 100 + LINE, tos, INSET)
        -- the police
        y = y0 + 250
        heading("POLICE", xa, y)
        u.police = text("", "name", 30)
        at(u.police, xa, y + 42, 0, 0.5)
        u.policeBtn = button("TURN OFF", 1.1, function()
            T.setPolice(not S.policeOff)
            note(S.policeOff and "The police are off (until the game is closed)." or "The police are on again.")
            fill()
        end)
        line(xa, y + 100, { u.policeBtn }, INSET)

        -- the dealer
        y = y0
        heading("DEALER LEVEL", xb, y)
        u.level = text("", "name", 30)
        at(u.level, xb, y + 42, 0, 0.5)
        local levelEdit, levelBox = field("LEVEL", 110)
        line(xb, y + 100, {
            button("- 1", 1.1, function() T.setLevel((T.level() or 1) - 1) fill() end),
            button("+ 1", 1.1, function() T.setLevel((T.level() or 1) + 1) fill() end),
        }, INSET)
        line(xb, y + 100 + LINE, { levelBox, button("SET", 1.1, function()
            local n = number(levelEdit:GetText():ToString())
            if not n then note("Type a level first.") return end
            note(T.setLevel(n) and ("Level " .. (T.level() or "?") .. ".") or "The level could not be set.")
            fill()
        end) })
        y = y0 + 250
        heading("BANK ACCOUNT", xb, y)
        u.bank = text("", "name", 30)
        at(u.bank, xb, y + 42, 0, 0.5)
        local bankEdit, bankBox = field("AMOUNT", 200)
        line(xb, y + 100, { bankBox, button("SET", 1.1, function()
            local n = number(bankEdit:GetText():ToString())
            if not n then note("Type an amount first.") return end
            note(T.setBank(n) and ("The account holds " .. money(T.bank()) .. ".") or "The account could not be set.")
            fill()
        end) })
        y = y0 + 250 + 190
        heading("CASH IN THE POCKETS", xb, y)
        u.cash = text("", "name", 30)
        at(u.cash, xb, y + 42, 0, 0.5)
        line(xb, y + 100, { button("+ " .. money(T.config.Cash) .. " STACK", 1.1, function()
            local got = T.cash(T.config.Cash)
            note(got > 0 and (money(got) .. " into your pockets.") or "No room in your pockets.")
            fill()
        end) }, INSET)

        -- respect, area by area
        y = y0
        heading("RESPECT", xc, y)
        local list = T.areas()
        local ROW = math.max(22, math.min(28, math.floor((UH - M - y0 - 250) / math.max(1, #list))))
        local wide = UW - M - xc
        u.areaRows = {}
        for i, a in ipairs(list) do
            local ry = y + 14 + i * ROW
            local r = row(xc - 10, ry, wide + 10, ROW, "area:" .. a.id, function()
                T.area = a.id
                fill()
            end)
            r.id = a.id
            r.name = text(clip(a.name, 30), "button", 14, WHITE)
            at(r.name, xc, ry, 0, 0.5)
            r.value = text("", "button", 14, WHITE)
            at(r.value, xc + math.floor(wide * 0.56), ry, 0, 0.5)
            r.state = text("", "small", 12, GREY)
            at(r.state, xc + math.floor(wide * 0.76), ry, 0, 0.5)
            u.areaRows[i] = r
        end
        local py = y + 14 + (#list + 1) * ROW + 26
        rule(xc, py - 30, wide)
        u.areaText = text("", "button", 17, WHITE)
        at(u.areaText, xc, py, 0, 0.5)
        local function respect(fn)
            return function()
                local sel = nil
                for _, a in ipairs(T.areas()) do if a.id == T.area then sel = a end end
                if not sel then note("Click an area first.") return end
                local v = fn(sel)
                if not v then return end
                if not T.setRespect(sel.id, v) then note("The respect could not be set.") end
                fill()
            end
        end
        line(xc, py + LINE, {
            button("0", 1.1, respect(function() return 0 end)),
            button("- 100", 1.1, respect(function(a) return a.respect - 100 end)),
            button("+ 100", 1.1, respect(function(a) return a.respect + 100 end)),
            button("MAX", 1.1, respect(function(a) return a.max end)),
        }, INSET)
        local respEdit, respBox = field("RESPECT", 130)
        u.unlockBtn = button("UNLOCK AREA", 1.1, function()
            local sel = nil
            for _, a in ipairs(T.areas()) do if a.id == T.area then sel = a end end
            if not sel then note("Click an area first.") return end
            if not T.setUnlocked(sel.id, not sel.unlocked) then note("The area could not be switched.") end
            fill()
        end)
        line(xc, py + 2 * LINE, { respBox, button("SET", 1.1, respect(function()
            local n = number(respEdit:GetText():ToString())
            if not n then note("Type a number first.") end
            return n
        end)), u.unlockBtn })
    end

    ------------------------------------------------------------ LAYOUT
    if T.tab == "layout" then
        local xa, xb, xc = M, M + math.floor((UW - 2 * M) * 0.36), M + math.floor((UW - 2 * M) * 0.62)
        local y = y0
        heading("THIS LAYOUT", xa, y)
        u.layName = text("", "name", 30)
        at(u.layName, xa, y + 42, 0, 0.5)
        u.layInfo = text("", "small", 13, GREY)
        at(u.layInfo, xa, y + 76, 0, 0.5)
        line(xa, y + 130, { button("SAVE", 1.1, function()
            local ok = B.save()
            local copy = ok and B.snapshotFile("saved")
            note(ok and (copy and "Saved. A dated copy is in layouts/history." or "Saved (no dated copy could be written).") or "The layout could not be saved.")
            remake()
        end) }, INSET)
        local nameEdit, nameBox = field("NEW NAME", 260)
        line(xa, y + 130 + LINE, { nameBox, button("SAVE AS", 1.1, function()
            local name = nameEdit:GetText():ToString():gsub("%s+", "")
            if name == "" then note("Type a name first.") return end
            if B.saveAs(name) then
                note('Saved as "' .. name .. '"; work goes on in it.')
                remake()
            else
                note("A layout's name is letters, digits, - and _.")
            end
        end) })
        u.clearBtn = button("CLEAR LAYOUT", 1.1, function()
            if os.clock() < (T.clearArmed or 0) then
                T.clearArmed = nil
                B.clear()
                note("Every piece taken away. A copy is in layouts/history; Z in build mode brings them back.")
                remake()
            else
                T.clearArmed = os.clock() + 4
                relabel(u.clearBtn, "CLICK AGAIN TO CLEAR")
                tint(u.clearBtn, RED)
            end
        end)
        line(xa, y + 130 + 2 * LINE, { u.clearBtn }, INSET)

        y = y0 + 330
        heading("PICKING", xa, y)
        u.pickBtn = button("", 1.1, function()
            B.single = not B.single
            B.saveState()
            fill()
        end)
        line(xa, y + 44, { u.pickBtn }, INSET)
        heading("LOCKS", xa, y + 120)
        u.lockInfo = text("", "button", 17, WHITE)
        at(u.lockInfo, xa, y + 160, 0, 0.5)
        line(xa, y + 160 + LINE, {
            button("LOCK ALL", 1.1, function() note(B.lockAll(true) .. " pieces locked.") fill() end),
            button("UNLOCK ALL", 1.1, function() note(B.lockAll(false) .. " pieces unlocked.") fill() end),
        }, INSET)

        -- the layouts there are
        heading("LOAD", xb, y0)
        local names = {}
        for _, n in ipairs(B.layouts()) do if n:match("^[%w_%-]+$") then names[#names + 1] = n end end
        table.sort(names)
        local ROW = 30
        for i, name in ipairs(names) do
            if i > 22 then break end
            local ry = y0 + 14 + i * ROW
            row(xb - 10, ry, xc - xb - 20, ROW, "layout:" .. name, function()
                if name == B.layout.name then note('"' .. name .. '" is the layout shown.') return end
                if B.open(name) then
                    note(string.format('Layout "%s": %d pieces.', name, #B.layout.pieces))
                    remake()
                end
            end)
            at(text(clip(name, 30), "button", 15, name == B.layout.name and GREEN or WHITE), xb, ry, 0, 0.5)
        end

        -- earlier copies of this one
        heading('EARLIER COPIES OF "' .. clip(B.layout.name, 24):upper() .. '"', xc, y0)
        local copies = B.history()
        u.copyRows = {}
        for i, c in ipairs(copies) do
            if i > 22 then break end
            local ry = y0 + 14 + i * ROW
            local r
            r = row(xc - 10, ry, UW - M - xc + 10, ROW, "copy:" .. c.file, function()
                if T.copyArmed == c.file and os.clock() < (T.copyUntil or 0) then
                    T.copyArmed = nil
                    if B.restoreHistory(c.file) then
                        note(string.format("The copy of %s %s is the layout now (what it was is kept as a copy).", c.date, c.time))
                        remake()
                    else
                        note("That copy could not be read.")
                    end
                else
                    T.copyArmed, T.copyUntil = c.file, os.clock() + 4
                    for _, o in ipairs(u.copyRows) do say(o.text, o.plain, WHITE) end
                    say(r.text, "CLICK AGAIN TO LOAD   " .. r.plain, RED)
                end
            end)
            r.plain = string.format("%s   %s   %s", c.date, c.time, c.label)
            r.text = text(r.plain, "button", 15, WHITE)
            at(r.text, xc, ry, 0, 0.5)
            u.copyRows[#u.copyRows + 1] = r
        end
        if #copies == 0 then at(text("none yet", "small", 13, GREY), xc, y0 + 14 + ROW, 0, 0.5) end
    end

    ------------------------------------------------------------ OBJECTS, GROUPS
    if T.tab == "objects" or T.tab == "groups" then
        local x0 = M
        if T.tab == "objects" then
            -- the kinds, and the search
            local c = counts()
            u.filterRows = {}
            for i, f in ipairs(FILTERS) do
                local ry = y0 + (i - 1) * 30
                local r = row(M - 10, ry, 300, 28, "filter:" .. f.id, function()
                    T.filter = f.id
                    u.list = nil
                    fill()
                end)
                r.id, r.plain = f.id, f.label
                r.text = text(f.label, "button", 15, WHITE)
                at(r.text, M, ry, 0, 0.5)
                at(text(tostring(c[f.id] or 0), "small", 12, GREY), M + 200, ry, 0, 0.5)
                u.filterRows[i] = r
            end
            local e, eb = field("SEARCH", 270, T.query)
            u.search = e
            local sy = y0 + #FILTERS * 30 + 22
            at(eb, M, sy, 0, 0.5)
            x0 = M + 340
        end
        local x1 = UW - M
        local ROW = math.max(30, math.min(44, math.floor((UH - M - y0 - 70) / T.config.Rows)))
        u.rowsL = {}
        for i = 1, T.config.Rows do
            local ry = y0 + (i - 1) * ROW
            local r = { index = i }
            if i % 2 == 1 then
                local stripe = sized(box(ROW_ODD), x1 - x0 + 20, ROW - 2)
                stripe:SetVisibility(NO_HIT)
                at(stripe, x0 - 10, ry, 0, 0.5)
            end
            r.label = text("", "button", 15, WHITE)
            at(r.label, x0, ry, 0, 0.5)
            r.info = text("", "small", 12, GREY)
            at(r.info, x0 + math.floor((x1 - x0) * 0.36), ry, 0, 0.5)
            r.tag = button("TAGS: YES", 0.9, function() T.rowTag(i) end)
            at(r.tag.box, x1 - 720, ry, 0, 0.5)
            r.door = button("DOOR: SHUT", 0.9, function() T.rowDoor(i) end)
            at(r.door.box, x1 - 520, ry, 0, 0.5)
            r.lock = button("LOCK", 0.9, function() T.rowLock(i) end)
            at(r.lock.box, x1 - 300, ry, 0, 0.5)
            r.go = button("GO", 0.9, function() T.rowGo(i) end)
            at(r.go.box, x1 - 140, ry, 0, 0.5)
            u.rowsL[i] = r
        end
        local fy = y0 + T.config.Rows * ROW + 8
        u.prev = button("PREV", 1.2, function() T.turnPage(-1) end)
        u.next = button("NEXT", 1.2, function() T.turnPage(1) end)
        u.pageText = text("", "button", 17, WHITE)
        pcall(function() u.pageText:SetJustification(1) end)
        local pager = new("HorizontalBox")
        local p1 = pager:AddChildToHorizontalBox(u.prev.box)
        pcall(function() p1:SetVerticalAlignment(2) end)
        local p2 = pager:AddChildToHorizontalBox(sized(u.pageText, 130, nil))
        pcall(function() p2:SetVerticalAlignment(2) end)
        local p3 = pager:AddChildToHorizontalBox(u.next.box)
        pcall(function() p3:SetVerticalAlignment(2) end)
        at(pager, (x0 + x1) / 2, fy, 0.5, 0.5)
        u.countText = text("", "button", 17, WHITE)
        at(u.countText, x0, fy, 0, 0.5)
    end

    pcall(function() u.hud = player.HUD.Visibility end)
    W:AddToViewport(50)
    return u
end

---------------------------------------------------------------- filling it

local function fillWorld(u)
    local day, h, m = T.clock()
    say(u.clock, day and string.format("DAY %d   %02d:%02d", day, h, m) or "NO CLOCK HERE")
    say(u.police, S.policeOff and "OFF" or "ON", S.policeOff and RED or GREEN)
    relabel(u.policeBtn, S.policeOff and "TURN ON" or "TURN OFF")
    local level = T.level()
    say(u.level, level and tostring(level) or "-")
    local bank = T.bank()
    say(u.bank, bank and money(bank) or "-")
    local cash = T.pockets()
    say(u.cash, cash and money(cash) or "-")
    local list = T.areas()
    local sel = nil
    for i, r in ipairs(u.areaRows or {}) do
        local a = list[i]
        if a and a.id == r.id then
            local on = T.area == a.id
            if on then sel = a end
            say(r.name, clip(a.name, 30), on and GREEN or (a.unlocked and WHITE or GREY))
            say(r.value, string.format("%.0f", a.respect), on and GREEN or (a.unlocked and WHITE or GREY))
            say(r.state, a.unlocked and "" or "locked")
        end
    end
    if sel then
        say(u.areaText, string.format("%s   %.0f / %.0f", sel.name:upper(), sel.respect, sel.max), WHITE)
        relabel(u.unlockBtn, sel.unlocked and "LOCK AREA" or "UNLOCK AREA")
    else
        say(u.areaText, "CLICK AN AREA", GREY)
    end
end

local function fillLayout(u)
    local c = counts()
    say(u.layName, B.layout.name)
    say(u.layInfo, string.format("%d PIECES   %d GROUPS   %d DOORS   %d DEAD DROPS", #B.layout.pieces, c.groups, c.doors, c.drops))
    relabel(u.pickBtn, B.single and "A CLICK PICKS: ONE PIECE" or "A CLICK PICKS: THE WHOLE GROUP")
    say(u.lockInfo, string.format("%d OF %d LOCKED", c.locked, #B.layout.pieces))
    if T.clearArmed and os.clock() >= T.clearArmed then T.clearArmed = nil end
    if not T.clearArmed then
        relabel(u.clearBtn, "CLEAR LAYOUT")
        tint(u.clearBtn, WHITE)
    end
end

local function fillList(u)
    if not u.list then u.list = entries() end
    local per = #u.rowsL
    local key = T.tab == "groups" and "groups" or ("objects:" .. T.filter .. ":" .. T.query)
    local pages = math.max(1, math.ceil(#u.list / per))
    local page = math.max(1, math.min(pages, T.pages[key] or 1))
    T.pages[key] = page
    u.key, u.page, u.pagesN = key, page, pages
    for i, r in ipairs(u.rowsL) do
        local e = u.list[(page - 1) * per + i]
        r.entry = e
        if e then
            local p = e.piece
            local info = string.format("X %.0f   Y %.0f   Z %.0f      %.0f m", e.x, e.y, e.z, e.d / 100)
            if not e.group and p.grp then info = info .. "      group " .. p.grp end
            if e.locked then info = info .. "      LOCKED" end
            say(r.label, clip(e.label, 46), e.locked and GREY or WHITE)
            say(r.info, info)
            see(r.go, true)
            see(r.lock, true)
            relabel(r.lock, e.locked and "UNLOCK" or "LOCK")
            local door = not e.group and B.isDoor(p)
            local gate = not e.group and B.isGate(p)
            local mesh = not e.group and not door and not gate and not B.isMarker(p)
            see(r.door, door or gate or mesh)
            if door then relabel(r.door, ({ opens = "DOOR: OPENS", shut = "DOOR: SHUT", pick = "DOOR: LOCKPICK" })[B.doorState(p)]) end
            if gate then relabel(r.door, B.gateSeen(p) and "MODEL: SEEN" or "MODEL: UNSEEN") end
            if mesh then relabel(r.door, p.solid == false and "NOT SOLID" or "SOLID") end
            see(r.tag, mesh)
            if mesh then relabel(r.tag, B.tagged(p) and "TAGS: YES" or "TAGS: NO") end
        else
            say(r.label, "")
            say(r.info, "")
            see(r.go, false)
            see(r.lock, false)
            see(r.door, false)
            see(r.tag, false)
        end
    end
    say(u.pageText, string.format("%d / %d", page, pages))
    say(u.countText, T.tab == "groups" and string.format("%d GROUPS", #u.list) or string.format("%d PIECES", #u.list))
    able(u.prev, page > 1)
    able(u.next, page < pages)
    for _, r in ipairs(u.filterRows or {}) do say(r.text, r.plain, r.id == T.filter and GREEN or WHITE) end
end

fill = function()
    local u = ui
    if not u then return end
    say(u.sub, string.format('LAYOUT "%s"   %d PIECES', B.layout.name, #B.layout.pieces))
    if u.tab == "world" then fillWorld(u)
    elseif u.tab == "layout" then fillLayout(u)
    elseif u.tab == "place" then return
    else fillList(u) end
end

function T.turnPage(step)
    local u = ui
    if not u or not u.rowsL or not u.key then return false end
    local page = math.max(1, math.min(u.pagesN, u.page + step))
    if page == u.page then return false end
    T.pages[u.key] = page
    fill()
    return true
end

local function entryOf(i)
    local u = ui
    local r = u and u.rowsL and u.rowsL[i]
    return r and r.entry or nil
end

-- GO: the screen closes, the view flies to the piece, the piece is selected (a single piece
-- alone, so that a door or a trash can is moved without its house or the other drops).
function T.rowGo(i)
    local e = entryOf(i)
    if not e then return false end
    T.close()
    return B.goTo(e.piece, e.group == nil)
end

function T.rowLock(i)
    local e = entryOf(i)
    if not e then return false end
    if e.group then
        B.solo = nil
        B.lockPiece(e.piece, not e.locked)
    else
        B.lockPiece(e.piece, not e.locked, true)
    end
    ui.list = nil
    fill()
    return true
end

-- Whether the piece of a row can be sprayed with a tag.
function T.rowTag(i)
    local e = entryOf(i)
    if not e or e.group or e.piece.kind ~= "mesh" then return false end
    if e.piece.lock then note("Locked: unlock it first.") return false end
    B.setTagged(e.piece, not B.tagged(e.piece))
    fill()
    return true
end

function T.rowDoor(i)
    local e = entryOf(i)
    if not e or e.group then return false end
    if e.piece.lock then note("Locked: unlock it first.") return false end
    if B.isGate(e.piece) then
        B.setGateSeen(e.piece, not B.gateSeen(e.piece))
    elseif B.isDoor(e.piece) then
        B.setDoorState(e.piece, ({ opens = "shut", shut = "pick", pick = "opens" })[B.doorState(e.piece)])
    elseif not B.isMarker(e.piece) then
        B.setSolid(e.piece, e.piece.solid == false)
    else
        return false
    end
    fill()
    return true
end

---------------------------------------------------------------- opening and closing

local function takeMouse(u, pc)
    lib():SetInputMode_GameAndUIEx(pc, u.widget, 0, false)
    pc.bShowMouseCursor = true
end

function T.isOpen() return ui ~= nil end

function T.open(tab)
    if ui then return true end
    local player = B.ready()
    local pc = player and U.controller(player)
    if not pc then return false end
    if B.catalog and B.catalog.isOpen() then B.catalog.close() end
    if B.carry then B.cancel() end
    if tab then T.tab = tab end
    local ok, made = xpcall(build, debug.traceback, player, pc)
    if not ok then
        S.log("tools: the screen could not be made: %s", tostring(made))
        S.say("The tool screen could not be opened (see UE4SS.log).", 5)
        return false
    end
    ui = made
    hookClicks()
    takeMouse(ui, pc)
    pcall(function() pc:SetIgnoreMoveInput(true) end)
    pcall(function() pc:SetIgnoreLookInput(true) end)
    ui.ignoring = true
    ui.gen = S.gen
    pcall(function() ui.hudWidget = player.HUD end)
    pcall(function() player.HUD:SetVisibility(COLLAPSED) end)
    local okf, e = xpcall(fill, debug.traceback)
    if not okf then S.log("tools: the screen could not be filled: %s", tostring(e)) end
    return true
end

local function stillHere(u)
    local player = S.player()
    if player then
        S.noteWorld(player)
        return u.gen == S.gen, U.controller(player)
    end
    local same, pc = S.sameWorld()
    return same == true and u.gen == S.gen, pc
end

-- Takes the screen away. `taken`: the game has opened something of its own, which keeps
-- the mouse and the input as it has set them.
function T.close(taken)
    local u = ui
    if not u then return false end
    ui = nil
    local here, pc = stillHere(u)
    if here then
        pcall(function() u.widget:RemoveFromParent() end)
        if pc then
            if not taken then
                pcall(function() lib():SetInputMode_GameOnly(pc) end)
                pcall(function() pc.bShowMouseCursor = false end)
            end
            if u.ignoring then
                pcall(function() pc:SetIgnoreMoveInput(false) end)
                pcall(function() pc:SetIgnoreLookInput(false) end)
            end
        end
        pcall(function() if u.hudWidget.Visibility == COLLAPSED then u.hudWidget:SetVisibility(u.hud or 4) end end)
    end
    B.prime()
    return true
end

function T.lost() ui = nil end
function T.away() if ui then T.close(true) end end

-- The screen made again as it is (another tab, a list that came or went).
remake = function()
    local keep = ui and ui.noteUntil and os.clock() < ui.noteUntil and ui.noteText or nil
    T.close()
    local ok = T.open()
    if ok and keep then note(keep) end
    return ok
end

function T.show(tab)
    T.tab = tab
    T.clearArmed, T.copyArmed = nil, nil
    return remake()
end

function T.toggle()
    if ui then return T.close() end
    return T.open()
end

---------------------------------------------------------------- every frame

local function tick(player, pc)
    local u = ui
    if not u then return end
    if u.gen ~= S.gen then
        T.lost()
        return
    end
    local taken = U.paused()
    for _, f in ipairs(B.BUSY) do
        if not taken then pcall(function() taken = player[f] == true end) end
    end
    if taken then
        T.close(true)
        return
    end

    -- a field that is typed in has the keys: the game gets none meanwhile
    local focus = nil
    for _, f in ipairs(u.fields) do
        local has = false
        pcall(function() has = f:HasKeyboardFocus() == true end)
        if has then focus = f break end
    end
    local focused = focus ~= nil
    if focused ~= (u.typing == true) then
        u.typing = focused
        if focused then
            lib():SetInputMode_UIOnlyEx(pc, focus, 0)
            pc.bShowMouseCursor = true
        else
            takeMouse(u, pc)
        end
    elseif not focused and pc.bShowMouseCursor ~= true then
        takeMouse(u, pc)
    end
    if u.search then
        local typed = T.query
        pcall(function() typed = u.search:GetText():ToString() end)
        if typed ~= T.query then
            T.query = typed
            u.list = nil
            fill()
        end
    end
    if u.noteUntil and os.clock() >= u.noteUntil then
        u.noteUntil = nil
        say(u.note, "")
    end

    if not focused then
        if B.pressed(pc, T.config.Key) or B.pressed(pc, B.config.Cancel) then
            T.close()
            return
        end
        if u.rowsL then
            local w = S.wheel(pc)
            if w ~= 0 then T.turnPage(-w) end
        end
    end

    -- the numbers of the world, twice a second
    if u.tab ~= "objects" and u.tab ~= "groups" and os.clock() >= (u.refreshAt or 0) then
        u.refreshAt = os.clock() + T.config.Refresh
        fill()
    end

    -- buttons: held down now and not before = pressed; the lines under the mouse light up
    u.poll = (u.poll + 1) % 3
    local pressed = nil
    for n, b in ipairs(u.buttons) do
        if not b.hit or (n % 3) == u.poll then
            local ok, down = pcall(function() return b.widget.btnShow:IsPressed() end)
            if ok then
                if down and not b.down and not pressed and b.enabled ~= false then pressed = b end
                b.down = down
                if not down then b.awaitRelease = nil end
            end
            if b.hit and b.row then
                local okh, over = pcall(function() return b.widget.btnShow:IsHovered() end)
                over = okh and over == true
                if over ~= b.over then
                    b.over = over
                    pcall(function() b.row.back:SetBrushColor(over and ROW_HOVER or CLEAR) end)
                end
            end
        end
    end
    if pressed then
        pressed.awaitRelease = true
        fire(pressed)
    end
end

-- Called once a frame from build.lua, whether build mode is on or not.
function T.frame(player, pc)
    police(player)
    if ui then
        tick(player, pc)
        return
    end
    if S.playOnly then return end
    if B.pressed(pc, T.config.Key) and not (B.catalog and B.catalog.isOpen()) and not B.busy(player, pc) then T.open() end
end

---------------------------------------------------------------- for tests and the console

-- Presses a button by its label ("WORLD", "+3 H", "SET", "area:DOWNTOWN", "filter:doors", "X").
function T.click(label, nth)
    local u = ui
    if not u then return false end
    local seen = 0
    for _, b in ipairs(u.buttons) do
        if (b.shownLabel == label or b.label == label) and b.seen ~= false then
            seen = seen + 1
            if seen == (nth or 1) then
                b.firedAt = nil
                fire(b)
                return true
            end
        end
    end
    return false
end

function T.state()
    local u = ui
    local out = { open = u ~= nil, tab = T.tab, filter = T.filter, query = T.query, area = T.area, police = S.policeOff == true }
    if u then
        out.buttons = #u.buttons
        out.typing = u.typing
        if u.rowsL then
            out.page, out.pages, out.count = u.page, u.pagesN, u.list and #u.list or 0
            out.rows = {}
            for i, r in ipairs(u.rowsL) do out.rows[i] = r.entry and r.entry.label or false end
        end
    end
    return out
end

return T

end
