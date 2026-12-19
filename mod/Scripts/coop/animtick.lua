-- The game's characters that stand at one place (shopkeepers, guards at a door, bodyguards,
-- the lab crew) work out their pose every frame wherever they are, also out of sight on the
-- other side of the map: some two hundred of them in a city. Told to leave the pose alone
-- while nobody sees them (montages still run), they cost nothing there. Those that walk
-- (patrols, passers-by, birds) are left as the game has them.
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

local skelClass = nil
local function apply()
    if not Core.valid(skelClass) then skelClass = StaticFindObject("/Script/Engine.SkeletalMeshComponent") end
    if not Core.valid(skelClass) then return 0 end
    local n = 0
    for _, ch in ipairs(Core.actors("/Script/Engine.Character") or {}) do
        pcall(function()
            if not Core.alive(ch) or not STANDING[ch:GetClass():GetFName():ToString()] then return end
            local parts = Core.callFirst(ch, { "GetComponentsByClass", "K2_GetComponentsByClass" }, skelClass)
            -- (a Lua table of the components, each to be taken out with get())
            for _, part in ipairs(type(parts) == "table" and parts or {}) do
                local comp = part:get()
                -- (the mod's own figures, which a picture camera alone may see, are other classes;
                -- a part the game already lets rest more when unseen is left so)
                if Core.valid(comp) and comp.VisibilityBasedAnimTickOption < ONLY_MONTAGES_UNSEEN then
                    comp.VisibilityBasedAnimTickOption = ONLY_MONTAGES_UNSEEN
                    n = n + 1
                end
            end
        end)
    end
    return n
end

-- once a little after a world is in, and once more later (characters a story step puts in)
local lastPlayer, due = nil, {}
Core.every(5, function()
    local p = Core.player()
    if not p then return end
    local address = p:GetAddress()
    local now = os.clock()
    if address ~= lastPlayer then
        lastPlayer = address
        due = { now + 20, now + 180 }
        return
    end
    if due[1] and now >= due[1] then
        table.remove(due, 1)
        local t = os.clock()
        local n = apply()
        Core.vlog("AnimTick: %d body part(s) of standing characters pose only when seen (%.0f ms)", n, (os.clock() - t) * 1000)
    end
end)

return AnimTick
