-- DDS Multiplayer (co-op): the two dyers of the Bends.
--
-- Behind two of the doors that open (coop/bdoors.lua) somebody works: in the annex of
-- North Bends a man who colours hair, in a garage bay of South Bends a man who dyes what
-- the player wears. Nothing outside says so and nothing is on a map.
--
-- Each is a figure of this game's own (coop/avatar.lua), built while the player is near,
-- with a few things of his trade around him. The mod's key talks to him: the game's own
-- dialogue, with lines written here.
--
--   - hair: he names the bottle he has out; the player pays and has it in the hair, or
--     leaves. He has another out once one was used, and a new one every day;
--   - cloth: one vat a day, any colour; what is worn takes it, or the dye is washed out.
--
-- What it changes is the player's look (coop/look.lua), which the other games are told as
-- any other change of it. Nothing of this file is sent or saved by itself.

local Core = require("core")
local World = require("coop.world")
local Avatar = require("coop.avatar")
local Repl = require("coop.repl")
local Bends = require("coop.bends")
local Look = require("coop.look")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_BDYERS_GEN") or 0) + 1
_G.DDSMP_BDYERS_GEN = GEN
local function live() return rawget(_G, "DDSMP_BDYERS_GEN") == GEN end

local BDyers = { stats = { hair = 0, cloth = 0, washed = 0, talks = 0 } }

BDyers.HAIR_PRICE, BDyers.CLOTH_PRICE, BDyers.WASH_PRICE = 100, 150, 30
BDyers.NEAR, BDyers.FAR = 4000, 5500      -- built this near the room, taken away this far
BDyers.REACH = 260

local DIALOGUE = "/Game/Interactive/dialogueInstance.dialogueInstance_C"
local EVENT = "DialogueLoaded"
local OURS = "DDSMP-BDYERS"

local MESH = {
    dresser = "/Game/StaticMeshes/Furniture/SM_Classic_Commode_2.SM_Classic_Commode_2",
    mirror = "/Game/ModularBarInterior/Meshes/BarProps/Restroom/SM_Mirror.SM_Mirror",
    stool = "/Game/AssetPacks/ModernKitchen/StaticMeshes/CounterStool.CounterStool",
    bottle = "/Game/AbandonedLaboratory/Meshes/SM_Flask_04_SM_Flask_04_LOD0.SM_Flask_04_SM_Flask_04_LOD0",
    jar = "/Game/AbandonedLaboratory/Meshes/SM_Flask_03_SM_Flask_03_LOD0.SM_Flask_03_SM_Flask_03_LOD0",
    white = "/Game/RubbleDebrisTrash/Models/SM_BottleD.SM_BottleD",
    fluid = "/Game/Interactive/Additives/FluidBottle.FluidBottle",
    rag = "/Game/RubbleDebrisTrash/Models/SM_Cloth_02.SM_Cloth_02",
    vatBlack = "/Game/AssetPacks/GardenProps/Meshes/SM_RainBarrelBlack.SM_RainBarrelBlack",
    vatGreen = "/Game/AssetPacks/GardenProps/Meshes/SM_RainBarrelGreen.SM_RainBarrelGreen",
    basin = "/Game/RubbleDebrisTrash/Models/SM_Basin.SM_Basin",
    bucket = "/Game/RubbleDebrisTrash/Models/SM_PlasticBucket.SM_PlasticBucket",
    cloth = "/Game/RubbleDebrisTrash/Models/SM_Cloth_03.SM_Cloth_03",
    floor = "/Game/StaticMeshes/BuildingsModular/garageFloor3m.garageFloor3m",
}

-- The two places. `room`: the room's id in coop/bdoors.lua; x, y, yaw: where he stands and
-- the way he looks. Props: m = the model, x, y, yaw; z = above the room's floor, or
-- ground = true: its underside on whatever is under it there; s = size.
BDyers.PLACES = {
    { id = "hair", room = "annex", name = "Remy", x = 27075, y = 24590, yaw = -80, floor = 100,
      look = { body = "SK_ma_casual_02_b", head = "SK_ma_head_05_asian", hair = "Hats_Hair/SK_ma_hair_04#MI_hair_dye_teal", arms = true },
      -- (the dresser is 170 wide, 44 deep, 86 high; the mirror's middle 152 up; the stool's pivot 80 above its feet)
      props = {
          -- (the annex has no floor: the street's slab and the Bends' ground show. The garage
          -- bays' plank floor, 460 x 565 and 5 thick, made as wide as the room, its top at 101.8)
          { m = "floor", x = 26875.4, y = 24750, z = -3.2, yaw = 90, s = { X = 1, Y = 1.2304, Z = 1 } },
          { m = "dresser", x = 27215, y = 24710, z = 0, yaw = 180 },
          { m = "mirror", x = 27215, y = 24732, z = 152, yaw = 90, s = { X = 1, Y = 0.5, Z = 0.5 } },
          { m = "stool", x = 27215, y = 24621, z = 80, yaw = 112 },
          { m = "bottle", x = 27287, y = 24721, z = 85.5, collide = false },
          { m = "jar", x = 27270, y = 24721, z = 85.5, collide = false },
          { m = "fluid", x = 27252, y = 24719, z = 85.5, yaw = 40, collide = false },
          { m = "rag", x = 27203, y = 24708, z = 85.5, yaw = 180, collide = false },
          { m = "fluid", x = 27165, y = 24721, z = 85.5, yaw = 105, collide = false },
          { m = "white", x = 27149, y = 24721, z = 85.5, collide = false },
          { m = "bottle", x = 27133, y = 24719, z = 85.5, collide = false },
      },
      light = { x = 27185, y = 24560, z = 195, i = 2400, r = 560 } },
    { id = "cloth", room = "bay6", name = "Tamas", x = 18010, y = 14700, yaw = 90, floor = 105,
      look = { body = "SK_ma_casual_jacket_01_b", head = "SK_ma_head_04_dark", hair = "", beard = "Hats_Hair/SK_ma_beard_single_02", arms = true },
      props = {
          { m = "vatBlack", x = 17950, y = 14490, yaw = 0, ground = true, s = { X = 0.9, Y = 0.9, Z = 0.9 } },
          { m = "vatGreen", x = 18090, y = 14485, yaw = 70, ground = true, s = { X = 0.9, Y = 0.9, Z = 0.9 } },
          { m = "vatBlack", x = 18230, y = 14495, yaw = 200, ground = true, s = { X = 0.9, Y = 0.9, Z = 0.9 } },
          { m = "bucket", x = 18160, y = 14590, yaw = 0, ground = true },
          { m = "bucket", x = 18265, y = 14640, yaw = 140, ground = true },
          { m = "basin", x = 18215, y = 14760, yaw = 25, ground = true, s = { X = 1.6, Y = 1.6, Z = 1.6 } },
          { m = "rag", x = 18218, y = 14762, yaw = 80, ground = true, up = 0.3, collide = false },
          { m = "cloth", x = 17930, y = 14600, yaw = 30, ground = true, collide = false },
      },
      light = { x = 18100, y = 14680, z = 185, i = 1700, r = 620 } },
}

---------------------------------------------------------------- the talk's text

local F = {
    line = "DialogueLine_2_8B15268449F65976C471C581FC5582DB", audio = "DialogueAudio_5_AB869F204D883555C2EB44AEBCEA4839",
    r = { "Response01_23_59E9B44C445C519843261E8243697FED", "Response02_25_88B8209D400E5A6FFF8607B5AEC1A21B",
        "Response03_27_3943CC4D4027A576FA194B9BC91D3965", "Response04_29_19AF821E40CCD72AB3556489E54859CB" },
    text = "ResponseText_2_3DC4585B4FB4F1C79DACFAA7F3A5BBD7", next = "ResponseNextID_5_B03F1ECB41D0DA0A004B2094CBDB92BE",
    exits = "ExitsDialogue_8_F9D0948C4212613C0EB7A99AE04781AB", sale = "EntersSale_10_5F69660840FE1C4711AEEE9A575B671C",
    event = "questEventName_14_5EE56CC74B5A697A833062903B51783A", onEnd = "runQuestOnEnd_17_865977E34D8EC2A2492838B4D89C5623",
    localFn = "LocalFunction_19_E42951F74D03145CE7173680C32D5F10",
}
local function clean(s) return (tostring(s):gsub('[\\"()]', "")) end

-- An answer: { text } ends the talk; { text, to = line } goes on at that line; with
-- act = true the dialogue's own (empty) function is called first, which is heard below.
local function answerText(a)
    if not a then
        return string.format('(%s="",%s=-1,%s=False,%s=False,%s="",%s=False,%s=False)', F.text, F.next, F.exits, F.sale, F.event, F.onEnd, F.localFn)
    end
    return string.format('(%s="%s",%s=%d,%s=%s,%s=False,%s="%s",%s=False,%s=%s)', F.text, clean(a[1]), F.next, a.to or -1, F.exits, a.to and "False" or "True",
        F.sale, F.event, a.act and EVENT or "", F.onEnd, F.localFn, a.act and "True" or "False")
end
local function lineText(l)
    return string.format('(%s="%s",%s=None,%s=%s,%s=%s,%s=%s,%s=%s)', F.line, clean(l[1]), F.audio, F.r[1], answerText(l[2]), F.r[2], answerText(l[3]),
        F.r[3], answerText(l[4]), F.r[4], answerText(l[5]))
end

-- The lines a choice leads to have no words of their own: what is said there is put in
-- when the choice is heard. Each is told from the others by how many blanks it holds.
local function blank(n) return string.rep(" ", n) end
local ASK, DONE, WASHED = blank(3), blank(1), blank(2)

local HELLO = {
    hair = { "Shut the door. You want a colour, or you are lost.", "Nobody finds this door by accident. Hair?", "Take the stool. Let me see the hair." },
    cloth = { "You picked my lock. Then you want something dyed.", "Pull the door down behind you. The vat is over there.", "One vat a day. I don't mix to order." },
}
local MORE = { hair = "Anything else up there?", cloth = "Anything else?" }

local function talkText(kind)
    local hello = HELLO[kind][math.random(#HELLO[kind])]
    local lines
    if kind == "hair" then
        local top = { { "Colour my hair", to = 2, act = true }, { "Later" } }
        lines = {
            { hello, top[1], top[2] },                                                       -- 0
            { MORE.hair, top[1], top[2] },                                                   -- 1
            { ASK, { "Go on", to = 3, act = true }, { "No", to = 1 } },                      -- 2
            { DONE, { "Right", to = 1 } },                                                   -- 3
        }
    else
        local top = { { "Dye what I'm wearing", to = 2, act = true }, { string.format("Wash the dye out ($%d)", BDyers.WASH_PRICE), to = 4, act = true }, { "Later" } }
        lines = {
            { hello, top[1], top[2], top[3] },                                               -- 0
            { MORE.cloth, top[1], top[2], top[3] },                                          -- 1
            { ASK, { "Go on", to = 3, act = true }, { "No", to = 1 } },                      -- 2
            { DONE, { "Right", to = 1 } },                                                   -- 3
            { WASHED, { "Right", to = 1 } },                                                 -- 4
        }
    end
    local texts = {}
    for i, l in ipairs(lines) do texts[i] = lineText(l) end
    return "(" .. table.concat(texts, ",") .. ")"
end

---------------------------------------------------------------- what he does

local function today()
    local d = 0
    pcall(function() d = tonumber(Core.find("dayTimeControler_C").curDayNum) or 0 end)
    return d
end

local function cash(player)
    local out, n = {}, 0
    pcall(function()
        player:countAllMoney(out)
        n = tonumber(out.allMoneyCount) or 0
    end)
    return n
end

local function say(player, text)
    pcall(function() player.dialogueWidget.txtDialLine:SetText(FText(text)) end)
end
local function saying(player)
    local ok, t = pcall(function() return player.dialogueWidget.txtDialLine:GetText():ToString() end)
    return ok and t or ""
end

-- The hair colours are the ones of the Kowloon dyers' bottles (coop/kshop.lua lists them
-- and the game's figures know them, whether that addon is there or not).
local function dyes()
    local K = package.loaded["coop.kshop"]
    return K and K.DYES or {}
end

-- Today's vat: { name, hex }.
function BDyers.vat()
    local K = package.loaded["coop.kshop"]
    if not K or not K.vatMix then return { "Indigo", "2b2f6b" } end
    return K.vatMix(today() * 701 + 4177)
end

local bottle = nil      -- the bottle he holds out: an entry of the colours, and its number

-- The bottle he has out (coop/kshop.lua keeps the dyers' bottles); `another`: this one was used.
local function nextBottle(another)
    local K, state = package.loaded["coop.kshop"], Look.state and Look.state()
    if not K or not K.bottle or not state then return nil end
    if another then K.nextBottle("bends") end
    local d = K.bottle("bends", state.hairColour)
    bottle = d and { d = d } or nil
    return d
end

local function hairOn()
    local worn = ""
    pcall(function() worn = tostring(Look.current().hair or "") end)
    return worn ~= ""
end

local function act(player, kind, at)
    local state = Look.state and Look.state()
    if not state or not Look.commit then return "Not today." end
    if kind == "hair" then
        if at == ASK then
            if not hairOn() then
                bottle = nil
                return "Nothing to colour up there. Grow some first."
            end
            local d = nextBottle()
            if not d then return "The bottles are empty today." end
            return string.format("This one is %s. $%d.", d.name:lower(), BDyers.HAIR_PRICE)
        end
        local d = bottle and bottle.d
        if not d or not hairOn() then return "Ask me again. I put the bottle down." end
        if cash(player) < BDyers.HAIR_PRICE then return string.format("$%d. You don't have it.", BDyers.HAIR_PRICE) end
        pcall(function() player:chargeMoney(BDyers.HAIR_PRICE, false) end)
        state.hairColour = d.id
        pcall(Look.commit)
        nextBottle(true)
        BDyers.stats.hair = BDyers.stats.hair + 1
        log("Bends dyers: the player's hair is %s", d.name)
        return string.format("%s. Keep it dry until tomorrow.", d.name)
    end
    pcall(Look.current)
    state.dyes = state.dyes or {}
    local worn = state.outfit
    if at == WASHED then
        if not state.dyes[worn] then return "Nothing of mine in that. It is the colour it came in." end
        if cash(player) < BDyers.WASH_PRICE then return string.format("$%d for the soap. You don't have it.", BDyers.WASH_PRICE) end
        pcall(function() player:chargeMoney(BDyers.WASH_PRICE, false) end)
        state.dyes[worn] = nil
        pcall(Look.commit)
        BDyers.stats.washed = BDyers.stats.washed + 1
        log("Bends dyers: the dye of outfit %s is washed out", tostring(worn))
        return "Out it goes. As it came from the shop."
    end
    local vat = BDyers.vat()
    if at == ASK then
        if state.dyes[worn] == vat[2] then return string.format("Today's vat is %s. You wear it already.", vat[1]:lower()) end
        return string.format("Today's vat is %s. $%d and what you have on comes out like that.", vat[1]:lower(), BDyers.CLOTH_PRICE)
    end
    if state.dyes[worn] == vat[2] then return string.format("That is %s already. Come back when the vat is another.", vat[1]:lower()) end
    if cash(player) < BDyers.CLOTH_PRICE then return string.format("$%d. You don't have it.", BDyers.CLOTH_PRICE) end
    pcall(function() player:chargeMoney(BDyers.CLOTH_PRICE, false) end)
    state.dyes[worn] = vat[2]
    pcall(Look.commit)
    BDyers.stats.cloth = BDyers.stats.cloth + 1
    log("Bends dyers: outfit %s is dyed %s (%s)", tostring(worn), vat[1], vat[2])
    return string.format("%s. It dries on you.", vat[1])
end
BDyers.act = act

---------------------------------------------------------------- the figures and their things

local built = nil       -- { owner, places = { [id] = { man, actors } }, dialogue, kind }

local function on()
    local s = Bends.state()
    return s ~= nil and s.active == true
end

local function groundAt(player, x, y, z)
    local hit = {}
    local ok, got = pcall(function()
        return Core.system():LineTraceSingle(player, { X = x, Y = y, Z = z + 200 }, { X = x, Y = y, Z = z - 80 }, 0, false, {}, 0, hit, true, {}, {}, 0)
    end)
    if ok and got == true and tonumber(hit.Distance) then return z + 200 - hit.Distance end
    return z
end

local function clearPlace(p)
    if not p or World.gone then return end
    pcall(function() if p.man then Avatar.destroyStandIn(p.man) end end)
    for _, a in ipairs(p.actors or {}) do pcall(function() if valid(a) and Core.alive(a) then a:K2_DestroyActor() end end) end
end

local function clear()
    local b = built
    built = nil
    if not b or World.gone then return end
    for _, p in pairs(b.places) do clearPlace(p) end
    pcall(function() if valid(b.dialogue) and Core.alive(b.dialogue) then b.dialogue:K2_DestroyActor() end end)
end

local function buildPlace(player, pl)
    local world = player:GetWorld()
    local p = { actors = {} }
    local class = StaticFindObject("/Script/Engine.StaticMeshActor")
    for _, it in ipairs(pl.props) do
        local m = Core.asset(MESH[it.m])
        if m then
            local z = it.ground and groundAt(player, it.x, it.y, pl.floor) or (pl.floor + (it.z or 0))
            local a = world:SpawnActor(class, { X = it.x, Y = it.y, Z = z }, { Pitch = 0, Yaw = it.yaw or 0, Roll = 0 })
            if valid(a) then
                p.actors[#p.actors + 1] = a
                a:SetMobility(2)
                a.StaticMeshComponent:SetStaticMesh(m)
                if it.s then a:SetActorScale3D(it.s) end
                if it.collide == false then a:SetActorEnableCollision(false) end
                if it.ground then
                    -- (its underside on the ground; `up`: a part of its height higher, for what lies on another thing)
                    pcall(function()
                        local o, e = {}, {}
                        a:GetActorBounds(false, o, e)
                        local lift = z - (o.Z - e.Z) + (it.up or 0) * 2 * e.Z
                        a:K2_SetActorLocation({ X = it.x, Y = it.y, Z = z + lift }, false, {}, true)
                    end)
                end
            end
        else
            log("Bends dyers: model %s is not available", it.m)
        end
    end
    pcall(function()
        local it = pl.light
        local l = world:SpawnActor(StaticFindObject("/Script/Engine.PointLight"), { X = it.x, Y = it.y, Z = pl.floor + it.z }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if not valid(l) then return end
        p.actors[#p.actors + 1] = l
        local c = l.LightComponent
        c:SetMobility(2)
        pcall(function() c.SpecularScale = 0 end)
        c:SetIntensity(it.i)
        c:SetAttenuationRadius(it.r)
        c:SetLightColor({ R = 1, G = 0.9, B = 0.78, A = 1 }, true)
        c:SetCastShadows(false)
    end)
    local z = groundAt(player, pl.x, pl.y, pl.floor)
    local ok, man = pcall(Avatar.buildStandIn, pl.look, pl.x, pl.y, z + 88, pl.yaw, nil, "calm")
    if ok and man then p.man = man else log("Bends dyers: %s could not be put at his place: %s", pl.id, tostring(man)) end
    p.at = { x = pl.x, y = pl.y, z = z + 88 }
    log("Bends dyers: %s built (%d pieces, the man %s)", pl.id, #p.actors, tostring(p.man ~= nil))
    return p
end

local function ensureDialogue(player)
    if built.dialogue and Core.alive(built.dialogue) then return true end
    built.dialogue = nil
    pcall(function()
        local class = (Core.class and Core.class(DIALOGUE)) or StaticFindObject(DIALOGUE)
        if not valid(class) then return end
        local l = player:K2_GetActorLocation()
        local d = player:GetWorld():SpawnActor(class, { X = l.X, Y = l.Y, Z = l.Z - 400 }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if not valid(d) then return end
        -- this copy is this game's alone: it must not be written into anybody's save
        pcall(function() if valid(d.RamaSave) then d.RamaSave:K2_DestroyComponent(d) end end)
        pcall(function() d.DialogueID = FName(OURS) end)
        built.dialogue = d
    end)
    return built.dialogue ~= nil
end

-- Which dyer the player stands with, turned his way: an entry of the places, or nil.
local function nearWhom()
    local player = World.player()
    if not player or not built or not on() then return nil end
    local busy = false
    pcall(function() busy = player.inDialogue == true or player.inventoryOpen == true end)
    if busy then return nil end
    local l = player:K2_GetActorLocation()
    local yaw = nil
    pcall(function() yaw = player:GetController():GetControlRotation().Yaw end)
    for _, pl in ipairs(BDyers.PLACES) do
        local p = built.places[pl.id]
        if p and p.man and p.at then
            local d = (l.X - p.at.x) ^ 2 + (l.Y - p.at.y) ^ 2
            if math.abs(l.Z - p.at.z) <= 130 and d <= BDyers.REACH * BDyers.REACH then
                local off = yaw and math.abs(((math.deg(math.atan(p.at.y - l.Y, p.at.x - l.X)) - yaw + 180) % 360) - 180) or 0
                if d < 110 * 110 or off < 60 then return pl end
            end
        end
    end
    return nil
end
BDyers.nearWhom = nearWhom

-- Starts the talk with the dyer the player stands with.
function BDyers.talk(pl)
    local player = World.player()
    pl = pl or nearWhom()
    if not player or not pl or not built then return false end
    local ok, why = pcall(function()
        if not ensureDialogue(player) then error("no dialogue") end
        local d = built.dialogue
        if not Repl.importRaw(d, "dialogueLines", talkText(pl.id)) then error("no lines") end
        pcall(function() d.firstDialougueID, d.startDialogueID, d.tradeReturnID = 0, 0, 1 end)
        built.kind, bottle = pl.id, nil
        player:startDialogue(d)
        player.focusCamera = false
        player.dialogueWidget.txtTalkerName:SetText(FText(pl.name))
    end)
    if not ok then
        log("Bends dyers: the talk with %s did not start: %s", pl.id, tostring(why))
        return false
    end
    BDyers.stats.talks = BDyers.stats.talks + 1
    return true
end

Core.Hooks.add(DIALOGUE .. ":" .. EVENT, function(ctx)
    if not live() or not built or not built.dialogue or not built.kind then return end
    local ok, mine = pcall(function() return ctx:get():GetAddress() == built.dialogue:GetAddress() end)
    if not ok or not mine then return end
    local player = World.player()
    if not player then return end
    local at = saying(player)
    if at ~= ASK and at ~= DONE and at ~= WASHED then return end
    local done, text = pcall(act, player, built.kind, at)
    if not done then
        log("Bends dyers: %s: %s", built.kind, tostring(text))
        text = "Not now."
    end
    say(player, tostring(text))
end)

---------------------------------------------------------------- the mod's key

local UNDER = rawget(_G, "DDSMP_BDYERS_UNDER") or Look.takeover
_G.DDSMP_BDYERS_UNDER = UNDER
local function key(name) return tostring(Core.config[name] or "?") end
BDyers.takeover = {
    isOpen = function() return UNDER.isOpen() end,
    near = function() return (live() and not UNDER.isOpen() and nearWhom() ~= nil) or UNDER.near() end,
    prompt = function()
        if live() and nearWhom() then return key("WardrobeKey"), "Talk" end
        return UNDER.prompt()
    end,
    toggle = function()
        local pl = live() and not UNDER.isOpen() and nearWhom() or nil
        if pl then BDyers.talk(pl) else UNDER.toggle() end
    end,
    move = function(...) if UNDER.move then return UNDER.move(...) end end,
    choose = function(...) if UNDER.choose then return UNDER.choose(...) end end,
}
Look.takeover = BDyers.takeover

---------------------------------------------------------------- keeping it in order

Core.every(1, function()
    if not live() then return end
    local player = World.player()
    if not player or World.joining or World.gone then return end
    if built and built.owner ~= player:GetAddress() then built = nil end      -- another world: its actors are gone
    if not on() then
        if built then clear() end
        return
    end
    local busy = false
    pcall(function() busy = player.inDialogue == true end)
    local l = player:K2_GetActorLocation()
    for _, pl in ipairs(BDyers.PLACES) do
        local d = math.sqrt((l.X - pl.x) ^ 2 + (l.Y - pl.y) ^ 2)
        local have = built and built.places[pl.id]
        if have and have.man and not valid(have.man.body) then
            clearPlace(have)
            built.places[pl.id], have = nil, nil
        end
        if not have and d < BDyers.NEAR and os.clock() - (pl.triedAt or -100) > 10 then
            pl.triedAt = os.clock()
            built = built or { owner = player:GetAddress(), places = {} }
            local ok, p = xpcall(function() return buildPlace(player, pl) end, debug.traceback)
            if ok then built.places[pl.id] = p else log("Bends dyers: %s", tostring(p)) end
        elseif have and d > BDyers.FAR and not busy then
            clearPlace(have)
            built.places[pl.id] = nil
        end
    end
end)

-- A save loaded from inside the game: the level stays, so what was built is taken away (it
-- is built again for the new player).
World.listen("loading", function()
    if not live() or not built then return end
    local player = World.player()
    if player and player:GetAddress() == built.owner then clear() else built = nil end
end)

function BDyers.shutdown()
    clear()
    if Look.takeover == BDyers.takeover then Look.takeover = UNDER end
end
function BDyers.state() return built end

return BDyers
