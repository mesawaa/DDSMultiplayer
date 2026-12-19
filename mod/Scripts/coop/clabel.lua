-- DDS Multiplayer (co-op): a colour for a container.
--
-- The screen of a wardrobe, a cabinet, a fridge or any other piece of furniture that holds
-- things has a small square in front of its name (bins, dead drops and the other containers
-- of the streets have none). A click on it opens a row of colours; the colour chosen
-- becomes the square's and the name's. The colour belongs to the
-- container and to the world: the host keeps it (Guests.worldData) and every player sees it.
-- Jars and metal boxes have the game's own label; coop/jarcolours.lua adds colours to that.
--
-- A click on the name itself turns it into a field to type in: what is typed (Enter, or a
-- click elsewhere) is the container's name from then on, on its screen and where the game
-- names it when the player looks at it. Nothing typed: the game's own name again. Kept and
-- shared like the colour. Only furniture takes a name (what a hideout is furnished with):
-- bins, dead drops and the other containers of the streets keep theirs.

local Core = require("core")
local World = require("coop.world")
local Net = require("net")
local Repl = require("coop.repl")
local Guests = require("coop.guests")
local Colours = require("coop.colours")

local log, valid = Core.log, Core.valid

local CLabel = { stats = { set = 0, refused = 0 } }

local GEN = (rawget(_G, "DDSMP_CLABEL_GEN") or 0) + 1
_G.DDSMP_CLABEL_GEN = GEN
local function live() return rawget(_G, "DDSMP_CLABEL_GEN") == GEN end

CLabel.MAX = 600                -- containers with a colour, at most
CLabel.ROWS = { { "E53935", "F28C28", "F2C21B", "5FC23A", "1FB8A6" }, { "2F7BFF", "8A4DFF", "E04FB0", "F2F2F2", "8A8A8A" } }
CLabel.HUES = 20                -- narrow steps of the colour strip
CLabel.SQUARE, CLabel.GAP = 22, 10
CLabel.NAME_MAX = 28            -- letters of a container's own name

---------------------------------------------------------------- the colours kept

local guestList = {}
local function labels()
    if World.role == "guest" then return guestList end
    return Guests.worldData("clabels")
end

function CLabel.of(key) return key and labels()[key] or nil end

local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

local function store(key, hex)
    local t = labels()
    if hex and not t[key] and count(t) >= CLabel.MAX then return false end
    t[key] = hex
    CLabel.stats.set = CLabel.stats.set + 1
    return true
end

local function sendAll(target)
    if World.role ~= "host" then return end
    Net.send("clba", { l = labels() }, target)
end

-- hex: six hex digits, or nil for no colour
function CLabel.set(key, hex)
    if type(key) ~= "string" or key == "" then return end
    hex = hex and Colours.clean(hex) or nil
    if World.role == "guest" then
        guestList[key] = hex
        Net.send("clbs", { k = key, c = hex or "" })
    else
        if store(key, hex) and World.role == "host" then Net.send("clb", { k = key, c = hex or "" }) end
    end
end

Net.on("clbs", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local key = data.k
    local hex = type(data.c) == "string" and data.c ~= "" and Colours.clean(data.c) or nil
    if type(key) ~= "string" or key == "" or #key > 120 or (type(data.c) == "string" and data.c ~= "" and not hex) or not store(key, hex) then
        CLabel.stats.refused = CLabel.stats.refused + 1
        sendAll(sender)
        return
    end
    Net.send("clb", { k = key, c = hex or "" })
end)
Net.on("clb", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.k) ~= "string" then return end
    guestList[data.k] = type(data.c) == "string" and Colours.clean(data.c) or nil
end)
Net.on("clba", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.l) ~= "table" then return end
    local t = {}
    for k, c in pairs(data.l) do
        if type(k) == "string" and type(c) == "string" and Colours.clean(c) then t[k] = Colours.clean(c) end
    end
    guestList = t
end)
World.listen("peer", function(id) if live() then sendAll(id) end end)

---------------------------------------------------------------- the names kept

local guestNames = {}
local function names()
    if World.role == "guest" then return guestNames end
    return Guests.worldData("cnames")
end

-- What was typed, as it is kept: one line, no spaces round it, not too long. Nil: nothing.
local function cleanName(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("%c", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if #text > CLabel.NAME_MAX then
        text = text:sub(1, CLabel.NAME_MAX)
        -- (never half a letter of several bytes)
        while #text > 0 and text:byte(#text) >= 0x80 and text:byte(#text) < 0xC0 do text = text:sub(1, -2) end
        if #text > 0 and text:byte(#text) >= 0xC0 then text = text:sub(1, -2) end
        text = text:gsub(" $", "")
    end
    return text ~= "" and text or nil
end
CLabel.cleanName = cleanName

function CLabel.nameOf(key) return key and names()[key] or nil end

local wasNamed = {}             -- key -> the name it had and lost (the actor may still wear it)
local namesAt = 0               -- when a name last changed

local function storeName(key, name)
    local t = names()
    if name and not t[key] and count(t) >= CLabel.MAX then return false end
    if t[key] and not name then wasNamed[key] = t[key] end
    t[key] = name
    namesAt = os.clock()
    CLabel.stats.set = CLabel.stats.set + 1
    return true
end

local function sendNames(target)
    if World.role ~= "host" then return end
    Net.send("clna", { l = names() }, target)
end

-- name: what the container is called from now on, nil or "" for the game's own name
function CLabel.setName(key, name)
    if type(key) ~= "string" or key == "" then return end
    name = cleanName(name)
    if World.role == "guest" then
        if guestNames[key] and not name then wasNamed[key] = guestNames[key] end
        guestNames[key] = name
        namesAt = os.clock()
        Net.send("clns", { k = key, n = name or "" })
    else
        if storeName(key, name) and World.role == "host" then Net.send("cln", { k = key, n = name or "" }) end
    end
end

Net.on("clns", function(sender, data)
    if not live() or World.role ~= "host" or not World.isPeer(sender) then return end
    local key = data.k
    if type(key) ~= "string" or key == "" or #key > 120 or type(data.n) ~= "string" or #data.n > 200 or not storeName(key, cleanName(data.n)) then
        CLabel.stats.refused = CLabel.stats.refused + 1
        sendNames(sender)
        return
    end
    Net.send("cln", { k = key, n = names()[key] or "" })
end)
Net.on("cln", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.k) ~= "string" then return end
    local name = cleanName(data.n)
    if guestNames[data.k] and not name then wasNamed[data.k] = guestNames[data.k] end
    guestNames[data.k] = name
    namesAt = os.clock()
end)
Net.on("clna", function(sender, data)
    if not live() or World.role ~= "guest" or type(data.l) ~= "table" then return end
    local t = {}
    for k, n in pairs(data.l) do
        if type(k) == "string" and cleanName(n) then t[k] = cleanName(n) end
    end
    for k, n in pairs(guestNames) do if not t[k] then wasNamed[k] = n end end
    guestNames = t
    namesAt = os.clock()
end)
World.listen("peer", function(id) if live() then sendNames(id) end end)

-- The name on the container itself (the game reads it for the screen's title and for the
-- words under the crosshair). The game's own name is remembered while another is worn.
local own = {}                  -- key -> the game's name of the container

local function ownName(actor, key)
    if own[key] then return own[key] end
    local text = nil
    pcall(function() text = actor:GetClass():GetDefaultObject().objName:ToString() end)
    return text
end
CLabel.ownName = ownName

-- Returns the name the container has after this.
local function wear(actor, key)
    local now = nil
    pcall(function() now = actor.objName:ToString() end)
    if not now then return nil end
    local want = CLabel.nameOf(key)
    if want then
        if now ~= want then
            if not own[key] and now ~= "" then own[key] = now end
            pcall(function() actor.objName = FText(want) end)
        end
        return want
    end
    if wasNamed[key] and now == wasNamed[key] then
        local back = ownName(actor, key)
        if back and back ~= "" then
            pcall(function() actor.objName = FText(back) end)
            now = back
        end
    end
    wasNamed[key] = nil
    return now
end
CLabel.wear = wear

-- Furniture: a piece of a hideout's equipment (the game gives each its equipment id).
local function furniture(actor)
    local id = nil
    pcall(function() id = actor.equipmentID:ToString() end)
    return id ~= nil and id ~= "" and id ~= "None"
end
CLabel.furniture = furniture

-- The containers away from the open screen: every name is put on its container when names
-- change, and now and then for the ones that came into the world since.
local BOX = "/Game/Interactive/containerBase.containerBase_C"
local sweptAt, sweepEvery = -100, 5
Core.every(1, function()
    if not live() or not World.player() then return end
    local now = os.clock()
    if now - sweptAt < sweepEvery and namesAt <= sweptAt then return end
    sweptAt = now
    local t = names()
    if next(t) == nil and next(wasNamed) == nil then return end
    for _, actor in ipairs(Core.actors(BOX) or {}) do
        pcall(function()
            local key = Repl.key(actor)
            if t[key] or wasNamed[key] then wear(actor, key) end
        end)
    end
end)

---------------------------------------------------------------- the square and the colours on the screen

local ui = nil          -- { screen, mark, markSlot, at, wide, popup, buttons = { { widget, hex | false | "open" } }, nameColour,
                        --   nameHit, nameHitBox, edit }
local typing = nil      -- { key, at }: the name is being typed

local function hsv(h)
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local q, t = 1 - f, f
    local r, g, b
    i = i % 6
    if i == 0 then r, g, b = 1, t, 0 elseif i == 1 then r, g, b = q, 1, 0 elseif i == 2 then r, g, b = 0, 1, t
    elseif i == 3 then r, g, b = 0, q, 1 elseif i == 4 then r, g, b = t, 0, 1 else r, g, b = 1, 0, q end
    return string.format("%02X%02X%02X", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

local NONE = { R = 0.12, G = 0.12, B = 0.12, A = 1 }

local function build(w)
    local tree, panel, name = w.WidgetTree, w.containerPanel, w.txtContainerName
    local function new(kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end
    local u = { screen = w:GetAddress(), buttons = {} }
    local function swatch(hex, width, height)
        local size = new("SizeBox")
        size:SetWidthOverride(width)
        size:SetHeightOverride(height)
        local b = new("Button")
        b:SetBackgroundColor(hex and Colours.fromHex(hex) or NONE)
        size:AddChild(b)
        u.buttons[#u.buttons + 1] = { widget = b, hex = hex or false }
        return size, b
    end
    -- The name stands with its right bottom corner at a point of the panel's right edge:
    -- the square stands the same way, to the left of the name (CLabel.place, by the name's width).
    local nameSlot = name.Slot
    local at = nameSlot:GetPosition()
    local S = CLabel.SQUARE
    local markBox, mark = swatch(nil, S, S)
    u.buttons[#u.buttons].hex = "open"
    u.mark, u.markBox = mark, markBox
    local slot = panel:AddChildToCanvas(markBox)
    slot:SetAnchors(nameSlot:GetAnchors())
    slot:SetAlignment({ X = 1, Y = 1 })
    slot:SetAutoSize(true)
    slot:SetPosition({ X = at.X - 200, Y = at.Y - 4 })
    slot:SetZOrder(5)
    u.markSlot, u.at = slot, { x = at.X, y = at.Y }
    -- the colours: two rows of squares, a strip of hues and "no colour"
    local back = new("Border")
    back:SetBrushColor({ R = 0.02, G = 0.02, B = 0.02, A = 0.97 })
    back:SetPadding({ Left = 14, Top = 12, Right = 14, Bottom = 12 })
    local column = new("VerticalBox")
    back:AddChild(column)
    local function gap(slotOf, right, bottom) slotOf:SetPadding({ Left = 0, Top = 0, Right = right, Bottom = bottom }) end
    for _, row in ipairs(CLabel.ROWS) do
        local h = new("HorizontalBox")
        for i, hex in ipairs(row) do gap(h:AddChildToHorizontalBox((swatch(hex, 44, 30))), i < #row and 14 or 0, 0) end
        gap(column:AddChildToVerticalBox(h), 0, 12)
    end
    local strip = new("HorizontalBox")
    for i = 0, CLabel.HUES - 1 do strip:AddChildToHorizontalBox((swatch(hsv(i / CLabel.HUES), 11, 22))) end
    local off = swatch(nil, 44, 22)
    local offSlot = strip:AddChildToHorizontalBox(off)
    offSlot:SetPadding({ Left = 14, Top = 0, Right = 0, Bottom = 0 })
    column:AddChildToVerticalBox(strip)
    local popSlot = panel:AddChildToCanvas(back)
    popSlot:SetAnchors(nameSlot:GetAnchors())
    popSlot:SetAlignment({ X = 1, Y = 0 })
    popSlot:SetAutoSize(true)
    popSlot:SetPosition({ X = at.X, Y = at.Y + 10 })
    popSlot:SetZOrder(60)
    back:SetVisibility(1)
    u.popup = back
    -- (the numbers, not the name's own record: that one changes with the name)
    local own = name.ColorAndOpacity
    local c = own.SpecifiedColor
    u.nameColour = { SpecifiedColor = { R = c.R, G = c.G, B = c.B, A = c.A }, ColorUseRule = own.ColorUseRule }
    -- the name can be pressed: an unseen button over it, as wide as the name
    local hitBox = new("SizeBox")
    hitBox:SetWidthOverride(120)
    hitBox:SetHeightOverride(30)
    local hit = new("Button")
    hit:SetBackgroundColor({ R = 0, G = 0, B = 0, A = 0 })
    hitBox:AddChild(hit)
    local hitSlot = panel:AddChildToCanvas(hitBox)
    hitSlot:SetAnchors(nameSlot:GetAnchors())
    hitSlot:SetAlignment({ X = 1, Y = 1 })
    hitSlot:SetAutoSize(true)
    hitSlot:SetPosition({ X = at.X, Y = at.Y })
    hitSlot:SetZOrder(6)
    u.nameHit, u.nameHitBox = hit, hitBox
    -- and the field it turns into, in the name's own letters
    local edit = new("EditableText")
    pcall(function()
        local style = edit.WidgetStyle
        style.Font = name.Font
        style.ColorAndOpacity = name.ColorAndOpacity
    end)
    pcall(function() edit.MinimumDesiredWidth = 60 end)
    local editSlot = panel:AddChildToCanvas(edit)
    editSlot:SetAnchors(nameSlot:GetAnchors())
    editSlot:SetAlignment({ X = 1, Y = 1 })
    editSlot:SetAutoSize(true)
    editSlot:SetPosition({ X = at.X, Y = at.Y })
    editSlot:SetZOrder(7)
    edit:SetVisibility(1)
    u.edit = edit
    return u
end

local function containerOf(w)
    local c = nil
    pcall(function() c = w.containerListWidget.container end)
    if not valid(c) or not Core.alive(c) then return nil end
    return c
end

local shownKey, shownHex, popupOpen = nil, nil, false

local function paint(w, hex)
    local c = hex and Colours.fromHex(hex) or nil
    pcall(function() ui.mark:SetBackgroundColor(c or NONE) end)
    pcall(function()
        if c then w.txtContainerName:SetColorAndOpacity({ SpecifiedColor = c, ColorUseRule = 0 }) else w.txtContainerName:SetColorAndOpacity(ui.nameColour) end
    end)
end

local function showPopup(on)
    popupOpen = on
    if ui and valid(ui.popup) then pcall(function() ui.popup:SetVisibility(on and 0 or 1) end) end
end

local library = nil
local function widgetLibrary()
    if not valid(library) then library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end
    return library
end

-- The title of the screen: the game writes its names in capitals.
local function title(w, text)
    pcall(function() w.txtContainerName:SetText(FText(tostring(text or ""):upper())) end)
end

local function stopTyping(w)
    if not typing then return end
    typing = nil
    Core.typing = nil
    pcall(function() if ui and valid(ui.edit) then ui.edit:SetVisibility(1) end end)
    pcall(function() if valid(w) then w.txtContainerName:SetVisibility(4) end end)
    pcall(function()
        local pc = World.player():GetController()
        if valid(pc) and valid(w) and w:IsInViewport() then
            widgetLibrary():SetInputMode_GameAndUIEx(pc, w, 0, false)
            pc.bShowMouseCursor = true
        end
    end)
end

local function startTyping(w, key)
    if typing or Core.typing or not ui or not valid(ui.edit) then return end
    local pc = World.player():GetController()
    if not valid(pc) then return end
    local ok = pcall(function()
        ui.edit:SetText(FText(CLabel.nameOf(key) or ""))
        ui.edit:SetVisibility(0)
        w.txtContainerName:SetVisibility(2)
        widgetLibrary():SetInputMode_UIOnlyEx(pc, ui.edit, 0)
        ui.edit:SetKeyboardFocus()
    end)
    typing = { key = key, at = os.clock() }
    Core.typing = true
    if not ok then stopTyping(w) end
end

local function tend()
    local player = World.player()
    if not player then return end
    local w = player.InventoryWidget
    if not valid(w) then
        if typing then stopTyping(nil) end
        return
    end
    local open = false
    pcall(function() open = w:IsInViewport() and w.containerPanel:IsVisible() end)
    local box = open and containerOf(w) or nil
    local key = nil
    if box then pcall(function() key = Repl.key(box) end) end
    if not key or (typing and typing.key ~= key) then
        if typing then stopTyping(w) end
    end
    if not key then
        if popupOpen then showPopup(false) end
        shownKey = nil
        return
    end
    if not ui or ui.screen ~= w:GetAddress() then
        local ok, made = pcall(build, w)
        if not ok then
            if not CLabel.failed then CLabel.failed = true log("Container colours: the square could not be made: %s", tostring(made)) end
            return
        end
        ui, shownKey, popupOpen = made, nil, false
    end
    -- the container's name: worn by the container, written on the screen
    local called = wear(box, key)
    if called ~= ui.called or key ~= ui.calledKey then
        if key ~= ui.calledKey then
            ui.nameable = furniture(box)
            pcall(function() ui.nameHitBox:SetVisibility(ui.nameable and 0 or 1) end)
            pcall(function() ui.markBox:SetVisibility(ui.nameable and 0 or 1) end)
            if not ui.nameable and popupOpen then showPopup(false) end
        end
        ui.called, ui.calledKey = called, key
        if called then title(w, called) end
    end
    if typing then
        local focused = false
        pcall(function() focused = ui.edit:HasKeyboardFocus() == true end)
        if not focused and os.clock() - typing.at > 0.3 then
            local text = ""
            pcall(function() text = ui.edit:GetText():ToString() end)
            stopTyping(w)
            if cleanName(text) ~= CLabel.nameOf(key) then CLabel.setName(key, text) end
        end
        return
    end
    -- (the name's width is known a moment after it is written)
    local wide = 0
    pcall(function() wide = math.floor(w.txtContainerName:GetDesiredSize().X + 0.5) end)
    if wide > 0 and wide ~= ui.wide then
        ui.wide = wide
        pcall(function() ui.markSlot:SetPosition({ X = ui.at.x - wide - CLabel.GAP, Y = ui.at.y - 4 }) end)
        pcall(function() ui.nameHitBox:SetWidthOverride(wide) end)
    end
    do
        local hovered, pressed = false, false
        pcall(function() hovered, pressed = ui.nameHit:IsHovered(), ui.nameHit:IsPressed() end)
        local clicked = ui.namePressed and not pressed and hovered
        ui.namePressed = pressed
        if clicked and ui.nameable then
            if popupOpen then showPopup(false) end
            startTyping(w, key)
            return
        end
    end
    -- (the square and its colour are furniture's alone: a bin has neither)
    local hex = ui.nameable and CLabel.of(key) or nil
    if key ~= shownKey or hex ~= shownHex then
        if key ~= shownKey and popupOpen then showPopup(false) end
        shownKey, shownHex = key, hex
        paint(w, hex)
    end
    for _, b in ipairs(ui.buttons) do
        if not ui.nameable then
            b.pressed = false
        elseif b.hex == "open" or popupOpen then
            local hovered, pressed = false, false
            pcall(function() hovered, pressed = b.widget:IsHovered(), b.widget:IsPressed() end)
            local clicked = b.pressed and not pressed and hovered
            b.pressed = pressed
            if clicked then
                if b.hex == "open" then
                    showPopup(not popupOpen)
                else
                    CLabel.set(key, b.hex or nil)
                    showPopup(false)
                end
                return
            end
        else
            b.pressed = false
        end
    end
end

local lookAt = 0
Core.every(0.05, function()
    if not live() then return end
    -- (no container's screen is open: five looks a second)
    if not shownKey and not typing then
        if os.clock() < lookAt then return end
        lookAt = os.clock() + 0.2
    end
    local ok, e = pcall(tend)
    if not ok and not CLabel.tendFailed then
        CLabel.tendFailed = true
        log("Container colours: %s", tostring(e))
    end
end)

-- (for test scripts)
function CLabel.ui() return ui end
function CLabel.popup(on) showPopup(on) end
function CLabel.shown() return shownKey, shownHex end
function CLabel.startTyping(w, key) if ui and ui.nameable then startTyping(w, key) end end
function CLabel.typing() return typing end

return CLabel
