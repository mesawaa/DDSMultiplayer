-- DDS Scout, build mode: the catalog. Every static mesh of the game (catalog.txt, made by
-- catalog.py from the game's pak) as a card with a picture, by group or found by a search;
-- a click on a card puts that mesh into the hand.
--
-- The screen is made the way the co-op mod's screens are: the game's shop filter tab is
-- both the container and the button, the fonts come from a shop item card. Its widgets are
-- made anew every time it opens, and every reference to them is dropped in the same call
-- that takes the screen away (a call on a widget the engine has destroyed crashes the game).
--
-- The pictures are taken in little studios far below the map, one per card of a page: a
-- camera that sees nothing but its own mesh and a grey wall, and three lamps. Every mesh is
-- shown at one size, whatever its real size (that is written under the picture), and the
-- camera stands just far enough back for the whole mesh to fit.

return function(S, B)

local U = S.util
local valid, alive = U.valid, U.alive

local C = {}
C.config = {
    Rows = 3,
    CardWidth = 190,       -- about: the cards are made as wide as fills the room
    Gap = 18,
    ListWidth = 330,       -- the column of groups
    Resolution = 256,      -- of a picture
    Size = 60,             -- every mesh is shown this big (half its longest side)
    Depth = 6000,          -- how far below the map the studios are
    Spacing = 2000,        -- from one studio to the next
    Retakes = { 0.4, 1.2, 2.5, 5 },   -- seconds: pictures taken again while textures stream in
    LoadBudget = 0.012,    -- seconds of loading meshes per frame
}

local TAB = "/Game/GUI/EquipmentShopping/EquipmentShopCatFilter.EquipmentShopCatFilter_C"
local ITEM = "/Game/GUI/EquipmentShopping/equipmentShopItemWidget.equipmentShopItemWidget_C"
local CLICK = TAB .. ":BndEvt__btnShowFunctional_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature"
local VISIBLE, COLLAPSED, HIDDEN, NO_HIT, SELF_NO_HIT = 0, 1, 2, 3, 4
local BUTTON_INSET = 10.5        -- the empty room at either side of the game's button

local WHITE = { R = 1, G = 1, B = 1, A = 1 }
local GREY = { R = 0.55, G = 0.55, B = 0.55, A = 1 }
local GREEN = { R = 0.3, G = 0.85, B = 0.2, A = 1 }
local RED = { R = 0.85, G = 0.1, B = 0.1, A = 1 }
local PANEL = { R = 0, G = 0, B = 0, A = 0.9 }
local BAR = { R = 0, G = 0, B = 0, A = 1 }
local CARD = { R = 0, G = 0, B = 0, A = 1 }
local FRAME_HOVER = { R = 0.6, G = 0.6, B = 0.6, A = 1 }
local FIELD = { R = 0.025, G = 0.025, B = 0.025, A = 1 }
local ROW_HOVER = { R = 0.12, G = 0.12, B = 0.12, A = 1 }
local CLEAR = { R = 0, G = 0, B = 0, A = 0 }
local MARK_HOVER = { R = 0.55, G = 1, B = 0.45, A = 1 }
local TICK_OFF = { R = 0.1, G = 0.1, B = 0.1, A = 1 }
local TICK_EDGE = { R = 0.45, G = 0.45, B = 0.45, A = 1 }
local BLANK = { R = 0, G = 0, B = 0, A = 1 }

-- the studio: the camera looks a little down, from the front left
local PITCH, YAW, FOV = -15, 35, 30
local LAMPS = { { -300, -160, 250, 60000, 900 }, { -250, 230, 120, 30000, 900 }, { -40, 0, 380, 14000, 800 } }
local WALL_BEHIND = 260

---------------------------------------------------------------- the list of meshes

local entries, groups, byPath = nil, nil, nil
local SPECIAL = { { id = "models", label = "MY MODELS" }, { id = "recent", label = "RECENT" }, { id = "layout", label = "IN THIS LAYOUT" },
    { id = "marked", label = "MARKED" }, { id = "hidden", label = "HIDDEN" }, { id = "all", label = "ALL" } }

local function pretty(name)
    local s = name:gsub("^[Ss][Mm]_", ""):gsub("_", " ")
    return s
end

local function readList()
    if entries then return true end
    local f = io.open(S.dir .. "/catalog.txt", "r")
    if not f then
        S.say("catalog.txt is missing from " .. S.dir, 6)
        return false
    end
    local list, gs, paths, byLabel = {}, {}, {}, {}
    for line in f:lines() do
        if line:sub(1, 1) ~= "#" then
            local label, path = line:match("^([^\t]+)\t([^\t\r]+)")
            if label then
                local name = path:match("%.([^%./]+)$") or path
                local e = { path = path, name = name, show = pretty(name), group = label }
                e.key = (path .. " " .. e.show .. " " .. label):lower()
                list[#list + 1] = e
                paths[path] = e
                local g = byLabel[label]
                if not g then
                    g = { id = "g:" .. label, label = label, items = {} }
                    byLabel[label] = g
                    gs[#gs + 1] = g
                end
                g.items[#g.items + 1] = e
            end
        end
    end
    f:close()
    entries, groups, byPath = list, gs, paths
    return true
end

-- (a mesh of a layout or of the recent list that the catalog does not have)
local function entryOf(path)
    local e = byPath[path]
    if e then return e end
    local name = path:match("%.([^%./]+)$") or path
    e = { path = path, name = name, show = pretty(name), group = "?", key = path:lower() }
    byPath[path] = e
    return e
end

-- A model of one's own: its path names it, and changes when it is saved again (a new picture).
local function modelEntry(name)
    local e = { path = "model:" .. name .. ":" .. (B.modelStamp[name] or 0), name = name, show = name, group = "MY MODELS", model = name }
    e.key = ("model " .. name):lower()
    return e
end

---------------------------------------------------------------- one's own lists

-- The tick on a card marks it; marked meshes can be hidden from the catalog or put into
-- groups of one's own. All three are kept in catalog_user.json in the mod's folder;
-- catalog_lists.txt beside it says the same in plain lines (name, game group, path) and is
-- written again at every change. A hidden mesh is left out of ALL, the game's groups and the
-- search; HIDDEN lists them. Models of one's own are not marked.
local mine = nil          -- { marked = set, hidden = set, groups = { { name, set } } }
local hiddenVersion = 0   -- counts changes to the hidden set (for the lists made without them)

local function newSet() return { list = {}, has = {} } end
local function setAdd(set, path)
    if set.has[path] then return false end
    set.has[path] = true
    set.list[#set.list + 1] = path
    return true
end
-- (several at once: the list is made again once)
local function setRemove(set, paths)
    local n = 0
    for _, p in ipairs(paths) do
        if set.has[p] then
            set.has[p] = nil
            n = n + 1
        end
    end
    if n > 0 then
        local keep = {}
        for _, p in ipairs(set.list) do if set.has[p] then keep[#keep + 1] = p end end
        set.list = keep
    end
    return n
end

local function userPath() return S.dir .. "/catalog_user.json" end
local function listsPath() return S.dir .. "/catalog_lists.txt" end

local function loadMine()
    if mine then return mine end
    mine = { marked = newSet(), hidden = newSet(), groups = {} }
    local text = B.readFile(userPath())
    if not text or text:match("^%s*$") then return mine end
    local ok, data = pcall(B.json.decode, text)
    if not ok or type(data) ~= "table" then
        -- kept aside, so the next save does not throw it away
        B.writeFile(S.dir .. "/catalog_user.bad.json", text)
        S.log("catalog: catalog_user.json could not be read (%s); kept as catalog_user.bad.json", tostring(data))
        return mine
    end
    local function paths(t, set)
        for _, p in ipairs(type(t) == "table" and t or {}) do if type(p) == "string" and p ~= "" then setAdd(set, p) end end
    end
    paths(data.marked, mine.marked)
    paths(data.hidden, mine.hidden)
    for _, g in ipairs(type(data.groups) == "table" and data.groups or {}) do
        if type(g) == "table" and type(g.name) == "string" and g.name ~= "" then
            local set = newSet()
            paths(g.meshes, set)
            mine.groups[#mine.groups + 1] = { name = g.name, set = set }
        end
    end
    return mine
end

local function saveMine()
    local m = mine
    if not m then return false end
    local J = B.json
    local function array(list, indent)
        if #list == 0 then return "[]" end
        local out = {}
        for i, p in ipairs(list) do out[i] = indent .. "  " .. J.encode(p) end
        return "[\n" .. table.concat(out, ",\n") .. "\n" .. indent .. "]"
    end
    local gs = {}
    for _, g in ipairs(m.groups) do
        gs[#gs + 1] = '    {"name": ' .. J.encode(g.name) .. ', "meshes": ' .. array(g.set.list, "    ") .. "}"
    end
    local text = '{"version": 1,\n"marked": ' .. array(m.marked.list, "") .. ',\n"hidden": ' .. array(m.hidden.list, "")
        .. ',\n"groups": ' .. (#gs > 0 and ("[\n" .. table.concat(gs, ",\n") .. "\n]") or "[]") .. "\n}\n"
    local okJson = B.writeFile(userPath(), text)

    local lines = { "DDS Scout catalog: your marks, your own groups and the meshes you hid.",
        "Written again by the catalog at every change (catalog_user.json holds the same).",
        "Each line: name, the game's group, the mesh path (tab between them).", "" }
    local function section(title, set)
        lines[#lines + 1] = string.format("%s (%d)", title, #set.list)
        for _, p in ipairs(set.list) do
            local e = byPath and byPath[p]
            lines[#lines + 1] = string.format("%s\t%s\t%s", e and e.show or (p:match("%.([^%./]+)$") or p), e and e.group or "?", p)
        end
        lines[#lines + 1] = ""
    end
    section("MARKED", m.marked)
    for _, g in ipairs(m.groups) do section('GROUP "' .. g.name .. '"', g.set) end
    section("HIDDEN", m.hidden)
    local okText = B.writeFile(listsPath(), table.concat(lines, "\n"))
    if not (okJson and okText) then S.log("catalog: %s or %s could not be written", userPath(), listsPath()) end
    return okJson and okText
end

local function ownGroup(name)
    local low = name:lower()
    for i, g in ipairs(mine.groups) do if g.name:lower() == low then return g, i end end
    return nil
end

-- The list without what is hidden (made again only when the hidden set changes).
local visibleCache = {}
local function visible(id, items)
    if #mine.hidden.list == 0 then return items end
    local c = visibleCache[id]
    if c and c.v == hiddenVersion and c.n == #items then return c.list end
    local out = {}
    for _, e in ipairs(items) do if not mine.hidden.has[e.path] then out[#out + 1] = e end end
    visibleCache[id] = { v = hiddenVersion, n = #items, list = out }
    return out
end

local function listOf(id)
    if id == "all" then return visible("all", entries) end
    if id == "marked" or id == "hidden" then
        local out = {}
        for _, path in ipairs(mine[id].list) do out[#out + 1] = entryOf(path) end
        return out
    end
    if id:sub(1, 2) == "u:" then
        local g = ownGroup(id:sub(3))
        local out = {}
        for _, path in ipairs(g and g.set.list or {}) do out[#out + 1] = entryOf(path) end
        return out
    end
    if id == "models" then
        local out = {}
        local names = B.models()
        for i = #names, 1, -1 do out[#out + 1] = modelEntry(names[i]) end
        return out
    end
    if id == "recent" then
        local out = {}
        for _, path in ipairs(B.recent) do out[#out + 1] = entryOf(path) end
        return out
    end
    if id == "layout" then
        local out, seen = {}, {}
        for _, p in ipairs(B.layout.pieces) do
            if p.kind ~= "light" and p.mesh and not seen[p.mesh] then
                seen[p.mesh] = true
                out[#out + 1] = entryOf(p.mesh)
            end
        end
        return out
    end
    for _, g in ipairs(groups) do if g.id == id then return visible(id, g.items) end end
    return {}
end

local function labelOf(id)
    for _, g in ipairs(SPECIAL) do if g.id == id then return g.label end end
    if id:sub(1, 2) == "u:" then
        local g = ownGroup(id:sub(3))
        return g and g.name or "?"
    end
    for _, g in ipairs(groups) do if g.id == id then return g.label end end
    return "?"
end

-- Every word of the search is somewhere in the mesh's path, name or group.
local function search(q)
    local words = {}
    for w in q:lower():gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return nil end
    local out = {}
    for _, e in ipairs(entries) do
        local ok = not mine.hidden.has[e.path]
        for _, w in ipairs(words) do
            if not e.key:find(w, 1, true) then ok = false break end
        end
        if ok then out[#out + 1] = e end
    end
    return out
end

C.group = nil             -- the group shown (nil: RECENT if there is any, else ALL)
C.query = ""
C.pages = {}              -- group id (or "search") -> page
C.scroll = 0              -- of the column of groups

---------------------------------------------------------------- the studios

local studio = nil        -- { owner, x, y, z, cells }

local function basis()
    local p, y = math.rad(PITCH), math.rad(YAW)
    local f = { math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p) }
    local r = { -math.sin(y), math.cos(y), 0 }
    local u = { -math.sin(p) * math.cos(y), -math.sin(p) * math.sin(y), math.cos(p) }
    return f, r, u
end
local F, R, UP = basis()

-- How far back the camera stands for a box of these half sizes to fit the picture.
local function fit(hx, hy, hz)
    local t = math.tan(math.rad(FOV / 2)) * 0.88
    local d, deepest = 0, 0
    for sx = -1, 1, 2 do
        for sy = -1, 1, 2 do
            for sz = -1, 1, 2 do
                local cx, cy, cz = sx * hx, sy * hy, sz * hz
                local x = cx * R[1] + cy * R[2] + cz * R[3]
                local y = cx * UP[1] + cy * UP[2] + cz * UP[3]
                local z = cx * F[1] + cy * F[2] + cz * F[3]
                d = math.max(d, math.abs(x) / t - z, math.abs(y) / t - z)
                deepest = math.max(deepest, z)
            end
        end
    end
    return math.max(d, deepest + 10, 30)
end
C.fit = fit

local function KRL() return U.object("/Script/Engine.Default__KismetRenderingLibrary") end

local function studioOf(player)
    if studio and studio.gen == S.gen then return studio end
    local l = player:K2_GetActorLocation()
    studio = { gen = S.gen, x = l.X, y = l.Y, z = math.min(l.Z, 1000) - C.config.Depth, cells = {} }
    return studio
end

-- The studio for card i (made when first needed).
local function cellOf(player, i)
    local st = studioOf(player)
    local cell = st.cells[i]
    if cell then return cell end
    local per, gap = 8, C.config.Spacing
    local cx, cy, cz = st.x, st.y + ((i - 1) % per) * gap, st.z - math.floor((i - 1) / per) * gap
    cell = { i = i, x = cx, y = cy, z = cz }
    local world = player:GetWorld()
    local res = C.config.Resolution
    cell.rt = KRL():CreateRenderTarget2D(player, res, res, 2)
    KRL():ClearRenderTarget2D(player, cell.rt, BLANK)
    cell.cam = world:SpawnActor(StaticFindObject("/Script/Engine.SceneCapture2D"), { X = cx, Y = cy, Z = cz }, { Pitch = 0, Yaw = 0, Roll = 0 })
    -- (the rotation given to SpawnActor is not taken: it is set afterwards)
    cell.cam:K2_SetActorLocationAndRotation({ X = cx, Y = cy, Z = cz }, { Pitch = PITCH, Yaw = YAW, Roll = 0 }, false, {}, true)
    local comp = cell.cam.CaptureComponent2D
    comp.TextureTarget = cell.rt
    comp.bCaptureEveryFrame = false
    comp.bCaptureOnMovement = false
    comp.FOVAngle = FOV
    comp.CaptureSource = 2           -- the final picture
    comp.PrimitiveRenderMode = 2     -- nothing but what is on its list
    cell.comp = comp
    local wall = B.spawnMesh(player, "/Engine/BasicShapes/Cube.Cube", cx + F[1] * WALL_BEHIND, cy + F[2] * WALL_BEHIND, cz + F[3] * WALL_BEHIND)
    if wall then
        wall:SetActorEnableCollision(false)
        wall:K2_SetActorLocationAndRotation({ X = cx + F[1] * WALL_BEHIND, Y = cy + F[2] * WALL_BEHIND, Z = cz + F[3] * WALL_BEHIND },
            { Pitch = PITCH, Yaw = YAW, Roll = 0 }, false, {}, true)
        wall:SetActorScale3D({ X = 0.05, Y = 8, Z = 8 })
        pcall(function()
            wall.StaticMeshComponent:SetCastShadow(false)
            local m = B.tint(player, "studio", 0.2, 0.21, 0.23)
            if m then wall.StaticMeshComponent:SetMaterial(0, m) end
        end)
        comp:ShowOnlyActorComponents(wall)
        cell.wall = wall
    end
    cell.lamps = {}
    for _, l in ipairs(LAMPS) do
        local a = world:SpawnActor(StaticFindObject("/Script/Engine.PointLight"), { X = cx + l[1], Y = cy + l[2], Z = cz + l[3] }, { Pitch = 0, Yaw = 0, Roll = 0 })
        if valid(a) then
            local c = a.LightComponent
            c:SetMobility(2)
            c:SetIntensity(l[4])
            c:SetAttenuationRadius(l[5])
            c:SetCastShadows(false)
            cell.lamps[#cell.lamps + 1] = a
        end
    end
    st.cells[i] = cell
    return cell
end

local function dropMesh(cell)
    local list = cell.actors or { cell.actor }
    cell.actor, cell.actors = nil, nil
    for _, a in ipairs(list) do
        if a and alive(a) then
            pcall(function() cell.comp:RemoveShowOnlyActorComponents(a) end)
            pcall(function() a:K2_DestroyActor() end)
        end
    end
end

-- A model of one's own into the studio: every mesh of it, the whole shown at one size.
local function shootModel(player, cell, name)
    local recs = B.readModel(name)
    local meshes = {}
    for _, t in ipairs(recs or {}) do if t.kind ~= "light" and t.kind ~= "actor" and B.asset(t.mesh) then meshes[#meshes + 1] = t end end
    if #meshes == 0 then
        cell.stage = "missing"
        return
    end
    local h = B.hull(meshes)
    local k = C.config.Size / math.max(h.hx, h.hy, h.hz, 0.01)
    local actors = {}
    for _, t in ipairs(meshes) do
        local a = B.spawnMesh(player, t.mesh, cell.x + k * (t.x - h.cx), cell.y + k * (t.y - h.cy), cell.z + k * (t.z - h.cz))
        if a then
            a:SetActorEnableCollision(false)
            a:K2_SetActorLocationAndRotation({ X = cell.x + k * (t.x - h.cx), Y = cell.y + k * (t.y - h.cy), Z = cell.z + k * (t.z - h.cz) },
                { Pitch = t.pitch or 0, Yaw = t.yaw or 0, Roll = t.roll or 0 }, false, {}, true)
            a:SetActorScale3D({ X = k * (t.sx or 1), Y = k * (t.sy or 1), Z = k * (t.sz or 1) })
            pcall(function() a.StaticMeshComponent:PrestreamTextures(8, false, 0) end)
            cell.comp:ShowOnlyActorComponents(a)
            actors[#actors + 1] = a
        end
    end
    cell.actors, cell.bounds = actors, { ex = h.hx, ey = h.hy, ez = h.hz }
    local d = fit(k * h.hx, k * h.hy, k * h.hz)
    cell.cam:K2_SetActorLocationAndRotation({ X = cell.x - F[1] * d, Y = cell.y - F[2] * d, Z = cell.z - F[3] * d },
        { Pitch = PITCH, Yaw = YAW, Roll = 0 }, false, {}, true)
    cell.comp:CaptureScene()
    cell.stage, cell.shot, cell.started = "shoot", 1, os.clock()
end

-- The mesh card i is to show (nil: none).
local function assign(player, i, path)
    local cell = cellOf(player, i)
    if cell.path == path and cell.stage ~= "missing" then return cell end
    dropMesh(cell)
    cell.path, cell.bounds = path, nil
    cell.stage = path and "wait" or nil
    pcall(function() KRL():ClearRenderTarget2D(player, cell.rt, BLANK) end)
    return cell
end

local ui = nil            -- the open screen

local function sizeText(b)
    if not b then return "" end
    return string.format("%.0f x %.0f x %.0f", 2 * b.ex, 2 * b.ey, 2 * b.ez)
end

-- Puts the cell's mesh up and takes its first picture.
local function shoot(player, cell)
    local model = cell.path:match("^model:(.+):%d+$")
    if model then return shootModel(player, cell, model) end
    local mesh = B.asset(cell.path)
    if not mesh then
        cell.stage = "missing"
        return
    end
    local b = B.localBounds({ kind = "mesh", mesh = cell.path })
    local k = C.config.Size / math.max(b.ex, b.ey, b.ez, 0.01)
    local a = B.spawnMesh(player, cell.path, cell.x - k * b.ox, cell.y - k * b.oy, cell.z - k * b.oz)
    if not a then
        cell.stage = "missing"
        return
    end
    a:SetActorEnableCollision(false)
    a:SetActorScale3D({ X = k, Y = k, Z = k })
    pcall(function() a.StaticMeshComponent:PrestreamTextures(8, false, 0) end)
    cell.actor, cell.bounds = a, b
    local d = fit(k * b.ex, k * b.ey, k * b.ez)
    cell.cam:K2_SetActorLocationAndRotation({ X = cell.x - F[1] * d, Y = cell.y - F[2] * d, Z = cell.z - F[3] * d },
        { Pitch = PITCH, Yaw = YAW, Roll = 0 }, false, {}, true)
    cell.comp:ShowOnlyActorComponents(a)
    cell.comp:CaptureScene()
    cell.stage, cell.shot, cell.started = "shoot", 1, os.clock()
end

local function studioTick(player)
    local st = studio
    if not st or not ui then return end
    local began, now = os.clock(), os.clock()
    for i = 1, #ui.cards do
        local cell = st.cells[i]
        if cell and cell.stage == "wait" then
            if os.clock() - began < C.config.LoadBudget then
                local ok, e = pcall(shoot, player, cell)
                if not ok then
                    cell.stage = "missing"
                    S.log("catalog: %s: %s", tostring(cell.path), tostring(e))
                end
                local card = ui.cards[i]
                if card and card.entry and card.entry.path == cell.path then
                    pcall(function() card.size:SetText(FText(cell.stage == "missing" and "not found" or sizeText(cell.bounds))) end)
                end
            end
        elseif cell and cell.stage == "shoot" then
            local due = C.config.Retakes[cell.shot]
            if not due then
                dropMesh(cell)
                cell.stage = "done"
            elseif now - cell.started >= due then
                pcall(function() cell.comp:CaptureScene() end)
                cell.shot = cell.shot + 1
            end
        end
    end
end

---------------------------------------------------------------- the screen

local function lib() return U.object("/Script/UMG.Default__WidgetBlueprintLibrary") end

local function clip(s, n)
    if #s <= n then return s end
    return s:sub(1, math.max(1, n - 2)) .. ".."
end

local function currentList()
    local found = search(C.query or "")
    if found then return found, "search", string.format('SEARCH "%s"', clip(C.query, 24)) end
    return listOf(C.group), C.group, labelOf(C.group)
end

-- A card's frame and tick as its state is: marked (green), under the mouse (lighter).
local function paintCard(card)
    local frame = card.marked and (card.over and MARK_HOVER or GREEN) or (card.over and FRAME_HOVER or CARD)
    if frame ~= card.frameShown then
        card.frameShown = frame
        pcall(function() card.frame:SetBrushColor(frame) end)
    end
    local tick = card.marked and GREEN or TICK_OFF
    if tick ~= card.tickShown then
        card.tickShown = tick
        pcall(function() card.tick:SetBrushColor(tick) end)
    end
    local edge = card.checkOver and WHITE or TICK_EDGE
    if edge ~= card.edgeShown then
        card.edgeShown = edge
        pcall(function() card.edge:SetBrushColor(edge) end)
    end
end

-- How many a row of the column stands for (nil: no number).
local function rowCount(id)
    if id == "marked" or id == "hidden" then return #mine[id].list end
    if id:sub(1, 2) == "u:" then
        local g = ownGroup(id:sub(3))
        return g and #g.set.list or 0
    end
    if id:sub(1, 2) == "g:" then return #listOf(id) end
    return nil
end

local function able(b, on)
    if not b then return end
    b.enabled = on
    pcall(function() b.widget.btnShow:SetRenderOpacity(on and 1 or 0.35) end)
end

local function relabel(b, label)
    if not b or b.shownLabel == label then return end
    b.shownLabel = label
    pcall(function() b.widget.txtBtnName:SetText(FText(label)) end)
end

-- Fills the cards, the page line and the column of groups from the state.
local function fill()
    local u = ui
    if not u then return end
    local player = S.player()
    if not player then return end
    local list, key, title = currentList()
    local per = #u.cards
    local pages = math.max(1, math.ceil(#list / per))
    local page = math.max(1, math.min(pages, C.pages[key] or 1))
    C.pages[key] = page
    u.page, u.pages, u.count = page, pages, #list
    for i, card in ipairs(u.cards) do
        local e = list[(page - 1) * per + i]
        card.entry = e
        if e then
            card.stack:SetVisibility(SELF_NO_HIT)
            card.name:SetText(FText(clip(e.show, u.chars)))
            local cell = assign(player, i, e.path)
            card.size:SetText(FText(cell.stage == "missing" and "not found" or sizeText(cell.bounds)))
        else
            card.stack:SetVisibility(HIDDEN)
            assign(player, i, nil)
        end
        local markable = e ~= nil and not e.model
        if markable ~= card.markable then
            card.markable = markable
            pcall(function() card.check:SetVisibility(markable and SELF_NO_HIT or HIDDEN) end)
        end
        card.marked = markable and mine.marked.has[e.path] == true
        paintCard(card)
    end
    u.title:SetText(FText(string.format("%s   %d", title, #list)))
    u.pageText:SetText(FText(string.format("%d / %d", page, pages)))
    able(u.prev, page > 1)
    able(u.next, page < pages)
    for _, row in ipairs(u.rows) do
        local on = key ~= "search" and row.id == C.group
        if on ~= row.on then
            row.on = on
            row.label:SetColorAndOpacity({ SpecifiedColor = on and GREEN or WHITE, ColorUseRule = 0 })
        end
        local n = row.countText and rowCount(row.id)
        if n and n ~= row.count then
            row.count = n
            pcall(function() row.countText:SetText(FText(tostring(n))) end)
        end
    end
    u.layoutText:SetText(FText(string.format('LAYOUT "%s"   %d PIECES', B.layout.name, #B.layout.pieces)))

    -- what is done with the marked cards
    local marked = #mine.marked.list
    u.markText:SetText(FText(marked > 0 and string.format("%d MARKED", marked) or "NOTHING MARKED"))
    u.markText:SetColorAndOpacity({ SpecifiedColor = marked > 0 and GREEN or GREY, ColorUseRule = 0 })
    relabel(u.hideBtn, key == "hidden" and "UNHIDE" or "HIDE")
    able(u.clearBtn, marked > 0)
    able(u.hideBtn, marked > 0)
    able(u.addBtn, marked > 0)
    able(u.outBtn, marked > 0 and key:sub(1, 2) == "u:")
    local markable = 0
    for _, card in ipairs(u.cards) do if card.markable then markable = markable + 1 end end
    able(u.pageBtn, markable > 0)
end

function C.turnPage(step)
    local u = ui
    if not u then return false end
    local _, key = currentList()
    local page = math.max(1, math.min(u.pages, u.page + step))
    if page == u.page then return false end
    C.pages[key] = page
    fill()
    return true
end

function C.showGroup(id)
    if not ui then return false end
    C.group = id
    if C.query ~= "" then
        C.query = ""
        pcall(function() ui.edit:SetText(FText("")) end)
    end
    fill()
    return true
end

local function fire(b)
    if not b.onClick or b.enabled == false then return end
    local now = os.clock()
    if now - (b.firedAt or 0) < 0.35 then return end
    b.firedAt = now
    local ok, e = xpcall(b.onClick, debug.traceback)
    if not ok then S.log("catalog: button %s: %s", tostring(b.label), tostring(e)) end
end

local hookedAt = nil
local function hookClicks()
    local fn = StaticFindObject(CLICK)
    if not valid(fn) then return end
    local address = fn:GetAddress()
    if hookedAt == address then return end
    local ok, e = pcall(RegisterHook, CLICK, function(context)
        local u = ui
        if not u then return end
        local w = nil
        pcall(function() w = context:get() end)
        local b = valid(w) and u.byAddress[w:GetAddress()] or nil
        -- (a press the polling below has already acted on)
        if b and not b.awaitRelease then fire(b) end
    end, function() end)
    if ok then hookedAt = address else S.log("catalog: the click hook failed: %s", tostring(e)) end
end

local function units(player, pc)
    local w, h, scale = {}, {}, 1
    pc:GetViewportSize(w, h)
    pcall(function() scale = U.object("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportScale(player) end)
    if type(scale) ~= "number" or scale <= 0 then scale = 1 end
    return (tonumber(w.SizeX) or 1920) / scale, (tonumber(h.SizeY) or 1080) / scale
end

local function build(player, pc)
    local L = lib()
    local tabClass, itemClass = B.asset(TAB), B.asset(ITEM)
    if not tabClass or not itemClass then error("the game's shop widgets are not there") end
    local W = L:Create(player, tabClass, pc)
    if not valid(W) or not valid(W.WidgetTree) or not valid(W.WidgetTree.RootWidget) then error("no widget") end
    local tree, root = W.WidgetTree, W.WidgetTree.RootWidget
    for k = 0, root:GetChildrenCount() - 1 do root:GetChildAt(k):SetVisibility(COLLAPSED) end
    local u = { owner = player:GetAddress(), widget = W, buttons = {}, byAddress = {}, cards = {}, rows = {}, poll = 0 }
    local function new(kind) return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree) end

    -- fonts: copied into text blocks of the screen's own
    local proto = {}
    local item = L:Create(player, itemClass, pc)
    u.fields = {}
    local function keep(name, source)
        local t = new("TextBlock")
        pcall(function() t:SetFont(source.Font) end)
        t:SetVisibility(COLLAPSED)
        root:AddChildToCanvas(t)
        proto[name] = t
    end
    keep("button", item.txtButtonText)
    keep("name", item.txtItemNam)
    keep("small", item.txtDesc)

    local function text(str, font, size, color)
        local t = new("TextBlock")
        t:SetFont((proto[font] or proto.button).Font)
        if size then
            local f = t.Font
            f.Size = math.floor(size + 0.5)
            t:SetFont(f)
        end
        t:SetColorAndOpacity({ SpecifiedColor = color or WHITE, ColorUseRule = 0 })
        t:SetText(FText(str))
        t:SetVisibility(NO_HIT)
        return t
    end
    local function box(color, child, padding)
        local b = new("Border")
        b:SetBrushColor(color)
        if padding then b:SetPadding({ Left = padding, Top = padding, Right = padding, Bottom = padding }) end
        if child then b:AddChild(child) end
        return b
    end
    local function sized(child, w, h)
        local s = new("SizeBox")
        if w then s:SetWidthOverride(w) end
        if h then s:SetHeightOverride(h) end
        if child then s:AddChild(child) end
        return s
    end
    local function scaled(child, scale)
        local s = new("ScaleBox")
        pcall(function()
            s:SetStretch(7)
            s:SetUserSpecifiedScale(scale)
        end)
        s:AddChild(child)
        return s
    end
    local function button(label, scale, onClick)
        local w = L:Create(player, tabClass, pc)
        w.txtBtnName:SetText(FText(label))
        w.btnShow:SetRenderOpacity(1)
        pcall(function() w.txtBtnName:SetColorAndOpacity({ SpecifiedColor = WHITE, ColorUseRule = 0 }) end)
        -- (a focused button would be pressed again by Space or Enter)
        pcall(function() w.btnShow.IsFocusable = false end)
        -- (taken as held down until it is seen let go: a screen made again under a held
        -- mouse button does not press what now lies under it)
        local b = { widget = w, onClick = onClick, label = label, address = w:GetAddress(), enabled = true, down = true }
        b.box = (scale and scale ~= 1) and scaled(w, scale) or w
        u.buttons[#u.buttons + 1] = b
        u.byAddress[b.address] = b
        return b
    end
    -- an invisible button that fills the room it is given
    local function hit(label, onClick)
        local b = button("", nil, onClick)
        b.label = label
        local w = b.widget
        pcall(function() w.txtBtnName:SetVisibility(COLLAPSED) end)
        pcall(function() w.btnShow:SetRenderOpacity(0) end)
        pcall(function()
            local slot = w.btnShow.Slot
            slot:SetSize({ SizeRule = 1, Value = 1 })
            slot:SetHorizontalAlignment(0)
            slot:SetVerticalAlignment(0)
            slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        pcall(function()
            local rowSlot = w.btnShow:GetParent().Slot
            rowSlot:SetAutoSize(false)
            rowSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
            rowSlot:SetAlignment({ X = 0, Y = 0 })
            rowSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        end)
        b.hit = true
        return b
    end
    -- x, y in units from the top left; ax, ay: which point of the widget is put there
    local function at(widget, x, y, ax, ay)
        local slot = root:AddChildToCanvas(widget)
        slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 0 } })
        slot:SetAlignment({ X = ax or 0, Y = ay or 0 })
        slot:SetAutoSize(true)
        slot:SetPosition({ X = x, Y = y })
        return slot
    end

    local cfg = C.config
    local UW, UH = units(player, pc)
    local M = math.floor(UW * 0.027 + 0.5)
    local TOP = math.floor(UH * 0.1 + 0.5)
    local GAP = cfg.Gap
    local x0 = M + cfg.ListWidth + 40
    local x1 = UW - M
    local y0 = TOP + 28
    local PAGE_BAR = 52

    -- the background takes every click that is not on something of the screen
    local back = box(PANEL)
    back:SetVisibility(VISIBLE)
    local bs = root:AddChildToCanvas(back)
    bs:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
    bs:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    local bar = box(BAR)
    bar:SetVisibility(NO_HIT)
    local barSlot = root:AddChildToCanvas(bar)
    barSlot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 0 } })
    barSlot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = TOP })

    -- the top bar: the title and the layout at the left margin; the search field and LAMP
    -- start where the cards start; X at the right
    local head = new("VerticalBox")
    head:AddChildToVerticalBox(text("CATALOG", "name", 26))
    u.layoutText = text("", "small", 13, GREY)
    head:AddChildToVerticalBox(u.layoutText):SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 0 })
    at(head, M, TOP / 2, 0, 0.5)

    local edit = new("EditableText")
    pcall(function()
        local style = edit.WidgetStyle
        style.Font = proto.button.Font
        style.Font.Size = 17
        style.ColorAndOpacity = { SpecifiedColor = WHITE, ColorUseRule = 0 }
    end)
    pcall(function() edit:SetHintText(FText("SEARCH")) end)
    pcall(function() edit:SetText(FText(C.query or "")) end)
    u.edit = edit
    u.fields[#u.fields + 1] = edit
    local field = box(FIELD, edit)
    field:SetPadding({ Left = 12, Top = 8, Right = 12, Bottom = 8 })
    local tools = new("HorizontalBox")
    local fs = tools:AddChildToHorizontalBox(sized(field, 440, nil))
    pcall(function() fs:SetVerticalAlignment(2) end)
    local lamp = button("LAMP", 1.3, function()
        C.close()
        B.take({ kind = "light" })
    end)
    local ls = tools:AddChildToHorizontalBox(lamp.box)
    pcall(function() ls:SetVerticalAlignment(2) end)
    ls:SetPadding({ Left = 30, Top = 0, Right = 0, Bottom = 0 })
    at(tools, x0, TOP / 2, 0, 0.5)
    local close = button("X", 1.5, function() C.close() end)
    pcall(function() close.widget.txtBtnName:SetColorAndOpacity({ SpecifiedColor = RED, ColorUseRule = 0 }) end)
    at(close.box, UW - M + BUTTON_INSET * 1.5, TOP / 2, 1, 0.5)

    -- the column of groups, and under it what is done with the marked cards
    local PANEL_H = 200
    local listH = UH - M - y0 - PANEL_H
    local scroll, column = new("ScrollBox"), new("VerticalBox")
    scroll:AddChild(column)
    local function row(id, label, count)
        local r = { id = id }
        local line = new("HorizontalBox")
        r.label = text(label, "button", 15, WHITE)
        local s1 = line:AddChildToHorizontalBox(r.label)
        pcall(function() s1:SetVerticalAlignment(2) end)
        if count then
            r.countText = text(tostring(count), "small", 12, GREY)
            r.count = count
            local s2 = line:AddChildToHorizontalBox(r.countText)
            pcall(function() s2:SetVerticalAlignment(2) end)
            s2:SetPadding({ Left = 8, Top = 0, Right = 0, Bottom = 0 })
        end
        r.back = box(CLEAR, line)
        r.back:SetPadding({ Left = 10, Top = 0, Right = 10, Bottom = 0 })
        r.back:SetVisibility(SELF_NO_HIT)
        pcall(function() r.back:SetVerticalAlignment(2) end)
        line:SetVisibility(SELF_NO_HIT)
        local face = sized(r.back, cfg.ListWidth - 18, 30)
        face:SetVisibility(SELF_NO_HIT)
        r.hit = hit("group:" .. label, function() C.showGroup(id) end)
        r.hit.row = r
        local stack = new("Overlay")
        stack:AddChildToOverlay(sized(r.hit.widget, cfg.ListWidth - 18, 30))
        stack:AddChildToOverlay(face)
        column:AddChildToVerticalBox(stack)
        u.rows[#u.rows + 1] = r
        return r
    end
    local function rule()
        local line = sized(box({ R = 0.25, G = 0.25, B = 0.25, A = 1 }), cfg.ListWidth - 38, 1)
        column:AddChildToVerticalBox(line):SetPadding({ Left = 10, Top = 8, Right = 0, Bottom = 8 })
    end
    for _, g in ipairs(SPECIAL) do
        local counted = g.id == "marked" or g.id == "hidden"
        row(g.id, g.label, counted and #mine[g.id].list or nil)
    end
    if #mine.groups > 0 then
        rule()
        for _, g in ipairs(mine.groups) do row("u:" .. g.name, clip(g.name, 24), #g.set.list) end
    end
    rule()
    for _, g in ipairs(groups) do row(g.id, g.label, #listOf(g.id)) end
    at(sized(scroll, cfg.ListWidth, listH), M - 10, y0, 0, 0)
    u.scroll = scroll

    -- the marked cards: how many, mark the page, hide, into a group of one's own, out of it
    -- two columns: the texts of the first start at the margin, those of the second at COL2
    -- (a button's text starts TEXT_INSET in from the button's own edge)
    local TEXT_INSET, COL2, LINE = 35, 210, 43
    local py = y0 + listH + 30
    local function left(widget, n, isButton) at(widget, M - (isButton and TEXT_INSET or 0), py + n * LINE, 0, 0.5) end
    local function right(b, n) at(b.box, M + COL2 - TEXT_INSET, py + n * LINE, 0, 0.5) end
    u.markText = text("", "button", 17, GREY)
    left(u.markText, 0)
    u.clearBtn = button("CLEAR", 1.1, function() C.clearMarks() end)
    right(u.clearBtn, 0)
    u.pageBtn = button("MARK PAGE", 1.1, function() C.markPage() end)
    left(u.pageBtn.box, 1, true)
    u.hideBtn = button("HIDE", 1.1, function() C.hideOrUnhide() end)
    right(u.hideBtn, 1)
    local nameEdit = new("EditableText")
    pcall(function()
        local style = nameEdit.WidgetStyle
        style.Font = proto.button.Font
        style.Font.Size = 15
        style.ColorAndOpacity = { SpecifiedColor = WHITE, ColorUseRule = 0 }
    end)
    pcall(function() nameEdit:SetHintText(FText("GROUP NAME")) end)
    pcall(function() nameEdit:SetText(FText(C.groupName or "")) end)
    u.nameEdit = nameEdit
    u.fields[#u.fields + 1] = nameEdit
    local nameField = box(FIELD, nameEdit)
    nameField:SetPadding({ Left = 10, Top = 7, Right = 10, Bottom = 7 })
    left(sized(nameField, COL2 - 20, nil), 2)
    u.addBtn = button("ADD", 1.1, function() C.addToGroup() end)
    right(u.addBtn, 2)
    u.outBtn = button("TAKE OUT", 1.1, function() C.takeOut() end)
    left(u.outBtn.box, 3, true)

    -- the cards: as many columns as fit, made as wide as fills the room; pictures square
    local roomW = x1 - x0
    local cols = math.max(3, math.floor((roomW + GAP) / (cfg.CardWidth + GAP)))
    local cardW = math.floor((roomW - (cols - 1) * GAP) / cols)
    local rows = cfg.Rows
    local TEXT = 46
    local gridH = UH - M - y0 - PAGE_BAR - GAP
    local thumb = math.min(cardW - 16, math.floor((gridH - (rows - 1) * GAP) / rows) - TEXT - 16)
    thumb = math.max(64, thumb)
    local cardH = thumb + 16 + TEXT
    u.chars = math.max(8, math.floor((cardW - 16) / 7.4))
    local grid = new("VerticalBox")
    for r = 1, rows do
        local line = new("HorizontalBox")
        for c = 1, cols do
            local i = (r - 1) * cols + c
            local cell = cellOf(player, i)
            local img = new("Image")
            img.Brush.ResourceObject = cell.rt
            img.Brush.ImageSize = { X = thumb, Y = thumb }
            img:SetVisibility(NO_HIT)
            local name = text("", "name", 14, WHITE)
            local size = text("", "small", 12, GREY)
            local col = new("VerticalBox")
            col:AddChildToVerticalBox(sized(img, thumb, thumb)):SetHorizontalAlignment(2)
            local s2 = col:AddChildToVerticalBox(name)
            s2:SetHorizontalAlignment(2)
            s2:SetPadding({ Left = 0, Top = 7, Right = 0, Bottom = 0 })
            local s3 = col:AddChildToVerticalBox(size)
            s3:SetHorizontalAlignment(2)
            s3:SetPadding({ Left = 0, Top = 2, Right = 0, Bottom = 0 })
            local face = box(CARD, col, 6)
            local frame = box(CARD, face, 2)
            local card = sized(frame, cardW, cardH)
            for _, wd in ipairs({ col, face, frame, card }) do wd:SetVisibility(SELF_NO_HIT) end
            local h = hit("card" .. i, function() C.choose(i) end)
            local stack = new("Overlay")
            stack:AddChildToOverlay(sized(h.widget, cardW, cardH))
            stack:AddChildToOverlay(card)
            stack:SetVisibility(SELF_NO_HIT)
            -- the tick in the top left corner: a button of its own above the card's
            local tick = box(TICK_OFF)
            local edge = box(TICK_EDGE, sized(tick, 20, 20), 3)
            local ch = hit("check" .. i, function() C.toggleCard(i) end)
            local check = new("Overlay")
            check:AddChildToOverlay(sized(ch.widget, 40, 40))
            local es = check:AddChildToOverlay(edge)
            pcall(function()
                es:SetHorizontalAlignment(2)
                es:SetVerticalAlignment(2)
            end)
            for _, wd in ipairs({ tick, edge, check }) do wd:SetVisibility(SELF_NO_HIT) end
            local cs = stack:AddChildToOverlay(check)
            pcall(function()
                cs:SetHorizontalAlignment(1)
                cs:SetVerticalAlignment(1)
                cs:SetPadding({ Left = 4, Top = 4, Right = 0, Bottom = 0 })
            end)
            local slot = line:AddChildToHorizontalBox(stack)
            slot:SetPadding({ Left = c > 1 and GAP or 0, Top = 0, Right = 0, Bottom = 0 })
            u.cards[i] = { stack = stack, frame = frame, name = name, size = size, hit = h, check = check, tick = tick, edge = edge, checkHit = ch }
            h.card = u.cards[i]
            ch.checkOf = u.cards[i]
        end
        local ls2 = grid:AddChildToVerticalBox(line)
        ls2:SetPadding({ Left = 0, Top = r > 1 and GAP or 0, Right = 0, Bottom = 0 })
    end
    at(grid, x0, y0, 0, 0)

    -- under the cards: the group's name at the left, the pages in the middle
    local gridBottom = y0 + rows * cardH + (rows - 1) * GAP
    u.title = text("", "button", 17, WHITE)
    at(u.title, x0, gridBottom + GAP + PAGE_BAR / 2, 0, 0.5)
    local pager = new("HorizontalBox")
    u.prev = button("PREV", 1.2, function() C.turnPage(-1) end)
    u.next = button("NEXT", 1.2, function() C.turnPage(1) end)
    u.pageText = text("", "button", 17, WHITE)
    local p1 = pager:AddChildToHorizontalBox(u.prev.box)
    pcall(function() p1:SetVerticalAlignment(2) end)
    local p2 = pager:AddChildToHorizontalBox(sized(u.pageText, 110, nil))
    pcall(function() p2:SetVerticalAlignment(2) end)
    pcall(function() u.pageText:SetJustification(1) end)      -- centred in its box
    local p3 = pager:AddChildToHorizontalBox(u.next.box)
    pcall(function() p3:SetVerticalAlignment(2) end)
    at(pager, (x0 + x1) / 2, gridBottom + GAP + PAGE_BAR / 2, 0.5, 0.5)
    -- what the panel's last button did, for a few seconds, to the right of the pages
    u.note = text("", "button", 17, GREEN)
    at(u.note, (x0 + x1) / 2 + 230, gridBottom + GAP + PAGE_BAR / 2, 0, 0.5)

    u.layout = { units = { UW, UH }, cols = cols, rows = rows, cardW = cardW, cardH = cardH, thumb = thumb, x0 = x0, x1 = x1, y0 = y0, gridBottom = gridBottom }
    pcall(function() u.hud = player.HUD.Visibility end)
    W:AddToViewport(50)
    return u
end

---------------------------------------------------------------- opening and closing

local function takeMouse(u, pc)
    lib():SetInputMode_GameAndUIEx(pc, u.widget, 0, false)
    pc.bShowMouseCursor = true
end

function C.isOpen() return ui ~= nil end

function C.open()
    if ui then return true end
    local player = B.ready()
    local pc = player and U.controller(player)
    if not pc then return false end
    if not readList() then return false end
    loadMine()
    if not B.on then B.start() end
    if B.carry then B.cancel() end
    if not C.group then C.group = #B.recent > 0 and "recent" or "all" end
    local ok, made = xpcall(build, debug.traceback, player, pc)
    if not ok then
        S.log("catalog: the screen could not be made: %s", tostring(made))
        S.say("The catalog could not be opened (see UE4SS.log).", 5)
        return false
    end
    ui = made
    hookClicks()
    takeMouse(ui, pc)
    pcall(function() pc:SetIgnoreMoveInput(true) end)
    pcall(function() pc:SetIgnoreLookInput(true) end)
    ui.ignoring = true
    ui.gen = S.gen
    pcall(function() ui.hudWidget = player.HUD end)
    pcall(function() player.HUD:SetVisibility(COLLAPSED) end)
    fill()
    if C.scroll > 0 then pcall(function() ui.scroll:SetScrollOffset(C.scroll) end) end
    return true
end

-- Is the world the screen was opened in still here? Then also the controller of now.
local function stillHere(u)
    local player = S.player()
    if player then
        S.noteWorld(player)
        return u.gen == S.gen, U.controller(player)
    end
    local same, pc = S.sameWorld()
    return same == true and u.gen == S.gen, pc
end

-- Takes the screen away. Every reference to its widgets goes in this call. `taken`: the game
-- has opened something of its own (its pause menu, a window), which keeps the mouse and the
-- input as it has set them.
function C.close(taken)
    local u = ui
    if not u then return false end
    ui = nil
    local here, pc = stillHere(u)
    if here then
        pcall(function() C.scroll = u.scroll:GetScrollOffset() end)
        pcall(function() u.widget:RemoveFromParent() end)
        if pc then
            if not taken then
                pcall(function() lib():SetInputMode_GameOnly(pc) end)
                pcall(function() pc.bShowMouseCursor = false end)
            end
            if u.ignoring then
                pcall(function() pc:SetIgnoreMoveInput(false) end)
                pcall(function() pc:SetIgnoreLookInput(false) end)
            end
        end
        -- the HUD back, unless the game has done something else with it meanwhile
        pcall(function() if u.hudWidget.Visibility == COLLAPSED then u.hudWidget:SetVisibility(u.hud or 4) end end)
        -- the meshes still in a studio go; their pictures stay for the next time
        if studio and studio.gen == u.gen then
            for _, cell in pairs(studio.cells) do
                if cell.actor or cell.actors then
                    dropMesh(cell)
                    if cell.stage == "shoot" then cell.stage = "done" end
                end
                if cell.stage == "wait" then cell.path, cell.stage = nil, nil end
            end
        end
    end
    B.prime()
    return true
end

-- The world went away: nothing of it is touched again.
function C.lost()
    ui = nil
    if studio and studio.gen ~= S.gen then studio = nil end
end

-- None of our characters is controlled (a bench, the card table, the main menu): an open
-- catalog is closed properly while its world is still there, forgotten otherwise.
function C.away()
    if ui then C.close(true) end
    if studio and studio.gen ~= S.gen then studio = nil end
end

-- A card was clicked: its mesh into the hand.
function C.choose(i)
    local u = ui
    if not u then return false end
    local card = u.cards[i]
    local e = card and card.entry
    if not e then return false end
    C.close()
    if e.model then return B.takeModel(e.model) end
    return B.take({ kind = "mesh", mesh = e.path })
end

---------------------------------------------------------------- marks, hiding, own groups

-- A line under the panel's buttons for a few seconds.
local function note(str)
    local u = ui
    if not u then return end
    u.noteUntil = os.clock() + 4
    pcall(function() u.note:SetText(FText(str)) end)
end

-- The screen made again (a row of the column came or went), as it was.
local function remake()
    local group, query = C.group, C.query
    C.close()
    C.group, C.query = group, query
    return C.open()
end

local function changed(rowsChanged)
    saveMine()
    if rowsChanged then remake() else fill() end
end

function C.toggleCard(i)
    local u = ui
    local card = u and u.cards[i]
    local e = card and card.entry
    if not e or e.model then return false end
    if mine.marked.has[e.path] then setRemove(mine.marked, { e.path }) else setAdd(mine.marked, e.path) end
    changed(false)
    return true
end

-- Every card of this page marked; when they all are already, every one unmarked.
function C.markPage()
    local u = ui
    if not u then return false end
    local paths, all = {}, true
    for _, card in ipairs(u.cards) do
        local e = card.entry
        if e and not e.model then
            paths[#paths + 1] = e.path
            if not mine.marked.has[e.path] then all = false end
        end
    end
    if #paths == 0 then return false end
    if all then
        setRemove(mine.marked, paths)
    else
        for _, p in ipairs(paths) do setAdd(mine.marked, p) end
    end
    changed(false)
    return true
end

function C.clearMarks()
    if not ui or #mine.marked.list == 0 then return false end
    mine.marked = newSet()
    changed(false)
    return true
end

-- The marked meshes out of the catalog's lists (in HIDDEN: back into them). The marks go.
function C.hideOrUnhide()
    local u = ui
    if not u or #mine.marked.list == 0 then return false end
    local _, key = currentList()
    local marked = mine.marked.list
    local n = 0
    if key == "hidden" then
        local back = {}
        for _, p in ipairs(marked) do if mine.hidden.has[p] then back[#back + 1] = p end end
        n = setRemove(mine.hidden, back)
        setRemove(mine.marked, back)
        note(string.format("%d back in the catalog", n))
    else
        for _, p in ipairs(marked) do if setAdd(mine.hidden, p) then n = n + 1 end end
        mine.marked = newSet()
        note(string.format("%d hidden (HIDDEN lists them)", n))
    end
    hiddenVersion = hiddenVersion + 1
    changed(false)
    return true, n
end

local function cleanName(str)
    str = tostring(str or ""):gsub("[%c\"\\]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return str:sub(1, 32)
end

-- The marked meshes into the group of one's own named in the field (made if it is new).
function C.addToGroup(name)
    local u = ui
    if not u then return false end
    if #mine.marked.list == 0 then
        note("Mark some cards first.")
        return false
    end
    name = cleanName(name or C.groupName)
    if name == "" then
        note("Type a group name first.")
        return false
    end
    local g = ownGroup(name)
    local new = g == nil
    if new then
        g = { name = name, set = newSet() }
        mine.groups[#mine.groups + 1] = g
    end
    local n = 0
    for _, p in ipairs(mine.marked.list) do if setAdd(g.set, p) then n = n + 1 end end
    mine.marked = newSet()
    changed(new)
    note(string.format('%d into "%s"', n, g.name))
    return true, n
end

-- Shown a group of one's own: the marked meshes out of it (the group goes when it is empty).
function C.takeOut()
    local u = ui
    if not u or #mine.marked.list == 0 then return false end
    local _, key = currentList()
    if key:sub(1, 2) ~= "u:" then return false end
    local g, index = ownGroup(key:sub(3))
    if not g then return false end
    local n = setRemove(g.set, mine.marked.list)
    setRemove(mine.marked, mine.marked.list)
    local gone = #g.set.list == 0
    if gone then
        table.remove(mine.groups, index)
        C.group = "all"
    end
    changed(gone)
    note(gone and string.format('"%s" is empty and gone', g.name) or string.format('%d taken out of "%s"', n, g.name))
    return true, n
end

-- (tests and the console)
function C.mine()
    loadMine()
    return mine
end

-- Escape: a search being typed is left; otherwise the game's own pause menu comes, and the
-- catalog closes with it.
function C.escape()
    local u = ui
    if not u or not u.typing then return false end
    local player = S.player()
    local pc = player and U.controller(player)
    if pc then pcall(takeMouse, u, pc) end
    return true
end

---------------------------------------------------------------- every frame while open

function C.tick(player, pc)
    local u = ui
    if not u then return end
    if u.gen ~= S.gen then
        C.lost()
        return
    end
    -- the game took over (its pause menu, a window, an arrest)
    local taken = U.paused()
    for _, f in ipairs(B.BUSY) do
        if not taken then pcall(function() taken = player[f] == true end) end
    end
    if taken then
        C.close(true)
        return
    end

    -- the search field: while it has the keys the game gets none (a B would drop the bag)
    local field = nil
    for _, f in ipairs(u.fields) do
        local has = false
        pcall(function() has = f:HasKeyboardFocus() == true end)
        if has then field = f break end
    end
    local focused = field ~= nil
    if focused ~= (u.typing == true) then
        u.typing = focused
        if focused then
            lib():SetInputMode_UIOnlyEx(pc, field, 0)
            pc.bShowMouseCursor = true
        else
            takeMouse(u, pc)
        end
    elseif not focused and pc.bShowMouseCursor ~= true then
        -- (switching to another program and back takes the pointer away)
        takeMouse(u, pc)
    end
    local typed = C.query
    pcall(function() typed = u.edit:GetText():ToString() end)
    if typed ~= C.query then
        C.query = typed
        C.pages.search = 1
        fill()
    end
    pcall(function() C.groupName = u.nameEdit:GetText():ToString() end)
    if u.noteUntil and os.clock() >= u.noteUntil then
        u.noteUntil = nil
        pcall(function() u.note:SetText(FText("")) end)
    end

    if not focused then
        if B.pressed(pc, B.config.Catalog) or B.pressed(pc, B.config.Cancel) then
            C.close()
            return
        end
        local w = S.wheel(pc)
        -- (the wheel over the column of groups scrolls the column, not the cards)
        local overList = false
        pcall(function() overList = u.scroll:IsHovered() == true end)
        if w ~= 0 and not overList then C.turnPage(-w) end
    end

    -- buttons: held down now and not before = pressed; the cards and rows under the mouse
    -- light up. (The many rows of groups are looked at a third at a time.)
    u.poll = (u.poll + 1) % 3
    local pressed = nil
    for n, b in ipairs(u.buttons) do
        if not b.row or (n % 3) == u.poll then
            local ok, down = pcall(function() return b.widget.btnShow:IsPressed() end)
            if ok then
                if down and not b.down and not pressed then pressed = b end
                b.down = down
                if not down then b.awaitRelease = nil end
            end
            if b.hit then
                local okh, over = pcall(function() return b.widget.btnShow:IsHovered() end)
                over = okh and over == true
                if over ~= b.over then
                    b.over = over
                    if b.card then
                        b.card.over = over
                        paintCard(b.card)
                    elseif b.checkOf then
                        b.checkOf.checkOver = over
                        paintCard(b.checkOf)
                    elseif b.row then
                        pcall(function() b.row.back:SetBrushColor(over and ROW_HOVER or CLEAR) end)
                    end
                end
            end
        end
    end
    if pressed then
        -- (the button's own click event comes when the mouse is let go: not again)
        pressed.awaitRelease = true
        fire(pressed)
        if not ui then return end
    end
    studioTick(player)
end

---------------------------------------------------------------- for tests and the console

-- Presses a button by its label ("card3", "group:FURNITURE", "LAMP", "NEXT", "X").
function C.click(label)
    local u = ui
    if not u then return false end
    for _, b in ipairs(u.buttons) do
        if b.label == label then
            b.firedAt = nil
            fire(b)
            return true
        end
    end
    return false
end

function C.search(q)
    if not ui then return false end
    C.query = q or ""
    C.pages.search = 1
    pcall(function() ui.edit:SetText(FText(C.query)) end)
    fill()
    return true
end

function C.state()
    local u = ui
    local m = loadMine()
    local own = {}
    for _, g in ipairs(m.groups) do own[#own + 1] = g.name .. ":" .. #g.set.list end
    local out = { open = u ~= nil, group = C.group, query = C.query, marked = #m.marked.list, hidden = #m.hidden.list, own = own }
    if u then
        out.page, out.pages, out.count, out.layout, out.typing = u.page, u.pages, u.count, u.layout, u.typing
        out.cards = {}
        for i, card in ipairs(u.cards) do out.cards[i] = card.entry and card.entry.path or false end
        out.stages = {}
        for i = 1, #u.cards do
            local cell = studio and studio.cells[i]
            out.stages[i] = cell and (cell.stage or "-") or "none"
        end
    end
    return out
end

function C.entries()
    readList()
    loadMine()
    return entries, groups
end

-- (tests: the studio of card i)
function C.cell(i) return studio and studio.cells[i] or nil end

return C

end
