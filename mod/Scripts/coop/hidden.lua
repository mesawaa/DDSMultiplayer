-- DDS Multiplayer (co-op): pieces of the game's own map that are put away.
--
-- A few things of the map stand where they should not (a bush outside a hideout's wall that grows
-- through it into the room). Each entry of Hidden.LIST names the class of such an actor and the
-- place it stands at; while the player is near, the actor is hidden and can be walked through.
-- Every game does this for itself: nothing is sent.
--
-- The actor is looked up anew every time and never kept: the game makes the city's actors again
-- when a save is loaded from inside a game, and an actor that went with its level is not asked
-- anything again.

local Core = require("core")
local World = require("coop.world")

local log = Core.log

local GEN = (rawget(_G, "DDSMP_HIDDEN_GEN") or 0) + 1
_G.DDSMP_HIDDEN_GEN = GEN
local function live() return rawget(_G, "DDSMP_HIDDEN_GEN") == GEN end

local Hidden = {}

-- class (its path: the actors are asked from the world's own list), place (x, y), and what it is
Hidden.LIST = {
    { cls = "/Game/Interactive/ActiveBushes/ActiveBush_Fall03.ActiveBush_Fall03_C", x = 16606, y = -22947, what = "the bush that grows into the Commune's small shop" },
}
Hidden.NEAR = 6000          -- looked for while the player is this near
Hidden.EVERY = 4            -- seconds between looks
Hidden.count = 0            -- how many times a piece was put away

local said = {}

local function look()
    local player = World.player()
    if not player or World.joining or World.gone then return end
    local at = nil
    pcall(function() at = player:K2_GetActorLocation() end)
    if not at then return end
    for i, h in ipairs(Hidden.LIST) do
        if math.abs(at.X - h.x) < Hidden.NEAR and math.abs(at.Y - h.y) < Hidden.NEAR then
            for _, a in ipairs(Core.actors(h.cls) or {}) do
                if a:IsValid() then
                    local l = a:K2_GetActorLocation()
                    if math.abs(l.X - h.x) < 40 and math.abs(l.Y - h.y) < 40 and a.bHidden ~= true then
                        a:SetActorHiddenInGame(true)
                        a:SetActorEnableCollision(false)
                        Hidden.count = Hidden.count + 1
                        if not said[i] then
                            said[i] = true
                            log("Hidden: %s is put away", h.what)
                        end
                    end
                end
            end
        end
    end
end

Core.every(Hidden.EVERY, function()
    if not live() then return end
    local ok, err = pcall(look)
    if not ok and not said.err then
        said.err = true
        log("Hidden: %s", tostring(err))
    end
end)

function Hidden.shutdown() end

return Hidden
