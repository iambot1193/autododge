-- In-game self-test, only loaded when AUTOTEST is true in main.lua.
-- Walks the player wall to wall to measure speed, then runs each scenario with
-- dodging ON and OFF and counts contacts. Results: "[AutoDodge] TEST" in log.txt.
local SCENARIO_FRAMES = 450 -- 15 s at 30 updates/s
local WARMUP = 15           -- updates skipped after each turn, while accelerating
local LAPS = 6
local ROW_OFFSET = 80       -- walk below the side doors, not through them

local SCENARIOS = {
    { name = "pooter",       spawns = { { 14, 160 } } },
    { name = "two-pooters",  spawns = { { 14, 160 }, { 14, -160 } } },
    { name = "pooter-walk",  spawns = { { 14, 160 } }, walk = true },
    { name = "gaper",        spawns = { { 10, 160 } } },
    { name = "monstro",      spawns = { { 20, 160 } } },
}

-- Terrain, lasers and things the player must not touch. Offsets are from the player's
-- start: one grid cell is 40 px, and the bottom wall is about 60 px below.
local PIT_ROW = { { -80, -40 }, { -40, -40 }, { 0, -40 }, { 40, -40 }, { 80, -40 } }
local PIT_FLOOR = { { -80, 40 }, { -40, 40 }, { 0, 40 }, { 40, 40 }, { 80, 40 } }
local PIT_BOTH = {}
for _, row in ipairs({ PIT_ROW, PIT_FLOOR }) do
    for _, cell in ipairs(row) do
        PIT_BOTH[#PIT_BOTH + 1] = cell
    end
end
-- trapdoor/item: pits below leave the target side as the easy way out, so the control
-- run (avoidance off) should touch it. pits-fly: both sides are pits, so it must cross.
local EXTRA = {
    { name = "vis-laser", trace = true, spawns = { { EntityType.ENTITY_VIS, 160 } } },
    { name = "trapdoor",  spawns = { { 14, 160 } }, trapdoor = { 0, -40 }, pits = PIT_FLOOR },
    { name = "item",      spawns = { { 14, 160 } }, item = { 0, -40 }, pits = PIT_FLOOR },
    { name = "pits",      spawns = { { 14, 160 } }, pits = PIT_ROW },
    { name = "pits-fly",  spawns = { { 14, 160 } }, pits = PIT_BOTH, fly = true },
}
local EXTRA_REPS = 3
-- Laser enemies, {type, x offset, variant}. Logs state changes to find each wind-up.
local LASERS = {
    { name = "double-vis",     trace = true, spawns = { { EntityType.ENTITY_VIS, 160, 1 } } },
    { name = "scarred-vis",    trace = true, spawns = { { EntityType.ENTITY_VIS, 160, 3 } } },
    { name = "vis-versa",      trace = true, spawns = { { EntityType.ENTITY_VIS_VERSA, 160 } } },
    { name = "vis-fatty",      trace = true, spawns = { { EntityType.ENTITY_VIS_FATTY, 160 } } },
    { name = "brimstone-head", trace = true, spawns = { { EntityType.ENTITY_BRIMSTONE_HEAD, 160 } } },
}
local ITEM = CollectibleType.COLLECTIBLE_SAD_ONION
local FLIGHT = CollectibleType.COLLECTIBLE_TRANSCENDENCE
local SETUP_FRAME = 5 -- grid removal needs an update before new grid entities can spawn
local TOUCH_RADIUS = 25

-- "basic": SCENARIOS with the mod on and off. "extra": EXTRA, plus control runs with the
-- trapdoor/item avoidance off. "lasers": LASERS, like "basic" with repeats.
-- "tune": compares planner settings listed in TUNE.
local MODE = "basic"
local TUNE = {
    scenarios = { ["two-pooters"] = true, ["pooter-walk"] = true, gaper = true },
    reps = 5,
    variants = { -- speedScale, switchWeight
        { 8.7, 0 }, { 8.7, 0.1 }, { 8.7, 0.3 }, { 4.5, 0.3 },
    },
}

-- Repetitions are interleaved so a slow drift in the room affects all variants alike.
local function buildJobs()
    local jobs = {}
    if MODE == "extra" then
        for rep = 1, EXTRA_REPS do
            for _, s in ipairs(EXTRA) do
                jobs[#jobs + 1] = { s = s, on = true }
                if s.trapdoor or s.item then
                    jobs[#jobs + 1] = { s = s, on = true, unguarded = true }
                end
                if rep == 1 then
                    jobs[#jobs + 1] = { s = s, on = false }
                end
            end
        end
    elseif MODE == "tune" then
        for _ = 1, TUNE.reps do
            for _, v in ipairs(TUNE.variants) do
                for _, s in ipairs(SCENARIOS) do
                    if TUNE.scenarios[s.name] then
                        jobs[#jobs + 1] = { s = s, on = true, tune = v }
                    end
                end
            end
        end
    else
        for rep = 1, MODE == "lasers" and EXTRA_REPS or 1 do
            for _, s in ipairs(MODE == "lasers" and LASERS or SCENARIOS) do
                jobs[#jobs + 1] = { s = s, on = true }
                if rep == 1 then
                    jobs[#jobs + 1] = { s = s, on = false }
                end
            end
        end
    end
    return jobs
end

-- ctx: collect(room) -> threats, segments, forbidden; setGuard(bool);
-- setEnabled(bool); getDir(player);
-- tune(speedScale, switchWeight)
return function(ctx)
    local T = { intent = nil, hits = 0 }
    local game = Game()
    local jobs = buildJobs()
    local phase, frame, index = "wait", 0, 1
    local heading, sinceTurn, stalled, laps, lastPos = 1, 0, 0, 0, nil
    local sum, count = 0, 0
    local home, stage, stats, touching, lastDir
    local traced = {} -- last logged state per NPC
    local gridCells, target = {}, nil -- spawned grid cells; position the player must avoid
    local tracked, ratios = {}, {} -- real movement per update vs reported Velocity, by kind

    local function log(...)
        Isaac.DebugString("[AutoDodge] TEST " .. string.format(...))
    end

    -- Velocity may not be "pixels per update" for every entity kind, so measure it.
    local function track(kind, e)
        local key, prev = GetPtrHash(e), nil
        prev = tracked[key]
        if prev and prev.frame == frame - 1 and prev.speed > 1 then
            local r = ratios[kind] or { sum = 0, n = 0 }
            ratios[kind] = r
            r.sum, r.n = r.sum + (e.Position - prev.pos):Length() / prev.speed, r.n + 1
        end
        tracked[key] = { frame = frame, pos = Vector(e.Position.X, e.Position.Y), speed = e.Velocity:Length() }
    end

    local function observe(player)
        track("player", player)
        for _, e in ipairs(Isaac.GetRoomEntities()) do
            local npc = e:ToNPC()
            if e.Type == EntityType.ENTITY_LASER and e.FrameCount <= 1 then
                local laser = e:ToLaser()
                log("LASER f=%d age=%d from=%d.%d variant=%d angle=%.0f timeout=%d hits=%d",
                    frame, e.FrameCount, e.SpawnerType, e.SpawnerVariant, e.Variant, laser.AngleDegrees, laser.Timeout, T.hits)
            end
            if e.Type == EntityType.ENTITY_PROJECTILE then
                track("projectile", e)
            elseif npc then
                track("npc" .. e.Type, e)
                if phase == "scenario" and jobs[index].s.trace then
                    local sprite = e:GetSprite()
                    local key, id = npc.State .. sprite:GetAnimation(), GetPtrHash(e)
                    if key ~= traced[id] then
                        traced[id] = key
                        local rel = player.Position - e.Position
                        log("NPC f=%d id=%d.%d state=%d anim=%s flipX=%s I1=%d I2=%d V1=%.1f,%.1f V2=%.1f,%.1f coll=%d player=%.0f,%.0f hits=%d",
                            frame, e.Type, e.Variant, npc.State, sprite:GetAnimation(), tostring(sprite.FlipX), npc.I1, npc.I2,
                            npc.V1.X, npc.V1.Y, npc.V2.X, npc.V2.Y, npc.EntityCollisionClass, rel.X, rel.Y, T.hits)
                    end
                end
                if e.Type == 20 and phase == "scenario" and frame % 3 == 0 then
                    log("BOSS f=%d state=%d coll=%d dist=%.0f vel=%.1f hits=%d anim=%s", frame, npc.State,
                        npc.EntityCollisionClass, (e.Position - player.Position):Length(), e.Velocity:Length(),
                        T.hits, e:GetSprite():GetAnimation())
                end
            end
        end
    end

    -- Wall sensor: pushing but not moving for 5 updates means contact, so turn.
    local function walk(player)
        local moved = lastPos and math.abs(player.Position.X - lastPos.X) or 0
        sinceTurn = sinceTurn + 1
        stalled = (sinceTurn > WARMUP and moved < 0.2) and stalled + 1 or 0
        local turned = stalled >= 5
        if turned then
            heading, sinceTurn, stalled = -heading, 0, 0
        end
        -- Steer back to the test row, or a dodge leaves the walker lined up with a side door.
        local off = game:GetRoom():GetCenterPos().Y + ROW_OFFSET - player.Position.Y
        local y = math.abs(off) > 10 and (off > 0 and 0.7 or -0.7) or 0
        local len = math.sqrt(1 + y * y)
        T.intent = { x = heading / len, y = y / len }
        return moved, turned
    end

    local function clearRoom()
        for _, e in ipairs(Isaac.GetRoomEntities()) do
            if e.Type == EntityType.ENTITY_PROJECTILE or e:ToNPC() then
                e:Remove()
            elseif e.Type == EntityType.ENTITY_PICKUP or e.Type == EntityType.ENTITY_LASER then
                e:Remove()
            end
        end
    end

    local function resetExtras(room, player)
        for _, i in ipairs(gridCells) do
            room:RemoveGridEntity(i, 0, false)
        end
        gridCells, target = {}, nil
        for _, id in ipairs({ ITEM, FLIGHT }) do
            while player:HasCollectible(id, true) do
                player:RemoveCollectible(id)
            end
        end
    end

    local function setupExtras(room, player, s)
        local start = room:GetCenterPos() + Vector(0, ROW_OFFSET)
        local function grid(kind, offset)
            local pos = start + Vector(offset[1], offset[2])
            local g = Isaac.GridSpawn(kind, 0, pos, true)
            local before = g and g.CollisionClass
            if g and kind == GridEntityType.GRID_PIT then
                g.CollisionClass = GridCollisionClass.COLLISION_PIT -- spawned pits may start walkable
            end
            log("GRID kind=%d spawned=%s type=%s collision=%s->%s", kind, tostring(g ~= nil),
                tostring(g and g:GetType()), tostring(before), tostring(g and g.CollisionClass))
            gridCells[#gridCells + 1] = room:GetGridIndex(pos)
            return pos
        end
        for _, offset in ipairs(s.pits or {}) do
            grid(GridEntityType.GRID_PIT, offset)
        end
        if s.trapdoor then
            target = grid(GridEntityType.GRID_TRAPDOOR, s.trapdoor)
        end
        if s.item then
            target = start + Vector(s.item[1], s.item[2])
            Isaac.Spawn(EntityType.ENTITY_PICKUP, PickupVariant.PICKUP_COLLECTIBLE, ITEM, target, Vector(0, 0), nil)
        end
        if s.fly then
            player:AddCollectible(FLIGHT)
        end
    end

    local function startScenario(room, player)
        local job = jobs[index]
        local s = job.s
        if job.tune then
            ctx.tune(job.tune[1], job.tune[2])
        end
        clearRoom()
        resetExtras(room, player)
        ctx.setGuard(not job.unguarded)
        local center = room:GetCenterPos()
        player.Position = center + Vector(0, ROW_OFFSET)
        player.Velocity = Vector(0, 0)
        for _, sp in ipairs(s.spawns) do
            Isaac.Spawn(sp[1], sp[3] or 0, 0, center + Vector(sp[2], ROW_OFFSET), Vector(0, 0), nil)
        end
        ctx.setEnabled(job.on)
        T.intent, T.hits, frame, touching, lastDir = nil, 0, 0, false, nil
        heading, sinceTurn, stalled = 1, 0, 0
        stats = { touches = 0, dodge = 0, flips = 0, leftRoom = 0,
            fell = 0, near = 9999, inZone = 0, lasers = 0, segments = 0, forbidden = 0, overPit = 0,
            pits = 0, strayed = 0 }
    end

    local function measure(room, player)
        local touch = false
        local threats, segments, forbidden = ctx.collect(room)
        stats.segments = math.max(stats.segments, #segments)
        stats.forbidden = math.max(stats.forbidden, #forbidden)
        local lasers = 0
        for _, e in ipairs(Isaac.GetRoomEntities()) do
            lasers = lasers + (e.Type == EntityType.ENTITY_LASER and 1 or 0)
        end
        stats.lasers = math.max(stats.lasers, lasers)
        if target then
            local d = (target - player.Position):Length()
            stats.near = math.min(stats.near, d)
            stats.inZone = stats.inZone + (d < TOUCH_RADIUS and 1 or 0)
        end
        if frame == SETUP_FRAME + 5 then -- did the pits really spawn?
            for _, i in ipairs(gridCells) do
                local isPit = room:GetGridCollision(i) == GridCollisionClass.COLLISION_PIT
                stats.pits = stats.pits + (isPit and 1 or 0)
            end
        end
        local start = room:GetCenterPos() + Vector(0, ROW_OFFSET)
        stats.strayed = math.max(stats.strayed, math.abs(player.Position.Y - start.Y))
        if room:GetGridCollisionAtPos(player.Position) == GridCollisionClass.COLLISION_PIT then
            stats.overPit = stats.overPit + 1
        end
        for _, h in ipairs(threats) do
            local dx, dy = h.x - player.Position.X, h.y - player.Position.Y
            touch = touch or dx * dx + dy * dy < (h.r + player.Size) ^ 2
        end
        if touch and not touching then
            stats.touches = stats.touches + 1
        end
        touching = touch

        local dir = ctx.getDir(player)
        if dir then
            stats.dodge = stats.dodge + 1
            if lastDir and dir.x * lastDir.x + dir.y * lastDir.y < 0 then
                stats.flips = stats.flips + 1
            end
        end
        lastDir = dir
    end

    function T.update()
        if phase == "done" then
            return
        end
        local room, level, player = game:GetRoom(), game:GetLevel(), Isaac.GetPlayer(0)
        frame = frame + 1

        if phase == "wait" then
            if room:GetFrameCount() > 30 then
                home, stage = level:GetCurrentRoomIndex(), level:GetStage()
                Isaac.ExecuteCommand("debug 3") -- infinite HP
                player.Position = room:GetCenterPos() + Vector(0, ROW_OFFSET)
                ctx.setEnabled(false)
                phase, frame = "walk", 0
                log("START movespeed=%.2f size=%.1f", player.MoveSpeed, player.Size)
            end
            return
        end

        if level:GetStage() ~= stage then
            log("FELL to stage %d", level:GetStage())
            home, stage = level:GetCurrentRoomIndex(), level:GetStage()
            gridCells, target, lastPos = {}, nil, nil
            if stats then
                stats.fell = stats.fell + 1
            end
        end

        if level:GetCurrentRoomIndex() ~= home then
            if stats then
                stats.leftRoom = stats.leftRoom + 1
            end
            log("LEFT ROOM during %s", phase == "walk" and "walk" or jobs[index].s.name)
            game:ChangeRoom(home)
            lastPos = nil
            return
        end

        observe(player)
        if phase == "walk" then
            local moved, turned = walk(player)
            if sinceTurn > WARMUP and stalled == 0 and moved > 0.2 then
                sum, count = sum + moved, count + 1
            end
            if turned then
                laps = laps + 1
                log("WALL x=%.1f lap=%d", player.Position.X, laps)
            end
            if laps >= LAPS or frame > 1800 then
                local v = count > 0 and sum / count or 0
                log("CALIB samples=%d measured=%.3f movespeed=%.2f scale=%.3f",
                    count, v, player.MoveSpeed, v / player.MoveSpeed)
                phase = "scenario"
                startScenario(room, player)
            end
        else
            local job = jobs[index]
            local s = job.s
            if s.walk then
                walk(player)
            end
            if frame == SETUP_FRAME then
                setupExtras(room, player, s)
            end
            measure(room, player)
            if frame >= SCENARIO_FRAMES then
                local label = job.tune and string.format("%s[speed=%.1f,switch=%.1f]", s.name, job.tune[1], job.tune[2]) or s.name
                log("RESULT %s mod=%s touches=%d hits=%d dodgeFrames=%d flips=%d leftRoom=%d",
                    label, job.on and "ON" or "OFF", stats.touches, T.hits, stats.dodge, stats.flips, stats.leftRoom)
                if MODE == "extra" then
                    log("EXTRA %s mod=%s guard=%s hits=%d lasers=%d segments=%d forbidden=%d near=%.0f inZone=%d fell=%d gotItem=%d overPit=%d pits=%d strayedY=%.0f canFly=%s",
                        s.name, job.on and "ON" or "OFF", job.unguarded and "off" or "on", T.hits, stats.lasers,
                        stats.segments, stats.forbidden, stats.near, stats.inZone, stats.fell,
                        player:GetCollectibleNum(ITEM, true), stats.overPit, stats.pits, stats.strayed, tostring(player.CanFly))
                end
                index = index + 1
                if jobs[index] then
                    startScenario(room, player)
                else
                    clearRoom()
                    resetExtras(room, player)
                    ctx.setGuard(true)
                    ctx.setEnabled(false)
                    T.intent, phase = nil, "done"
                    for kind, r in pairs(ratios) do
                        log("RATIO %s moved/velocity=%.2f n=%d", kind, r.sum / r.n, r.n)
                    end
                    log("DONE")
                end
            end
        end
        lastPos = Vector(player.Position.X, player.Position.Y)
    end

    return T
end
