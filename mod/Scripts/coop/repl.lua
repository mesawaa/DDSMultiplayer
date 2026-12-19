-- State replication primitives for co-op.
--
-- The game marks every piece of persistent state: each stateful actor carries a
-- RamaSaveComponent listing the variables its save file stores. This module can
--   * export those variables as Unreal property text (written here, type by type),
--   * import such text on the other side through the engine's own ImportText,
--   * name an actor in a way both games agree on (save GUID, else class + position).
-- Higher layers (coop/sync.lua) decide when to send what.

local Core = require("core")
local Net = require("net")

local log, valid = Core.log, Core.valid

local Repl = {}

-- Keys of objects this game destroyed because another game said so (not to be reported back).
Repl.remoteGone = {}

local RAMA_CLASS = "/Script/RamaSaveSystem.RamaSaveComponent"

---------------------------------------------------------------- property text export

local function typeName(prop)
    return prop:GetClass():GetFName():ToString()
end

local function quote(s)
    return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t") .. '"'
end

local function number(v)
    if type(v) ~= "number" then return "0" end
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    if math.type(v) == "integer" or v % 1 == 0 and math.abs(v) < 1e15 then return string.format("%d", v) end
    return string.format("%.9g", v)
end

-- Only assets can be named across machines; references to live actors or widgets cannot.
local function assetPath(obj)
    if not valid(obj) then return "None" end
    local full = obj:GetFullName()
    local class, path = full:match("^(%S+)%s+(.+)$")
    if not path or path:find(":", 1, true) or not (path:find("^/Game/") or path:find("^/Script/") or path:find("^/Engine/")) then
        return nil
    end
    return class .. "'" .. path .. "'"
end

local exporterFor   -- forward

-- element types read by index (see the ArrayProperty exporter)
local SIMPLE = { IntProperty = true, FloatProperty = true, ByteProperty = true, Int64Property = true, UInt32Property = true,
    Int16Property = true, UInt16Property = true, Int8Property = true, DoubleProperty = true, EnumProperty = true,
    BoolProperty = true, StrProperty = true, NameProperty = true, TextProperty = true }

local structExporters = {}

local function structExporter(struct)
    local key = struct:GetFullName()
    local cached = structExporters[key]
    if cached ~= nil then return cached or nil end
    local fields = {}
    local supported = true
    struct:ForEachProperty(function(p)
        local ex = exporterFor(p)
        if not ex then supported = false end
        fields[#fields + 1] = { name = p:GetFName():ToString(), ex = ex }
    end)
    local fn = supported and function(v)
        local parts = {}
        for i, f in ipairs(fields) do
            local text = f.ex(v[f.name])
            if text == nil then return nil end
            -- "()" would import as one default element (engine quirk); a field left out
            -- of the text keeps its default, which for a fresh element is the empty array.
            if text ~= "()" then parts[#parts + 1] = f.name .. "=" .. text end
        end
        return "(" .. table.concat(parts, ",") .. ")"
    end or false
    structExporters[key] = fn
    return fn or nil
end

-- Returns a function value -> text for the property, or nil if the type is unsupported.
exporterFor = function(prop)
    local t = typeName(prop)
    if t == "IntProperty" or t == "FloatProperty" or t == "ByteProperty" or t == "Int64Property"
        or t == "UInt32Property" or t == "Int16Property" or t == "UInt16Property" or t == "Int8Property"
        or t == "DoubleProperty" or t == "EnumProperty" then
        return number
    elseif t == "BoolProperty" then
        return function(v) return v and "True" or "False" end
    elseif t == "StrProperty" or t == "NameProperty" or t == "TextProperty" then
        return function(v) return quote(v:ToString()) end
    elseif t == "ObjectProperty" or t == "ClassProperty" then
        return assetPath
    elseif t == "StructProperty" then
        return structExporter(prop:GetStruct())
    elseif t == "ArrayProperty" then
        local inner = exporterFor(prop:GetInner())
        if not inner then return nil end
        local it = typeName(prop:GetInner())
        if SIMPLE[it] then
            -- (numbers, true/false and texts are read by index: ForEach makes an object per
            -- element, megabytes of garbage a second for the sales manager's lists, and the
            -- Lua collector then took a quarter of a second now and then to clear it)
            local str = it == "StrProperty" or it == "NameProperty" or it == "TextProperty"
            return function(arr)
                local parts = {}
                local ok = pcall(function()
                    for i = 1, arr:GetArrayNum() do
                        local v = arr[i]
                        if str then
                            parts[i] = inner(v)
                        else
                            if type(v) ~= "number" and type(v) ~= "boolean" then error("not a value") end
                            parts[i] = inner(v)
                        end
                    end
                end)
                if not ok then
                    parts = {}
                    local bad = false
                    arr:ForEach(function(_, elem)
                        local text = inner(elem:get())
                        if text == nil then bad = true else parts[#parts + 1] = text end
                    end)
                    if bad then return nil end
                end
                return "(" .. table.concat(parts, ",") .. ")"
            end
        end
        return function(arr)
            local parts, bad = {}, false
            arr:ForEach(function(_, elem)
                local text = inner(elem:get())
                if text == nil then bad = true else parts[#parts + 1] = text end
            end)
            if bad then return nil end
            return "(" .. table.concat(parts, ",") .. ")"
        end
    end
    return nil
end

---------------------------------------------------------------- per-class property tables

local classProps = {}   -- class address -> name -> { prop, export }

local function propsOf(obj)
    local class = obj:GetClass()
    local addr = class:GetAddress()
    local className = class:GetFName():ToString()
    local cached = classProps[addr]
    if cached and cached.class == className then return cached.map end
    local map = {}
    local c = class
    for _ = 1, 12 do
        if not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                local name = p:GetFName():ToString()
                local key = name:lower()
                if not map[key] then
                    local ok, ex = pcall(exporterFor, p)
                    local entry = { prop = p, name = name, export = ok and ex or nil }
                    if ok and ex and typeName(p) == "ArrayProperty" then
                        local oki, inner = pcall(function() return exporterFor(p:GetInner()) end)
                        if oki then
                            entry.inner = inner
                            -- (elements that are numbers or true/false: kept as values, see exportPlain)
                            local okt, it = pcall(function() return typeName(p:GetInner()) end)
                            entry.plain = inner == number or (okt and it == "BoolProperty")
                            -- (a struct element is slow to read: fewer of them are looked at again each time)
                            entry.turn = (okt and it == "StructProperty") and 24 or 160
                        end
                    end
                    map[key] = entry
                end
            end)
        end)
        local ok, super = pcall(function() return c:GetSuperStruct() end)
        if not ok then break end
        c = super
    end
    classProps[addr] = { class = className, map = map }
    return map
end

-- A name of the form "Component.Variable" refers to a variable of one of the actor's
-- components. Returns the object that holds the variable and the variable's own name.
local function resolve(obj, name)
    local comp, var = name:match("^([%w_]+)%.([%w_]+)$")
    -- (a dead object stays out: reading its class is a fault no pcall catches)
    if not comp then return valid(obj) and obj or nil, name end
    local ok, sub = pcall(function() return obj[comp] end)
    if ok and valid(sub) then return sub, var end
    return nil, var
end

-- The names of all variables of obj's class (saved or not).
function Repl.propertyNames(obj)
    local out = {}
    for _, entry in pairs(propsOf(obj)) do out[#out + 1] = entry.name end
    return out
end

-- Arrays that mostly grow (the sales manager keeps one element per order, the quest manager
-- one per task, the phone one per message) are read element by element into a kept list:
-- an export reads only the elements that are new, the first one, the last few and a few
-- more in turn. An element of those that differs from the kept text changed in place and is
-- taken as read; when most of them differ (one was taken out and the rest moved up) the
-- whole array is read again. In a long save the
-- orders alone were 1.1 MB of text, read in full every second. (A change in the middle of
-- a long list is so seen within a few reads: about n / 160 of them, n / 24 for structs.)
Repl.growing = {}       -- lower-case variable name -> true
local growingKept = {}  -- holder address .. ":" .. name -> { n, texts, turn }
local GROWING_MIN, GROWING_TAIL, GROWING_TURN = 48, 6, 24

-- Long arrays of numbers or true/false values: reading the values is quick, writing them out
-- as text is not (a thousand numbers formatted, every second, for each of the sales
-- manager's per-order arrays). The values are kept with their text; the text is written
-- again only when a value changed.
local plainKept = {}    -- holder address .. ":" .. name -> { n, values, text }

function Repl.forgetGrowing() growingKept, plainKept = {}, {} end

local function exportPlain(holder, entry, tail)
    local arr = holder[entry.name]
    local n = arr:GetArrayNum()
    local key = tostring(holder:GetAddress()) .. ":" .. entry.name
    -- (a short array is read whole, and what was kept of it while it was long goes: grown long
    -- again by additions alone, it would be continued from the old values)
    if n < GROWING_MIN then
        plainKept[key] = nil
        return entry.export(arr)
    end
    local kept = plainKept[key]
    -- only appended to since the last read: the kept values stand, the new ones are read
    if tail and kept and kept.text and n >= kept.n then
        if n == kept.n then return kept.text end
        local parts, values, inner = {}, kept.values, entry.inner
        for k = kept.n + 1, n do
            local v = arr[k]
            if type(v) ~= "number" and type(v) ~= "boolean" then parts = nil break end
            local text = inner(v)
            if text == nil then parts = nil break end
            values[k], parts[#parts + 1] = v, text
        end
        if parts then
            kept.text = kept.text:sub(1, -2) .. "," .. table.concat(parts, ",") .. ")"
            kept.n = n
            return kept.text
        end
        kept = nil
        plainKept[key] = nil
    end
    local old = kept and kept.n == n and kept.values or nil
    local values = old and nil or {}
    local i = 0
    local function take(v)
        i = i + 1
        if old then
            if old[i] ~= v then
                values = table.move(old, 1, i - 1, 1, {})
                values[i] = v
                old = nil
            end
        else
            values[i] = v
        end
    end
    -- (by index: no object per element, see the ArrayProperty exporter)
    local byIndex = pcall(function()
        for k = 1, n do
            local v = arr[k]
            if type(v) ~= "number" and type(v) ~= "boolean" then error("not a value") end
            take(v)
        end
    end)
    if not byIndex then
        old = kept and kept.n == n and kept.values or nil
        values, i = old and nil or {}, 0
        arr:ForEach(function(_, elem) take(elem:get()) end)
    end
    if old and i == n then return kept.text end
    if values == nil then values = {} end
    local inner, parts = entry.inner, {}
    for k = 1, i do
        local text = inner(values[k])
        if text == nil then plainKept[key] = nil return nil end
        parts[k] = text
    end
    local text = "(" .. table.concat(parts, ",") .. ")"
    plainKept[key] = { n = i, values = values, text = text }
    return text
end

-- How often a kept list was read whole again, and why (for the profiling rig).
Repl.wholeReads = {}
local function wholeRead(why, name)
    local k = why .. " " .. name
    Repl.wholeReads[k] = (Repl.wholeReads[k] or 0) + 1
end

local function exportGrowing(holder, entry, tail)
    local arr = holder[entry.name]
    local n = arr:GetArrayNum()
    local key = tostring(holder:GetAddress()) .. ":" .. entry.name
    if n < GROWING_MIN then
        growingKept[key] = nil      -- (as in exportPlain)
        return entry.export(arr)
    end
    local kept = growingKept[key]
    -- only appended to since the last read: the kept texts stand, the new elements are read
    if tail and kept and kept.n > 0 and n >= kept.n then
        if n == kept.n and kept.text then return kept.text end
        local texts, inner = kept.texts, entry.inner
        local ok = pcall(function()
            local i = 0
            arr:ForEach(function(index, elem)
                i = i + 1
                if i > kept.n then
                    local text = inner(elem:get())
                    if text == nil then error("unreadable") end
                    texts[i] = text
                end
            end)
            if i ~= n then error("count") end
        end)
        if ok then
            kept.n = n
            kept.text = "(" .. table.concat(texts, ",", 1, n) .. ")"
            return kept.text
        end
        growingKept[key] = nil
        kept = nil
    end
    if not kept or n < kept.n then
        if kept then wholeRead("shorter", entry.name) end
        kept = { n = 0, texts = {}, turn = 0 }
        growingKept[key] = kept
    end
    local again = { [1] = true }
    for i = math.max(1, kept.n - GROWING_TAIL + 1), kept.n do again[i] = true end
    for _ = 1, math.min(entry.turn or GROWING_TURN, kept.n) do
        kept.turn = kept.turn % kept.n + 1
        again[kept.turn] = true
    end
    local inner, texts, old = entry.inner, kept.texts, kept.n
    local bad, i, looked, differ, tailDiffer = false, 0, 0, 0, 0
    local tailFrom = old - GROWING_TAIL + 1
    arr:ForEach(function(_, elem)
        i = i + 1
        if i > old or again[i] then
            local text = inner(elem:get())
            if text == nil then
                bad = true
            else
                if i <= old then
                    looked = looked + 1
                    if texts[i] ~= text then
                        differ = differ + 1
                        if i >= tailFrom then tailDiffer = tailDiffer + 1 end
                    end
                end
                texts[i] = text
            end
        end
    end)
    if bad or i ~= n then
        wholeRead(bad and "unreadable" or "count", entry.name)
        growingKept[key] = nil
        return bad and nil or entry.export(arr)
    end
    -- An element that reads differently changed in place (an order taken or delivered): it
    -- is taken as read. Only when most of the elements looked at differ were they moved
    -- (one taken out of the middle), or half of the last few: then all are read again.
    local shifted = differ > 0 and (differ * 2 > looked or tailDiffer * 2 >= GROWING_TAIL)
    if differ > 0 then kept.text = nil end
    if shifted then
        wholeRead("moved", entry.name)
        growingKept[key] = nil
        return exportGrowing(holder, entry)
    end
    -- (the same text as last time when nothing was added: no new megabyte string every second)
    if n == old and kept.text then return kept.text end
    kept.n = n
    kept.text = "(" .. table.concat(texts, ",", 1, n) .. ")"
    return kept.text
end

-- Drops the kept list of a growing array: its next read takes every element again. For a
-- list that was changed in place, not only added to.
function Repl.forgetKept(obj, name)
    local holder, var = resolve(obj, name)
    local entry = holder and propsOf(holder)[var:lower()] or nil
    if entry then
        local kk = tostring(holder:GetAddress()) .. ":" .. entry.name
        growingKept[kk], plainKept[kk] = nil, nil
    end
end

-- Exports the named variables of obj. Returns name -> text; unsupported or unreadable
-- variables are left out. Names are matched without regard to case, like the game's own
-- save system does (its lists say "quantity" where the property is "Quantity"). `fresh`
-- reads every element again, past the kept lists. `tail` (name -> true): arrays that were only
-- appended to since their last read; their kept elements are taken as they are.
function Repl.export(obj, names, fresh, tail)
    local out = {}
    for _, name in ipairs(names) do
        local holder, var = resolve(obj, name)
        local lower = var:lower()
        local entry = holder and propsOf(holder)[lower] or nil
        if entry and entry.export then
            local ok, text
            if fresh then
                ok, text = pcall(function() return entry.export(holder[entry.name]) end)
            elseif entry.inner and Repl.growing[lower] then
                ok, text = pcall(exportGrowing, holder, entry, tail and tail[name])
            elseif entry.plain then
                ok, text = pcall(exportPlain, holder, entry, tail and tail[name])
            else
                ok, text = pcall(function() return entry.export(holder[entry.name]) end)
            end
            if ok and text ~= nil then out[name] = text end
        end
    end
    return out
end

-- The export leaves an empty array out of a struct's text (see structExporter). ImportText
-- only sets the fields the text names, so a struct that held something kept its old array:
-- a jar another player had emptied still held its drug here, at 0 g. So the arrays the text
-- does not name are emptied first (also those of structs inside the struct).
--
-- The fields a struct's text "(A=1,B=(X=2,Y=(3,4)),C="a,b")" names itself: name -> the
-- text of its value. Only the struct's own fields count: a name inside a field's value (a
-- struct in the struct, a string) is not one of them, nor is a field whose name merely
-- ends like another's ("Mix=" in "SubMix=").
local function structFields(text)
    local out = {}
    if type(text) ~= "string" or text:sub(1, 1) ~= "(" then return out end
    local depth, inQuote, start = 0, false, 2
    local i, n = 2, #text
    local function field(to)
        local name, value = text:sub(start, to):match("^%s*([^=]+)=(.*)$")
        if name then out[name] = value end
    end
    while i <= n do
        local c = text:sub(i, i)
        if inQuote then
            if c == "\\" then i = i + 1 elseif c == '"' then inQuote = false end
        elseif c == '"' then
            inQuote = true
        elseif c == "(" then
            depth = depth + 1
        elseif c == ")" then
            if depth == 0 then break end      -- the end of this struct
            depth = depth - 1
        elseif c == "," and depth == 0 then
            field(i - 1)
            start = i + 1
        end
        i = i + 1
    end
    field(i - 1)
    return out
end

local function clearUnnamedArrays(struct, value, text)
    local named = structFields(text)
    struct:ForEachProperty(function(p)
        local name = p:GetFName():ToString()
        local t = typeName(p)
        local inner = named[name]
        if t == "ArrayProperty" and inner == nil then
            pcall(function() value[name]:Empty() end)
        elseif t == "StructProperty" and inner ~= nil then
            pcall(clearUnnamedArrays, p:GetStruct(), value[name], inner)
        end
    end)
end

-- Sets variables of obj from name -> text. Returns how many were applied. `grown` (name ->
-- text): arrays whose new text is this game's own with elements added at the end; what a kept
-- list holds of those stays true.
function Repl.import(obj, values, grown)
    local applied = 0
    for name, text in pairs(values) do
        local holder, var = nil, nil
        if type(name) == "string" then holder, var = resolve(obj, name) end
        local entry = holder and propsOf(holder)[var:lower()] or nil
        if entry and type(text) == "string" then
            local ok, e = pcall(function()
                if text == "()" then
                    holder[entry.name]:Empty()   -- importing "()" would leave one default element
                else
                    if typeName(entry.prop) == "StructProperty" and text:sub(1, 1) == "(" then
                        clearUnnamedArrays(entry.prop:GetStruct(), holder[entry.name], text)
                    end
                    -- 2 = PPF_Delimited: top-level strings are quoted like nested ones
                    entry.prop:ImportText(text, entry.prop:ContainerPtrToValuePtr(holder), 2, holder)
                end
            end)
            if ok then applied = applied + 1 else log("Import of %s failed: %s", name, tostring(e)) end
            -- (a kept list looks at a few old elements per read: what was just written in
            -- place could stay unseen for many reads)
            local kk = tostring(holder:GetAddress()) .. ":" .. entry.name
            if not (ok and grown and grown[name] == text) then growingKept[kk], plainKept[kk] = nil, nil end
        end
    end
    if applied > 0 and Repl.onImport then pcall(Repl.onImport, obj) end
    return applied
end

-- Imports text into one variable exactly as given (also works for maps and sets).
function Repl.importRaw(obj, name, text)
    if not valid(obj) then return false end
    local entry = propsOf(obj)[name:lower()]
    if not entry then return false end
    return pcall(function() entry.prop:ImportText(text, entry.prop:ContainerPtrToValuePtr(obj), 2, obj) end)
end

---------------------------------------------------------------- save component helpers

local ramaClass = nil

function Repl.ramaComponent(actor)
    if not valid(ramaClass) then ramaClass = StaticFindObject(RAMA_CLASS) end
    local comp = actor:GetComponentByClass(ramaClass)
    if valid(comp) then return comp end
    return nil
end

local varListCache = {}   -- class address -> list of saved variable names

-- Components that keep saved state of their own. Each lists its variables in "RamaVars".
-- What a container holds lives in its inventory component, not on the container itself.
local STATEFUL_COMPONENTS = { "InventoryComponent" }

-- The variables the game's save system stores for this actor.
function Repl.savedVars(actor)
    local class = actor:GetClass()
    local addr = class:GetAddress()
    local className = class:GetFName():ToString()
    local cached = varListCache[addr]
    if cached and cached.class == className then return cached.list end
    local list = {}
    local comp = Repl.ramaComponent(actor)
    if comp then
        local seen = {}
        comp.RamaSave_OwningActorVarsToSave:ForEach(function(_, e)
            local name = e:get():ToString()
            if not seen[name] then
                seen[name] = true
                list[#list + 1] = name
            end
        end)
    end
    if comp then
        for _, compName in ipairs(STATEFUL_COMPONENTS) do
            pcall(function()
                local sub = actor[compName]
                if not valid(sub) then return end
                sub.RamaVars:ForEach(function(_, e)
                    local name = compName .. "." .. e:get():ToString()
                    if not list.seen then list.seen = {} end
                    if not list.seen[name] then
                        list.seen[name] = true
                        list[#list + 1] = name
                    end
                end)
            end)
        end
        list.seen = nil
    end
    -- An actor that is still being set up has no save component yet; ask again later.
    if comp then varListCache[addr] = { class = className, list = list } end
    return list
end

---------------------------------------------------------------- actor identity

local keyOf = setmetatable({}, { __mode = "k" })   -- address -> key (per world)
local forcedKey = {}    -- address -> key given by Repl.adopt (objects created during play)
local byKey = {}
local entries = {}      -- list of { actor, key, class, x, y, z } from the last scan
local registryWorld = nil
local lastScan = 0

local function positionKey(actor)
    local loc = actor:K2_GetActorLocation()
    return string.format("%s@%d,%d,%d", actor:GetClass():GetFName():ToString(),
        math.floor(loc.X + 0.5), math.floor(loc.Y + 0.5), math.floor(loc.Z + 0.5))
end

-- A name for the actor that is the same in both games: the save system's persistent GUID
-- when it has one, else class and position (level-placed actors do not move).
function Repl.key(actor)
    local addr = actor:GetAddress()
    local forced = forcedKey[addr]
    if forced then return forced end
    local cached = keyOf[addr]
    if cached then return cached end
    local key
    local comp = Repl.ramaComponent(actor)
    if comp then
        local g = comp.RamaSave_PersistentActorUniqueID
        if g.A ~= 0 or g.B ~= 0 or g.C ~= 0 or g.D ~= 0 then
            key = string.format("g:%x-%x-%x-%x", g.A & 0xFFFFFFFF, g.B & 0xFFFFFFFF, g.C & 0xFFFFFFFF, g.D & 0xFFFFFFFF)
        end
    end
    key = key or ("p:" .. positionKey(actor))
    keyOf[addr] = key
    return key
end

-- The key an actor has by itself (what a game that loads it from a save calls it),
-- whatever key it was given during play.
function Repl.naturalKey(actor)
    local comp = Repl.ramaComponent(actor)
    if comp then
        local g = comp.RamaSave_PersistentActorUniqueID
        if g.A ~= 0 or g.B ~= 0 or g.C ~= 0 or g.D ~= 0 then
            return string.format("g:%x-%x-%x-%x", g.A & 0xFFFFFFFF, g.B & 0xFFFFFFFF, g.C & 0xFFFFFFFF, g.D & 0xFFFFFFFF)
        end
    end
    return "p:" .. positionKey(actor)
end

-- The actors that were given a key during play: a flat list natural key, given key, ...
function Repl.aliases()
    local out = {}
    for key, actor in pairs(byKey) do
        if key:sub(1, 2) == "d:" and Core.alive(actor) and forcedKey[actor:GetAddress()] == key then
            local ok, natural = pcall(Repl.naturalKey, actor)
            if ok and natural then out[#out + 1], out[#out + 2] = natural, key end
        end
    end
    return out
end

local missing = {}      -- key -> when a rescan last failed to find it
local staged = nil      -- a regular rescan under way: { comps, i, byKey, entries, keyOf, late }

local function rescan()
    local started = Core.profile and os.clock()
    byKey, entries = {}, {}
    keyOf = setmetatable({}, { __mode = "k" })
    local comps = FindAllOf("RamaSaveComponent") or {}
    for _, comp in ipairs(comps) do
        pcall(function()
            local owner = comp:GetOwner()
            if Core.alive(owner) then
                local key = Repl.key(owner)
                local loc = owner:K2_GetActorLocation()
                byKey[key] = owner
                entries[#entries + 1] = { actor = owner, key = key, class = owner:GetClass():GetFName():ToString(),
                    x = loc.X, y = loc.Y, z = loc.Z, address = owner:GetAddress() }
            end
        end)
    end
    lastScan = os.clock()
    staged = nil
    if started then Core.mark("registry rescan (" .. #entries .. " objects)", os.clock() - started) end
    return #entries
end

-- A rescan takes a tenth of a second or more: a stall each time. The regular one is done
-- over several ticks: the search for the components and their owners in one, then a slice
-- of the owners per tick into a new list, which takes the old one's place at the end.
-- (The list is never walked between scans, and nothing found is kept from one tick to a
-- later one but actors that were alive then: an object can be freed memory after the
-- engine's next clean-up, and touching it there crashes the game.)
local AGAIN = 90             -- s between regular rescans
local SLICE = 150            -- components per tick in a regular rescan

-- one slice of the regular rescan; true when it is over
local function stageStep()
    local s = staged
    local started = Core.profile and os.clock()
    if not s.comps then
        -- (the owners are taken in the same tick: a component held over to a later tick
        -- could be one already destroyed, and freed by the engine's clean-up meanwhile)
        s.comps = {}
        for _, comp in ipairs(FindAllOf("RamaSaveComponent") or {}) do
            pcall(function()
                local owner = comp:GetOwner()
                if Core.alive(owner) then s.comps[#s.comps + 1] = owner end
            end)
        end
        if started then Core.mark("registry rescan: search", os.clock() - started) end
        return false
    end
    -- A load or a way back to the menu between two slices frees every owner found: the
    -- scan is given up when the player is not the one it started with.
    local player = Core.player()
    if not player or s.epoch ~= Core.epoch or player:GetAddress() ~= s.player then
        staged = nil
        return false
    end
    local last = math.min(#s.comps, s.i + SLICE - 1)
    for i = s.i, last do
        pcall(function()
            local owner = s.comps[i]
            if Core.alive(owner) then
                local address = owner:GetAddress()
                local key = forcedKey[address] or s.keyOf[address]
                if not key then
                    keyOf[address] = nil
                    key = Repl.key(owner)
                    s.keyOf[address] = key
                end
                local loc = owner:K2_GetActorLocation()
                s.byKey[key] = owner
                s.entries[#s.entries + 1] = { actor = owner, key = key, class = owner:GetClass():GetFName():ToString(),
                    x = loc.X, y = loc.Y, z = loc.Z, address = address }
            end
        end)
    end
    s.i = last + 1
    if started then Core.mark("registry rescan: slice", os.clock() - started) end
    if s.i <= #s.comps then return false end
    -- what was given a key while this ran (by Repl.adopt)
    local have = {}
    for _, e in ipairs(s.entries) do have[e.address] = e end
    for _, e in ipairs(s.late) do
        if not have[e.address] then
            s.entries[#s.entries + 1] = e
            s.byKey[e.key] = e.actor
            have[e.address] = e
        end
    end
    for address, key in pairs(forcedKey) do
        local e = have[address]
        if e and e.key ~= key then
            e.key = key
            s.byKey[key] = e.actor
        end
    end
    byKey, entries = s.byKey, s.entries
    keyOf = setmetatable(s.keyOf, { __mode = "k" })
    lastScan = os.clock()
    staged = nil
    return true
end

Core.onTick(function()
    if #entries == 0 then return end
    if staged then
        local ok, e = pcall(stageStep)
        if not ok then
            staged = nil
            Core.log("Registry: the rescan failed: %s", tostring(e))
        end
    elseif os.clock() - lastScan > AGAIN then
        local player = Core.player()
        if player then staged = { i = 1, byKey = {}, entries = {}, keyOf = {}, late = {}, player = player:GetAddress(), epoch = Core.epoch } end
    end
end)

-- Gives an actor created during play the key both games agreed on, and makes it known
-- to the registry right away.
function Repl.adopt(actor, key)
    local address = actor:GetAddress()
    forcedKey[address] = key
    byKey[key] = actor
    missing[key] = nil
    -- an actor the registry knows already (one loaded from a save) just changes its name
    for _, e in ipairs(entries) do
        local same = false
        pcall(function() same = e.actor:GetAddress() == address end)
        if same then
            e.key = key
            return
        end
    end
    local loc = actor:K2_GetActorLocation()
    local e = { actor = actor, key = key, class = actor:GetClass():GetFName():ToString(),
        x = loc.X, y = loc.Y, z = loc.Z, address = address }
    entries[#entries + 1] = e
    -- (a rescan under way may have searched before this actor was made)
    if staged then staged.late[#staged.late + 1] = e end
end

-- Splits the text of an array property "(a,b,(c,d),"e,f")" into its element texts.
function Repl.splitArray(text)
    local out = {}
    if type(text) ~= "string" or #text < 2 or text == "()" then return out end
    -- (jumps from one bracket, comma or quote to the next: a long text went character by
    -- character before, a sixth of a second for the sales manager's orders)
    local find, byte = string.find, string.byte
    local depth, start = 0, 2
    local i, n = 2, #text - 1
    while true do
        local j = find(text, '[(),"]', i)
        if not j or j > n then break end
        local c = byte(text, j)
        if c == 34 then
            -- a quoted string: to its closing quote (a backslash escapes the next character)
            local k = j + 1
            while true do
                local q = find(text, '["\\]', k)
                if not q then k = n + 1 break end
                if byte(text, q) == 92 then k = q + 2 else k = q + 1 break end
            end
            i = k
        else
            if c == 40 then
                depth = depth + 1
            elseif c == 41 then
                depth = depth - 1
            elseif depth == 0 then
                out[#out + 1] = text:sub(start, j - 1)
                start = j + 1
            end
            i = j + 1
        end
    end
    out[#out + 1] = text:sub(start, n)
    return out
end

function Repl.joinArray(elements)
    return "(" .. table.concat(elements, ",") .. ")"
end

-- Every actor with saved state found by the last scan (rescans when stale).
-- (maxAge is not used any more: the list is scanned anew every AGAIN seconds over several ticks)
function Repl.registry(maxAge)
    if #entries == 0 then rescan() end
    return entries
end

-- Finds the local actor for a key, rescanning the world when it is not known yet. A key
-- that a rescan did not find is not searched for again: a rescan walks every saved object of
-- the world (0.2 to 0.7 s), and the same thing can stand a little apart in two games (a
-- phone of the Kowloon addon: its key differs, and the other game asked for it every few
-- seconds). Should it turn up later, the regular rescan (AGAIN) takes it in.
function Repl.find(key)
    local actor = byKey[key]
    if Core.alive(actor) then return actor end
    local now = os.clock()
    if (#entries == 0 or now - lastScan > 3) and not missing[key] then
        rescan()
        actor = byKey[key]
        if Core.alive(actor) then
            missing[key] = nil
            return actor
        end
        missing[key] = now
    end
    return nil
end

-- The local actor for a key if the registry has it (never searches).
function Repl.known(key)
    local actor = byKey[key]
    if Core.alive(actor) then return actor end
    return nil
end

-- Singletons (managers) are found by class instead of key.
local singletons = {}
function Repl.singleton(className)
    local obj = singletons[className]
    if Core.alive(obj) then return obj end
    obj = Core.find(className)
    singletons[className] = obj
    return obj
end

-- Call when a new world has been loaded.
function Repl.reset()
    byKey, singletons, lastScan, entries, forcedKey = {}, {}, 0, {}, {}
    keyOf = setmetatable({}, { __mode = "k" })
    missing, staged = {}, nil
    -- what was learned about the classes of the world before goes too: after a load a
    -- class can be another object at the same address
    classProps = {}
end

function Repl.rescan() return rescan() end

---------------------------------------------------------------- big messages

-- A text too long for one frame: written once, and sent as a file to each of `targets`.
local function sendBig(text, targets)
    local path = Net.ipcDir() .. "/out_" .. tostring(os.clock()):gsub("%.", "") .. "_" .. tostring(math.random(1e6)) .. ".json"
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(text)
    f:close()
    for _, id in ipairs(targets) do Net.sendFile("big", path, id) end
    Core.after(30, function() os.remove(path) end)
    return true
end

-- Like Net.send, but payloads too large for one frame travel as a file.
-- The same message to several players: put into words once.
function Repl.sendMany(messageType, data, targets)
    if #targets == 0 then return end
    if #targets == 1 then return Repl.send(messageType, data, targets[1]) end
    data.t = messageType
    local text = Net.json.encode(data)
    if #text <= 2400 then
        for _, id in ipairs(targets) do Net.command("MSG " .. id .. " " .. text) end
        return true
    end
    sendBig(text, targets)
    return true
end

function Repl.send(messageType, data, target)
    data.t = messageType
    local text = Net.json.encode(data)
    if #text <= 2400 then
        return Net.command("MSG " .. (target or "*") .. " " .. text)
    end
    return sendBig(text, { target or "*" })
end

local bigHandlers = {}

-- Registers a handler that receives the message whether it came small or as a file.
function Repl.on(messageType, fn)
    bigHandlers[messageType] = fn
    Net.on(messageType, fn)
end

Net.onFile("big", function(sender, path)
    local f = io.open(path, "rb")
    if not f then return end
    local text = f:read("a")
    f:close()
    local data = Net.json.decode(text)
    if type(data) ~= "table" or not bigHandlers[data.t] then return end
    bigHandlers[data.t](sender, data, Net.name(sender))
end)

return Repl
