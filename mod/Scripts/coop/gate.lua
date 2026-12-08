-- The back gate: a pair of doors that a pass of their own opens, and the man who sells it.
--
-- The game has one such thing: the factory gate in sector C. Its door takes one use of the
-- factory pass and puts the player at its other side; a guard sells the pass (ten uses).
-- A second pair of those doors and a second guard, put somewhere else (they are placed with
-- DDSScout: its tool screen, OBJECTS, THE KEYED GATE), would work with the same pass and
-- sell the same pass. Here they are made a gate of their own:
--   * the pass is an item of its own (a row added to the game's item table, made from the
--     factory pass's row), so it opens these doors and nothing else, and the factory pass
--     does not open them;
--   * the doors are the game's gate doors with their own check put out of work (see "the
--     doors" below): what happens when one is used is done here, the way the game does it
--     (the sound, the dark screen, one use taken, the player put at the far door);
--   * the man is the game's guard with another name and a talk of his own (the game's
--     dialogue screen): one line, the price, and the pass for the money.
--
-- Which doors and which guard: the ones that were put into the world while it runs (their
-- names end in a number); the game's own, which are part of the map, are left alone.
--
-- The pass can be dropped like the other keys (coop/keydrop.lua). The game's pickups do
-- not remember which item they are, only their `data` (name and so on), so a pass lying
-- in the world is known by the name in its data and made a pass again wherever it turns
-- up: after a save is loaded and in another player's game (as the scratch tickets are,
-- coop/lotto.lua).

local Core = require("core")
local World = require("coop.world")
local Repl = require("coop.repl")
local KeyDrop = require("coop.keydrop")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_GATE_GEN") or 0) + 1
_G.DDSMP_GATE_GEN = GEN
local function live() return rawget(_G, "DDSMP_GATE_GEN") == GEN end

local Gate = { stats = { sold = 0, passed = 0, refused = 0 } }

---------------------------------------------------------------- numbers and words

Gate.KEY = { id = "ITEM-BACK-GATE-PASS", name = "Back gate pass", uses = 10, price = 1000,
    desc = "Opens the back gate. Every trip through it takes one use." }
Gate.SELLER = "Watchman"
Gate.LINES = { ask = "The back gate? A pass is $%d. Good for ten trips.", buy = "Here's $%d", later = "Later" }
Gate.NO_PASS = "You need a pass for this gate"
Gate.NO_MONEY = "Not enough money"
Gate.NO_ROOM = "No room for it"
Gate.GOT = "%s received"

local KEY = Gate.KEY

local DB = "/Game/DataTables/ItemDatabase.ItemDatabase"
local FROM = "ITEM-FACTORY-KEY"
local CARRIER = "/Game/Interactive/pickupItemBase.pickupItemBase_C"
local MESH = "/Game/Interactive/pickupItems/itemMeshes/tempKeyMesh.tempKeyMesh"
local DOOR = "/Game/Interactive/Teleports/FactoryGateDoor.FactoryGateDoor_C"
local GUARD = "/Game/Skeletal/NPC/ShopOwners/SecurityGuard/SecurityGuardSectorC.SecurityGuardSectorC_C"
local DIALOGUE = "/Game/Interactive/dialogueInstance.dialogueInstance_C"
local DARK = "/Game/Interactive/Teleports/sewageTeleportWidget.sewageTeleportWidget_C"
local SND_OPEN = "/Game/Audio/SFX/Doors/doorsOpenCue.doorsOpenCue"
local SND_LOCK = "/Game/Audio/SFX/Doors/lockpickOpened-01.lockpickOpened-01"

-- The item row's fields (the game's NewItemStructure) and the pickup data's.
local R = {
    name = "Name_2_FF6B1B3640DC8500F30969AD1A856723", desc = "Description_4_35628C2940A2D525609C95B5117627A9",
    icon = "Icon_7_9183F95946ADBF277F39248EA95CF966", size = "Size_11_DA41073149E4068109A8AB8E696904F9",
    weight = "Weight_13_021ECC0A46EA3F14A02418AA4DB9743B", actor = "ActorClass_16_F5DFA0B44AED17EA1ACCD6BAA11A44E6",
    cat = "Category_20_4D582CF747C56D9FA5FEB3BB8E3352EF", stack = "CanStack_23_F3E61B4F4566F31AF4248FAAF5A8CA86",
    stackMax = "StackMaxSize_26_8F7C50134A1C333C95AC528E9B2D8226", defAmount = "DefaultAmount_28_92DC36D146C4C881302ADB822BE4DA16",
    maxAmount = "MaxAmount_30_A9F0786545866BB36EC0868C59DA7E92", invW = "InventoryWidth_37_5E59630A4044F97CFED95FA62B62189A",
    invH = "InventoryHeight_38_5A2E3AD34332DF72F2131484DBF09FB0",
}
local D = {
    name = "Name_2_DE72969C475DA33FA2F65892697C784C", desc = "Desc_15_C67A089C4E33FD18F2A111BA47FD6ACE",
    size = "Size_6_4944B52D4D792BAD9BB279A37D23B78A", weight = "Wieght_8_4A5B2F4A44DC71DC37992A9C578CEACC",
    actor = "ActorClass_19_92D5E7B44B81759034AE35B07C0EC14A", cat = "Category_23_0F75A19C496A045546393F8BBCFE4526",
    stack = "canStack_25_6E7A78DA43FCB6665D916FA42A34E301", quantity = "quantity_28_03E582D645680161A02BA0940CD2DFCA",
}
local CATEGORY = 9            -- a key: what it holds is its uses

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset(path) end)
    if valid(o) then return o end
    pcall(function() LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function clean(s) return (tostring(s):gsub('["\\]', "")) end
local function message(player, text)
    pcall(function() player.HUD:displayQuickMessage(FText(text)) end)
end

---------------------------------------------------------------- the pass as an item

local rowsAt = nil            -- address of the table the row was added to
local size, weight = 0.1, 0.05

-- Adds the pass to the game's item table (once per table object): the factory pass's row
-- with another name, and the bare pickup as what it is in the world.
local function ensureItem()
    local db = Core.class(DB) or asset(DB)
    if not db then return false end
    local address = db:GetAddress()
    if rowsAt == address then
        local ok, row = pcall(function() return db:FindRow(KEY.id) end)
        if ok and row ~= nil then return true end
    end
    local carrier = asset(CARRIER)
    if not carrier then return false end
    local ok, e = pcall(function()
        local from = db:FindRow(FROM)
        local row = {
            [R.name] = FText(KEY.name), [R.desc] = FText(KEY.desc), [R.actor] = carrier, [R.cat] = CATEGORY,
            [R.stack] = false, [R.defAmount] = KEY.uses, [R.maxAmount] = KEY.uses,
        }
        -- (what it is like in the pockets: as the factory pass)
        for _, f in ipairs({ "icon", "size", "weight", "stackMax", "invW", "invH" }) do
            pcall(function()
                local v = from[R[f]]
                if v ~= nil then row[R[f]] = v end
            end)
        end
        size, weight = tonumber(row[R.size]) or size, tonumber(row[R.weight]) or weight
        db:AddRow(KEY.id, row)
    end)
    if not ok then
        if not Gate.told then log("Gate: the pass could not be added to the item table: %s", tostring(e)) end
        Gate.told = true
        return false
    end
    rowsAt = address
    log("Gate: the pass is in the item table (%x)", address)
    return true
end
Gate.ensureItem = ensureItem

-- How much of the pass this inventory holds: passes, and uses left on all of them.
local function held(inv)
    local n, uses = 0, 0
    pcall(function()
        inv.ItemNames:ForEach(function(i, el)
            if el:get():ToString() == KEY.id then
                n = n + 1
                uses = uses + (tonumber(inv.ItemCurAmount[i]) or 0)
            end
        end)
    end)
    return n, uses
end
function Gate.held(player)
    player = player or World.player()
    if not player then return 0, 0 end
    return held(player.InventoryComponent)
end

-- Puts a pass with that many uses into the pockets. `try`: only asks whether it fits.
local function give(player, uses, try)
    local inv = player.InventoryComponent
    local before = held(inv)
    local all = {}
    inv:AddItem(FName(KEY.id), FText(""), 1, uses, Core.noMix(), { A = 0, B = 0, C = 0, D = 0 }, false, false, -1, false, try == true, all, {}, {})
    if try then
        local fits = true
        pcall(function() if all.AllAdded == false then fits = false end end)
        return fits
    end
    return held(inv) > before
end
Gate.give = function(uses) return World.player() ~= nil and ensureItem() and give(World.player(), uses or KEY.uses) end

---------------------------------------------------------------- the pass lying in the world

local function dataName(a)
    local ok, s = pcall(function() return a.data[D.name]:ToString() end)
    if ok and type(s) == "string" then return s end
    ok, s = pcall(function()
        local text = tostring(Repl.export(a, { "data" }).data)
        return text:match(D.name .. '="([^"]*)"')
    end)
    return ok and s or nil
end

-- Makes a bare pickup the pass. `uses`: what it holds (nil: what it holds already).
local function dress(a, uses)
    a.ItemID = FName(KEY.id)
    pcall(function() a.objName = FText(KEY.name) end)
    if uses then pcall(function() a.quantity = math.max(1, math.floor(uses)) end) end
    local carrier = asset(CARRIER)
    Repl.import(a, { data = string.format('(%s="%s",%s="%s",%s=%f,%s=%f,%s=BlueprintGeneratedClass\'%s\',%s=%d,%s=False,%s=1)',
        D.name, clean(KEY.name), D.desc, clean(KEY.desc), D.size, size, D.weight, weight, D.actor,
        carrier and carrier:GetFullName():match("^%S+%s+(.+)$") or CARRIER, D.cat, CATEGORY, D.stack, D.quantity) })
    pcall(function()
        local c = a.Model
        if not valid(c) then return end
        local mesh = asset(MESH)
        local have = c.StaticMesh
        if mesh and not (have and valid(have) and have:GetAddress() == mesh:GetAddress()) then c:SetStaticMesh(mesh) end
    end)
    return true
end
Gate.dress = dress

-- Every bare pickup that says it is the pass is one.
local function scan()
    for _, a in ipairs(Core.actors(CARRIER) or {}) do
        pcall(function()
            if a:GetClass():GetFName():ToString() ~= "pickupItemBase_C" then return end
            if dataName(a) ~= KEY.name then return end
            local id = ""
            pcall(function() id = a.ItemID:ToString() end)
            local bare = true
            pcall(function() local m = a.Model.StaticMesh bare = not (m and valid(m)) end)
            if id ~= KEY.id or bare then dress(a) end
        end)
    end
end

---------------------------------------------------------------- the doors

local function runtime(a, class)
    local ok, name = pcall(function() return a:GetFName():ToString() end)
    return ok and name:match("^" .. class .. "_%d+$") ~= nil
end

local found = { at = 0, owner = nil, doors = {}, guards = {} }

local function look(player)
    local owner = player:GetAddress()
    if found.owner == owner and os.clock() - found.at < 2 then return found end
    found = { at = os.clock(), owner = owner, doors = {}, guards = {} }
    for _, a in ipairs(Core.actors(DOOR) or {}) do
        if runtime(a, "FactoryGateDoor_C") then found.doors[#found.doors + 1] = a end
    end
    for _, a in ipairs(Core.actors(GUARD) or {}) do
        if runtime(a, "SecurityGuardSectorC_C") then found.guards[#found.guards + 1] = a end
    end
    return found
end

-- The game's own run of a door: it asks whether the player has a factory pass (its function
-- HasPlayerKeys). Without one it says so and is ready for the next use. With one it plays the
-- door's sound, darkens the screen, waits a second, takes one use from the pass of the
-- player who used it and moves him; when no use can be taken it stops there and never runs
-- again (it is armed again only at the end of the two other ways out).
--
-- That last way out is the one every door here is sent down, the first time it is used:
-- the question is answered with yes, and before the second is over the door is told that
-- nobody used it (the same call with no player: it does nothing but forget who it was). The
-- game's run then finds nobody to take a use from, and that door's own check is over for
-- as long as the door is in the world. What is left of that first run, a second copy of the
-- door's sound and of the dark screen, is what the pass through the door has anyway (the
-- dark screen is taken away at once).
local arming = false
local dark = nil              -- the dark screen of a pass that is under way

Core.Hooks.add(DOOR .. ":HasPlayerKeys", function(ctx, _, has)
    if not live() then return end
    local door = nil
    pcall(function() door = ctx:get() end)
    if not valid(door) or not runtime(door, "FactoryGateDoor_C") then return end
    pcall(function() has:set(true) end)
end)

local function disarm(door)
    arming = true
    pcall(function() door:InteractionActivate(nil) end)
    arming = false
    for _, w in ipairs(FindAllOf("sewageTeleportWidget_C") or {}) do
        pcall(function()
            if w:IsValid() and w:IsInViewport() and not (valid(dark) and dark:GetAddress() == w:GetAddress()) then w:RemoveFromParent() end
        end)
    end
end

local busy = 0

-- The player uses one of the doors.
local function pass(door, player)
    if os.clock() < busy then return end
    local open = false
    pcall(function() open = player.inventoryOpen == true end)
    if open then return end
    local other = nil
    pcall(function() other = door.OtherDoor end)
    if not valid(other) then
        -- (the far door was made anew, as when it is moved in the Scout, and this one still
        -- points at what it was: the gate is a pair, the far side is the other door)
        for _, a in ipairs(Core.actors(DOOR) or {}) do
            if valid(a) and runtime(a, "FactoryGateDoor_C") and a:GetAddress() ~= door:GetAddress() then other = a end
        end
        if valid(other) then pcall(function() door.OtherDoor = other end) end
    end
    if not valid(other) then
        log("Gate: the door has no far side")
        return
    end
    if not ensureItem() then return end
    local inv = player.InventoryComponent
    if held(inv) <= 0 then
        busy = os.clock() + 1
        Gate.stats.refused = Gate.stats.refused + 1
        message(player, Gate.NO_PASS)
        return
    end
    busy = os.clock() + 2.5
    pcall(function() Core.sound2D(player, asset(SND_OPEN), 1, 1) end)
    local screen = nil
    pcall(function()
        screen = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(player, asset(DARK), nil)
        screen:AddToViewport(0)
    end)
    dark = screen
    local owner = player:GetAddress()
    Core.after(1.0, function()
        local p = World.player()
        local went = false
        if live() and p and p:GetAddress() == owner and valid(other) then
            local n0, u0 = held(inv)
            pcall(function() inv:UseInventoryItem(1, { A = 0, B = 0, C = 0, D = 0 }, FName(KEY.id), {}, {}) end)
            local n1, u1 = held(inv)
            if n1 < n0 or u1 < u0 then
                went = true
                pcall(function() Core.sound2D(p, asset(SND_LOCK), 1, 1) end)
                pcall(function()
                    local t = other.telPoint
                    p:K2_SetActorLocation(t:K2_GetComponentLocation(), false, {}, true)
                    p:GetController():SetControlRotation(t:K2_GetComponentRotation())
                end)
                Gate.stats.passed = Gate.stats.passed + 1
                log("Gate: through the gate; %d uses left on %d passes", u1, n1)
            else
                log("Gate: no use could be taken from the pass")
            end
        end
        Core.after(went and 0.3 or 0, function()
            pcall(function() if valid(screen) then screen:ConfirmTeleport() end end)
            if dark == screen then dark = nil end
        end)
    end)
end
Gate.pass = pass

Core.Hooks.add(DOOR .. ":InteractionActivate", function(ctx)
    if not live() or arming then return end
    local door = nil
    pcall(function() door = ctx:get() end)
    if not valid(door) or not runtime(door, "FactoryGateDoor_C") then return end
    local player = World.player()
    if not player then return end
    disarm(door)
    local ok, e = pcall(pass, door, player)
    if not ok then log("Gate: %s", tostring(e)) end
end)

---------------------------------------------------------------- the man who sells the pass

local template = nil          -- the lines of one of the game's shopkeepers (text)
local figs = {}               -- guard address -> { guard, dialogue, at }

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

-- The talk: a shopkeeper's own lines with other words. The first answer ends the talk and
-- has the dialogue actor's (empty) DialogueLoaded event called.
local function dialogueText(line, answer, later)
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
    return swap(t, '"Just passing, sorry"', '"' .. later .. '"')
end

local function findTemplate()
    if template then return true end
    for _, d in ipairs(Core.actors(DIALOGUE) or {}) do
        if Core.alive(d) then
            local ok, v = pcall(function() return Repl.export(d, { "dialogueLines" }).dialogueLines end)
            if ok and type(v) == "string" and v:find('"Show me your products"', 1, true) and v:find('"How can I help you?"', 1, true)
                and v:find('"Just passing, sorry"', 1, true) then
                template = v
                return true
            end
        end
    end
    return false
end

local function forget()
    if not World.gone then
        for _, f in pairs(figs) do
            pcall(function() if valid(f.dialogue) then f.dialogue:K2_DestroyActor() end end)
        end
    end
    figs = {}
end

-- A guard that was put into the world: his name, and his talk.
local function seller(player, guard)
    local address = guard:GetAddress()
    local f = figs[address]
    if f and not valid(f.dialogue) then f = nil end
    if not f then
        if not findTemplate() then return end
        local class = asset(DIALOGUE)
        if not class then return end
        local l = guard:K2_GetActorLocation()
        local d = player:GetWorld():SpawnActor(class, { X = l.X, Y = l.Y, Z = l.Z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if not valid(d) then return end
        -- this copy is ours alone: it must not be written into anybody's save
        pcall(function() if valid(d.RamaSave) then d.RamaSave:K2_DestroyComponent(d) end end)
        f = { dialogue = d, at = os.clock(), said = false }
        figs[address] = f
        log("Gate: the %s has his talk", Gate.SELLER)
    end
    -- (his lines once the actor has begun: it sets itself up a moment after it was made)
    if not f.said and os.clock() - f.at > 0.6 then
        local text = dialogueText(string.format(Gate.LINES.ask, KEY.price), string.format(Gate.LINES.buy, KEY.price), Gate.LINES.later)
        if text and Repl.importRaw(f.dialogue, "dialogueLines", text) then f.said = true end
    end
    pcall(function()
        local cur = guard.curDialogue
        if not (valid(cur) and cur:GetAddress() == f.dialogue:GetAddress()) then guard.curDialogue = f.dialogue end
    end)
    pcall(function() f.dialogue.talkerRef = guard end)
    for _, field in ipairs({ "characterName", "CharacterName", "characterFullName" }) do
        pcall(function()
            if guard[field]:ToString() ~= Gate.SELLER then guard[field] = FText(Gate.SELLER) end
        end)
    end
end

-- The pass for the money.
local function sell(player)
    if not ensureItem() then return false end
    local money = 0
    pcall(function()
        local out = {}
        player:countAllMoney(out)
        money = tonumber(out.allMoneyCount) or 0
    end)
    if money < KEY.price then
        message(player, Gate.NO_MONEY)
        return false
    end
    local fits = true
    pcall(function() fits = give(player, KEY.uses, true) end)
    if not fits then
        message(player, Gate.NO_ROOM)
        return false
    end
    local ok, got = pcall(give, player, KEY.uses)
    if not ok or not got then
        log("Gate: the pass could not be put into the pockets: %s", tostring(got))
        message(player, Gate.NO_ROOM)
        return false
    end
    pcall(function() player:chargeMoney(KEY.price, false) end)
    Gate.stats.sold = Gate.stats.sold + 1
    message(player, string.format(Gate.GOT, KEY.name))
    log("Gate: a pass sold for %d", KEY.price)
    return true
end
Gate.sell = function() return World.player() ~= nil and sell(World.player()) end

Core.Hooks.add(DIALOGUE .. ":DialogueLoaded", function(ctx)
    if not live() then return end
    local address = nil
    pcall(function() address = ctx:get():GetAddress() end)
    if not address then return end
    for _, f in pairs(figs) do
        -- (the actor calls this itself once, a moment after it was made)
        if valid(f.dialogue) and f.dialogue:GetAddress() == address and f.said and os.clock() - f.at > 1.5 then
            local player = World.player()
            if player then
                local ok, e = pcall(sell, player)
                if not ok then log("Gate: %s", tostring(e)) end
            end
            return
        end
    end
end)

---------------------------------------------------------------- keeping it all in order

Core.every(1, function()
    if not live() then return end
    local player = World.player()
    if not player or World.joining or World.gone then return end
    if not ensureItem() then return end
    local f = look(player)
    for _, guard in ipairs(f.guards) do
        if valid(guard) then
            local ok, e = pcall(seller, player, guard)
            if not ok and not Gate.toldSeller then
                Gate.toldSeller = true
                log("Gate: the seller: %s", tostring(e))
            end
        end
    end
end)

Core.every(3, function()
    if not live() or not World.player() or World.joining or World.gone then return end
    if not ensureItem() then return end
    local ok, e = pcall(scan)
    if not ok then log("Gate: %s", tostring(e)) end
end)

World.listen("loading", function()
    if not live() then return end
    forget()
    found = { at = 0, owner = nil, doors = {}, guards = {} }
end)

-- the pass among the keys that can be dropped
KeyDrop.KEYS[KEY.id] = CARRIER
KeyDrop.OWN[KEY.id] = dress

function Gate.shutdown()
    forget()
    KeyDrop.KEYS[KEY.id], KeyDrop.OWN[KEY.id] = nil, nil
end

Gate.state = function() return { figs = figs, found = found, template = template ~= nil } end
return Gate
