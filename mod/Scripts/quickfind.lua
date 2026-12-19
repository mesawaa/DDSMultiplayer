-- Objects of the game by their full path, asked from the engine's own table of names.
--
-- UE4SS's StaticFindObject compares the name of every object of the engine: six to ten
-- milliseconds for one that is there and thirty for one that is not. The engine's asset
-- helpers answer the same question in a tenth of a millisecond, for classes, functions and
-- actors of a map as well as for assets, and bring nothing into memory that is not there
-- (IsAssetLoaded is asked first; GetAsset then only hands the object over).
--
-- `wrap(find)` gives a function to use in place of `find` (StaticFindObject). Its first
-- answers are held against the slow search; when one is another object, or the helpers are
-- not as expected, the slow search is used from then on.
--
-- KowloonCity has a copy of this in its own main.lua (its Lua state is its own).

local Quick = { state = "checking", asked = 0 }
local CHECKS, MISSES = 4, 40

function Quick.wrap(find)
    local helpers, nothing = nil, nil
    local agreed, missed = 0, 0
    local rows = {}         -- path -> what the helpers are asked with

    local function valid(o) return o ~= nil and o:IsValid() end

    local function ask(path)
        if not (helpers and helpers:IsValid()) then
            helpers = find("/Script/AssetRegistry.Default__AssetRegistryHelpers")
            if not valid(helpers) then error("no helpers") end
        end
        local row = rows[path]
        if not row then
            local package = path:match("^[^%.]+")
            row = { ObjectPath = FName(path), PackageName = FName(package), PackagePath = FName(package:match("^(.+)/")),
                    AssetName = FName(path:match("([^%./:]+)$")), AssetClass = FName("Object") }
            rows[path] = row
        end
        if helpers:IsAssetLoaded(row) ~= true then return nil end
        local o = helpers:GetAsset(row)
        return valid(o) and o or nil
    end

    return function(path, ...)
        if Quick.state == "off" or type(path) ~= "string" or select("#", ...) ~= 0
            or not (path:sub(1, 6) == "/Game/" or path:sub(1, 8) == "/Engine/") or not path:find("%.[^%./]+$") then
            return find(path, ...)
        end
        local ok, o = pcall(ask, path)
        if not ok then
            Quick.state, Quick.why = "off", tostring(o)
            return find(path)
        end
        Quick.asked = Quick.asked + 1
        if Quick.state == "checking" then
            local slow = find(path)
            if valid(slow) then
                if o and o:GetAddress() == slow:GetAddress() then
                    agreed = agreed + 1
                    if agreed >= CHECKS then Quick.state = "on" end
                elseif o then
                    Quick.state, Quick.why = "off", string.format("%s for %s", o:GetFullName(), path)
                else
                    -- (the slow search also gives what the engine is still bringing in)
                    missed = missed + 1
                    if missed >= MISSES then Quick.state, Quick.why = "off", "nothing for " .. path end
                end
            end
            return slow
        end
        if o then return o end
        -- (what the slow search gives for nothing: an object that is not valid)
        if nothing == nil then nothing = find("/Script/CoreUObject.DDSMPNothing") or false end
        return nothing or nil
    end
end

return Quick
