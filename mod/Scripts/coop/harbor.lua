-- DDS Multiplayer (co-op): the boat hall of the old harbor as a hideout.
--
-- The game's boat hall by the smugglers' landing (north of East Kowloon's gate) is a closed
-- shell full of scrap. Here it becomes a hideout of the game:
--
--   - the area that is rented, the camera the game shows it with and a save station, made
--     in every game alike and in no save; its row and what the save keeps of it go through
--     coop/bends.lua like the Kowloon floors (Bends.rented);
--   - it is offered once all three Kowloon areas have Harbor.RESPECT respect each; that it
--     was reached is kept with the world, so respect lost later does not take it away;
--   - the scrap on the hall's floor is put away (hidden and walked through) while a player is
--     near, for everybody and whether rented or not; the walkways, pillars, lamps stay;
--   - the metal door at the south-east corner is a way in, and the two roller gates (the truck
--     gate beside it, the one in the west wall to the yard behind) are the game's garage doors
--     in place of the models: all three locked until the hall is rented;
--   - what it adds goes to Camp #174: the hall lies outside every sale area, so a second box
--     of that area is put round it, the way the game joins two boxes to one area;
--   - stairs from the west walkway down to the floor, no rain under the roof, nothing to tag.
--
-- Nothing is kept of the hall's own pieces from one look to the next: its inside is a level
-- of its own that the game takes away and brings back.

local Core = require("core")
local World = require("coop.world")
local Repl = require("coop.repl")
local Guests = require("coop.guests")
local Bends = require("coop.bends")

local log, valid = Core.log, Core.valid

local GEN = (rawget(_G, "DDSMP_HARBOR_GEN") or 0) + 1
_G.DDSMP_HARBOR_GEN = GEN
local function live() return rawget(_G, "DDSMP_HARBOR_GEN") == GEN end

local Harbor = { stats = { cleared = 0, passes = 0 } }

Harbor.RESPECT = 700
Harbor.AREAS = { "KOWLOON_WEST", "KOWLOON_MID", "KOWLOON_EAST" }
-- the hall's inside: x0 x1 y0 y1, its floor, the underside of its roof
Harbor.ROOM = { x0 = -16480, x1 = -14580, y0 = 9510, y1 = 11810, floor = 150, roof = 1439 }
Harbor.HIDEOUT = { id = "DDSMP-OLD-HARBOR", from = "HIDEOUT-OLDTOWN-SMALL-WAREHOUSE", name = "Old harbor", level = 99, offered = 1, price = 10000,
    sort = 40, save = true, group = "harbor", area = "Camp #174", boosts = { respect = 200, clients = 2, dealers = 1 },
    text = "The boat hall at the old harbor, outside Kowloon's east gate. Two floors high, with a truck gate at each end.", picture = "hideout_harbor" }
-- the game's own door into the hall, by its place
Harbor.DOOR = { cls = "/Game/Interactive/doorBase.doorBase_C", x = -14570, y = 9605 }
-- the drive-in before the east gate: the ramp's foot and head (x, height), the sill's inner end, its width
Harbor.DRIVE = { x0 = -14200, foot = 99, x1 = -14485, top = 151, sill = -14615, y0 = 9770, y1 = 10150 }
Harbor.PILLARS = { { -14961, 11716.5 }, { -16291, 11716.5 }, { -16378, 9581.5 }, { -14806, 9581.5 }, { -16377, 10711.5 } }
-- Light: the game's lamp (without its model) before some of the hall's own wall fittings, the
-- lower ring and the upper one; all of them on one game switch inside the east door.
-- { x, y, z of the fitting, the way into the hall from it (x, y) }
Harbor.LAMPS = {
    { -14586, 10695, 530, -1, 0 }, { -14586, 11285, 530, -1, 0 }, { -15105, 11805, 530, 0, -1 }, { -16090, 11805, 530, 0, -1 },
    { -16475, 11110, 570, 1, 0 }, { -16475, 10240, 570, 1, 0 }, { -16060, 9515, 570, 0, 1 }, { -15115, 9515, 570, 0, 1 },
    { -14585, 10695, 990, -1, 0 }, { -15105, 11805, 990, 0, -1 }, { -16090, 11805, 990, 0, -1 },
    { -16475, 11110, 1030, 1, 0 }, { -16475, 10240, 1030, 1, 0 }, { -15620, 9515, 1030, 0, 1 },
}
Harbor.LAMP = { off = 70, bright = 3, reach = 1900 }      -- how far before the wall, times the game's brightness, how far it shines
-- A soft light without a lamp, high in the hall, on with the lamps: { x, y, z } each
Harbor.FILL = { intensity = 9000, reach = 3200, color = { R = 1, G = 0.9, B = 0.74, A = 1 },
    { -15060, 10660, 1150 }, { -16000, 10660, 1150 } }
Harbor.SWITCH = { x = -14586, y = 9715, z = 290, yaw = 90 }
-- Rails for what hangs from a ceiling (the roof is far too high): two bars with ties, hung
-- from the roof on rods. { x0, x1, y } each, from the edge of the steel platforms to the east
-- wall; `z`: their underside, level with the top of the lower windows. `ties`: how many stretches a rail is tied into;
-- a rod stands on every `rod`th tie.
Harbor.RAILS = { z = 500, wide = 70, bar = 5, ties = 8, rod = 4,
    { -16105, -14585, 10500 }, { -16105, -14585, 10800 }, { -16105, -14585, 11100 }, { -16105, -14585, 11400 } }
-- the steel platforms before the walkways (their underside takes what hangs from a ceiling): x0, x1, y0, y1, underside
Harbor.PLATFORMS = { { -15505, -15016, 11444, 11592, 635 }, { -16019, -15530, 11443, 11591, 640 }, { -16259, -16111, 10740, 11229, 665 },
    { -16258, -16109, 10221, 10710, 655 }, { -16265, -15776, 9718, 9866, 620 } }
-- Growing. The map forbids planting on the whole harbor ground, the hall's floor with it:
-- that area is switched off and areas of our own forbid the ground round the hall instead.
Harbor.GROW = { gap = 40 }
-- the tap for water bottles, at the south wall
Harbor.SINK = { x = -15050, y = 9531, yaw = 90 }
Harbor.NEAR = 7000           -- the scrap is looked for while the player is this near the hall's middle
Harbor.ZONE = "EAST-CAMP"    -- the sale area the hall's boosts go to
Harbor.LEVELS = { stream_desert_port = true, stream_desert_portInteriors = true }
-- The roller gates: the game's garage door (its place, turn, stretch to the opening) for the
-- model that hangs there. The wing swings to the door's own back: into the hall.
Harbor.GATES = {
    { cls = "/Game/Interactive/GarageDoors/garage4m01.garage4m01_C", x = -14546, y = 9960, z = 152, yaw = 0, sy = 395 / 380, sz = 362 / 242, w = 395, h = 362 },
    { cls = "/Game/Interactive/GarageDoors/garage5m01.garage5m01_C", x = -16522, y = 11513, z = 152, yaw = 180, sy = 502 / 480, sz = 498 / 242, w = 502, h = 498 },
}
-- Models of the hall that are put away for good: the two gate models, the railing where the
-- stairs leave the west walkway.
Harbor.AWAY = {
    { model = "SM_metal_gate_01", x = -14546, y = 9960 }, { model = "SM_metal_gate_01", x = -16522, y = 11513 },
    { model = "SM_Fence_1", x = -16270, y = 10165 },
}
-- The tree behind the north wall whose branches reach into the corner (one of the map's
-- trees, drawn in a bundle with others of its square, 32 or 64 m wide: its place in the bundle is
-- moved under the ground).
Harbor.TREE = { x = -16319, y = 11901, square = 3200 }
-- Stairs from the west walkway (665) to the floor: a flight to a landing at 370 (two flights
-- wide and deep), then a straight flight, turned a quarter, down to the floor: its flat head
-- lies on the landing, its foot is under the floor. Railings: the walkways' own railing model
-- round the open edges of the landing and of the first flight's head, thin bars of our own
-- down both sides of each flight (the stair models' own railings close their heads off).
local STAIR = "/Game/StaticMeshes/BuildingsModular/a_stairsTop.a_stairsTop"
local STAIR2 = "/Game/StaticMeshes/BuildingsModular/a_stairsTop02.a_stairsTop02"
local FENCE = "/Game/IndustrialBuilding5/Meshes/SM_Fence_1.SM_Fence_1"     -- 256 long from its origin, toward -y unturned
local STAIR_SKIN = "/Game/StaticMeshes/BuildingsModular/a_stairsTopMat.a_stairsTopMat"
Harbor.STAIRS = {
    first = { x = -16140, y = 10090, z = 370, yaw = 180 },
    landing = { x0 = -15823, x1 = -15583, y0 = 9975, y1 = 10215, top = 370, thick = 10 },
    second = { x = -15708, y = 9983, z = 82.5, yaw = 90 },
    -- the landing's open edges: where a railing starts, its turn, its length
    rails = { { -15583, 10215, -90, 240, 370 }, { -15583, 10215, 0, 240, 370 }, { -15703, 9975, -90, 120, 370 }, { -15823, 10095, 0, 120, 370 },
        -- the first flight's head: its north end, its east edge beside the steps, its south end
        { -16140, 10215, -90, 120, 658 }, { -16140, 10095, 0, 205, 658 }, { -16140, 9890, -90, 120, 658 } },
    -- the flights' sides: from the top step to the foot (x, y, z of the tread at each end)
    sides = { { -16140, 10098, 658, -15823, 10098, 370 }, { -16140, 10212, 658, -15823, 10212, 370 },
        { -15700, 9983, 370, -15700, 9741, 152 }, { -15586, 9983, 370, -15586, 9741, 152 } },
    bar = 4, hand = 95, mid = 50,
}

-- What is scrap: the model's name starts with one of these, and the piece stands on the hall's
-- floor (below CLEAR_TOP) inside its walls.
Harbor.SCRAP = { "Barrel_", "SM_barrel", "Cargo_Container", "Crate_", "SM_Barbed_wire", "SM_Cabin", "SM_Cardboard_box", "SM_Cart",
    "SM_Garbage_bag", "SM_Pallet", "SM_Pipe", "SM_Platform_Water_Tank", "SM_Water_Tank", "SM_Wheel", "SM_wheel", "SM_Window_2",
    "SM_window_01", "SM_Wooden_Box", "SM_boat", "SM_tin_of_paint", "SM_wooden_pallet", "Wooden_Pallet", "SM_electrical_contact",
    "SM_Metal_Door" }
Harbor.CLEAR_TOP = 600
-- What is put away, by its name in the game's levels (asking for a piece by its name takes a
-- tenth of a millisecond; going through every model of the world a third of a second). A piece
-- is only touched while its model and place are the ones of AWAY or SCRAP.
Harbor.THINGS = {
    ["/Game/Levels/StreamingLevels/stream_desert_portInteriors.stream_desert_portInteriors:PersistentLevel."] =
        "SM_boat3_81 Barrel_11 Barrel_12 Barrel_13 Cargo_Container_Orange4_330 Crate_21 Crate_22 Crate_23 " ..
        "SM_Barbed_wire_181 SM_barrel2_88 SM_barrel3_91 SM_Cabin_3 SM_Cardboard_box_14 SM_Cardboard_box_15 " ..
        "SM_Cardboard_box_16 SM_Cardboard_box_17 SM_Cart_4 SM_Garbage_bag_27 SM_Garbage_bag_28 SM_Metal_Door_20 " ..
        "SM_Pallet_11 SM_Pallet_12 SM_Pipe_5 SM_Platform_Water_Tank_5 SM_tin_of_paint_4 SM_Water_Tank_14 SM_Wheel_31 " ..
        "SM_Wheel_32 SM_Wheel_33 SM_Window_28 SM_Wooden_Box_15 SM_Wooden_Box_16 SM_wooden_pallet_15 Wooden_Pallet_4",
    ["/Game/Levels/StreamingLevels/stream_desert_port.stream_desert_port:PersistentLevel."] =
        "SM_Fence_7 Barrel_14 SM_barrel4 SM_metal_gate_5 SM_Water_Tank_15 SM_Water_Tank_16 SM_Water_Tank_17 " ..
        "SM_Water_Tank_18 SM_Water_Tank_BG_8 SM_Window_29",
    ["/Game/Levels/theCity.theCity:PersistentLevel."] =
        "SM_electrical_contact_286 SM_metal_gate_2",
}

local RENT = "/Game/Interactive/rentAppartmentArea.rentAppartmentArea_C"
local PICKER = "/Game/AppartmentSystem/appartmentWallPicker.appartmentWallPicker_C"
local VIEWER = "/Game/AppartmentSystem/appartmentViewerPawn.appartmentViewerPawn_C"
local STATION = "/Game/Interactive/saveStation.saveStation_C"
local GIZMO = "/Game/TerritorySpraying/sprayAreaGizmo.sprayAreaGizmo_C"
local GARAGE_BASE = "/Game/Interactive/garageDoorBase.garageDoorBase_C"
local BUNDLE = "/Game/StaticMeshes/BuildingsModular/docksPlaneConcreteBP.docksPlaneConcreteBP_C"
local DENIERS = "/Game/Drugs/DrugProduction/WeedClasses/WeedDenierArea.WeedDenierArea_C"
local LOADER = "/Game/WorldControlers/streamMapLoader.streamMapLoader_C"
local PLAIN = "/Script/Engine.StaticMeshActor"
local CUBE = "/Engine/BasicShapes/Cube.Cube"
local LAMP = "/Game/Interactive/appartmentLight.appartmentLight_C"
local DENIER = "/Game/Drugs/DrugProduction/WeedClasses/WeedDenierArea.WeedDenierArea_C"
local SINK = "/Game/Drugs/DrugProduction/WeedClasses/interactiveWaterSinkBP.interactiveWaterSinkBP_C"
local SWITCH = "/Game/StaticMeshes/BuildingsModular/Interior/wallSwitchLightBP.wallSwitchLightBP_C"
local KINDS = "/Game/PhysicalMaterials/"

local S = { world = nil, made = nil, lookAt = 0, told = {}, clearAt = 0, gateAt = 0 }

local function active() return World.extras() and Core.config.Kowloon ~= false end

local function asset(path)
    local o = StaticFindObject(path)
    if valid(o) then return o end
    pcall(function() o = LoadAsset((path:gsub("%.[^%./]+$", ""))) end)
    o = StaticFindObject(path)
    return valid(o) and o or nil
end

local function importText(o, name, text)
    local done = false
    local c = o:GetClass()
    for _ = 1, 12 do
        if done or not valid(c) then break end
        pcall(function()
            c:ForEachProperty(function(p)
                if not done and p:GetFName():ToString() == name then
                    done = pcall(function() p:ImportText(text, p:ContainerPtrToValuePtr(o), 0, o) end)
                end
            end)
        end)
        local ok, super = pcall(function() return c:GetSuperStruct() end)
        if not ok then break end
        c = super
    end
    return done
end

local function vector(x, y, z) return string.format("(X=%.1f,Y=%.1f,Z=%.1f)", x, y, z) end

-- One of the game's actors put into the world; nothing of it may go into the game's save.
local function spawn(world, path, x, y, z, yaw)
    local class = asset(path)
    if not class then error("no class " .. path) end
    local a = world:SpawnActor(class, { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = yaw or 0, Roll = 0 })
    if not valid(a) then error("nothing made of " .. path) end
    for _, k in ipairs({ "RamaSave", "RamaSaveComponent", "RamaSave_0" }) do
        pcall(function() local c = a[k] if valid(c) then c:K2_DestroyComponent(a) end end)
    end
    return a
end

-- An unseen plate of the game's "floor", "wall" or "ceiling" kind, which only the view's line
-- meets: furniture goes where that line meets such a surface (see coop/kowloon.lua).
-- `kind` nil: a plate of no kind (nothing is put on it, no tag goes on what is behind it).
-- `only`: the one kind of line it stops (3 = sight, 4 = the camera's, which the game's rain
-- looks up along), else both.
local function plate(world, into, kind, x, y, z, sx, sy, sz, only)
    local a = world:SpawnActor(StaticFindObject(PLAIN), { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then error("no plate") end
    a:SetMobility(2)
    local c = a.StaticMeshComponent
    c:SetStaticMesh(asset(CUBE))
    a:SetActorScale3D({ X = sx / 100, Y = sy / 100, Z = sz / 100 })
    local m = kind and asset(KINDS .. kind .. "PhysMat." .. kind .. "PhysMat")
    if m then c:SetPhysMaterialOverride(m) end
    c:SetCollisionEnabled(1)
    c:SetCollisionResponseToAllChannels(0)
    if only then
        c:SetCollisionResponseToChannel(only, 2)
    else
        c:SetCollisionResponseToChannel(3, 2)
        c:SetCollisionResponseToChannel(4, 2)
    end
    c:SetCastShadow(false)
    a:SetActorHiddenInGame(true)
    into[#into + 1] = a
    return a
end

-- A model piece that is seen and stood on.
local function piece(world, into, model, x, y, z, yaw, sx, sy, sz, skin, pitch)
    local mesh = asset(model)
    if not mesh then error("no model " .. model) end
    local a = world:SpawnActor(StaticFindObject(PLAIN), { X = x, Y = y, Z = z }, { Pitch = 0, Yaw = 0, Roll = 0 })
    if not valid(a) then error("no piece") end
    a:SetMobility(2)
    a.StaticMeshComponent:SetStaticMesh(mesh)
    if sx then a:SetActorScale3D({ X = sx, Y = sy, Z = sz }) end
    if (yaw and yaw ~= 0) or pitch then a:K2_SetActorLocationAndRotation({ X = x, Y = y, Z = z }, { Pitch = pitch or 0, Yaw = yaw or 0, Roll = 0 }, false, {}, true) end
    local m = skin and asset(skin)
    if m then a.StaticMeshComponent:SetMaterial(0, m) end
    into[#into + 1] = a
    return a
end

-- The model actor of that name standing at a place (not one of `mine`), or nil.
local function modelAt(model, x, y, r, mine)
    for _, a in ipairs(Core.actors(PLAIN) or {}) do
        local hit = false
        pcall(function()
            local l = a:K2_GetActorLocation()
            if math.abs(l.X - x) > r or math.abs(l.Y - y) > r then return end
            if mine and a:GetAddress() == mine then return end
            local comp = a.StaticMeshComponent
            if not valid(comp) then return end
            local mesh = comp.StaticMesh
            if not valid(mesh) then return end
            hit = mesh:GetFName():ToString() == model
        end)
        if hit then return a end
    end
    return nil
end

---------------------------------------------------------------- the respect asked for

local function strip(text) return (tostring(text):gsub('^"', ""):gsub('"$', "")) end

-- The respect in each of Harbor.AREAS (nil for one the world does not have).
function Harbor.respect()
    local sam = Core.find("saleAreaManager_C")
    if not valid(sam) then return nil end
    local e = Repl.export(sam, { "saleAreaStrings", "saleAreaExposure" })
    local ids, values = Repl.splitArray(e.saleAreaStrings or "()"), Repl.splitArray(e.saleAreaExposure or "()")
    local at = {}
    for i, id in ipairs(ids) do at[strip(id)] = i end
    local out = {}
    for k, id in ipairs(Harbor.AREAS) do out[k] = at[id] and tonumber(values[at[id]]) or nil end
    return out
end

-- True once every area has had the respect (kept with the world from then on).
function Harbor.earned()
    local data = Guests.worldData("harbor")
    if data.open == true then return true end
    if World.role == "guest" then return S.hostOpen == true end
    local r = Harbor.respect()
    if not r then return false end
    for k = 1, #Harbor.AREAS do
        if not r[k] or r[k] < Harbor.RESPECT then return false end
    end
    data.open = true
    log("Harbor: every Kowloon area has %d respect: the old harbor is offered from now on", Harbor.RESPECT)
    return true
end

---------------------------------------------------------------- the hideout

local function make(player)
    local world = player:GetWorld()
    local R, h = Harbor.ROOM, Harbor.HIDEOUT
    local cx, cy = (R.x0 + R.x1) / 2, (R.y0 + R.y1) / 2
    local hx, hy = (R.x1 - R.x0) / 2, (R.y1 - R.y0) / 2
    local hz = (R.roof - R.floor) / 2
    local cz = R.floor + hz
    local made = { extra = {} }
    -- the camera of the game's hideout screen: on an arm round the hall's middle, from over the door
    local arm = 1000
    made.pawn = spawn(world, VIEWER, cx, cy, R.floor + 250, 135)
    made.pawn.camRotOffset = -30
    made.pawn.camArmLength = arm
    made.pawn.SpringArm.TargetArmLength = arm
    made.pawn.SpringArm:K2_SetRelativeRotation({ Pitch = -30, Yaw = 0, Roll = 0 }, false, {}, false)
    made.picker = spawn(world, PICKER, cx, cy, R.floor + 200, 135)
    made.picker.appartmentViewer = made.pawn
    local rent = spawn(world, RENT, cx, cy, cz, 0)
    importText(rent, "HideoutID", h.id)
    importText(rent, "AreaSizeStatic", vector(hx, hy, hz))
    importText(rent, "areaSize", vector(hx, hy, hz))
    rent.wallPickerRef = made.picker
    rent.OriginalInstance = true
    rent.HideoutSortingIndex = h.sort
    rent.areaMinLevel = h.level
    rent.areaPrice = h.price
    rent.areaSaveStation = h.save == true
    rent.Overlap:SetBoxExtent({ X = hx, Y = hy, Z = hz }, true)
    h.half = { hx, hy, hz }
    made.actor = rent
    -- plates for furniture: the floor, the roof's underside, the walkways' tops, the four walls
    -- up to over the walkways' heads (none across the door and the gate of the east wall)
    local ok, e = pcall(function()
        local into = made.extra
        plate(world, into, "floor", cx, cy, R.floor + 2, 2 * hx, 2 * hy, 1)
        plate(world, into, "ceiling", cx, cy, R.roof - 1, 2 * hx, 2 * hy, 1)
        local high = 850
        local wz = R.floor + high / 2
        local top = R.floor + high
        local west = Harbor.GATES[2]
        local w0, w1 = west.y - 249, west.y + 249                                           -- the west gate's stretch
        plate(world, into, "wall", R.x0 + 1, (R.y0 + w0) / 2, wz, 1, w0 - R.y0, high)       -- west, south of its gate
        plate(world, into, "wall", R.x0 + 1, (w1 + R.y1) / 2, wz, 1, R.y1 - w1, high)       -- west, north of it
        plate(world, into, "wall", cx, R.y0 + 1, wz, 2 * hx, 1, high)                       -- south
        plate(world, into, "wall", cx, R.y1 - 1, wz, 2 * hx, 1, high)                       -- north
        local from, to = 10200, R.y1                                                        -- east, north of the gate
        plate(world, into, "wall", R.x1 - 1, (from + to) / 2, wz, 1, to - from, high)
        -- under the walkways, for what hangs from a ceiling (the roof is too high for it)
        for _, w in ipairs({ { -15640, -14580, 11590, 11812 }, { -16485, -15425, 11590, 11812 }, { -16485, -16263, 10530, 11590 },
            { -16485, -16263, 9495, 10555 }, { -16270, -15210, 9503, 9725 }, { -15620, -14560, 9503, 9725 } }) do
            local x0, x1 = math.max(w[1], R.x0), math.min(w[2], R.x1)
            local y0, y1 = math.max(w[3], R.y0), math.min(w[4], R.y1)
            plate(world, into, "ceiling", (x0 + x1) / 2, (y0 + y1) / 2, 653.5, x1 - x0, y1 - y0, 1)
            plate(world, into, "floor", (x0 + x1) / 2, (y0 + y1) / 2, 667, x1 - x0, y1 - y0, 1)
        end
        -- (these stop the sight's and the camera's line both: the game tests a wall for a tag
        -- along the camera's)
        -- nothing is tagged inside: the walls above the furniture's plates, the east wall
        -- round its door and gate (the doors themselves stay free to be used)
        local uz, uh = (top + R.roof) / 2, R.roof - top
        plate(world, into, nil, R.x0 + 2, (R.y0 + w0) / 2, uz, 1, w0 - R.y0, uh)
        plate(world, into, nil, R.x0 + 2, (w1 + R.y1) / 2, uz, 1, R.y1 - w1, uh)
        plate(world, into, nil, R.x0 + 2, west.y, (660 + R.roof) / 2, 1, w1 - w0, R.roof - 660)
        plate(world, into, nil, cx, R.y0 + 2, uz, 2 * hx, 1, uh)
        plate(world, into, nil, cx, R.y1 - 2, uz, 2 * hx, 1, uh)
        plate(world, into, "wall", R.x1 - 1, (R.y0 + from) / 2, (530 + top) / 2, 1, from - R.y0, top - 530)
        plate(world, into, nil, R.x1 - 2, (R.y0 + from) / 2, uz, 1, from - R.y0, uh)
        plate(world, into, nil, R.x1 - 2, (from + R.y1) / 2, uz, 1, R.y1 - from, uh)
        plate(world, into, nil, R.x1 - 2, (R.y0 + 9550) / 2, (R.floor + 530) / 2, 1, 9550 - R.y0, 530 - R.floor)
        -- (the wall over the east door; the sides and the top of both gateways, as deep as the wall)
        plate(world, into, nil, R.x1 - 2, (9550 + 9675) / 2, (375 + 530) / 2, 1, 9675 - 9550, 530 - 375)
        for _, g in ipairs(Harbor.GATES) do
            local out = g.yaw == 0 and 1 or -1                  -- which way is outside, along x
            local face = g.yaw == 0 and R.x1 or R.x0
            local depth = math.abs(g.x - face) + 6
            local mx = face + out * depth / 2
            local half, head = g.w / 2, g.z + g.h
            plate(world, into, nil, mx, g.y - half + 1, (g.z + head) / 2, depth, 1, g.h)
            plate(world, into, nil, mx, g.y + half - 1, (g.z + head) / 2, depth, 1, g.h)
            plate(world, into, nil, mx, g.y, head - 18, depth, g.w, 1)       -- (under the arch of the opening)
            plate(world, into, nil, face - out * 2, g.y, head - 2, 1, g.w + 20, 50)
        end
        -- (the pillars standing free of the walls)
        for _, c in ipairs(Harbor.PILLARS) do plate(world, into, nil, c[1], c[2], (R.floor + 1072) / 2, 66, 33, 1072 - R.floor) end
        plate(world, into, nil, R.x1 - 2, (9675 + 9765) / 2, wz, 1, 9765 - 9675, high)
        plate(world, into, nil, R.x1 - 2, (10155 + from) / 2, wz, 1, from - 10155, high)
        -- no rain under the roof: the game's rain looks 8 m up from the player for a roof, and
        -- this one is higher. A plate the rain's line meets, over the walkways' heads.
        plate(world, into, nil, cx, cy, R.floor + 850, 2 * hx, 2 * hy, 1, 4)
    end)
    if not ok then log("Harbor: the hall could not be lined for furniture: %s", tostring(e)) end
    -- its boosts go to Camp #174: a second box of that area round the hall. (The game adds a
    -- second box's default dealers to the area a second time: with no table to look them up
    -- in, this box brings the hideout's numbers alone.)
    local ok2, e2 = pcall(function()
        local g = spawn(world, GIZMO, cx, cy, cz, 0)
        made.extra[#made.extra + 1] = g
        importText(g, "saleAreaAffected", Harbor.ZONE)
        g.secondary = true
        importText(g, "SaleAreas", "None")
        importText(g, "gizmoSizing", vector(hx + 50, hy + 50, hz + 50))
        g.Box:SetBoxExtent({ X = hx + 50, Y = hy + 50, Z = hz + 50 }, true)
        made.gizmo = g
    end)
    if not ok2 then log("Harbor: the hall could not be joined to its sale area: %s", tostring(e2)) end
    -- the gates
    made.gates = {}
    for i, g in ipairs(Harbor.GATES) do
        local ok3, e3 = pcall(function()
            local a = spawn(world, g.cls, g.x, g.y, g.z, 0)
            a:K2_SetActorLocationAndRotation({ X = g.x, Y = g.y, Z = g.z }, { Pitch = 0, Yaw = g.yaw, Roll = 0 }, false, {}, true)
            a:SetActorScale3D({ X = 1, Y = g.sy, Z = g.sz })
            a.garageLocked = true
            a.canLockpick = false
            made.gates[i] = a
            made.extra[#made.extra + 1] = a
        end)
        if not ok3 then log("Harbor: gate %d could not be made: %s", i, tostring(e3)) end
    end
    -- the east gate's drive-in: the game's ramp model carries nobody (a walker is on the ground
    -- under it and meets the hall's floor as a step too high). An unseen slope and sill on it.
    local ok5, e5 = pcall(function()
        local D = Harbor.DRIVE
        local run, rise = D.x0 - D.x1, D.top - D.foot
        local len, tilt = math.sqrt(run * run + rise * rise), math.deg(math.atan(rise, run))
        local nx, nz = rise / len, run / len
        local a = piece(world, made.extra, CUBE, (D.x0 + D.x1) / 2 + nx * 5, (D.y0 + D.y1) / 2, (D.foot + D.top) / 2 - nz * 5, 180,
            len / 100, (D.y1 - D.y0) / 100, 0.1, nil, tilt)
        a:SetActorHiddenInGame(true)
        local b = piece(world, made.extra, CUBE, (D.x1 + D.sill) / 2, (D.y0 + D.y1) / 2, D.top - 5, 0, (D.x1 - D.sill) / 100, (D.y1 - D.y0) / 100, 0.1)
        b:SetActorHiddenInGame(true)
    end)
    if not ok5 then log("Harbor: the drive-in could not be made: %s", tostring(e5)) end
    -- light: the lamps, the first of them on the switch (the others follow it, see the hook)
    local ok6, e6 = pcall(function()
        local L = Harbor.LAMP
        made.lamps = {}
        for i, q in ipairs(Harbor.LAMPS) do
            local a = spawn(world, LAMP, q[1] + q[4] * L.off, q[2] + q[5] * L.off, q[3], 0)
            made.extra[#made.extra + 1] = a
            made.lamps[i] = a
            pcall(function() a.StaticMesh:SetVisibility(false, false) end)
            pcall(function() a.StaticMesh:SetCollisionEnabled(0) end)
            pcall(function() a.baseBrightness = a.baseBrightness * L.bright end)
            pcall(function() a.PointLight:SetAttenuationRadius(L.reach) end)
            pcall(function() a.PointLight:SetCastShadows(false) end)
            -- (lit from any distance: the game's lamp goes dark some way off, the far end of the hall with it)
            pcall(function()
                local c = a.PointLight
                c.MaxDrawDistance, c.MaxDistanceFadeRange = 0, 0
                c:MarkRenderStateDirty()
            end)
        end
        made.fill = {}
        local F = Harbor.FILL
        for _, q in ipairs(F) do
            local l = world:SpawnActor(StaticFindObject("/Script/Engine.PointLight"), { X = q[1], Y = q[2], Z = q[3] }, { Pitch = 0, Yaw = 0, Roll = 0 })
            if valid(l) then
                made.extra[#made.extra + 1] = l
                made.fill[#made.fill + 1] = l
                local c = l.LightComponent
                c:SetMobility(2)
                c:SetCastShadows(false)
                c:SetIntensity(F.intensity)
                c:SetAttenuationRadius(F.reach)
                c:SetLightColor(F.color, true)
                c:SetVisibility(false, false)
            end
        end
        local w = Harbor.SWITCH
        local sw = spawn(world, SWITCH, w.x, w.y, w.z, 0)
        made.extra[#made.extra + 1] = sw
        sw:K2_SetActorLocationAndRotation({ X = w.x, Y = w.y, Z = w.z }, { Pitch = 0, Yaw = w.yaw, Roll = 0 }, false, {}, true)
        sw.lightRef = made.lamps[1]
        made.switch = sw
    end)
    if not ok6 then log("Harbor: the light could not be made: %s", tostring(e6)) end
    -- the rails
    local ok7, e7 = pcall(function()
        local Q = Harbor.RAILS
        local function bar(x, y, z, sx, sy, sz)
            local a = piece(world, made.extra, CUBE, x, y, z, 0, sx / 100, sy / 100, sz / 100, STAIR_SKIN)
            a:SetActorEnableCollision(false)
        end
        local zc = Q.z + Q.bar / 2
        for _, r in ipairs(Q) do
            local x0, x1, y = r[1], r[2], r[3]
            local len, mx = x1 - x0, (x0 + x1) / 2
            bar(mx, y - Q.wide / 2, zc, len, Q.bar, Q.bar)
            bar(mx, y + Q.wide / 2, zc, len, Q.bar, Q.bar)
            for k = 0, Q.ties do
                local x = x0 + len * k / Q.ties
                bar(x, y, zc, Q.bar, Q.wide, Q.bar)
                if k % Q.rod == 0 then bar(x, y, (zc + R.roof) / 2, 3, 3, R.roof - zc) end
            end
            plate(world, made.extra, "ceiling", mx, y, Q.z - 1.5, len, Q.wide + 10, 1)
        end
        for _, f in ipairs(Harbor.PLATFORMS) do
            plate(world, made.extra, "ceiling", (f[1] + f[2]) / 2, (f[3] + f[4]) / 2, f[5] - 1.5, f[2] - f[1], f[4] - f[3], 1)
        end
    end)
    if not ok7 then log("Harbor: the rails could not be made: %s", tostring(e7)) end
    -- the tap
    local ok8, e8 = pcall(function()
        local k = Harbor.SINK
        local a = spawn(world, SINK, k.x, k.y, R.floor + 2, 0)
        made.extra[#made.extra + 1] = a
        a:K2_SetActorLocationAndRotation({ X = k.x, Y = k.y, Z = R.floor + 2 }, { Pitch = 0, Yaw = k.yaw, Roll = 0 }, false, {}, true)
        made.sink = a
    end)
    if not ok8 then log("Harbor: the tap could not be made: %s", tostring(e8)) end
    -- the stairs (the first flight only where none stands there already)
    local ok4, e4 = pcall(function()
        local T, into = Harbor.STAIRS, made.extra
        if not modelAt("a_stairsTop", T.first.x, T.first.y, 20) then
            made.flight = piece(world, into, STAIR, T.first.x, T.first.y, T.first.z, T.first.yaw)
        end
        local L = T.landing
        local lx, ly = (L.x0 + L.x1) / 2, (L.y0 + L.y1) / 2
        piece(world, into, CUBE, lx, ly, L.top - L.thick / 2, 0, (L.x1 - L.x0) / 100, (L.y1 - L.y0) / 100, L.thick / 100, STAIR_SKIN)
        local legs = L.top - L.thick - R.floor
        for _, c in ipairs({ { L.x0 + 6, L.y0 + 6 }, { L.x1 - 6, L.y0 + 6 }, { L.x0 + 6, L.y1 - 6 }, { L.x1 - 6, L.y1 - 6 } }) do
            piece(world, into, CUBE, c[1], c[2], R.floor + legs / 2, 0, 0.08, 0.08, legs / 100, STAIR_SKIN)
        end
        piece(world, into, STAIR2, T.second.x, T.second.y, T.second.z, T.second.yaw)
        for _, r in ipairs(T.rails) do piece(world, into, FENCE, r[1], r[2], r[5], r[3], 1, r[4] / 256, 1) end
        local t = T.bar / 100
        for _, d in ipairs(T.sides) do
            local dx, dy, dz = d[4] - d[1], d[5] - d[2], d[6] - d[3]
            local run = math.sqrt(dx * dx + dy * dy)
            local yaw, pitch = math.deg(math.atan(dy, dx)), math.deg(math.atan(dz, run))
            local len = math.sqrt(run * run + dz * dz)
            for _, up in ipairs({ T.hand, T.mid }) do
                piece(world, into, CUBE, (d[1] + d[4]) / 2, (d[2] + d[5]) / 2, (d[3] + d[6]) / 2 + up, yaw, len / 100, t, t, STAIR_SKIN, pitch)
            end
            for k = 0, 3 do
                local f = k / 3
                piece(world, into, CUBE, d[1] + dx * f, d[2] + dy * f, d[3] + dz * f + T.hand / 2, 0, t, t, T.hand / 100, STAIR_SKIN)
            end
        end
    end)
    if not ok4 then log("Harbor: the stairs could not be made: %s", tostring(e4)) end
    if h.save then
        -- on the south wall, beside the corner the door is in
        local made1, what = pcall(spawn, world, STATION, -14900, R.y0 + 4, R.floor + 160, 90)
        if made1 then made.extra[#made.extra + 1] = what else log("Harbor: no save station: %s", tostring(what)) end
    end
    return made
end

-- The hall's own door: locked while nobody rents the hall, open to use once it is rented.
local function door(rented)
    for _, d in ipairs(Core.actors(Harbor.DOOR.cls) or {}) do
        local hit = false
        pcall(function()
            local l = d:K2_GetActorLocation()
            hit = math.abs(l.X - Harbor.DOOR.x) < 80 and math.abs(l.Y - Harbor.DOOR.y) < 80
        end)
        if hit then
            pcall(function()
                if rented then
                    if d.doorLocked == true then d.doorLocked = false end
                else
                    if d.doorLocked ~= true and d.doorIsOpen ~= true then d.doorLocked = true end
                    d.canLockpick = false
                end
            end)
            return d
        end
    end
    return nil
end

-- The gates follow the same rule (their own lock is shared like any door's by place).
local function gates(m, rented)
    for _, a in pairs(m.gates or {}) do
        pcall(function()
            if not Core.alive(a) then return end
            if rented then
                if a.garageLocked == true then a.garageLocked = false end
            elseif a.garageOpen ~= true then
                if a.garageLocked ~= true then a.garageLocked = true end
                a.canLockpick = false
            end
        end)
    end
end

---------------------------------------------------------------- the scrap

local KSL = nil
local function ksl()
    KSL = (KSL and valid(KSL)) and KSL or StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    return KSL
end

local function isScrap(mesh)
    for _, p in ipairs(Harbor.SCRAP) do
        if mesh:sub(1, #p) == p then return true end
    end
    return false
end

local paths = nil
local function things()
    if paths then return paths end
    paths = {}
    for level, names in pairs(Harbor.THINGS) do
        for name in names:gmatch("%S+") do paths[#paths + 1] = level .. name end
    end
    return paths
end

-- The piece a model actor is, when it is one to be put away: at the place of one of AWAY, or
-- scrap that stands in the hall.
local function toGo(a)
    local R = Harbor.ROOM
    local l = a:K2_GetActorLocation()
    local comp = a.StaticMeshComponent
    local model = valid(comp) and comp.StaticMesh
    if not model or not valid(model) then return false end
    local name = model:GetFName():ToString()
    for _, w in ipairs(Harbor.AWAY) do
        if math.abs(l.X - w.x) < 25 and math.abs(l.Y - w.y) < 25 and name == w.model then return true end
    end
    if l.X < R.x0 - 20 or l.X > R.x1 + 20 or l.Y < R.y0 - 20 or l.Y > R.y1 + 20 or l.Z < R.floor - 20 or l.Z > Harbor.CLEAR_TOP then return false end
    return isScrap(name)
end

-- Every model actor with a body that reaches into a box (its middle, half its size).
local function within(player, x, y, z, hx, hy, hz)
    local out, list = {}, {}
    pcall(function()
        ksl():BoxOverlapActors(player, { X = x, Y = y, Z = z }, { X = hx, Y = hy, Z = hz }, { 0, 1, 2, 3, 4, 5 }, StaticFindObject(PLAIN), {}, out)
    end)
    for _, a in ipairs(out) do
        local o = a
        if type(a) == "userdata" and a.IsValid == nil and a.get then pcall(function() o = a:get() end) end
        if Core.alive(o) then list[#list + 1] = o end
    end
    return list
end

-- True while one of the pieces is in the world and seen: a few of them are asked for each time,
-- one after the other (a level that comes in again brings all of its pieces back seen).
local nextThing = 0
local function thingStands()
    local list = things()
    -- (the slow search, where the quick one is not to be had: one a look)
    for _ = 1, Core.Quick.state == "on" and 10 or 1 do
        nextThing = nextThing % #list + 1
        local a = StaticFindObject(list[nextThing])
        if valid(a) then
            local seen = false
            pcall(function() seen = Core.alive(a) and a.bHidden ~= true and toGo(a) end)
            if seen then return true end
        end
    end
    return false
end

-- True while the game's hideout screen is open (one of its cameras is the player's then).
function Harbor.shown()
    local am = Core.find("appartmentManager_C")
    if not valid(am) then return false end
    local ok, on = pcall(function()
        local v = am.curViewer
        return v ~= nil and valid(v) and valid(v.Controller)
    end)
    return ok and on == true
end

-- The hall's floor, walkways and scrap are levels of their own that the game brings in round
-- the player only; its hideout screen shows a hideout without them (and takes away, a moment
-- later, every such level that is in). While that screen is open and the hall is on its list
-- the hall's two levels are brought in and held; afterwards they follow the player again.
local function levels(on)
    for _, a in ipairs(Core.actors(LOADER) or {}) do
        pcall(function()
            if not Harbor.LEVELS[a.streamLevelName:ToString()] then return end
            a.disable = false
            if on then
                a:loadMapSegment()
                a.disable = true
            else
                a:checkPlayerOverlaping()
            end
        end)
    end
    S.held = on or nil
end

local function clear(player)
    local R = Harbor.ROOM
    local n = 0
    local function away(a)
        pcall(function()
            if a.bHidden == true or not toGo(a) then return end
            a:SetActorHiddenInGame(true)
            a:SetActorEnableCollision(false)
            n = n + 1
        end)
    end
    for _, path in ipairs(things()) do
        local a = StaticFindObject(path)
        if valid(a) and Core.alive(a) then away(a) end
    end
    -- (and whatever else of the kind is met in the hall, under another name)
    for _, a in ipairs(within(player, (R.x0 + R.x1) / 2, (R.y0 + R.y1) / 2, (R.floor + Harbor.CLEAR_TOP) / 2,
        (R.x1 - R.x0) / 2 + 20, (R.y1 - R.y0) / 2 + 20, (Harbor.CLEAR_TOP - R.floor) / 2 + 20)) do away(a) end
    -- (a flight of stairs somebody else has put at the first flight's place: this one goes)
    local flight = S.made and S.made.flight
    if flight and Core.alive(flight) then
        local F, mine, twice = Harbor.STAIRS.first, flight:GetAddress(), false
        for _, a in ipairs(within(player, F.x, F.y, F.z + 100, 300, 300, 300)) do
            pcall(function()
                local l = a:K2_GetActorLocation()
                if math.abs(l.X - F.x) >= 20 or math.abs(l.Y - F.y) >= 20 or a:GetAddress() == mine then return end
                local comp = a.StaticMeshComponent
                local model = valid(comp) and comp.StaticMesh
                if model and valid(model) and model:GetFName():ToString() == "a_stairsTop" then twice = true end
            end)
        end
        if twice then
            pcall(function() flight:K2_DestroyActor() end)
            S.made.flight = nil
        end
    end
    Harbor.stats.passes = Harbor.stats.passes + 1
    Harbor.stats.cleared = Harbor.stats.cleared + n
    if n > 0 and not S.told.clear then
        S.told.clear = true
        log("Harbor: %d piece(s) of scrap put away in the boat hall", n)
    end
    return n
end

---------------------------------------------------------------- the light

-- The switch turns the first lamp; the others take its state a moment later. None of them
-- throws shadows (the game turns a lamp's on while a player is near it: fourteen at once).
local function myLamp(a)
    local m = S.made
    if not m or not m.lamps or not valid(a) then return nil end
    local address = a:GetAddress()
    for i, l in ipairs(m.lamps) do
        if valid(l) and l:GetAddress() == address then return i end
    end
    return nil
end

Core.Hooks.add(LAMP .. ":toggleLight", function(self)
    if not live() then return end
    local lamp = self:get()
    if myLamp(lamp) ~= 1 then return end
    Core.after(0.05, function()
        local m = S.made
        if not m or not m.lamps or not valid(lamp) then return end
        local on = nil
        pcall(function() on = lamp.isOn end)
        if type(on) ~= "boolean" then return end
        for i = 2, #m.lamps do
            local o = m.lamps[i]
            if valid(o) then pcall(function() if o.isOn ~= on then o:toggleLight() end end) end
        end
        S.litAt = 0
    end)
end)

-- The hall's light is for who stands in the hall: its lamps throw no shadows and would
-- light the yard and the street through the walls, from any distance. Outside the hall
-- this game shows none of it.
local function inHall(player)
    local R = Harbor.ROOM
    local ok, l = pcall(function() return player:K2_GetActorLocation() end)
    return ok and l.X > R.x0 - 120 and l.X < R.x1 + 120 and l.Y > R.y0 - 120 and l.Y < R.y1 + 120 and l.Z > R.floor - 100 and l.Z < R.roof + 100
end

Core.every(0.25, function()
    if not live() then return end
    local m, player = S.made, Core.player()
    if not m or not m.lamps or not player then return end
    local inside = inHall(player)
    local now = os.clock()
    if inside == m.inside and now < (S.litAt or 0) then return end
    m.inside, S.litAt = inside, now + 2
    local on = false
    pcall(function() on = m.lamps[1].isOn == true end)
    for _, l in ipairs(m.lamps) do
        if valid(l) then pcall(function() local lit = inside and l.isOn == true l.PointLight:SetVisibility(lit, false) end) end
    end
    for _, l in ipairs(m.fill or {}) do
        if valid(l) then pcall(function() l.LightComponent:SetVisibility(inside and on, false) end) end
    end
end)

Core.Hooks.add(LAMP .. ":ShortRadiusChanged", function(self)
    if not live() then return end
    local lamp = self:get()
    if not myLamp(lamp) then return end
    Core.after(0.05, function()
        if valid(lamp) then pcall(function() lamp.PointLight:SetCastShadows(false) end) end
    end)
end)

---------------------------------------------------------------- the loop

local function gone(a) pcall(function() if Core.alive(a) then a:K2_DestroyActor() end end) end

-- The tree behind the north wall: its place in the bundle goes under the ground. Looked at
-- again while a player is near: the bundle can come into the world after the hall is made,
-- and comes anew with its level.
local function tree()
    local m = S.made
    if not m then return end
    local k = m.tree
    if k then
        local low = false
        pcall(function()
            if Core.alive(k.c) then
                local at = {}
                k.c:GetInstanceTransform(k.i, at, true)
                low = at.Translation.Z < -3000
            end
        end)
        if low then return end
        m.tree, m.treeLooks = nil, 0
    end
    -- (the city has thousands of bundles of that class: looked through seldom)
    if os.clock() < (m.treeAt or 0) then return end
    m.treeLooks = (m.treeLooks or 0) + 1
    m.treeAt = os.clock() + (m.treeLooks > 4 and 120 or 15)
    local t = Harbor.TREE
    for _, a in ipairs(Core.actors(BUNDLE) or {}) do
        pcall(function()
            if not Core.alive(a) then return end
            local l = a:K2_GetActorLocation()
            if math.abs(l.X - t.x) > t.square or math.abs(l.Y - t.y) > t.square then return end
            local list = a.BlueprintCreatedComponents
            for i = 1, list:GetArrayNum() do
                local c = list[i]
                local mesh = valid(c) and c.StaticMesh
                if mesh and valid(mesh) and mesh:GetFName():ToString():sub(1, 4) == "Tree" then
                    for n = 0, c:GetInstanceCount() - 1 do
                        local at = {}
                        c:GetInstanceTransform(n, at, true)
                        if math.abs(at.Translation.X - t.x) < 40 and math.abs(at.Translation.Y - t.y) < 40 then
                            if at.Translation.Z > -3000 then
                                at.Translation.Z = at.Translation.Z - 6000
                                c:UpdateInstanceTransform(n, at, true, true, true)
                            end
                            m.tree = { c = c, i = n }
                        end
                    end
                end
            end
        end)
    end
end

---------------------------------------------------------------- growing

local function denier(world, into, x0, x1, y0, y1, z, high)
    if x1 - x0 < 10 or y1 - y0 < 10 then return end
    local a = spawn(world, DENIER, (x0 + x1) / 2, (y0 + y1) / 2, z, 0)
    into[#into + 1] = a
    local size = { X = (x1 - x0) / 2, Y = (y1 - y0) / 2, Z = high }
    pcall(function() a.Extent = size end)
    a.Box:SetBoxExtent(size, true)
    a.Box:K2_SetRelativeLocation({ X = 0, Y = 0, Z = high - 50 }, false, {}, false)
end

-- One look: the map's area over the hall off, ours round it.
local function grow(player)
    local m = S.made
    if not m then return end
    local R, G = Harbor.ROOM, Harbor.GROW
    local mx, my = (R.x0 + R.x1) / 2, (R.y0 + R.y1) / 2
    local mine = {}
    for _, a in ipairs(m.deniers or {}) do if Core.alive(a) then mine[a:GetAddress()] = true end end
    for _, a in ipairs(Core.actors(DENIERS) or {}) do
        if Core.alive(a) and not mine[a:GetAddress()] then
            pcall(function()
                local l, e = a:K2_GetActorLocation(), a.Extent
                if math.abs(l.X - mx) < e.X and math.abs(l.Y - my) < e.Y and a.Box:GetCollisionEnabled() ~= 0 then
                    a.Box:SetCollisionEnabled(0)
                    m.deniers = m.deniers or {}
                    local x0, x1, y0, y1 = l.X - e.X, l.X + e.X, l.Y - e.Y, l.Y + e.Y
                    local hx0, hx1 = math.max(x0, R.x0 - G.gap), math.min(x1, R.x1 + G.gap)
                    local world = player:GetWorld()
                    denier(world, m.deniers, x0, hx0, y0, y1, l.Z, e.Z)
                    denier(world, m.deniers, hx1, x1, y0, y1, l.Z, e.Z)
                    denier(world, m.deniers, hx0, hx1, y0, R.y0 - G.gap, l.Z, e.Z)
                    denier(world, m.deniers, hx0, hx1, R.y1 + G.gap, y1, l.Z, e.Z)
                    for _, d in ipairs(m.deniers) do m.extra[#m.extra + 1] = d end
                    m.denied = a
                    log("Harbor: planting allowed in the hall (%d areas round it)", #m.deniers)
                end
            end)
        end
    end
end

local function takeDown()
    if S.held then pcall(levels, false) end
    local m = S.made
    if not m then return end
    for _, a in ipairs(m.extra or {}) do gone(a) end
    gone(m.picker)
    gone(m.pawn)
    gone(m.actor)
    pcall(function() if Core.alive(m.denied) then m.denied.Box:SetCollisionEnabled(1) end end)
    S.made = nil
end

local function tick()
    local player = Core.player()
    if not player or World.joining or World.gone then
        S.world, S.made = nil, nil
        return
    end
    if not active() then return end
    local address = player:GetAddress()
    if S.stale and S.stale.address == address and os.clock() - S.stale.at < 90 then return end
    S.stale = nil
    if S.world ~= address then S.world, S.made, S.failed, S.told, S.open, S.held = address, nil, false, {}, nil, nil end
    local now = os.clock()
    -- the hideout: at once in a new world (the hall is the map's own and stands before the
    -- city does; who loads a save in it has a rented hall from the start)
    if not S.made and not S.failed and now >= S.lookAt then
        S.lookAt = now + 2
        local ok, m = xpcall(make, debug.traceback, player)
        if ok then
            S.made = m
            log("Harbor: the old harbor's hall is a hideout of the world")
        else
            S.failed = true
            log("Harbor: the hideout could not be made: %s", tostring(m))
        end
    end
    local m = S.made
    if m and not valid(m.actor) then S.made, m = nil, nil end
    if m then
        Bends.rented(Harbor.HIDEOUT, m.actor)
        if now >= S.gateAt then
            S.gateAt = now + 5
            local rented = false
            pcall(function() rented = m.actor.areaRented == true end)
            local open = rented or Harbor.earned()
            -- (held back like a hideout of an area that is still locked: a level nobody has)
            if S.open ~= open and Bends.offer and Bends.offer(Harbor.HIDEOUT, open, Harbor.HIDEOUT.offered) then
                S.open = open
                log("Harbor: the old harbor is %s", open and "offered" or "held back until every Kowloon area has the respect")
            end
            local l = player:K2_GetActorLocation()
            if math.abs(l.X - Harbor.DOOR.x) < Harbor.NEAR and math.abs(l.Y - Harbor.DOOR.y) < Harbor.NEAR then door(rented) end
            gates(m, rented)
        end
    end
    -- the scrap, the gate models, the railing: while a player is near, and while the game's
    -- hideout screen shows the hall from far away (it brings the hall's inside in for that)
    if now >= S.clearAt then
        local shown = Harbor.shown()
        if shown and not S.held and S.open then levels(true) elseif S.held and not shown then levels(false) end
        S.clearAt = now + (shown and 0.5 or 3)
        local R = Harbor.ROOM
        local l = player:K2_GetActorLocation()
        local near = math.abs(l.X - (R.x0 + R.x1) / 2) < Harbor.NEAR and math.abs(l.Y - (R.y0 + R.y1) / 2) < Harbor.NEAR
        -- (the first flight is left to a piece somebody else has put at its place; when that
        -- piece is gone again, two looks in a row find no step there and ours comes back)
        if near and S.made and not (S.made.flight and Core.alive(S.made.flight)) then
            local F = Harbor.STAIRS.first
            local ok, got = pcall(function()
                return ksl():LineTraceSingle(player, { X = F.x + 160, Y = F.y + 65, Z = F.z + 250 }, { X = F.x + 160, Y = F.y + 65, Z = F.z + 70 }, 0, true, {}, 0, {}, true, {}, {}, 0)
            end)
            S.bare = (ok and got ~= true) and (S.bare or 0) + 1 or 0
            if S.bare >= 2 then
                S.bare = 0
                pcall(function() S.made.flight = piece(player:GetWorld(), S.made.extra, STAIR, F.x, F.y, F.z, F.yaw) end)
            end
        end
        if near then pcall(grow, player) end
        if near then pcall(tree) end
        if near or shown then
            -- (the railing and the scrap stand again whenever the hall's level has come back; some of
            -- them come in a little later, so there is a second look then; and one when the player
            -- first comes near, whatever the pieces are called)
            if not S.came then S.came, S.againAt = true, S.againAt or now + 5 end
            local stands = thingStands()
            if stands or (S.againAt and now >= S.againAt) then
                S.againAt = stands and now + 10 or nil
                local t0 = os.clock()
                clear(player)
                Harbor.stats.ms = (os.clock() - t0) * 1000
            end
        end
    end
end

Core.every(0.25, function()
    -- (the hideout screen: the scrap goes as soon as the hall's inside is there)
    if not live() or not S.made or os.clock() < S.clearAt or not (S.held or Harbor.shown()) then return end
    pcall(tick)
end)

Core.every(1, function()
    if not live() then return end
    local ok, e = pcall(tick)
    if not ok and not S.told.err then
        S.told.err = true
        log("Harbor: %s", tostring(e))
    end
end)

-- A save loaded from inside the game keeps the level and replaces the player: what was made
-- for the old player is taken away now (see coop/kowloon.lua).
World.listen("loading", function()
    if not live() or not S.made then return end
    local player = Core.player()
    if not player or player:GetAddress() ~= S.world then return end
    takeDown()
    S.stale = { address = S.world, at = os.clock() }
end)

-- A guest has no world data of its own: the host says whether the hall is offered.
local Net = require("net")
Net.on("harbor", function(sender, data)
    if World.role ~= "guest" or sender ~= (World.host or Net.S.owner) then return end
    S.hostOpen = data.o == true
end)
Core.every(10, function()
    if not live() or World.role ~= "host" or not active() then return end
    local open = Guests.worldData("harbor").open == true
    for _, id in ipairs(World.targets()) do Net.send("harbor", { o = open }, id) end
end)

-- A gate's opening, told to the other games (the game has no call of its own for it that
-- could be watched; see coop/bdoors.lua). The host passes a guest's on to the other guests.
local function gateOpen(a)
    local ok, v = pcall(function() return a.garageOpen == true end)
    return ok and v == true
end

Net.on("harborg", function(sender, data)
    if not live() or not World.active then return end
    if World.role == "host" and not World.isPeer(sender) then return end
    if World.role == "guest" and sender ~= Net.S.owner then return end
    local m = S.made
    -- (q: a guest whose gates have just been made asks which stand open)
    if data.q == true then
        if World.role == "host" and m then
            for n, a in pairs(m.gates or {}) do
                if Core.alive(a) and gateOpen(a) then Net.send("harborg", { i = n, o = true }, sender) end
            end
        end
        return
    end
    local i, open = tonumber(data.i), data.o == true
    if not i or not Harbor.GATES[i] then return end
    if World.role == "host" then
        for id in pairs(World.inWorld) do if id ~= sender then Net.send("harborg", { i = i, o = open }, id) end end
    end
    local a = m and m.gates and m.gates[i]
    if not a or not Core.alive(a) then return end
    m.seen = m.seen or {}
    m.quiet = m.quiet or {}
    m.seen[i] = open
    if gateOpen(a) ~= open then
        m.quiet[i] = os.clock() + 8
        pcall(function()
            -- (a locked door does not move)
            local locked = a.garageLocked
            a.garageLocked = false
            a:toggleGarageDoor()
            a.garageLocked = locked
        end)
    end
end)

Core.every(0.5, function()
    local m = S.made
    if not live() or not m or not m.gates or not World.shared() then return end
    m.seen = m.seen or {}
    m.quiet = m.quiet or {}
    if World.role == "guest" and not m.asked then
        m.asked = true
        Net.send("harborg", { q = true }, Net.S.owner)
    end
    local now = os.clock()
    for i, a in pairs(m.gates) do
        if Core.alive(a) then
            if m.quiet[i] then
                if now >= m.quiet[i] then m.quiet[i] = nil end
            else
                local open = gateOpen(a)
                if open ~= (m.seen[i] == true) then
                    m.seen[i] = open
                    for _, id in ipairs(World.targets()) do Net.send("harborg", { i = i, o = open }, id) end
                end
            end
        end
    end
end)

function Harbor.state() return S end
function Harbor.shutdown() takeDown() end

return Harbor
