-- What the mod still holds of a world that is gone.
--
-- IsValid() of an object says true also after the engine has freed it: it reads the freed memory. A module
-- that keeps an actor, a part of one or a widget and asks "is it still there?" after the player has gone to
-- the main menu or into another save is told yes, uses it, and the game crashes, at once or much later.
--
-- So at the moment the engine begins to load another map, everything the mod can reach (its tables and
-- the variables its functions hold) is gone through once, and each object of the world that ends is noted as
-- dead. Core.valid and Core.alive ask here first. Nothing is called on the objects, some of which may be freed
-- already; while playing this costs one look into a table.
local Old = { marked = 0, ms = 0, worlds = 0, ready = false }

local dead = setmetatable({}, { __mode = "k" })
Old.dead = dead

-- Objects found by their path (textures, models, the engine's own) do not belong to a world.
local byPath = {}
function Old.keep(o)
    if type(o) == "userdata" and o.GetAddress then byPath[o:GetAddress()] = true end
end

local WORLDS = { AActor = true, UWorld = true }         -- kinds (UE4SS's names) that always end with their world
local OTHERS = { UObject = true }                       -- components and widgets, but also models and textures

function Old.mark()
    local t0 = os.clock()
    local seen, stack, n, marked = {}, { debug.getregistry() }, 1, 0
    seen[stack[1]] = true
    local function push(v)
        local t = type(v)
        if (t == "table" or t == "function" or t == "userdata") and not seen[v] then
            seen[v] = true
            n = n + 1
            stack[n] = v
        end
    end
    while n > 0 do
        local v = stack[n]
        stack[n] = nil
        n = n - 1
        local t = type(v)
        if t == "table" then
            if v ~= seen and v ~= stack and v ~= dead and v ~= byPath then
                for k, x in next, v do push(k) push(x) end
            end
        elseif t == "function" then
            local i = 1
            while true do
                local name, x = debug.getupvalue(v, i)
                if name == nil then break end
                push(x)
                i = i + 1
            end
        else
            local mt = debug.getmetatable(v)
            local kind = mt and rawget(mt, "__name")
            if not dead[v] and (WORLDS[kind] or (OTHERS[kind] and not byPath[v:GetAddress()])) then
                dead[v] = true
                marked = marked + 1
            end
        end
    end
    Old.marked, Old.ms, Old.worlds = marked, (os.clock() - t0) * 1000, Old.worlds + 1
end

-- `fn` runs right after, with nothing of the old world left to ask
function Old.watch(fn)
    local ok = pcall(RegisterLoadMapPreHook, function()
        local good, e = pcall(Old.mark)
        Old.failed = not good and tostring(e) or nil
        pcall(fn)
    end)
    Old.ready = ok
    return ok
end

return Old
