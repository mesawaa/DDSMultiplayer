-- The area filter above Shady Comm's contact list, for the mod's areas.
--
-- The game sorts its areas under their sector by a map of its own (area -> sector) that knows
-- only the game's areas: the mod's areas came at the end under a heading with no name, and
-- picking one of them showed no client at all. Here the list is made again after the game has
-- made it: the mod's areas stand under headings of their own (THE BENDS, KOWLOON), and when one
-- of those lines is picked, the clients of other areas are taken out of the contact list.
--
-- The game's filter is asked for nothing on those lines (their text is not in its own list of
-- lines: the area lines end in a space nobody sees), and with nothing to go by it shows every
-- client of an area it does not know, and only those; what is left here is to take out the
-- ones of the other mod areas.

local Core = require("core")
local Bends = require("coop.bends")
local Repl = require("coop.repl")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_AREAFILTER_GEN") or 0) + 1
_G.DDSMP_AREAFILTER_GEN = GEN
local function live() return rawget(_G, "DDSMP_AREAFILTER_GEN") == GEN end

local INTERFACE = "/Game/GUI/shadyCommInterface.shadyCommInterface_C"
local CONTACT = "shadyCommContactWidget_C"
local TITLE = "shadyCommContactGroupTitle_C"

local HEADINGS = { bends = "THE BENDS", kowloon = "KOWLOON" }
local ORDER = { "bends", "kowloon" }

local AreaFilter = {}

-- line text -> { [area id] = true } for the lines made here
local wanted = {}

local function text(v)
    if v == nil then return "" end
    if type(v) == "number" then return tostring(math.floor(v)) end
    local s = ""
    pcall(function() s = v:ToString() end)
    if s == "" and type(v) == "string" then s = v end
    return s
end

local function className(w)
    local n = ""
    pcall(function() n = w:GetClass():GetFName():ToString() end)
    return n
end

local function rebuild(ui)
    local combo = ui.ContactListFilter
    if not valid(combo) then return end
    local options = {}
    for i = 0, combo:GetOptionCount() - 1 do options[#options + 1] = text(combo:GetOptionAtIndex(i)) end
    local byLine = {}
    for _, z in ipairs(Bends.ZONES) do byLine["-- " .. z.name] = z end
    local keep, groups, found = {}, {}, false
    for _, o in ipairs(options) do
        local z = byLine[o]
        if z then
            local g = z.group or "bends"
            groups[g] = groups[g] or {}
            groups[g][#groups[g] + 1] = z
            found = true
        elseif o ~= "" then
            keep[#keep + 1] = o
        end
    end
    if not found then return end
    -- (in the order the areas are in the mod's list: South before North, West to East)
    for _, list in pairs(groups) do
        local at = {}
        for i, z in ipairs(Bends.ZONES) do at[z.id] = i end
        table.sort(list, function(a, b) return at[a.id] < at[b.id] end)
    end
    wanted = {}
    local lines = keep
    for _, g in ipairs(ORDER) do
        local list = groups[g]
        if list then
            local all = {}
            lines[#lines + 1] = HEADINGS[g]
            for _, z in ipairs(list) do
                local line = "-- " .. z.name .. " "
                lines[#lines + 1] = line
                wanted[line] = { [z.id] = true }
                all[z.id] = true
            end
            wanted[HEADINGS[g]] = all
        end
    end
    local first = options[1]
    combo:ClearOptions()
    for _, l in ipairs(lines) do combo:AddOption(l) end
    combo:SetSelectedOption(first)
end

Core.Hooks.add({ INTERFACE .. ":RenderAreaListDropdown", INTERFACE .. ":Render Area List Dropdown" }, function(ctx)
    if not live() then return end
    local ok, e = pcall(function()
        local ui = ctx:get()
        if valid(ui) then rebuild(ui) end
    end)
    if not ok then log("Area filter: the list: %s", tostring(e)) end
end)

-- the client rows of other areas go, then any game heading left with nothing under it
local function filter(ui)
    local want = wanted[text(ui.ContactListFilter:GetSelectedOption())]
    if not want then return end
    local sm = Core.find("salesManager_C")
    if not sm then return end
    local function list(name) return Repl.splitArray(Repl.export(sm, { name })[name] or "()") end
    local function plain(t) return (tostring(t):gsub('^"', ""):gsub('"$', "")) end
    local area = {}
    local ids, areas = list("clientsAvailable"), list("clientsAssignedArea")
    for i = 1, #ids do area[plain(ids[i])] = plain(areas[i] or "") end
    local list = ui.contactList
    local gone = 0
    for i = list:GetChildrenCount() - 1, 0, -1 do
        local w = list:GetChildAt(i)
        if valid(w) and className(w) == CONTACT then
            local a = area[text(w.userid)]
            if a and a ~= "" and not want[a] then w:RemoveFromParent() gone = gone + 1 end
        end
    end
    local after = nil
    for i = list:GetChildrenCount() - 1, 0, -1 do
        local w = list:GetChildAt(i)
        local isTitle = valid(w) and className(w) == TITLE
        if isTitle and (after == nil or after == TITLE) then w:RemoveFromParent()
        else after = valid(w) and className(w) or after end
    end
    return gone
end

Core.Hooks.add({ INTERFACE .. ":renderContacts", INTERFACE .. ":Render Contacts" }, function(ctx)
    if not live() then return end
    local ok, e = pcall(function()
        local ui = ctx:get()
        if valid(ui) then filter(ui) end
    end)
    if not ok then log("Area filter: the contacts: %s", tostring(e)) end
end)

return AreaFilter
