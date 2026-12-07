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

-- TUNING = true compares planner settings on a few scenarios instead of running them all.
local TUNING = false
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
    if TUNING then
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
        for _, s in ipairs(SCENARIOS) do
            jobs[#jobs + 1] = { s = s, on = true }
            jobs[#jobs + 1] = { s = s, on = false }
        end
    end
    return jobs
end

-- ctx: collect(room) -> threats, segments; setEnabled(bool); getDir(player);
-- tune(speedScale, switchWeight)
return function(ctx)
    local T = { intent = nil, hits = 0 }
    local game = Game()
    local jobs = buildJobs()
    local phase, frame, index = "wait", 0, 1
    local heading, sinceTurn, stalled, laps, lastPos = 1, 0, 0, 0, nil
    local sum, count = 0, 0
    local home, stats, touching, lastDir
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
            if e.Type == EntityType.ENTITY_PROJECTILE then
                track("projectile", e)
            elseif npc then
                track("npc" .. e.Type, e)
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
            end
        end
    end

    local function startScenario(room, player)
        local job = jobs[index]
        local s = job.s
        if job.tune then
            ctx.tune(job.tune[1], job.tune[2])
        end
        clearRoom()
        local center = room:GetCenterPos()
        player.Position = center + Vector(0, ROW_OFFSET)
        player.Velocity = Vector(0, 0)
        for _, sp in ipairs(s.spawns) do
            Isaac.Spawn(sp[1], 0, 0, center + Vector(sp[2], ROW_OFFSET), Vector(0, 0), nil)
        end
        ctx.setEnabled(job.on)
        T.intent, T.hits, frame, touching, lastDir = nil, 0, 0, false, nil
        heading, sinceTurn, stalled = 1, 0, 0
        stats = { touches = 0, dodge = 0, flips = 0, leftRoom = 0 }
    end

    local function measure(room, player)
        local touch = false
        for _, h in ipairs((ctx.collect(room))) do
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
                home = level:GetCurrentRoomIndex()
                Isaac.ExecuteCommand("debug 3") -- infinite HP
                player.Position = room:GetCenterPos() + Vector(0, ROW_OFFSET)
                ctx.setEnabled(false)
                phase, frame = "walk", 0
                log("START movespeed=%.2f size=%.1f", player.MoveSpeed, player.Size)
            end
            return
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
            measure(room, player)
            if frame >= SCENARIO_FRAMES then
                local label = job.tune and string.format("%s[speed=%.1f,switch=%.1f]", s.name, job.tune[1], job.tune[2]) or s.name
                log("RESULT %s mod=%s touches=%d hits=%d dodgeFrames=%d flips=%d leftRoom=%d",
                    label, job.on and "ON" or "OFF", stats.touches, T.hits, stats.dodge, stats.flips, stats.leftRoom)
                index = index + 1
                if jobs[index] then
                    startScenario(room, player)
                else
                    clearRoom()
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
