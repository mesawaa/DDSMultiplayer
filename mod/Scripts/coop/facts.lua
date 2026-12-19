-- Facts about the shared world that the game keeps in each player's own story.
--
-- With separate storylines (coop/story.lua) the quest and gang managers are each player's
-- own. A few things the game decides there are really about the world, and in co-op they
-- go for everybody:
--
--   * Sector C. Whichever game sees the territory for it first opens it (the quest
--     manager's SectorCUnlocked, which is shared) and hears Eddie's call about it. The
--     guard at the gate lets a player through only after that call (eddieCalls[12]), and
--     the call also brings the sector's tasks. Every other player gets the call here, once
--     their story is in place, and their own "unlock sector C" step is done.
--   * Bad Asia. On Keiji's side the game offers the Bad Asia territory without the respect
--     it otherwise asks for (saleAreaManager.saleAreaAvailable[11]). The sale areas are
--     shared, so once any player is with Keiji the area is offered in every game and is
--     saved with the world.
--   * La Ballena's day. From Eddie telling a player about La Ballena until the morning
--     after their visit to the club, the police leave that player alone and no client
--     orders (questManager.ballenaProtection, read by every policeman, police dog and the
--     sales manager). In co-op it holds for everybody while it holds for anyone. What one
--     player has from another is never saved as their own: a save, and a guest's story
--     sent to the host, carry each player's own value.

local Core = require("core")
local Net = require("net")
local Repl = require("coop.repl")
local World = require("coop.world")
local Story = require("coop.story")

local log, vlog, valid = Core.log, Core.vlog, Core.valid

local Facts = { stats = { sectorC = 0, badAsia = 0, ballena = 0 } }

local QM = "questManager_C"
local QM_PATH = "/Game/WorldControlers/questManager.questManager_C"
local BAD_ASIA = 11          -- index in saleAreaManager.saleAreaStrings
local SECTOR_C_CALL = 12     -- index in questManager.eddieCalls (set when Eddie's call ends)

-- Only with separate storylines: otherwise the managers are one for everybody anyway.
local function on()
    return World.active and Core.enabled("Story") and Core.enabled("Orders")
end

local function storyReady()
    return World.role == "host" or Story.isReady()
end

---------------------------------------------------------------- sector C

local sectorC = { addr = nil, since = nil, done = nil }

local function tendSectorC(q)
    if q.SectorCUnlocked ~= true then return end
    local addr = q:GetAddress()
    if sectorC.done == addr then return end
    local heard = false
    pcall(function() heard = q.eddieCalls[SECTOR_C_CALL + 1] == true end)
    if heard then
        sectorC.done = addr
        return
    end
    -- the game's own call after a load comes 15 s in; this one later, and the call
    -- itself goes only once however often it is asked for
    if sectorC.addr ~= addr then
        sectorC.addr, sectorC.since = addr, os.clock()
        return
    end
    if os.clock() - sectorC.since < 25 then return end
    sectorC.done = addr
    local ok, e = pcall(function() q:eddieCallSectorC() end)
    log("Facts: sector C is open in this world; Eddie calls about it%s", ok and "" or (" (failed: " .. tostring(e) .. ")"))
    -- this player's own step "unlock sector C" (the game completes it only in the game
    -- that opened the sector)
    pcall(function()
        local id = q.SectorUnlockTaskID
        if type(id) == "number" and id > 0 and q.taskCompleted[id + 1] ~= true then
            q:markTaskStatus(id, 1)
            q.SectorUnlockTaskID = 0
            Core.touched("questManager_C")
            log("Facts: your step to unlock sector C is done")
        end
    end)
    Facts.stats.sectorC = Facts.stats.sectorC + 1
end

-- The game that opens the sector has Eddie's call from the game itself.
Core.Hooks.add(QM_PATH .. ":UnlockSectorC", function(ctx)
    local q = ctx:get()
    if valid(q) then sectorC.done = q:GetAddress() end
end)

---------------------------------------------------------------- Bad Asia

local function tendBadAsia()
    local gangs = Repl.singleton("gangManager_C")
    if not gangs or gangs.keijiUnlocked ~= true then return end
    local areas = Repl.singleton("saleAreaManager_C")
    if not areas then return end
    local name, available = nil, nil
    pcall(function()
        name = areas.saleAreaStrings[BAD_ASIA + 1]:ToString()
        available = areas.saleAreaAvailable[BAD_ASIA + 1]
    end)
    if name ~= "BAD_ASIA" or available ~= false then return end
    local text = Repl.export(areas, { "saleAreaAvailable" }).saleAreaAvailable
    if not text then return end
    local e = Repl.splitArray(text)
    if not e[BAD_ASIA + 1] then return end
    e[BAD_ASIA + 1] = "True"
    Repl.import(areas, { saleAreaAvailable = Repl.joinArray(e) })
    Facts.stats.badAsia = Facts.stats.badAsia + 1
    log("Facts: you are with Keiji: Bad Asia is offered in this world")
end

---------------------------------------------------------------- La Ballena's day

-- own: this player's own protection; borrowed: true while this game holds protection
-- that is another player's; mark: this player's meeting task when it was borrowed (a new
-- one means La Ballena has now approached this player as well).
local ballena = { own = false, borrowed = false, mark = nil, world = false, guests = {}, sentOwn = nil, sentAt = 0, sentWorld = nil, told = false }

local function setProtection(q, value)
    pcall(function() q.ballenaProtection = value end)
    Core.touched("questManager_C")
end

-- The protection the world has right now (host: anybody's; guest: as the host said).
local function worldProtection()
    if World.role ~= "host" then return ballena.world end
    if ballena.own then return true end
    for id, v in pairs(ballena.guests) do
        if v and World.inWorld[id] then return true end
    end
    return false
end

local function tendBallena(q)
    local cur = q.ballenaProtection == true
    if ballena.borrowed then
        local visited, meeting = false, nil
        pcall(function() visited = Repl.singleton("gangManager_C").ballenaVisited == true end)
        pcall(function() meeting = q.meetGangTaskID end)
        if cur and meeting ~= ballena.mark and not visited then
            -- La Ballena has approached this player too: the protection is their own now
            ballena.own, ballena.borrowed = true, false
        end
    else
        -- (the end of this player's own protection: the host's word about the world still
        -- counts it for a moment)
        if ballena.own and not cur then ballena.ownEndedAt = os.clock() end
        ballena.own = cur
    end
    -- tell the others
    local now = os.clock()
    if World.role == "guest" then
        if ballena.sentOwn ~= ballena.own or now - ballena.sentAt > 10 then
            ballena.sentOwn, ballena.sentAt = ballena.own, now
            Net.send("blo", { o = ballena.own and 1 or 0 }, World.host or Net.S.owner)
        end
    else
        local w = worldProtection()
        if ballena.sentWorld ~= w or now - ballena.sentAt > 10 then
            ballena.sentWorld, ballena.sentAt = w, now
            for id in pairs(World.inWorld) do Net.send("blw", { p = w and 1 or 0 }, id) end
        end
    end
    local w = worldProtection()
    if World.role == "guest" and now - (ballena.ownEndedAt or -100) < 5 then w = false end
    if w and not ballena.own then
        if not cur then setProtection(q, true) end
        if not ballena.borrowed then
            ballena.borrowed = true
            pcall(function() ballena.mark = q.meetGangTaskID end)
            Facts.stats.ballena = Facts.stats.ballena + 1
            log("Facts: La Ballena's protection holds for this player too")
            if not ballena.told then
                ballena.told = true
                Net.notify("La Ballena has approached one of you: the police leave everybody alone today.")
            end
        end
    elseif ballena.borrowed then
        ballena.borrowed = false
        setProtection(q, false)
        log("Facts: La Ballena's protection is over")
    end
end

Net.on("blo", function(sender, data)
    if World.role ~= "host" or not World.inWorld[sender] or type(data) ~= "table" then return end
    ballena.guests[sender] = data.o == 1
end)

Net.on("blw", function(sender, data)
    if World.role ~= "guest" or sender ~= (World.host or Net.S.owner) or type(data) ~= "table" then return end
    ballena.world = data.p == 1
end)

World.listen("peerleft", function(id) ballena.guests[id] = nil end)

-- The game's own check (every ten seconds) ends the protection of a player who has been to
-- the club, after six in the morning: what is borrowed is put back at once, before any
-- policeman looks.
Core.Hooks.add(QM_PATH .. ":checkLevelUnlocks", function(ctx)
    if not ballena.borrowed or not on() then return end
    local q = ctx:get()
    if valid(q) and q.ballenaProtection ~= true then setProtection(q, true) end
end)

-- Never saved as this player's own: the world file of the host, and a guest's story sent
-- to the host (coop/story.lua asks here).
pcall(RegisterHook, "/Script/RamaSaveSystem.RamaSaveLibrary:RamaSave_SaveToFile", function()
    if not ballena.borrowed then return end
    local q = Repl.singleton(QM)
    if q then setProtection(q, false) end
    Core.after(0.05, function()
        local again = ballena.borrowed and Repl.singleton(QM)
        if again then setProtection(again, true) end
    end)
end, function() end)

Story.profileFilter = function(profile)
    if not ballena.borrowed or type(profile.vars) ~= "table" then return end
    for name in pairs(profile.vars) do
        if type(name) == "string" and name:lower() == "ballenaprotection" then profile.vars[name] = "False" end
    end
end

---------------------------------------------------------------- the ATMs

-- The cash machines say "out of order" until the story's bank step switches them on, and
-- the game does that only in the game whose quest manager runs the step (`introduceBank`:
-- `unlockAtm` on every atmMachine, then bankWasIntroduced). With one storyline for
-- everybody the step runs in one game and arrives in the others as task table and quest
-- variables only: their machines stayed out of order, "Check out the ATM" could not be
-- done there, and the step never runs again once bankWasIntroduced is set (with
-- Sync.Story off). So in every game, once this game's quest manager says the bank
-- was introduced, every machine still switched off is switched on as the game does it.
-- Independent of Sync.Story: with separate storylines bankWasIntroduced is the player's own.
local ATM = "/Game/Interactive/atmMachine.atmMachine_C"
local atm = { addr = nil, done = false, at = 0, useText = nil }

local function atmUseText()
    if atm.useText then return atm.useText end
    pcall(function()
        local lib = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
        atm.useText = lib:TextFromStringTable(FName("/Game/StringTables/strTable_interfaceActionNames.strTable_interfaceActionNames"), "ACTION-USE")
    end)
    return atm.useText
end

local function tendAtms(q)
    if q.bankWasIntroduced ~= true then return end
    local addr = q:GetAddress()
    if atm.addr ~= addr then atm.addr, atm.done, atm.at = addr, false, 0 end
    -- once all are on, a look now and then (cheap, but there is no need for more)
    local now = os.clock()
    if atm.done and now - atm.at < 30 then return end
    atm.at = now
    local list = Core.actors(ATM)
    if not list then return end
    local switched = 0
    for _, m in ipairs(list) do
        if valid(m) and m.atmActive ~= true then
            pcall(function() m:unlockAtm() end)
            -- the step already done: the machine reads USE, as after a load
            if q.atmWasActivated == true then
                local text = atmUseText()
                if text then pcall(function() m.objActionName = text end) end
            end
            switched = switched + 1
        end
    end
    pcall(function()
        local computer = Repl.singleton("mainComputer_C")
        if computer and computer.bankAvailable ~= true then computer.bankAvailable = true Core.touched("mainComputer_C") end
    end)
    atm.done = true
    if switched > 0 then
        Facts.stats.atms = (Facts.stats.atms or 0) + switched
        log("Facts: the bank step has been reached; %d of %d ATM(s) were still out of order here and are switched on", switched, #list)
    end
end

---------------------------------------------------------------- the end of the work station tutorial

-- When the work station tutorial ends, the game puts the tutorial away, switches every
-- save station on and lets the police patrol, in the game whose player finished it. With
-- one storyline the others learned only that it has ended (workStationTutorialEnded), and
-- the step never runs again where that is set: no save station worked there and no patrol
-- walked until the world was loaded anew. So every game does the same once its quest
-- manager says the tutorial has ended. (With separate storylines that is the player's own.)
local STATION = "/Game/Interactive/saveStation.saveStation_C"
local tutorial = { addr = nil, at = 0, put = false }

local function tendTutorialEnd(q)
    if q.workStationTutorialEnded ~= true then return end
    local addr = q:GetAddress()
    if tutorial.addr ~= addr then tutorial.addr, tutorial.at, tutorial.put = addr, 0, false end
    local now = os.clock()
    if now - tutorial.at < 20 then return end
    tutorial.at = now
    local switched = 0
    for _, st in ipairs(Core.actors(STATION) or {}) do
        pcall(function()
            if Core.alive(st) and st.saveStationActive ~= true then
                st.saveStationActive = true
                switched = switched + 1
            end
        end)
    end
    local patrols = false
    pcall(function()
        local Pop = package.loaded["coop.pop"]
        if type(Pop) == "table" and Pop.patrolsUnlocked then
            patrols = Pop.patrolsUnlocked()
        else
            local police = Repl.singleton("policeManager_C")
            if police and police.unlockPatrolSpawning ~= true then
                police.unlockPatrolSpawning = true
                patrols = true
            end
        end
    end)
    if not tutorial.put then
        tutorial.put = true
        pcall(function()
            local t = q.workStationTutorial
            if valid(t) and Core.alive(t) then t:AnihilateTutorial() end
        end)
    end
    if switched > 0 or patrols then
        Facts.stats.tutorial = (Facts.stats.tutorial or 0) + 1
        log("Facts: the work station tutorial has ended in this world; %d save station(s) switched on here%s", switched, patrols and ", police patrols unlocked" or "")
    end
end

---------------------------------------------------------------- the laundering call

-- Deposits of cash count up in the bank computer (illegalIncomeTotal, shared with the
-- money). Every game looks at that number on a timer; the first one to find it at its
-- limit sets it to -100 for good and has Eddie call about laundering, in that game alone.
-- The others learned of the -100 only: no call, no word of Gerard, and from then on the
-- cash machines take no deposit. So a game whose own story has been through the bank
-- step, finds the limit used up and has not heard that call, has Eddie make it (the game
-- makes the call only once however often it is asked). With one storyline the call of
-- the game that reached the limit counts for everybody (coop/calls.lua): the others wait
-- for it and call only if it never ends.
local LAUNDER_CALL = 6       -- index in questManager.eddieCalls (set when the call ends)
local launder = { addr = nil, since = nil, done = nil }

local function tendLaunder(q)
    if q.bankWasIntroduced ~= true then return end
    local addr = q:GetAddress()
    if launder.done == addr then return end
    local heard = false
    pcall(function() heard = q.eddieCalls[LAUNDER_CALL + 1] == true end)
    if heard then
        launder.done = addr
        return
    end
    local computer = Repl.singleton("mainComputer_C")
    local total = computer and computer.illegalIncomeTotal
    if type(total) ~= "number" or total > -10 then
        launder.addr = nil
        return
    end
    if launder.addr ~= addr then
        launder.addr, launder.since = addr, os.clock()
        return
    end
    if os.clock() - launder.since < (Story.oneStoryline() and 90 or 12) then return end
    launder.done = addr
    local ok, e = pcall(function() q:eddieCallLaunder() end)
    Facts.stats.launder = (Facts.stats.launder or 0) + 1
    log("Facts: the deposit limit has been reached in this world; Eddie calls about laundering%s", ok and "" or (" (failed: " .. tostring(e) .. ")"))
end

-- The game that reaches the limit has the call from the game itself.
Core.Hooks.add(QM_PATH .. ":eddieCallLaunder", function(ctx)
    local q = ctx:get()
    if valid(q) then launder.done = q:GetAddress() end
end)

---------------------------------------------------------------- the way into sector B

-- At level 10 the game opens sector B and gives the player the two steps to find a way
-- past the wall (and Jay's shop). The step looks at secondMapZoneUnlocked the first time
-- it is reached and does nothing when that is set already; with separate storylines the
-- fact is shared, so only the first player to get there had the steps. Everybody else
-- never got them, and what follows from finishing one (the next goal further north) never
-- came either. So a player of level 10 whose own story has not had the step gets it: the
-- game's own, with the fact put aside for the moment it looks; where the game has looked
-- already in this session, everything the step does is done here as the game does it.
local SECTOR_B_LEVEL = 10
local sectorB = { addr = nil, since = nil, done = nil }
local QUEST_TABLE = "/Game/StringTables/strTable_questTasks.strTable_questTasks"

local function hadSectorB(q)
    local had = false
    pcall(function()
        had = q.unlockDowntownTask == true or (tonumber(q.sectorBTaskID) or 0) > 0 or (tonumber(q.sectorBTaskID2) or 0) > 0
    end)
    return had
end

local HINT_TABLE = "/Game/StringTables/strTable_gameHints.strTable_gameHints"
local QUICK_TABLE = "/Game/StringTables/strTable_QuickHints.strTable_QuickHints"

local function tableText(tableName, key)
    local lib = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
    return lib:TextFromStringTable(FName(tableName), key)
end
local function questText(key) return tableText(QUEST_TABLE, key) end

local function tendSectorB(q)
    if q.secondMapZoneUnlocked ~= true then return end
    local addr = q:GetAddress()
    if sectorB.done == addr then return end
    if hadSectorB(q) then
        sectorB.done = addr
        return
    end
    local stats = Repl.singleton("statisticsManager_C")
    local level = stats and tonumber(stats.playerLevel) or 0
    if level < SECTOR_B_LEVEL then return end
    -- (a moment after arriving: the player's own story has to be in place first)
    if sectorB.addr ~= addr then
        sectorB.addr, sectorB.since = addr, os.clock()
        return
    end
    if os.clock() - sectorB.since < 15 then return end
    sectorB.done = addr
    pcall(function()
        q.secondMapZoneUnlocked = false
        q:forceUnlockSecondZone()
    end)
    pcall(function() q.secondMapZoneUnlocked = true end)
    Core.touched("questManager_C")
    local how = "the game's own step"
    if not hadSectorB(q) then
        -- what the game's step does, in its order: the tip, the two ways past the wall,
        -- Jay's shop, the police manager's place, the word about the blockades, the hint
        how = "added here"
        local function part(what, fn)
            local ok, e = pcall(fn)
            if not ok then
                how = "added here, without " .. what
                log("Facts: sector B, %s: %s", what, tostring(e))
            end
        end
        local function task(numberName, name, desc, xp, action, marker, at, markerName, markerDesc)
            local out = {}
            q:createNewTask(name, desc, xp, action, marker, at, markerName, markerDesc, false, -1, false, out)
            local id = tonumber(out.AssignedID)
            if id and id > 0 then q[numberName] = id end
        end
        local none = { X = 0, Y = 0, Z = 0 }
        part("the tip", function() q:newGameTip(tableText(HINT_TABLE, "GAME-TIP-SECTOR-B-TITLE"), tableText(HINT_TABLE, "GAME-TIP-SECTOR-B-DESC")) end)
        part("the first way", function()
            task("sectorBTaskID", questText("TASK-THEWALL-NAM"), questText("TASK-THEWALL-ROUT-01-DESC"), 300.0, "taskUnlockDowntown", false, none, FText(""), FText(""))
        end)
        part("the second way", function()
            task("sectorBTaskID2", questText("TASK-THEWALL-NAM"), questText("TASK-THEWALL-ROUT-02-DESC"), 400.0, "taskUnlockDowntown", false, none, FText(""), FText(""))
        end)
        part("Jay's shop", function()
            task("jayShopTaskID", questText("TASK-JAY-NAM"), questText("TASK-JAY-DESC"), 200.0, "", true, { X = 16180.0, Y = -7690.0, Z = 130.0 },
                questText("TASK-JAY-NAM"), questText("TASK-JAY-MARKER-DESC"))
        end)
        part("the police manager", function()
            local police = Repl.singleton("policeManager_C")
            if police then police:K2_SetActorLocationAndRotation({ X = 7532.0, Y = -10295.0, Z = 210.0 }, { Pitch = 0, Yaw = 0, Roll = 0 }, false, {}, true) end
        end)
        part("the narration", function() q:newNarrationEvent("BLOCKADES") end)
        part("the hint", function() q:quickHint(tableText(QUICK_TABLE, "QUICK-HINT-SECTOR-B"), 0) end)
    end
    Facts.stats.sectorB = (Facts.stats.sectorB or 0) + 1
    log("Facts: sector B was open in this world before your story got there; its steps are yours now (%s; tasks %s, %s and Jay's %s)", how,
        tostring(q.sectorBTaskID), tostring(q.sectorBTaskID2), tostring(q.jayShopTaskID))
end

---------------------------------------------------------------- the first hideout

-- "Rent a hideout" is completed by the apartment manager the first time a hideout is
-- rented, and the manager remembers that it did (firstOneRented, shared with the
-- hideouts). With separate storylines the first player to rent had the step; for everybody
-- after them the manager stayed silent: the step stayed open, and what follows from it
-- (furniture mode and its step) never came. So when this game's player rents a hideout
-- and their own story has that step open, the story is told as the manager tells it.
local HOMES = "/Game/AppartmentSystem/appartmentManager.appartmentManager_C"
local rented = nil          -- where this player rented while the step was not theirs yet

local function firstRent(q, at)
    if q.firstApartmentRented == true then return true end
    local id = tonumber(q.rentHideoutTaskID) or 0
    if id <= 0 then return false end
    local ok, e = pcall(function() q:rentedFirstApartment(at) end)
    Facts.stats.rent = (Facts.stats.rent or 0) + 1
    log("Facts: your first hideout is rented; the story's step for it is done%s", ok and "" or (" (failed: " .. tostring(e) .. ")"))
    return true
end

Core.Hooks.add(HOMES .. ":rentBoostRespect", function(ctx)
    if not on() or Story.oneStoryline() then return end
    local m = ctx:get()
    if not valid(m) then return end
    local at = nil
    pcall(function()
        local l = m.appartmentList[m.curViewedAppartment + 1]:K2_GetActorLocation()
        at = { X = l.X, Y = l.Y, Z = l.Z }
    end)
    if not at then return end
    -- (after the manager's own word, which comes in the same breath for the first of all)
    Core.after(4, function()
        local q = Repl.singleton(QM)
        if not q or not on() then return end
        local ok, done = pcall(firstRent, q, at)
        if ok and not done then rented = at end
    end)
end)

local function tendRent(q)
    if not rented then return end
    local ok, done = pcall(firstRent, q, rented)
    if ok and done then rented = nil end
end

---------------------------------------------------------------- the first territory

-- The steps to mark a wall and to hand out a sample come when a player unlocks the first
-- area of the old town in Shady Comm. An area is unlocked once for everybody, so with
-- separate storylines only the player who did it had those steps. A player whose own
-- story has come as far (the work station tutorial is behind them) and finds the area
-- unlocked gets them as the game gives them.
local FIRST_AREA = "OLD_TOWN02"
local territory = { addr = nil, since = nil, done = nil }

local function firstAreaUnlocked()
    local areas = Repl.singleton("saleAreaManager_C")
    if not areas then return false end
    local unlocked = false
    pcall(function()
        for i = 1, areas.saleAreaStrings:GetArrayNum() do
            if areas.saleAreaStrings[i]:ToString() == FIRST_AREA then
                unlocked = areas.saleAreaUnlocked[i] == true
                return
            end
        end
    end)
    return unlocked
end

local function tendTerritory(q)
    local addr = q:GetAddress()
    if territory.done == addr then return end
    if q.gainTerritory == true then
        territory.done = addr
        return
    end
    if q.workStationTutorialEnded ~= true or not firstAreaUnlocked() then
        territory.addr = nil
        return
    end
    if territory.addr ~= addr then
        territory.addr, territory.since = addr, os.clock()
        return
    end
    if os.clock() - territory.since < 15 then return end
    territory.done = addr
    local ok, e = pcall(function() q:taskGainTerritory() end)
    Facts.stats.territory = (Facts.stats.territory or 0) + 1
    log("Facts: the first area was unlocked in this world before your story got there; its steps are yours now%s", ok and "" or (" (failed: " .. tostring(e) .. ")"))
end

---------------------------------------------------------------- the first own order

-- The work station step comes when the package of a player's first own order from Eddie
-- has been collected: the order's object tells the quest manager of its game which task
-- that package is (firstOwnOrderReceived, once), and closing that task brings the step.
-- In a shared world a guest's order is handed to the host (coop/eddie.lua), so it was the
-- host's quest manager that was told, about a package that was not the host's, and the
-- guest's never was: the guest got no work station step, and the host, whose one telling
-- was used up, got none from its own first order either. So each game looks after it
-- here. A player who has made the first order and has no work station step yet takes the
-- next package of Eddie's as the one that counts; when that package's task is closed and
-- the game has not brought the step by itself, it is asked for. A quest manager that was
-- told of a package before its player got as far forgets it again.
local WORK_STATION = "TASK-WORK-STATION-DESC"
local firstOrder = { addr = nil, closedAt = nil, askedAt = 0, asked = 0, done = nil }

local function taskClosed(q, id)
    local ok, v = pcall(function() return q.taskCompleted[id + 1] == true or q.taskFailed[id + 1] == true end)
    return ok and v == true
end

local function ownWorkStationStep(q)
    local n = 0
    pcall(function() n = q.taskNames:GetArrayNum() end)
    local hidden = Story.hidden()
    for id = n - 1, 0, -1 do
        if not Story.foreign[id] and hidden[id] == nil and Story.stepKey(q, id) == WORK_STATION then return true end
    end
    return false
end

local function tendFirstOrder(q)
    local addr = q:GetAddress()
    if firstOrder.done == addr then return end
    if firstOrder.addr ~= addr then firstOrder = { addr = addr, closedAt = nil, askedAt = 0, asked = 0, done = nil } end
    if q.workStationTutorialEnded == true or ownWorkStationStep(q) then
        firstOrder.done = addr
        if firstOrder.asked > 0 then log("Facts: the work station step is there") end
        return
    end
    local made = tonumber(q.firstDopeOrderTaskID) or 0        -- "order merchandise from Eddie"
    local id = tonumber(q.firstOwnOrderTaskID) or 0
    if made <= 0 or not taskClosed(q, made) then
        if id > 0 then
            q.firstOwnOrderTaskID = 0
            Core.touched("questManager_C")
            log("Facts: the package of task %d is another player's order; this player's story has not come to its first order yet", id)
        end
        return
    end
    local Eddie = package.loaded["coop.eddie"]
    local package_ = type(Eddie) == "table" and tonumber(Eddie.lastPackage) or nil
    if id <= 0 or (id < made and taskClosed(q, id)) then
        firstOrder.closedAt = nil
        if package_ and package_ > made and not taskClosed(q, package_) then
            q.firstOwnOrderTaskID = package_
            q.firstOwnOrderWasReceived = true
            Core.touched("questManager_C")
            log("Facts: the package of task %d counts as your first own order; collecting it brings the work station step", package_)
        end
        return
    end
    if not taskClosed(q, id) then
        firstOrder.closedAt = nil
        return
    end
    -- the package has been collected: the game brings the step itself where it closed
    -- the task in this game; a moment for that, then it is asked for
    local now = os.clock()
    if not firstOrder.closedAt then
        firstOrder.closedAt = now
        return
    end
    if now - firstOrder.closedAt < 8 or now - firstOrder.askedAt < 40 or firstOrder.asked >= 5 then return end
    firstOrder.askedAt, firstOrder.asked = now, firstOrder.asked + 1
    local ok, e = pcall(function() q:workStationTask() end)
    Facts.stats.firstOrder = (Facts.stats.firstOrder or 0) + 1
    log("Facts: the package of your first own order has been collected; the work station step is asked for%s", ok and "" or (" (failed: " .. tostring(e) .. ")"))
end

---------------------------------------------------------------- what the story unlocks on the player

-- Furniture mode, the work station, spraying and waiting are switches on the player
-- character, and the story sets each of them only on the player of the game that runs the
-- step (furniture mode: the game in which the first hideout is rented). They are saved
-- with the host's character, which is also what a guest's character starts from. So a
-- hideout rented by one player left the others without furniture mode, and when the host
-- was not the one who rented, the world was saved without it for everybody. In a shared
-- world a switch any player has is everybody's: each game says which ones its player has,
-- the host puts them together and says so to all. Furniture mode also follows the world
-- itself: with any rented hideout it is on (in every game, also alone), which puts right a
-- world that was saved without it.
local UNLOCKS = { "appartmentModeAvailable", "workStationAvailable", "sprayingAvailable", "sleepingWaitingAvailable" }
local AREA = "/Game/Interactive/rentAppartmentArea.rentAppartmentArea_C"
local unlock = { world = 0, guests = {}, sent = nil, sentAt = 0, rentedAt = 0 }

local function ownUnlocks(player)
    local bits = 0
    for i, name in ipairs(UNLOCKS) do
        if player[name] == true then bits = bits | (1 << (i - 1)) end
    end
    return bits
end

local function anyRented()
    for _, a in ipairs(Core.actors(AREA) or {}) do
        local ok, yes = pcall(function() return a.areaRented == true and a.areaForever ~= true end)
        if ok and yes then return true end
    end
    return false
end

local function tendUnlocks()
    local player = Core.player()
    if not player then return end
    local own = ownUnlocks(player)
    local want = own
    if own & 1 == 0 and os.clock() - unlock.rentedAt >= 5 then
        unlock.rentedAt = os.clock()
        if anyRented() then want = want | 1 end
    end
    local shared = World.active and World.shared()
    if shared then
        want = want | unlock.world
        if World.role == "host" then
            for id, bits in pairs(unlock.guests) do
                if World.inWorld[id] then want = want | bits end
            end
        end
    end
    if want ~= own then
        for i, name in ipairs(UNLOCKS) do
            local bit = 1 << (i - 1)
            if want & bit ~= 0 and own & bit == 0 then
                player[name] = true
                Facts.stats.unlocks = (Facts.stats.unlocks or 0) + 1
                log("Facts: %s is switched on for this player (the world has it)", name)
            end
        end
    end
    if not shared then return end
    local now = os.clock()
    if unlock.sent ~= want or now - unlock.sentAt > 10 then
        unlock.sent, unlock.sentAt = want, now
        if World.role == "host" then
            for id in pairs(World.inWorld) do Net.send("unw", { b = want }, id) end
        else
            Net.send("uno", { b = want }, World.host or Net.S.owner)
        end
    end
end

Net.on("uno", function(sender, data)
    if World.role ~= "host" or not World.inWorld[sender] or type(data) ~= "table" then return end
    unlock.guests[sender] = math.tointeger(tonumber(data.b) or 0) or 0
end)

Net.on("unw", function(sender, data)
    if World.role ~= "guest" or sender ~= (World.host or Net.S.owner) or type(data) ~= "table" then return end
    unlock.world = math.tointeger(tonumber(data.b) or 0) or 0
end)

World.listen("peerleft", function(id) unlock.guests[id] = nil end)

Core.every(2, function()
    local ok, e = pcall(tendUnlocks)
    if not ok then log("Facts: %s", tostring(e)) end
end)

---------------------------------------------------------------- lifecycle

local function reset()
    unlock = { world = 0, guests = {}, sent = nil, sentAt = 0, rentedAt = 0 }
    sectorC = { addr = nil, since = nil, done = nil }
    atm.addr, atm.done, atm.at = nil, false, 0
    launder = { addr = nil, since = nil, done = nil }
    tutorial = { addr = nil, at = 0, put = false }
    territory = { addr = nil, since = nil, done = nil }
    firstOrder = { addr = nil, closedAt = nil, askedAt = 0, asked = 0, done = nil }
    rented = nil
    sectorB = { addr = nil, since = nil, done = nil }
    ballena = { own = false, borrowed = false, mark = nil, world = false, guests = {}, sentOwn = nil, sentAt = 0, sentWorld = nil, told = false }
end

World.listen("start", reset)
World.listen("stop", function()
    if ballena.borrowed and not World.gone then
        local q = Repl.singleton(QM)
        if q then setProtection(q, false) end
        log("Facts: La Ballena's protection of another player no longer holds here")
    end
    reset()
end)

Core.every(1, function()
    if not on() or not storyReady() then return end
    local q = Repl.singleton(QM)
    if not q then return end
    local ok, e = pcall(tendBallena, q)
    if not ok then log("Facts: %s", tostring(e)) end
end)

Core.every(3, function()
    if not on() or not storyReady() then return end
    local q = Repl.singleton(QM)
    if not q then return end
    local ok, e = pcall(tendSectorC, q)
    if not ok then log("Facts: %s", tostring(e)) end
    ok, e = pcall(tendBadAsia)
    if not ok then log("Facts: %s", tostring(e)) end
    if not Story.oneStoryline() then
        ok, e = pcall(tendSectorB, q)
        if not ok then log("Facts: %s", tostring(e)) end
        ok, e = pcall(tendTerritory, q)
        if not ok then log("Facts: %s", tostring(e)) end
        ok, e = pcall(tendRent, q)
        if not ok then log("Facts: %s", tostring(e)) end
    end
end)

-- (any storyline setting)
Core.every(5, function()
    if not World.active or not Core.enabled("Orders") or not storyReady() then return end
    local q = Repl.singleton(QM)
    if not q then return end
    local ok, e = pcall(tendAtms, q)
    if not ok then log("Facts: %s", tostring(e)) end
    ok, e = pcall(tendLaunder, q)
    if not ok then log("Facts: %s", tostring(e)) end
    ok, e = pcall(tendTutorialEnd, q)
    if not ok then log("Facts: %s", tostring(e)) end
    -- (with one storyline the story is the host's quest manager)
    if not Story.oneStoryline() or World.role == "host" then
        ok, e = pcall(tendFirstOrder, q)
        if not ok then log("Facts: %s", tostring(e)) end
    end
end)

function Facts.state() return { sectorC = sectorC, ballena = ballena, atm = atm } end

return Facts
