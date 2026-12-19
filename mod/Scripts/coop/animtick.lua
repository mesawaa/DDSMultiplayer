-- The game's characters that stand at one place (shopkeepers, guards at a door, bodyguards,
-- the lab crew) work out their pose every frame wherever they are, also out of sight on the
-- other side of the map: some two hundred of them in a city. Told to leave the pose alone
-- while nobody sees them (montages still run), they cost nothing there. Those that walk
-- (patrols, passers-by, birds) are left as the game has them.
--
-- The body of most of them is an invisible skeleton which the clothes and the head follow.
-- The engine counts it as never drawn, so it cannot decide by itself: whether anything of
-- the whole person is drawn is asked here, often near the player, now and then far away.
local Core = require("core")

local AnimTick = {}

local STANDING = {}
for _, name in ipairs({ "DeadBody_DealerMurder02_C", "LabCrewNPC_BP_C", "PawnShopOwner_C", "SectorC_Eddie_C",
    "SectorC_FurnitureSaleseman_C", "SectorC_GateGuard_C", "SecurityGuardSectorC_C", "asianStreetThug01_C",
    "ballenaBodyguard01_C", "ballenaBodyguard02_C", "ballenaBodyguard03_C", "concreteSalesmanNPC_C", "keijiBP_C",
    "laBallena_C", "npcAmy_C", "npcDonaldMcKensey_C", "npcFuneralHomeOwner_C", "npcJay_C", "npcPharmacist_C",
    "panEddie_C", "passageTrader_C", "psychedelicDoorNPC_C", "psychedelicMinionNPC_C", "psychedelicWeedJoe_C",
    "shopOwnerDecorations_C", "smugglerLaundry_C", "smugglerShopSectorC_C", "trashFurnitureArtits_C",
    "villaConstructionWorker_C", "villaSalesman_C" }) do STANDING[name] = true end

local ONLY_MONTAGES_UNSEEN = 2      -- EVisibilityBasedAnimTickOption::OnlyTickMontagesWhenNotRendered

local NEAR = 5000                   -- cm: so near they are asked ten times a second
local SLICE = 15                    -- how many of all are looked at in one go

local skelClass = nil
local standing = {}                 -- class address -> is it one of them
local was = {}                      -- character address -> what its body had before
local queue, near = {}, {}

local function isStanding(ch)
    local class = ch:GetClass()
    local key = class:GetAddress()
    if standing[key] == nil then standing[key] = STANDING[class:GetFName():ToString()] == true end
    return standing[key]
end

-- a body that is drawn itself: the engine does it alone once told so
local function apply(ch)
    local parts = Core.callFirst(ch, { "GetComponentsByClass", "K2_GetComponentsByClass" }, skelClass)
    -- (a Lua table of the components, each to be taken out with get())
    for _, part in ipairs(type(parts) == "table" and parts or {}) do
        local comp = part:get()
        -- (the mod's own figures, which a picture camera alone may see, are other classes;
        -- a part the game already lets rest more when unseen is left so)
        if Core.valid(comp) and comp.bVisible and comp.VisibilityBasedAnimTickOption < ONLY_MONTAGES_UNSEEN then
            comp.VisibilityBasedAnimTickOption = ONLY_MONTAGES_UNSEEN
        end
    end
end

-- an invisible body with clothes: rests while nothing of the person is drawn
local function tend(ch)
    if not Core.alive(ch) then return false end
    local body = ch.Mesh
    if not Core.valid(body) or body.bVisible or not Core.valid(body.SkeletalMesh) then return false end
    local address = ch:GetAddress()
    local option = body.VisibilityBasedAnimTickOption
    if ch:WasRecentlyRendered(0.3) then
        if option == ONLY_MONTAGES_UNSEEN and was[address] then body.VisibilityBasedAnimTickOption = was[address] end
    elseif option < ONLY_MONTAGES_UNSEEN then
        was[address] = option
        body.VisibilityBasedAnimTickOption = ONLY_MONTAGES_UNSEEN
    end
    return true
end
AnimTick.tend = tend

local lastPlayer, startAt, due, round = nil, 0, {}, nil
Core.every(0.1, function()
    local p = Core.player()
    if not p then queue, near, round = {}, {}, nil return end
    local address = p:GetAddress()
    local now = os.clock()
    if address ~= lastPlayer then
        lastPlayer = address
        queue, near, round, was, standing = {}, {}, nil, {}, {}
        -- (bodies drawn themselves: once a little after a world is in, and once more later for
        -- characters a story step puts in)
        startAt, due = now + 20, { now + 20, now + 180 }
        return
    end
    if now < startAt then return end
    for i = #near, 1, -1 do
        local ok, stays = pcall(tend, near[i])
        if not ok or not stays then table.remove(near, i) end
    end
    if not round then
        -- everybody anew: nobody is kept longer than one round
        if not Core.valid(skelClass) then skelClass = StaticFindObject("/Script/Engine.SkeletalMeshComponent") end
        queue = Core.actors("/Script/Engine.Character") or {}
        round = { at = 1, near = {}, l = p:K2_GetActorLocation(), bodies = false }
        if due[1] and now >= due[1] and Core.valid(skelClass) then
            table.remove(due, 1)
            round.bodies = true
        end
    end
    local l = round.l
    for i = round.at, math.min(#queue, round.at + SLICE - 1) do
        local ch = queue[i]
        pcall(function()
            if not Core.alive(ch) or not isStanding(ch) then return end
            if round.bodies then apply(ch) end
            if not tend(ch) then return end
            local c = ch:K2_GetActorLocation()
            if math.abs(c.X - l.X) < NEAR and math.abs(c.Y - l.Y) < NEAR then round.near[#round.near + 1] = ch end
        end)
    end
    round.at = round.at + SLICE
    if round.at > #queue and round.at > 10 * SLICE then
        near, queue, round = round.near, {}, nil
    end
end)

return AnimTick
