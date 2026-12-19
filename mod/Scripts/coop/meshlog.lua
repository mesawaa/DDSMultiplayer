-- The last model that was set on anything, kept in a file.
--
-- A call into the game on an object the game has already freed ends the game inside the
-- engine's SetStaticMesh, and the crash report does not say who called. So every such call
-- made through the engine's script path is noted before it runs: which of the mod's timers,
-- tickers or hooks was running (Core.running), then the component and the model. The file
-- holds the latest such call only; at the start of the game the file of the game before is kept
-- as last_mesh_call_prev.txt, which after a crash names the caller.

local Core = require("core")

local MeshLog = { n = 0 }

local function folder()
    local f = Core.logFile or ""
    return f:match("^(.*)[/\\][^/\\]*$") or "."
end

local names = setmetatable({}, { __mode = "k" })
local function who()
    local fn = Core.running
    if not fn then return "none of the mod's timers, tickers or hooks (the game itself, or another mod)" end
    local n = names[fn]
    if not n then
        n = "?"
        pcall(function() local i = debug.getinfo(fn, "S") n = i.short_src .. ":" .. i.linedefined end)
        names[fn] = n
    end
    return n
end

-- (the log's folder is known only after the modules are loaded: the file is set up at the first call)
local path = nil
local function setUp()
    if not Core.logFile then return false end
    path = folder() .. "/last_mesh_call.txt"
    pcall(function()
        local f = io.open(path, "rb")
        if not f then return end
        local text = f:read("a")
        f:close()
        local out = io.open(folder() .. "/last_mesh_call_prev.txt", "wb")
        if out then out:write(text) out:close() end
    end)
    Core.log("MeshLog: the last model set is kept in %s", path)
    return true
end

-- The file stays open and is written over from its start at every call (three short lines, each
-- padded to a fixed width and given to the system at once): a few microseconds a call, also while
-- a city streams in with dozens of calls a second.
local file = nil
local function line(text, width)
    if #text < width then text = text .. string.rep(" ", width - #text) end
    return text .. "\n"
end
local UNREAD = line("component: (being read)", 260) .. line("model: (not read yet)", 200)
local function note(self, mesh)
    if not path and not setUp() then return end
    if not file then
        file = io.open(path, "wb")
        if not file then return end
    end
    MeshLog.n = MeshLog.n + 1
    file:seek("set", 0)
    -- (the names last: reading one of a freed object can itself end the game, and the line above is written by then)
    file:write(line(os.date("%Y-%m-%d %H:%M:%S") .. " call " .. MeshLog.n .. ", running: " .. who(), 160), UNREAD)
    file:flush()
    local c, m = "?", "?"
    pcall(function() c = self:get():GetFullName() end)
    pcall(function() local o = mesh:get() m = (o and o:IsValid()) and o:GetFullName() or "none" end)
    file:seek("set", 161)
    file:write(line("component: " .. c, 260), line("model: " .. m, 200))
    file:flush()
end

---------------------------------------------------------------- the last step
--
-- A second file, last_step.txt (the one of the game before: last_step_prev.txt): its first
-- line says which of the mod's timers, tickers or hooks is running right now, or that none
-- is (the game's own turn); the lines after it are the last things asked of a screen
-- (MeshLog.crumb), newest last. After a crash the file says whether the game ended inside
-- the mod, where, and what the player had just done.
MeshLog.STEPS = Core.config.StepLog ~= false

local stepFile, stepTried = nil, false
local crumbs = {}
local CRUMBS, WIDTH, LOAD_WIDTH = 10, 150, 260

local function pad(text, width)
    text = text:gsub("[\r\n]", " ")
    if #text > width then text = text:sub(1, width) end
    return text .. string.rep(" ", width - #text) .. "\n"
end

local function stepSetUp()
    if stepFile or stepTried or not Core.logFile then return stepFile ~= nil end
    stepTried = true
    local p = folder() .. "/last_step.txt"
    pcall(function()
        local f = io.open(p, "rb")
        if not f then return end
        local text = f:read("a")
        f:close()
        local out = io.open(folder() .. "/last_step_prev.txt", "wb")
        if out then out:write(text) out:close() end
    end)
    stepFile = io.open(p, "wb")
    if stepFile then
        stepFile:write(pad("", WIDTH))
        stepFile:write(pad("", LOAD_WIDTH))
        for _ = 1, CRUMBS do stepFile:write(pad("", WIDTH)) end
        stepFile:flush()
    end
    return stepFile ~= nil
end

local lastRun = false
local function onRun(fn)
    if fn == lastRun then return end
    lastRun = fn
    if not stepFile and not stepSetUp() then return end
    stepFile:seek("set", 0)
    stepFile:write(pad(fn and ("running: " .. who()) or "running: none of the mod's (the game's own turn)", WIDTH))
    stepFile:flush()
end

function MeshLog.crumb(fmt, ...)
    if not MeshLog.STEPS then return end
    local ok, text = pcall(string.format, fmt, ...)
    if not ok then text = tostring(fmt) end
    crumbs[#crumbs + 1] = os.date("%H:%M:%S ") .. text .. "  [" .. who():gsub("^.*[/\\]", "") .. "]"
    if #crumbs > CRUMBS then table.remove(crumbs, 1) end
    if not stepFile and not stepSetUp() then return end
    stepFile:seek("set", WIDTH + 1 + LOAD_WIDTH + 1)
    for i = 1, CRUMBS do stepFile:write(pad(crumbs[i] or "", WIDTH)) end
    stepFile:flush()
end
Core.crumb = MeshLog.crumb

-- The second line: the asset being loaded right now, or the last one loaded. (Loading is the
-- one call of the mod's that runs long inside the engine.)
if MeshLog.STEPS and type(LoadAsset) == "function" then
    local real = LoadAsset
    local loads = 0
    LoadAsset = function(path, ...)
        loads = loads + 1
        local n = loads
        if stepFile or stepSetUp() then
            stepFile:seek("set", WIDTH + 1)
            stepFile:write(pad(os.date("%H:%M:%S") .. " LOADING " .. n .. ": " .. tostring(path) .. "  [" .. who():gsub("^.*[/\\]", "") .. "]", LOAD_WIDTH))
            stepFile:flush()
        end
        local out = table.pack(real(path, ...))
        if stepFile then
            stepFile:seek("set", WIDTH + 1 + 9)
            stepFile:write("loaded  ")
            stepFile:flush()
        end
        return table.unpack(out, 1, out.n)
    end
end

-- (the first line costs a write to the disk for every timer, ticker and hook, a third of the
-- frame rate: only with StepLogAll; the steps asked of a screen are always kept)
MeshLog.onRunFn = onRun
if MeshLog.STEPS and Core.config.StepLogAll == true then Core.onRun = onRun end

local ok, e = pcall(RegisterHook, "/Script/Engine.StaticMeshComponent:SetStaticMesh", note, function() end)
if not ok then Core.log("MeshLog: no hook: %s", tostring(e)) end

return MeshLog
