-- EXPERIMENTAL: new features that are not fully tested yet, each off until the player
-- switches it on (most TWEAKS are on from the start: Core.SWITCH_ON) (the EXPERIMENTAL page of MOD OPTIONS, or the Experimental table of
-- config.lua).
--
-- TWEAKS: the page of MOD OPTIONS next to it, for changes to how the game plays that a
-- player may want or not. Its switches are features of the same list (`page = "tweaks"`),
-- kept in the same table of config.lua and asked for the same way.
--
-- A feature goes in FEATURES below and asks `Core.experimental("Key")` wherever it would
-- do something. Once it is tested it leaves the list and the question goes with it (a key
-- left behind in somebody's config.lua does nothing).
--
--   key    the name in config.lua's Experimental table
--   name   the row's words on the page
--   desc   grey words under them (optional)
--   page   "tweaks": the row is on the TWEAKS page (without it: EXPERIMENTAL)
--   group  the title its rows stand under on the page (the features of one group follow
--          each other in the list)
--   needs  a module of an optional addon: the row is shown only with the addon installed
--   under  the key of another feature this one is a setting of: its row is shown only
--          while that feature is on
--   live   true: the switch counts at once (`Core.experimental` answers with the new
--          value; `apply(on)` is called when the feature has one). Without it the switch
--          counts after a restart, which is the safe choice for anything that sets itself
--          up when the game starts or a world loads.
--
-- A switch is this player's own: nothing here tells the other players. A feature that
-- needs every player to have it has to check that itself.

local Core = require("core")
local Screen = require("coop.screen")
local Hud = require("coop.hud")

local log = Core.log

local Experimental = {}

Experimental.FEATURES = {
    -- coop/orders.lua: the task list at the left as the open deliveries, sorted
    { key = "DeliveryList", page = "tweaks", group = "MISC", name = "Delivery list", desc = "The O key sorts the task list at the left: deliveries by drug or by area, the other tasks in a group of their own or with their area. Long press: hide/show the deliveries other players have marked (with Mark clients on).",
        live = true, apply = function()
            local Orders = package.loaded["coop.orders"]
            if type(Orders) == "table" and Orders.apply then Orders.apply() end
        end },
    -- coop/tweaks.lua: counts in the game that runs the sales (the host's)
    { key = "NoOfferHints", page = "tweaks", group = "MISC", name = "Hide offer messages", desc = 'No "people are asking around for ..., consider expanding your offer" messages for drugs you do not sell.', live = true },
    -- coop/tweaks.lua: in every player's own game
    { key = "NoRespectHints", page = "tweaks", group = "MISC", name = "Hide low respect messages", desc = "No message that your respect is low while the average over your unlocked areas is under 350.", live = true },
    -- coop/marks.lua, coop/colours.lua: every player sees the marks who has this on; the
    -- host needs this version
    { key = "ClientMarks", page = "tweaks", group = "SHADY", name = "Mark clients", desc = "Click the picture of a client or dealer on Shady Comm to mark the order as yours, in your colour (COLOUR, under your name there).",
        live = true, apply = function()
            local Marks = package.loaded["coop.marks"]
            if type(Marks) == "table" and Marks.apply then Marks.apply() end
        end },
    -- (a setting of Mark clients: shown under it while that is on)
    { key = "AutoMark", page = "tweaks", group = "SHADY", under = "ClientMarks", name = "Automatically mark accepted deliveries", desc = "An order you confirm on Shady Comm is marked as yours at once.", live = true },
    -- coop/tweaks.lua: whose messages ring the phone. A setting of config.lua's own
    -- (PhoneNotifications), one of `choices`: the button shows the one that counts and goes
    -- to the next.
    { key = "PhoneNotifications", page = "tweaks", group = "SHADY", name = "Phone notifications", default = 3,
        choices = { { 3, "ALL" }, { 2, "NO CLIENTS" }, { 1, "STORY ONLY" } } },
    -- coop/dance.lua: without it the club's dance floor stays black and white
    { key = "DanceFloor", page = "tweaks", group = "CARD ROOM", name = "Dance floor lights", desc = "The club's dance floor lights up in colours while somebody stands on it.", live = true },
    -- coop/look.lua, coop/avatar.lua: the WATCHES tab of the clothes shops and the wardrobe,
    -- and watches on the figures. Without it nothing of them shows in this player's game.
    { key = "Watches", group = "PLAYERS", name = "Wearable watches", desc = "A WATCHES tab at the clothes shops. Only players with this on see watches.",
        live = true, apply = function()
            local Avatar, Look = package.loaded["coop.avatar"], package.loaded["coop.look"]
            -- the other players' figures are made again, and ours is told again
            if type(Avatar) == "table" and Avatar.setLook then
                local looks = {}
                for id, l in pairs(Avatar.looks or {}) do looks[id] = l end
                for id, l in pairs(looks) do Avatar.setLook(id, l) end
            end
            if type(Look) == "table" and Look.announce then Look.announce() end
        end },
    -- coop/boxes.lua: furniture and workstation equipment of a hideout in the backpack, as
    -- cardboard boxes (the APARTMENT MANAGER's MOVE ITEMS, unpacked in furniture mode)
    { key = "BoxedFurniture", group = "HIDEOUTS", name = "Furniture in the backpack", live = true },
    -- coop/locate.lua: icons on the screen at the real place of things in the walled city
    { key = "KowloonLocator", page = "tweaks", group = "KOWLOON", name = "Kowloon markers",
        desc = "Kowloon stalls, rented rooms, dead drops, clients and dealers on the screen, with the floors up or down and the distance. The L key goes through: clients, dealers, dead drops and players, all, all and the nearest poker, dice, blackjack and slot rooms. Long press: off.", live = true },
    -- coop/areasound.lua: each player's own
    { key = "AreaSounds", page = "tweaks", group = "KOWLOON", name = "Kowloon and Bends sounds",
        desc = "The people, rooms and streets of the two areas are heard besides their music.", live = true },
}

Experimental.NONE = { experimental = "No experimental features in this version.", tweaks = "No tweaks in this version." }

local function feature(key)
    for _, f in ipairs(Experimental.FEATURES) do
        if f.key == key then return f end
    end
    return nil
end

-- What is switched on in the running game, as a list of keys (features of the list only).
function Experimental.active()
    local on = {}
    for _, f in ipairs(Experimental.FEATURES) do
        if Core.experimental(f.key) then on[#on + 1] = f.key end
    end
    return on
end

-- Switches a feature on or off: into config.lua through `write(key, "Experimental", value)`
-- (the writer of coop/options.lua), and into the running game when the feature is `live`.
-- Returns true when the file has it.
function Experimental.set(key, on, write)
    local f = feature(key)
    if not f then return false end
    on = on == true
    if not write(f.key, "Experimental", on) then
        pcall(Hud.toast, "config.lua could not be written", 4)
        return false
    end
    if f.live then
        if type(Core.config.Experimental) ~= "table" then Core.config.Experimental = {} end
        Core.config.Experimental[f.key] = on
        if f.apply then
            local ok, e = pcall(f.apply, on)
            if not ok then log("Experimental: %s: %s", f.key, tostring(e)) end
        end
    end
    log("Experimental: %s = %s%s", f.key, on and "true" or "false", f.live and "" or " (after a restart)")
    return true
end

-- A page of MOD OPTIONS: "experimental" or "tweaks". `ui` is what coop/options.lua draws
-- its own pages with: scr, inner, row, put, emptyLine, group, render, write, file (config.lua
-- as it is now, a table or nil), YELLOW.
function Experimental.page(ui, which)
    local scr, inner = ui.scr, ui.inner
    which = which or "experimental"
    local any = false
    for _, f in ipairs(Experimental.FEATURES) do
        if (f.page or "experimental") == which then any = true end
    end
    if not any then
        ui.emptyLine(inner, Experimental.NONE[which])
        return
    end
    local title = nil       -- the group whose title stands above the last row
    local file = ui.file and ui.file() or nil
    local inFile = file and type(file.Experimental) == "table" and file.Experimental or nil
    local function inFileOn(key)
        if inFile and inFile[key] ~= nil then return inFile[key] == true end
        if inFile then return Core.switchDefault(key) end
        return Core.experimental(key)
    end
    for _, f in ipairs(Experimental.FEATURES) do
        local running = Core.experimental(f.key)
        local on = running
        if inFile then on = inFileOn(f.key) end
        if (f.page or "experimental") ~= which then goto continue end
        -- (a setting of another feature shows only while that feature is on)
        if f.under and not inFileOn(f.under) then goto continue end
        if f.needs and type(package.loaded[f.needs]) ~= "table" then goto continue end
        if f.group and f.group ~= title and ui.group then
            ui.group(inner, f.group, nil, title == nil)
            title = f.group
        end
        if f.choices then
            -- (a setting with several values: kept as a setting of config.lua's own)
            local now, at = Core.config[f.key], 1
            if now == nil then now = f.default end
            for i, c in ipairs(f.choices) do if c[1] == now then at = i end end
            local b = scr.button(f.choices[at][2], nil, function()
                local value = f.choices[at % #f.choices + 1][1]
                if ui.write(f.key, false, value) then
                    Core.config[f.key] = value
                    log("Experimental: %s = %s", f.key, tostring(value))
                    ui.render()
                else
                    pcall(Hud.toast, "config.lua could not be written", 4)
                end
            end)
            scr.tint(b, at == 1 and Screen.GREEN or Screen.WHITE)
            ui.row(inner, f.name, f.desc, { b.widget })
            goto continue
        end
        local sub, subColor = f.desc, nil
        if on ~= running then
            sub, subColor = (f.desc and (f.desc .. "  ") or "") .. "Changes after a restart.", ui.YELLOW
        end
        local b = scr.button(on and "ON" or "OFF", nil, function()
            if Experimental.set(f.key, not on, ui.write) then ui.render() end
        end)
        scr.tint(b, on and Screen.GREEN or Screen.GREY)
        ui.row(inner, f.name, sub, { b.widget }, subColor)
        ::continue::
    end
end

-- (a report with the log then says what was switched on)
do
    local on = Experimental.active()
    if #on > 0 then log("Experimental: switched on: %s", table.concat(on, ", ")) end
end

return Experimental
