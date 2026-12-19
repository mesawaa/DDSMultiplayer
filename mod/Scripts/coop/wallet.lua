-- The PTC wallet of Shady Comm: the price's course, and Send PTC.
--
--   * Under the wallet's amount the price of a PTC with the day's change and a small line of
--     the last 14 days (in the place of the game's own price line, which it keeps hidden).
--   * The Buy window shows the price, the day's change and the last 30 days.
--   * Send PTC in the place of the game's Sell PTC button: it opens the game's Sell window as
--     a Send window with a list of addresses. The first is the player's own withdrawal address:
--     PTC sent there are sold, as the game's Sell window sold them. Under it the address of
--     every order the market waits to be paid for (coop/demos.lua, Demos.dues / Demos.pay):
--     choosing one fills in its sum.
--
-- The lines are pictures: drawn here point by point, written as PNG files into the mod's
-- folder and read by the game as textures (a smooth line cannot be put together from the
-- screen's own boxes). They are drawn again when the price's course changes.
--
-- Everything is put into the Shady Comm screen that is open and looked for anew when the
-- game makes another one.

local Core = require("core")
local World = require("coop.world")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_WALLET_GEN") or 0) + 1
_G.DDSMP_WALLET_GEN = GEN
local function live() return rawget(_G, "DDSMP_WALLET_GEN") == GEN end

local Wallet = {
    SPARK = { w = 70, h = 12, days = 14, half = 0.8 },
    CHART = { w = 445, h = 124, days = 30, half = 1.05, pad = 16 },
    ROW_Y = 34,          -- the price line below the top of the wallet's box
    LIST_H = 44,         -- the Send window's list of addresses
    SCALE = 2,           -- the pictures are drawn at this many times their size on screen
    BUY_MAX = 10000,     -- the most PTC the Buy window takes at once
}

local COLLAPSED, VISIBLE, HIDDEN, NO_HIT, SELF_NO_HIT = 1, 0, 2, 3, 4
local OPEN_SELL = "BndEvt__btnSellPtcOpen_K2Node_ComponentBoundEvent_34_OnButtonClickedEvent__DelegateSignature"

local function hex(h, alpha)
    local function ch(i)
        local v = tonumber(h:sub(i, i + 1), 16) / 255
        return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    return { R = ch(2), G = ch(4), B = ch(6), A = alpha or 1 }
end
local C = {
    blue = hex("#6a9be6"), green = hex("#6fd13b"), red = hex("#e0492f"), white = hex("#ffffff"), soft = hex("#8d9096"),
    text = hex("#c8cacf"), field = hex("#26282c"), rule = hex("#41444b"), paper = hex("#e6e6e6"), ink = hex("#111111"),
}

---------------------------------------------------------------- pictures

-- A PNG file of w x h points in one colour (white), `alpha` holding each point's cover
-- (0 to 1, row after row). Not packed: the game reads it as it is.
local crcTable = nil
local function crc32(parts)
    if not crcTable then
        crcTable = {}
        for i = 0, 255 do
            local c = i
            for _ = 1, 8 do c = (c & 1) == 1 and (0xEDB88320 ~ (c >> 1)) or (c >> 1) end
            crcTable[i] = c
        end
    end
    local c = 0xFFFFFFFF
    for _, s in ipairs(parts) do
        for i = 1, #s, 4096 do
            local bytes = { s:byte(i, math.min(#s, i + 4095)) }
            for j = 1, #bytes do c = crcTable[(c ~ bytes[j]) & 0xFF] ~ (c >> 8) end
        end
    end
    return c ~ 0xFFFFFFFF
end

local function chunk(kind, data)
    return string.pack(">I4", #data) .. kind .. data .. string.pack(">I4", crc32({ kind, data }))
end

local function writePng(path, w, h, alpha)
    local rows = {}
    for y = 0, h - 1 do
        local row = { "\0" }
        for x = 1, w do
            local a = alpha[y * w + x] or 0
            row[#row + 1] = a <= 0 and "\255\255\255\0" or string.char(255, 255, 255, math.floor(math.min(1, a) * 255 + 0.5))
        end
        rows[#rows + 1] = table.concat(row)
    end
    local raw = table.concat(rows)
    -- (the sum the packing asks for, and the data in blocks that are stored as they are)
    local a, b = 1, 0
    for i = 1, #raw, 4096 do
        local bytes = { raw:byte(i, math.min(#raw, i + 4095)) }
        for j = 1, #bytes do
            a = a + bytes[j]
            b = b + a
        end
        a, b = a % 65521, b % 65521
    end
    local z = { "\120\1" }
    for i = 1, #raw, 65535 do
        local part = raw:sub(i, i + 65534)
        z[#z + 1] = string.pack("<I1I2I2", i + 65535 > #raw and 1 or 0, #part, (~#part) & 0xFFFF) .. part
    end
    z[#z + 1] = string.pack(">I4", (b << 16) | a)
    local f = io.open(path, "wb")
    if not f then return false end
    f:write("\137PNG\r\n\26\n", chunk("IHDR", string.pack(">I4I4I1I1I1I1I1", w, h, 8, 6, 0, 0, 0)), chunk("IDAT", table.concat(z)), chunk("IEND", ""))
    f:close()
    return true
end

-- A smooth line through `values` (one a day, left to right) on w x h points, `half` its half
-- width, `pad` the room kept above the highest and below the lowest. It never bends above a
-- high or below a low. Returns the cover of every point, and where a value lies (y).
local function curve(values, w, h, half, pad)
    local lo, hi = math.huge, -math.huge
    for _, v in ipairs(values) do lo, hi = math.min(lo, v), math.max(hi, v) end
    local span = math.max(1, hi - lo)
    local function yOf(v) return pad + (h - 2 * pad) * (1 - (v - lo) / span) end
    local n = #values
    local alpha = {}
    if n < 2 then return alpha, yOf, lo, hi end
    local dx = (w - 2 * half - 1) / (n - 1)
    local ys, slope, m = {}, {}, {}
    for i = 1, n do ys[i] = yOf(values[i]) end
    for i = 1, n - 1 do slope[i] = (ys[i + 1] - ys[i]) / dx end
    m[1], m[n] = slope[1], slope[n - 1]
    for i = 2, n - 1 do m[i] = slope[i - 1] * slope[i] <= 0 and 0 or (slope[i - 1] + slope[i]) / 2 end
    for i = 1, n - 1 do
        if slope[i] == 0 then
            m[i], m[i + 1] = 0, 0
        else
            local a, b = m[i] / slope[i], m[i + 1] / slope[i]
            local k = a * a + b * b
            if k > 9 then
                local t = 3 / math.sqrt(k)
                m[i], m[i + 1] = t * a * slope[i], t * b * slope[i]
            end
        end
    end
    local function dot(cx, cy)
        for py = math.max(0, math.floor(cy - half - 1)), math.min(h - 1, math.ceil(cy + half + 1)) do
            for px = math.max(0, math.floor(cx - half - 1)), math.min(w - 1, math.ceil(cx + half + 1)) do
                local ddx, ddy = px + 0.5 - cx, py + 0.5 - cy
                local cover = half + 0.5 - math.sqrt(ddx * ddx + ddy * ddy)
                if cover > 0 then
                    local at = py * w + px + 1
                    if cover > (alpha[at] or 0) then alpha[at] = math.min(1, cover) end
                end
            end
        end
    end
    local x0 = half + 0.5
    for i = 1, n - 1 do
        local steps = math.max(2, math.ceil(math.max(dx, math.abs(ys[i + 1] - ys[i])) * 2))
        for s = 0, steps do
            local t = s / steps
            local t2, t3 = t * t, t * t * t
            local y = (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * dx * m[i] + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * dx * m[i + 1]
            dot(x0 + (i - 1 + t) * dx, y)
        end
    end
    return alpha, yOf, lo, hi
end

-- A filled triangle on s x s points, its tip up or down.
local function triangle(s, up)
    local alpha = {}
    for y = 0, s - 1 do
        local row = up and y or (s - 1 - y)
        local halfWidth = (row + 0.5) / s * (s / 2)
        for x = 0, s - 1 do
            local cover = halfWidth + 0.5 - math.abs(x + 0.5 - s / 2)
            if cover > 0 then alpha[y * s + x + 1] = math.min(1, cover) end
        end
    end
    return alpha
end

local function filePath(name)
    return string.format("%s/ptc_%s%s.png", Core.MOD_DIR, name, Core.instance and ("_" .. Core.instance) or "")
end

local function texture(path)
    local ok, made = pcall(function()
        local KRL = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
        return KRL:ImportFileAsTexture2D(World.player() or KRL, path)
    end)
    if ok and valid(made) then return made end
    return nil
end

---------------------------------------------------------------- the price and its course

local function computer() return Core.find("mainComputer_C") end

local function price()
    local p = 18
    pcall(function() p = tonumber(computer().cryptoCurrencyPrice) or 18 end)
    return p
end

-- The prices of the last `days` days, today's last, and the day's change in %.
local function course(days)
    local Ptc = package.loaded["coop.ptc"]
    local hist = {}
    if Ptc then pcall(function() hist = Ptc.course() or {} end) end
    local now = price()
    local out = {}
    for i = math.max(1, #hist - days + 1), #hist do out[#out + 1] = tonumber(hist[i].p) or now end
    local change = 0
    local last = hist[#hist]
    if last and tonumber(last.p) == now then change = tonumber(last.r) or 0
    else out[#out + 1] = now end
    while #out > days do table.remove(out, 1) end
    return out, change
end

local function courseSig()
    local values, change = course(Wallet.CHART.days)
    return table.concat(values, ",") .. "|" .. tostring(change)
end

---------------------------------------------------------------- the screen

-- What is in the screen that is open: { address, ui, w = { name -> widget }, ... }.
local att = nil

local function interface()
    local c = computer()
    local ui = nil
    pcall(function() ui = c and c.interface end)
    if not valid(ui) then return nil end
    local shown = false
    pcall(function() shown = ui:IsInViewport() end)
    return shown and ui or nil
end

local function new(ui, kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), ui.WidgetTree) end

local function textLike(ui, proto, str, size, color)
    local t = new(ui, "TextBlock")
    pcall(function()
        local f = proto.Font
        if size then f.Size = size end
        t:SetFont(f)
    end)
    if color then t:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 })
    else pcall(function() t:SetColorAndOpacity(proto.ColorAndOpacity) end) end
    t:SetText(FText(str or ""))
    t:SetVisibility(NO_HIT)
    return t
end

local function image(ui, w, h, tint)
    local img = new(ui, "Image")
    pcall(function() img.Brush.ImageSize = { X = w, Y = h } end)
    if tint then img:SetColorAndOpacity(tint) end
    img:SetVisibility(NO_HIT)
    return img
end

local function show(img, tex, w, h)
    if not valid(img) or not tex then return end
    pcall(function()
        img:SetBrushFromTexture(tex, false)
        img.Brush.ImageSize = { X = w, Y = h }
    end)
end

local function box(ui, color, child)
    local b = new(ui, "Border")
    b:SetBrushColor(color)
    pcall(function() b:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 }) end)
    if child then b:AddChild(child) end
    b:SetVisibility(SELF_NO_HIT)
    return b
end

local function sized(ui, child, w, h)
    local s = new(ui, "SizeBox")
    if w then s:SetWidthOverride(w) end
    if h then s:SetHeightOverride(h) end
    if child then s:AddChild(child) end
    return s
end

-- Every named widget of the screen (the contact list and the messages are left out).
local function widgets(ui)
    local out = {}
    local function walk(w, depth)
        local name = w:GetFName():ToString()
        out[name] = out[name] or w
        if not out["#list"] and w:GetClass():GetFName():ToString() == "ComboBoxString" then out["#list"] = w end
        if depth > 16 or name == "contactList" or name == "messageList" then return end
        if w:GetClass():GetFName():ToString():sub(-2) == "_C" then return end
        local n = 0
        pcall(function() n = w:GetChildrenCount() end)
        for i = 0, (n or 0) - 1 do
            local ch = nil
            pcall(function() ch = w:GetChildAt(i) end)
            if ch and valid(ch) then walk(ch, depth + 1) end
        end
    end
    walk(ui.WidgetTree.RootWidget, 0)
    return out
end

-- The price with the day's change: text, arrow, text. Returns the row and its parts.
local function changeRow(ui, proto, size, changeSize, gap)
    local row = new(ui, "HorizontalBox")
    local parts = { row = row }
    if not changeSize then
        changeSize = 8
        pcall(function() changeSize = tonumber(proto.Font.Size) or 8 end)
    end
    parts.price = textLike(ui, proto, "", size)
    parts.arrow = image(ui, changeSize * 0.8, changeSize * 0.8)
    parts.change = textLike(ui, proto, "", changeSize)
    row:AddChildToHorizontalBox(parts.price):SetVerticalAlignment(2)
    local as = row:AddChildToHorizontalBox(parts.arrow)
    as:SetVerticalAlignment(2)
    as:SetPadding({ Left = gap, Top = 1, Right = 3, Bottom = 0 })
    row:AddChildToHorizontalBox(parts.change):SetVerticalAlignment(2)
    row:SetVisibility(SELF_NO_HIT)
    return parts
end

-- The chart of a window: price and change, then the last 30 days with the high and the low.
local function chartBlock(ui, proto)
    local K = Wallet.CHART
    local b = { head = changeRow(ui, proto, 16, 13, 12) }
    b.head.price:SetColorAndOpacity({ SpecifiedColor = C.white, ColorUseRule = 0 })
    b.curve = image(ui, K.w, K.h, C.blue)
    b.high = textLike(ui, proto, "", 8, C.soft)
    b.low = textLike(ui, proto, "", 8, C.soft)
    b.mark = box(ui, C.white, sized(ui, nil, 6, 6))
    local rules = new(ui, "VerticalBox")
    rules:AddChildToVerticalBox(sized(ui, nil, nil, K.pad - 0.5))
    rules:AddChildToVerticalBox(box(ui, C.rule, sized(ui, nil, nil, 1)))
    rules:AddChildToVerticalBox(sized(ui, nil, nil, K.h - 2 * K.pad - 1))
    rules:AddChildToVerticalBox(box(ui, C.rule, sized(ui, nil, nil, 1)))
    rules:SetVisibility(SELF_NO_HIT)
    local over = new(ui, "Overlay")
    for _, widget in ipairs({ box(ui, C.field), rules, b.curve }) do
        local slot = over:AddChildToOverlay(widget)
        slot:SetHorizontalAlignment(0)
        slot:SetVerticalAlignment(0)
    end
    local function corner(widget, left, top)
        local slot = over:AddChildToOverlay(widget)
        slot:SetHorizontalAlignment(1)
        slot:SetVerticalAlignment(1)
        slot:SetPadding({ Left = left, Top = top, Right = 0, Bottom = 0 })
        return slot
    end
    corner(b.high, 6, 1)
    corner(b.low, 6, K.h - K.pad + 2)
    b.markSlot = corner(b.mark, K.w - 8, 0)
    local column = new(ui, "VerticalBox")
    local hs = column:AddChildToVerticalBox(b.head.row)
    hs:SetHorizontalAlignment(1)
    hs:SetPadding({ Left = 0, Top = 14, Right = 0, Bottom = 8 })
    local cs = column:AddChildToVerticalBox(sized(ui, over, K.w, K.h))
    cs:SetHorizontalAlignment(2)
    cs:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 14 })
    column:SetVisibility(SELF_NO_HIT)
    b.root = column
    return b
end

-- `block` under what a size box of a window holds (its text stays above it).
local function under(ui, holder, items)
    local column = new(ui, "VerticalBox")
    local first = nil
    pcall(function() first = holder:GetChildAt(0) end)
    if first and valid(first) then
        first:RemoveFromParent()
        column:AddChildToVerticalBox(first)
    end
    for _, w in ipairs(items) do column:AddChildToVerticalBox(w):SetHorizontalAlignment(2) end
    pcall(function() holder:ClearHeightOverride() end)
    holder:AddChild(column)
    column:SetVisibility(SELF_NO_HIT)
    return column
end

-- A button that looks like `like` (one of the screen's own), with its own words.
local function buttonLike(ui, like, likeText, label)
    local b = new(ui, "Button")
    pcall(function() b.WidgetStyle = like.WidgetStyle end)
    pcall(function() b:SetBackgroundColor(like.BackgroundColor) end)
    pcall(function() b:SetColorAndOpacity(like.ColorAndOpacity) end)
    local t = textLike(ui, likeText, label)
    b:AddChild(t)
    pcall(function()
        local from, to = likeText.Slot, t.Slot
        to:SetPadding(from.Padding)
        to:SetHorizontalAlignment(from.HorizontalAlignment)
        to:SetVerticalAlignment(from.VerticalAlignment)
    end)
    return b, t
end

-- (a part that cannot be made is left out and said in the log)
local function try(what, fn)
    local ok, e = pcall(fn)
    if not ok then log("Wallet: %s: %s", what, tostring(e)) end
end

local function attach(ui)
    local w = widgets(ui)
    local a = { address = ui:GetAddress(), ui = ui, w = w }
    log("Wallet: into the screen %s", tostring(a.address))
    if not valid(w.walletPanel) or not valid(w.txtWalletCryptoPrice) then return a end

    -- the price line, in the place of the game's own (kept hidden: it holds the room)
    try("the price line", function()
        local line = changeRow(ui, w.txtWalletCryptoPrice, nil, nil, 7)
        a.spark = image(ui, Wallet.SPARK.w, Wallet.SPARK.h, C.blue)
        local row = new(ui, "HorizontalBox")
        local ss = row:AddChildToHorizontalBox(a.spark)
        ss:SetVerticalAlignment(2)
        ss:SetPadding({ Left = 0, Top = 0, Right = 9, Bottom = 0 })
        row:AddChildToHorizontalBox(line.row):SetVerticalAlignment(2)
        row:SetVisibility(SELF_NO_HIT)
        local panel = w.walletPanel:GetParent()
        local slot = panel:AddChildToCanvas(row)
        local from = w.walletPanel.Slot
        slot:SetAnchors(from.LayoutData.Anchors)
        slot:SetAlignment({ X = 1, Y = 0 })
        slot:SetAutoSize(true)
        local p = from:GetPosition()
        slot:SetPosition({ X = p.X, Y = p.Y + Wallet.ROW_Y })
        slot:SetZOrder(6)
        a.line, a.lineRow = line, row
    end)

    -- Send PTC, between Buy PTC and the bank; the game's Sell PTC goes (its window is the
    -- Send window now)
    try("Send PTC", function()
        local rowBox = w.btnBuyPtc01:GetParent()
        local bank = w.btnBankAccount
        local send = buttonLike(ui, w.btnBuyPtc01, w.TextBlock_34, "Send PTC")
        local bankSlot = bank.Slot
        local keep = { pad = bankSlot.Padding, h = bankSlot.HorizontalAlignment, v = bankSlot.VerticalAlignment }
        local buySlot = w.btnBuyPtc01.Slot
        local buy = { pad = buySlot.Padding, h = buySlot.HorizontalAlignment, v = buySlot.VerticalAlignment }
        bank:RemoveFromParent()
        local ss = rowBox:AddChildToHorizontalBox(send)
        ss:SetPadding(buy.pad)
        ss:SetHorizontalAlignment(buy.h)
        ss:SetVerticalAlignment(buy.v)
        local bs = rowBox:AddChildToHorizontalBox(bank)
        bs:SetPadding(keep.pad)
        bs:SetHorizontalAlignment(keep.h)
        bs:SetVerticalAlignment(keep.v)
        local first = w.btnSellPtcOpen.Slot.Padding
        local p = buySlot.Padding
        buySlot:SetPadding({ Left = first.Left, Top = p.Top, Right = p.Right, Bottom = p.Bottom })
        w.btnSellPtcOpen:SetVisibility(COLLAPSED)
        a.send = send
    end)

    -- the windows' charts
    try("the Buy window's chart", function()
        a.buyChart = chartBlock(ui, w.TextBlock_44)
        under(ui, w.SizeBox_4, { a.buyChart.root })
    end)
    try("the Send window's addresses", function()
        local list = new(ui, "ComboBoxString")
        local like = w["#list"]
        for _, key in ipairs({ "WidgetStyle", "ItemStyle", "ForegroundColor", "Font", "ContentPadding", "MaxListHeight" }) do
            pcall(function() list[key] = like[key] end)
        end
        a.list = list
        a.addressBox = sized(ui, list, Wallet.CHART.w, Wallet.LIST_H)
        under(ui, w.SizeBox_7, { a.addressBox })
        pcall(function() a.addressBox.Slot:SetPadding({ Left = 0, Top = 18, Right = 0, Bottom = 16 }) end)
    end)

    -- the Buy window's own button, in the place of the game's (which charges 18 a PTC)
    try("the Buy window's button", function()
        local own = w.btnAddToOrder
        local rowBox = own:GetParent()
        local ownText = own:GetChildAt(0)
        local label = ownText:GetText():ToString()
        local made = buttonLike(ui, own, ownText, label)
        local os_ = own.Slot
        local keep = { pad = os_.Padding, h = os_.HorizontalAlignment, v = os_.VerticalAlignment }
        -- (the row is put together again with the new button where the game's stood)
        local rest = {}
        local n = rowBox:GetChildrenCount()
        local at = 0
        for i = 0, n - 1 do
            local ch = rowBox:GetChildAt(i)
            if ch:GetAddress() == own:GetAddress() then at = i end
            if i > at or ch:GetAddress() == own:GetAddress() then
                local sl = ch.Slot
                rest[#rest + 1] = { w = ch, pad = sl.Padding, h = sl.HorizontalAlignment, v = sl.VerticalAlignment, size = sl.Size }
            end
        end
        for _, r in ipairs(rest) do r.w:RemoveFromParent() end
        local ms = rowBox:AddChildToHorizontalBox(made)
        ms:SetPadding(keep.pad)
        ms:SetHorizontalAlignment(keep.h)
        ms:SetVerticalAlignment(keep.v)
        for _, r in ipairs(rest) do
            local sl = rowBox:AddChildToHorizontalBox(r.w)
            sl:SetPadding(r.pad)
            sl:SetHorizontalAlignment(r.h)
            sl:SetVerticalAlignment(r.v)
            pcall(function() sl:SetSize(r.size) end)
        end
        own:SetVisibility(COLLAPSED)
        a.buy = made
    end)

    -- the amount as the market names it, over the game's box (which writes 17.56 as
    -- 17.559999) while the box holds an order's sum
    try("the amount's text", function()
        local spin = w.SpinBox_0
        local holder = spin:GetParent()
        local c = spin.ForegroundColor.SpecifiedColor
        a.spinInk = { SpecifiedColor = { R = c.R, G = c.G, B = c.B, A = c.A }, ColorUseRule = 0 }
        local over = new(ui, "Overlay")
        spin:RemoveFromParent()
        local ss = over:AddChildToOverlay(spin)
        ss:SetHorizontalAlignment(0)
        ss:SetVerticalAlignment(0)
        a.amount = textLike(ui, spin, "", nil, C.ink)
        local ts = over:AddChildToOverlay(a.amount)
        ts:SetHorizontalAlignment(2)
        ts:SetVerticalAlignment(2)
        a.amount:SetVisibility(COLLAPSED)
        holder:AddChild(over)
    end)

    -- the button that pays the market, in the place of the game's (which sells) while the
    -- market's address is the one chosen
    try("the Send window's button", function()
        local rowBox = w.Button_0:GetParent()
        local cancel = w.Button_1
        local pay, payText = buttonLike(ui, w.Button_0, w.TextBlock_52, "SEND PTC")
        local cs = cancel.Slot
        local keep = { pad = cs.Padding, h = cs.HorizontalAlignment, v = cs.VerticalAlignment }
        local ss = w.Button_0.Slot
        local sell = { pad = ss.Padding, h = ss.HorizontalAlignment, v = ss.VerticalAlignment }
        cancel:RemoveFromParent()
        local ps = rowBox:AddChildToHorizontalBox(pay)
        ps:SetPadding(sell.pad)
        ps:SetHorizontalAlignment(sell.h)
        ps:SetVerticalAlignment(sell.v)
        local ns = rowBox:AddChildToHorizontalBox(cancel)
        ns:SetPadding(keep.pad)
        ns:SetHorizontalAlignment(keep.h)
        ns:SetVerticalAlignment(keep.v)
        pay:SetVisibility(COLLAPSED)
        a.pay, a.payText = pay, payText
        w.TextBlock_48:SetText(FText("Send PTC"))
        w.TextBlock_52:SetText(FText("SEND PTC"))
    end)
    return a
end

---------------------------------------------------------------- keeping it up to date

local drawn = { sig = nil, files = 0 }

-- The pictures of the lines, drawn again when the course is another one.
local function pictures()
    local sig = courseSig()
    if drawn.sig == sig then return false end
    drawn.sig = sig
    drawn.files = drawn.files + 1
    local S = Wallet.SCALE
    local K, P = Wallet.CHART, Wallet.SPARK
    local values = course(K.days)
    local alpha, yOf, lo, hi = curve(values, K.w * S, K.h * S, K.half * S, K.pad * S)
    writePng(filePath("chart"), K.w * S, K.h * S, alpha)
    drawn.lo, drawn.hi, drawn.n = lo, hi, #values
    drawn.markY = #values > 0 and yOf(values[#values]) / S or K.h / 2
    local few = course(P.days)
    writePng(filePath("spark"), P.w * S, P.h * S, (curve(few, P.w * S, P.h * S, P.half * S, 1.5 * S)))
    if not drawn.arrows then
        drawn.arrows = true
        writePng(filePath("up"), 20, 20, triangle(20, true))
        writePng(filePath("down"), 20, 20, triangle(20, false))
    end
    return true
end

local function fillRow(parts, priceText, change, tex)
    pcall(function()
        parts.price:SetText(FText(priceText))
        local flat = math.abs(change) < 0.05
        parts.arrow:SetVisibility(flat and COLLAPSED or NO_HIT)
        parts.change:SetVisibility(flat and COLLAPSED or NO_HIT)
        if flat then return end
        local color = change > 0 and C.green or C.red
        local size = parts.arrow.Brush.ImageSize
        show(parts.arrow, change > 0 and tex.up or tex.down, size.X, size.Y)
        parts.arrow:SetColorAndOpacity(color)
        parts.change:SetText(FText(string.format("%.1f %%", math.abs(change))))
        parts.change:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 })
    end)
end

local function refresh(a, force)
    local changed = pictures()
    local now = price()
    local _, change = course(Wallet.CHART.days)
    local sig = drawn.sig .. "|" .. tostring(now)
    if a.sig == sig and not changed and not force then return end
    a.sig = sig
    -- (read anew for this screen: a texture nothing shows is thrown away by the engine)
    local tex = { chart = texture(filePath("chart")), spark = texture(filePath("spark")), up = texture(filePath("up")), down = texture(filePath("down")) }
    local K, P = Wallet.CHART, Wallet.SPARK
    if a.line then
        fillRow(a.line, string.format("$ %d", now), change, tex)
        pcall(function()
            a.spark:SetVisibility(drawn.n >= 2 and NO_HIT or COLLAPSED)
            show(a.spark, tex.spark, P.w, P.h)
        end)
    end
    for _, b in ipairs({ a.buyChart }) do
        fillRow(b.head, string.format("$ %d / PTC", now), change, tex)
        pcall(function()
            show(b.curve, tex.chart, K.w, K.h)
            b.curve:SetVisibility(drawn.n >= 2 and NO_HIT or COLLAPSED)
            b.high:SetText(FText(string.format("$ %d", drawn.hi)))
            b.low:SetText(FText(string.format("$ %d", drawn.lo)))
            b.low:SetVisibility(drawn.hi > drawn.lo and NO_HIT or COLLAPSED)
            b.mark:SetVisibility(drawn.n >= 2 and NO_HIT or COLLAPSED)
            b.markSlot:SetPadding({ Left = K.w - 8, Top = drawn.markY - 3, Right = 0, Bottom = 0 })
        end)
    end
end

---------------------------------------------------------------- Send PTC

-- While the Send window is open: { own = the list's first line, dues = { line -> the
-- order's payment }, chosen = the line that is shown }.
local sending = nil

local function demos() return package.loaded["coop.demos"] end

local function sellWindowOpen(a)
    local open = false
    pcall(function() open = a.w.sellPtcPanel:GetVisibility() ~= COLLAPSED and a.w.sellPtcPanel:GetVisibility() ~= HIDDEN end)
    return open
end

-- The player's own address: always the same for the same player.
local function ownAddress()
    local Net = package.loaded["net"]
    local key = tostring(Net and Net.S and Net.S.me or "me")
    local h = 5381
    for i = 1, #key do h = (h * 33 + key:byte(i)) % 4294967296 end
    local set = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
    local out = { "PT" }
    for _ = 1, 32 do
        h = (h * 1103515245 + 12345) % 2147483648
        local i = (h >> 8) % #set + 1
        out[#out + 1] = set:sub(i, i)
    end
    return table.concat(out)
end

-- (an address as the list shows it: with whose it is)
local function listed(addr, whose)
    return string.format("%s  (%s)", addr, whose)
end

local function chosen(a)
    local line = ""
    pcall(function() line = a.list:GetSelectedOption():ToString() end)
    return line
end

-- The window for the address that is chosen: the game's own button sells to the withdrawal
-- address; the market's address has the button that pays, the sum filled in, and any amount
-- (the game sells no less than its box's lowest amount).
local function suit(a)
    local w = a.w
    local due = sending and sending.dues[sending.chosen] or nil
    local pays = due ~= nil
    pcall(function() w.Button_0:SetVisibility(pays and COLLAPSED or VISIBLE) end)
    pcall(function() a.pay:SetVisibility(pays and VISIBLE or COLLAPSED) end)
    pcall(function()
        local spin = w.SpinBox_0
        if pays then
            if not a.spinMin then a.spinMin = { spin:GetMinValue(), spin:GetMinSliderValue() } end
            local sum = due.total
            -- (the box's bar starts at the sum: none is drawn while the amount is the sum)
            spin:SetMinValue(0)
            spin:SetMinSliderValue(sum)
            local function fill()
                spin:SetValue(sum)
                w.txtPtcSellCash:SetText(FText(string.format("$ %.1f", sum * price())))
            end
            fill()
            -- (once more when the window has opened: it opens with an amount of its own)
            Core.after(0.15, function() if live() and sending and att == a and sending.dues[sending.chosen] == due then pcall(fill) end end)
        elseif a.spinMin then
            local least, slider = a.spinMin[1], a.spinMin[2]
            a.spinMin = nil
            spin:SetMinValue(least)
            spin:SetMinSliderValue(slider)
            spin:SetValue(least)
        end
    end)
end

-- The amount's own text is shown while the box holds the sum of the order chosen and is
-- not being typed into.
local function amountText(a)
    if not a.amount then return end
    local due = sending and sending.dues[sending.chosen] or nil
    local own = false
    if due then
        pcall(function()
            local spin = a.w.SpinBox_0
            own = math.abs((tonumber(spin:GetValue()) or 0) - due.total) < 0.005 and not spin:HasAnyUserFocus()
        end)
    end
    local text = own and string.format("%.2f", due.total) or nil
    if text == a.amountShown then return end
    a.amountShown = text
    pcall(function()
        a.amount:SetText(FText(text or ""))
        a.amount:SetVisibility(text and NO_HIT or COLLAPSED)
        a.w.SpinBox_0:SetForegroundColor(text and { SpecifiedColor = { R = 0, G = 0, B = 0, A = 0 }, ColorUseRule = 0 } or a.spinInk)
    end)
end

local function openSend(a)
    if sellWindowOpen(a) or not a.list then return end
    local D = demos()
    local dues = {}
    if D and D.dues then pcall(function() dues = D.dues() or {} end) end
    local ok = pcall(function() a.ui[OPEN_SELL](a.ui) end)
    if not ok then return end
    sending = { own = listed(ownAddress(), "withdrawal address"), dues = {}, lines = {} }
    sending.chosen = sending.own
    pcall(function()
        a.list:ClearOptions()
        a.list:AddOption(sending.own)
        for _, due in ipairs(dues) do
            local line = listed(due.addr, "demos")
            sending.dues[line], sending.lines[#sending.lines + 1] = due, line
            a.list:AddOption(line)
        end
        a.list:SetSelectedOption(sending.own)
    end)
    suit(a)
end

local function closeSend(a)
    sending = nil
    pcall(function() a.w.sellPtcPanel:SetVisibility(COLLAPSED) end)
    suit(a)
end

local function pay(a)
    local D = demos()
    if not D or not D.pay then return end
    local amount = 0
    pcall(function() amount = tonumber(a.w.SpinBox_0:GetValue()) or 0 end)
    local due = sending and sending.dues[sending.chosen] or nil
    if not due then return end
    local ok, why = D.pay(amount, due.addr)
    log("Wallet: %.2f PTC sent: %s", amount, ok and "taken" or tostring(why))
    -- (more than the wallet holds: the window stays as it is)
    if ok or why ~= "wallet" then closeSend(a) end
    pcall(function() a.ui:updateWallet() end)
end

-- The Buy window. The game's own charges 18 a PTC whatever the price is (in what it takes,
-- in the sum it shows and in when its button can be pressed), so the window has a button of
-- its own here, and the sum and the highest amount are worked out from the day's price. The
-- amount goes as far as the chosen source pays for, up to Wallet.BUY_MAX (the game's box
-- stops at its own, smaller number).
local function dollars(v)
    local whole, tenth = math.floor(v * 10 + 0.5) // 10, math.floor(v * 10 + 0.5) % 10
    local digits = tostring(whole):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return string.format("$ %s.%d", digits, tenth)
end

-- (the text under the amount, which the game keeps writing its own sum into)
local function buySum(a)
    if a.buySumText ~= nil then return a.buySumText or nil end
    local found = false
    local function walk(w, depth)
        if found or depth > 8 then return end
        local kind = w:GetClass():GetFName():ToString()
        if kind == "TextBlock" then
            local text = ""
            pcall(function() text = w:GetText():ToString() end)
            if text:match("^%$ [%d,]+%.?%d*$") then found = w end
            return
        end
        local n = 0
        pcall(function() n = w:GetChildrenCount() end)
        for i = 0, (n or 0) - 1 do
            local ch = nil
            pcall(function() ch = w:GetChildAt(i) end)
            if ch and valid(ch) then walk(ch, depth + 1) end
        end
    end
    pcall(walk, a.w.buyPTCPanel, 0)
    a.buySumText = found
    if not found then log("Wallet: the Buy window's sum was not found") end
    return found or nil
end

local function buyState(a)
    local st = { amount = 0, cash = 0, least = 0, source = 1, price = price() }
    pcall(function()
        local c = computer()
        st.source = a.ui.ChosenPtcSourceIndex
        st.cash = tonumber(st.source == 0 and c.MoneyToLaunder or c.playerBankMoney) or 0
        st.least = tonumber(a.w.SpinBoxPTC:GetMinValue()) or 0
        st.amount = tonumber(a.w.SpinBoxPTC:GetValue()) or 0
    end)
    st.cost = st.amount * st.price
    return st
end

local function buyRoom(a)
    local w = a.w
    local spin = w.SpinBoxPTC
    if not spin or not a.buy then return end
    local open = false
    pcall(function() open = w.buyPTCPanel:IsVisible() end)
    if not open then a.buyTop, a.buyShown = nil, nil return end
    local st = buyState(a)
    local top = math.max(st.least, math.min(Wallet.BUY_MAX, math.floor(st.cash / math.max(1, st.price))))
    if top ~= a.buyTop then
        a.buyTop = top
        pcall(function()
            spin:SetMaxValue(top)
            spin:SetMaxSliderValue(top)
            if st.amount > top then spin:SetValue(top) end
        end)
        st = buyState(a)
    end
    local can = st.amount > 0 and st.cost <= st.cash
    local sig = string.format("%.2f|%s", st.cost, tostring(can))
    if sig == a.buyShown then return end
    a.buyShown = sig
    pcall(function() a.buy:SetIsEnabled(can) end)
    local sum = buySum(a)
    if sum then pcall(function() sum:SetText(FText(dollars(st.cost))) end) end
end

local function buy(a)
    local st = buyState(a)
    if st.amount <= 0 or st.cost > st.cash then return end
    local c = computer()
    c.playerCryptoCount = c.playerCryptoCount + st.amount
    Core.touched("mainComputer_C")
    if st.source == 0 then
        c.MoneyToLaunder = c.MoneyToLaunder - st.cost
    else
        c:newBankOperation(false, st.cost, FText("Cryptocurrency purchase"), FText("ONLINE SHOP"), false, true)
    end
    log("Wallet: %.2f PTC bought at $%s for $%.2f from the %s", st.amount, tostring(st.price), st.cost, st.source == 0 and "cash pool" or "bank")
    if Wallet.onBought then pcall(Wallet.onBought, st.amount) end
    pcall(function() a.w.buyPTCPanel:SetVisibility(COLLAPSED) end)
    pcall(function() a.w.SpinBoxPTC:SetValue(st.least) end)
    pcall(function() a.ui:updateWallet() end)
    pcall(function() a.ui.orderDropOverlay:recalcTotalOrder() end)
end

local function pressed(button, key, a)
    local down = false
    pcall(function() down = button:IsPressed() end)
    local was = a[key]
    a[key] = down
    return down and not was
end

Core.onTick(function()
    if not live() or not att then return end
    local a = att
    local ui = interface()
    if not ui or ui:GetAddress() ~= a.address then
        att, sending = nil, nil
        return
    end
    amountText(a)
    buyRoom(a)
    if a.buy and pressed(a.buy, "buyDown", a) then
        local ok, e = pcall(buy, a)
        if not ok then log("Wallet: the purchase: %s", tostring(e)) end
    end
    if a.send and pressed(a.send, "sendDown", a) then
        local ok, e = pcall(openSend, a)
        if not ok then log("Wallet: Send PTC: %s", tostring(e)) end
    end
    if a.pay and sending and sending.dues[sending.chosen] and pressed(a.pay, "payDown", a) then
        local ok, e = pcall(pay, a)
        if not ok then log("Wallet: the payment: %s", tostring(e)) end
    end
    if sending then
        if not sellWindowOpen(a) then
            -- (closed with its own CANCEL, or its amount was sold)
            sending = nil
            suit(a)
        else
            local line = chosen(a)
            if line ~= "" and line ~= sending.chosen then
                sending.chosen = line
                suit(a)
            end
        end
    end
end)

Core.every(0.5, function()
    if not live() then return end
    if not World.player() or World.joining or World.gone then
        att, sending = nil, nil
        return
    end
    local ui = interface()
    if not ui then
        att, sending = nil, nil
        return
    end
    if not att or att.address ~= ui:GetAddress() then
        local ok, made = xpcall(attach, debug.traceback, ui)
        if not ok then
            log("Wallet: %s", tostring(made))
            att = { address = ui:GetAddress(), ui = ui, w = {} }
            return
        end
        att = made
    end
    local a = att
    -- (the game shows and hides its own price line; hidden it keeps the room for ours)
    pcall(function()
        local own = a.w.txtWalletCryptoPrice
        if a.line and own:GetVisibility() ~= HIDDEN then own:SetVisibility(HIDDEN) end
        local sell = a.w.btnSellPtcOpen
        if a.send and sell:GetVisibility() ~= COLLAPSED then sell:SetVisibility(COLLAPSED) end
    end)
    -- (no wallet shown, early in a new game: no price line either)
    pcall(function()
        if a.lineRow then a.lineRow:SetVisibility(a.w.walletPanel:IsVisible() and SELF_NO_HIT or COLLAPSED) end
    end)
    local ok, e = pcall(refresh, a)
    if not ok then log("Wallet: the course: %s", tostring(e)) end
end)

function Wallet.shutdown() att, sending = nil, nil end
function Wallet.attached() return att end
Wallet.curve, Wallet.writePng, Wallet.course = curve, writePng, course
-- (for the test scripts in tools/rig)
function Wallet.openSend() if att then openSend(att) end end
function Wallet.pay() if att and sending then pay(att) end end
function Wallet.buy() if att and att.buy then buy(att) end end
function Wallet.choose(whose)
    if not att or not sending then return false end
    -- ("demos": the first order's address; a number: that order's)
    local line = sending.own
    if whose == "demos" then line = sending.lines[1] elseif tonumber(whose) then line = sending.lines[tonumber(whose)] end
    if not line then return false end
    att.list:SetSelectedOption(line)
    return true
end
function Wallet.sending() return sending end
function Wallet.closeSend() if att then closeSend(att) end end
function Wallet.redraw() drawn.sig = nil if att then att.sig = nil end end

return Wallet
