-- DDS Multiplayer (co-op): more colours for the labels of jars and metal boxes.
--
-- The game's label editor (right click on a jar or a metal box of a workstation) offers a short
-- row of colours, built from a list the editor's class has. The list is made longer here, once
-- the class is in memory: the game's own colours stay where they are (a label remembers its
-- colour's place in the list), twelve more follow. The colour of a label is saved and shared
-- by the game's own variables, so nothing else is needed; every player has the same list.

local Core = require("core")

local JarColours = {}

local GEN = (rawget(_G, "DDSMP_JARCOL_GEN") or 0) + 1
_G.DDSMP_JARCOL_GEN = GEN
local function live() return rawget(_G, "DDSMP_JARCOL_GEN") == GEN end

local CDO = "/Game/Drugs/DrugLab/AdditiveContainers/labelEditWidget.Default__labelEditWidget_C"
local CLASS = "/Game/Drugs/DrugLab/AdditiveContainers/labelEditWidget.labelEditWidget_C"

-- sRGB, as on screen; the list wants them linear
JarColours.MORE = { "FF8A80", "FFB347", "FFF275", "B5E61D", "1E8E3E", "7FDBDA", "38B6FF", "1B2A8A", "8A4DFF", "6B4423", "8A8A8A", "1A1A1A" }

local function linear(v)
    v = v / 255
    return v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
end

local function importText(o, name, text)
    local done = false
    local c = o:GetClass()
    for _ = 1, 12 do
        if done or not Core.valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                if not done and p:GetFName():ToString() == name then
                    done = pcall(function() p:ImportText(text, p:ContainerPtrToValuePtr(o), 0, o) end)
                end
            end)
        end)
        local ok, super = pcall(function() return c:GetSuperStruct() end)
        c = ok and super or nil
    end
    return done
end

local own = nil                 -- how many colours the game's own list has

-- The list of one object (the class's default, or an editor that is open) made longer.
local function lengthen(o)
    local list = o.colorsAvailable
    local n = #list
    own = math.min(own or n, n)
    if n >= own + #JarColours.MORE then return false end
    local parts = {}
    for i = 1, own do
        local c = list[i]
        parts[#parts + 1] = string.format("(R=%.6f,G=%.6f,B=%.6f,A=%.6f)", c.R, c.G, c.B, c.A)
    end
    for _, hex in ipairs(JarColours.MORE) do
        parts[#parts + 1] = string.format("(R=%.6f,G=%.6f,B=%.6f,A=1.000000)", linear(tonumber(hex:sub(1, 2), 16)),
            linear(tonumber(hex:sub(3, 4), 16)), linear(tonumber(hex:sub(5, 6), 16)))
    end
    return importText(o, "colorsAvailable", "(" .. table.concat(parts, ",") .. ")")
end

JarColours.SCALE = 0.7          -- the row of colours is drawn this much smaller: four lines where the game has two

-- (looked up until the list is long, then only again in another world: a look-up costs milliseconds)
local doneFor = nil
Core.every(3, function()
    if not live() then return end
    local player = Core.player()
    local owner = player and player:GetAddress() or 0
    if owner == 0 or doneFor == owner then return end
    local o = StaticFindObject(CDO)
    if not Core.valid(o) then return end
    local ok, e = pcall(function()
        if lengthen(o) then Core.log("JarColours: the label editor has %d colours (%d of the game's)", #o.colorsAvailable, own) end
        if #o.colorsAvailable >= (own or 0) + #JarColours.MORE then doneFor = owner end
    end)
    if not ok and not JarColours.failed then
        JarColours.failed = true
        Core.log("JarColours: %s", tostring(e))
    end
end)

-- An editor that opens has a short list of its own: its list is made longer and its row of
-- colours built again (asked from the engine's list of widgets on screen a few times a second).
Core.every(0.2, function()
    if not live() then return end
    for _, w in ipairs(Core.widgets(CLASS) or {}) do
        local ok, e = pcall(function()
            if not Core.valid(w) or not w:IsInViewport() or not Core.valid(w.parentContainer) then return end
            if not lengthen(w) then return end
            local name = w.editTextLabelName:GetText()
            local noCancel = w.btnCancel:GetIsEnabled() ~= true
            w.colorList:ClearChildren()
            w:Setup(w.parentContainer, name, noCancel)
            -- (smaller, from its top left corner, so that the longer row stays above the buttons)
            w.colorList:SetRenderTransformPivot({ X = 0, Y = 0 })
            w.colorList:SetRenderScale({ X = JarColours.SCALE, Y = JarColours.SCALE })
        end)
        if not ok and not JarColours.failedEditor then
            JarColours.failedEditor = true
            Core.log("JarColours: editor: %s", tostring(e))
        end
    end
end)

return JarColours
