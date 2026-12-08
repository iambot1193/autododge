-- Isaac glue: reads the room into plain tables, asks the planner for a
-- direction each update, and overrides movement input when it must dodge.
local mod = RegisterMod("AutoDodge", 1)
local Planner = include("planner")

local TOGGLE_KEY = Keyboard.KEY_X
local DEBUG_KEY = Keyboard.KEY_V

-- Planning speed, px per update at MoveSpeed 1.0. Deliberately below the measured top
-- speed (8.7): the planner has no acceleration model, and 8.7 got hit more in selftest.lua.
local SPEED_SCALE = 4.5
-- Players move twice their Velocity per update; projectiles and NPCs move 1x (also measured).
local PLAYER_VELOCITY_SCALE = 2
local LASER_HALF_WIDTH = 18
local LASER_REACH = 1200 -- longer than any room, for beams that have not been fired yet
local SLAM_RADIUS = 60 -- jumping/stomping enemy landing zone
local DOOR_RADIUS = 30
local TRAPDOOR_RADIUS = 30
local PICKUP_RADIUS = 25
local OVERLAY_RADIUS = 40
local LOG_INTERVAL = 15 -- updates between log.txt samples while the overlay is on

-- Effects that hurt where they stand (telegraphs, shadows). Value = radius.
local HAZARD_EFFECTS = {
    [EffectVariant.CRACK_THE_SKY] = 40,
    [EffectVariant.MOM_FOOT_STOMP] = 60,
}
-- Effects the player must not walk into by accident. Value = radius.
local FORBIDDEN_EFFECTS = {
    [EffectVariant.HEAVEN_LIGHT_DOOR] = 30,
}

local AUTOTEST = false -- true: run selftest.lua as soon as a run starts (takes over the player)

local game = Game()
local enabled = false
local debugOverlay = false
local bypassInput = false -- true while we read the player's real input
local players = {}        -- GetPtrHash(player) -> {state, plan, dir, position, ...}
local lastThreats = {}
local autotest = nil      -- selftest.lua instance when AUTOTEST is on

local function isPlayerOwned(entity)
    local t = entity.SpawnerType
    return t == EntityType.ENTITY_PLAYER or t == EntityType.ENTITY_FAMILIAR
        or entity:HasEntityFlags(EntityFlag.FLAG_FRIENDLY)
end

local function addCircle(list, pos, vel, r)
    list[#list + 1] = { x = pos.X, y = pos.Y, vx = vel.X, vy = vel.Y, r = r }
end

local function addZone(list, pos, r)
    list[#list + 1] = { x = pos.X, y = pos.Y, r = r }
end

-- Jumping enemies (e.g. Monstro) have no collision in the air but still land on
-- the player. Other collision-less NPCs are harmless or hidden.
local function canHurt(npc)
    return npc.EntityCollisionClass ~= EntityCollisionClass.ENTCOLL_NONE
        or npc.State == NpcState.STATE_MOVE
        or npc.State == NpcState.STATE_JUMP
        or npc.State == NpcState.STATE_STOMP
end

-- Beams that are being charged but don't exist yet, about 27-30 updates ahead
-- (measured by selftest.lua). Vis types aim along V1; value = number of beams.
-- ponytail: only measured enemies; run MODE = "lasers" before adding another.
local VIS_BEAMS = {
    [EntityType.ENTITY_VIS] = { [0] = 1, [1] = 2, [3] = 4 }, -- Vis, Double Vis, Scarred Double Vis
    -- Vis Versa is left out: same wind-up, but it hits players well off the straight line.
}
local SHOOT_DIRS = {
    ShootLeft = { -1, 0 }, ShootRight = { 1, 0 }, ShootUp = { 0, -1 }, ShootDown = { 0, 1 },
}

local function addWindup(segments, npc)
    if npc:HasEntityFlags(EntityFlag.FLAG_FRIENDLY) then
        return
    end
    local x, y = npc.Position.X, npc.Position.Y
    local function beam(dx, dy)
        segments[#segments + 1] = {
            ax = x, ay = y, bx = x + dx * LASER_REACH, by = y + dy * LASER_REACH, r = LASER_HALF_WIDTH,
        }
    end

    local variants = VIS_BEAMS[npc.Type]
    local beams = variants and variants[npc.Variant]
    if beams and npc.State == NpcState.STATE_ATTACK2 then
        local dx, dy = npc.V1.X, npc.V1.Y
        beam(dx, dy)
        if beams >= 2 then
            beam(-dx, -dy)
        end
        if beams >= 4 then
            beam(-dy, dx)
            beam(dy, -dx)
        end
    elseif npc.Type == EntityType.ENTITY_BRIMSTONE_HEAD and npc.State == NpcState.STATE_ATTACK then
        local dir = SHOOT_DIRS[npc:GetSprite():GetAnimation()]
        if dir then
            beam(dir[1], dir[2])
        end
    end
end

local function collectHazards(room)
    local threats, segments, forbidden = {}, {}, {}
    local still = Vector(0, 0)

    for _, e in ipairs(Isaac.GetRoomEntities()) do
        if e.Type == EntityType.ENTITY_PROJECTILE then
            if not isPlayerOwned(e) then
                addCircle(threats, e.Position, e.Velocity, e.Size)
            end
        elseif e.Type == EntityType.ENTITY_LASER then
            local laser = e:ToLaser()
            -- ponytail: LIGHT_RING (circular laser) skipped, needs its own geometry.
            if laser and not isPlayerOwned(e) and laser.Variant ~= LaserVariant.LIGHT_RING then
                local ok, endPoint = pcall(function() return laser:GetEndPoint() end)
                if ok and endPoint then
                    segments[#segments + 1] = {
                        ax = e.Position.X, ay = e.Position.Y,
                        bx = endPoint.X, by = endPoint.Y,
                        r = LASER_HALF_WIDTH,
                    }
                end
            end
        elseif e.Type == EntityType.ENTITY_EFFECT then
            local hr = HAZARD_EFFECTS[e.Variant]
            if hr then
                addCircle(threats, e.Position, still, hr)
            end
            local fr = FORBIDDEN_EFFECTS[e.Variant]
            if fr then
                addZone(forbidden, e.Position, fr)
            end
        elseif e.Type == EntityType.ENTITY_PICKUP then
            local pickup = e:ToPickup()
            if pickup and (pickup.Variant == PickupVariant.PICKUP_COLLECTIBLE or pickup:IsShopItem()) then
                addZone(forbidden, e.Position, PICKUP_RADIUS)
            end
        else
            local npc = e:ToNPC()
            if npc then
                addWindup(segments, npc)
            end
            if npc and npc:IsActiveEnemy(false)
                and not npc:HasEntityFlags(EntityFlag.FLAG_FRIENDLY)
                and canHurt(npc) then
                if npc.State == NpcState.STATE_JUMP or npc.State == NpcState.STATE_STOMP then
                    -- Airborne: velocity is erratic, treat the spot as the landing zone.
                    addCircle(threats, npc.Position, still, math.max(npc.Size, SLAM_RADIUS))
                else
                    addCircle(threats, npc.Position, npc.Velocity, npc.Size)
                end
            end
        end
    end

    for slot = 0, DoorSlot.NUM_DOOR_SLOTS - 1 do
        local door = room:GetDoor(slot)
        if door then
            addZone(forbidden, door.Position, DOOR_RADIUS)
        end
    end

    -- ponytail: full grid scan every update (~450 cells max); cache per room if it shows up in profiling.
    for i = 0, room:GetGridSize() - 1 do
        local g = room:GetGridEntity(i)
        if g and g:GetType() == GridEntityType.GRID_TRAPDOOR then
            addZone(forbidden, g.Position, TRAPDOOR_RADIUS)
        end
    end

    return threats, segments, forbidden
end

-- Flying players cross rocks and pits but not walls.
local function terrainCheck(room, canFly)
    return function(x, y)
        local pos = Vector(x, y)
        if not room:IsPositionInRoom(pos, 0) then
            return true
        end
        local c = room:GetGridCollisionAtPos(pos)
        if c == GridCollisionClass.COLLISION_NONE or c == GridCollisionClass.COLLISION_WALL_EXCEPT_PLAYER then
            return false
        end
        return not canFly or c == GridCollisionClass.COLLISION_WALL
    end
end

-- The player's real movement input as a unit vector, or nil when idle.
local function readIntent(player)
    if autotest then
        return autotest.intent
    end
    local c = player.ControllerIndex
    bypassInput = true
    local x = Input.GetActionValue(ButtonAction.ACTION_RIGHT, c) - Input.GetActionValue(ButtonAction.ACTION_LEFT, c)
    local y = Input.GetActionValue(ButtonAction.ACTION_DOWN, c) - Input.GetActionValue(ButtonAction.ACTION_UP, c)
    bypassInput = false
    local len = math.sqrt(x * x + y * y)
    if len < 0.2 then
        return nil
    end
    return { x = x / len, y = y / len }
end

-- Test telemetry: greppable "[AutoDodge]" lines in the game's log.txt.
local function logState(label, index, entry, threatCount, segmentCount)
    Isaac.DebugString(string.format(
        "[AutoDodge] %s p%d %s danger=%.2f best=%.2f vel=%.2f/%.2f input=%s threats=%d lasers=%d",
        label, index, entry.dir and "DODGE" or "idle", entry.plan.intent.danger, entry.plan.best.danger,
        entry.velocity, entry.speed, (entry.plan.intent.dx ~= 0 or entry.plan.intent.dy ~= 0) and "yes" or "no",
        threatCount, segmentCount))
end

function mod:onUpdate()
    if autotest then
        autotest.update()
    end
    if not enabled then
        return
    end

    local room = game:GetRoom()
    if room:GetFrameCount() < 1 then -- room transition
        players = {}
        return
    end

    local threats, segments, forbidden = collectHazards(room)
    lastThreats = threats

    for i = 0, game:GetNumPlayers() - 1 do
        local player = Isaac.GetPlayer(i)
        local key = GetPtrHash(player)
        local entry = players[key] or { state = {} }
        players[key] = entry

        local speed = player.MoveSpeed * SPEED_SCALE
        local world = {
            player = { x = player.Position.X, y = player.Position.Y, speed = speed, radius = player.Size },
            threats = threats,
            segments = segments,
            forbidden = forbidden,
            blocked = terrainCheck(room, player.CanFly),
            intent = readIntent(player),
            lastDir = entry.dir,
        }

        entry.plan = Planner.plan(world)
        entry.dir = Planner.decide(entry.plan, entry.state)
        entry.position = player.Position
        entry.speed = speed
        entry.velocity = player.Velocity:Length() * PLAYER_VELOCITY_SCALE

        if debugOverlay and game:GetFrameCount() % LOG_INTERVAL == 0 then
            logState("state", i, entry, #threats, #segments)
        end
    end
end

local function drawOverlay()
    local horizon = Planner.config.steps * Planner.config.stepFrames

    for _, entry in pairs(players) do
        local plan = entry.plan
        if plan then
            for _, c in ipairs(plan.candidates) do
                local pos = Isaac.WorldToScreen(entry.position + Vector(c.dx, c.dy) * OVERLAY_RADIUS)
                local d = math.min(c.danger, 1)
                local chosen = c == plan.best
                local text = chosen and "*" or string.format("%.1f", c.cost)
                Isaac.RenderScaledText(text, pos.X - 6, pos.Y - 4, 0.5, 0.5, d, 1 - d, chosen and 1 or 0.2, 1)
            end
            local head = Isaac.WorldToScreen(entry.position)
            Isaac.RenderScaledText(
                string.format("%s danger %.2f vel %.1f/%.1f", entry.dir and "DODGE" or "idle",
                    plan.intent.danger, entry.velocity, entry.speed),
                head.X - 40, head.Y + 12, 0.5, 0.5, 1, 1, 1, 1)
        end
    end

    -- Where each threat is predicted to be at the end of the horizon.
    for _, h in ipairs(lastThreats) do
        local pos = Isaac.WorldToScreen(Vector(h.x + h.vx * horizon, h.y + h.vy * horizon))
        Isaac.RenderScaledText("x", pos.X - 2, pos.Y - 4, 0.5, 0.5, 1, 0.3, 0.3, 1)
    end
end

function mod:onRender()
    if autotest then
        autotest.render()
    end
    -- Toggles live here: render runs at 60Hz, so IsButtonTriggered never misses a press.
    if Input.IsButtonTriggered(TOGGLE_KEY, 0) then
        enabled = not enabled
        players = {}
    end
    if Input.IsButtonTriggered(DEBUG_KEY, 0) then
        debugOverlay = not debugOverlay
    end

    if enabled then
        Isaac.RenderText("AutoDodge: ON", 10, 10, 0.3, 1, 0.3, 1)
        if debugOverlay then
            drawOverlay()
        end
    else
        Isaac.RenderText("AutoDodge: OFF", 10, 10, 1, 0.3, 0.3, 1)
    end
end

function mod:onInputAction(entity, hook, action)
    if bypassInput or not entity then
        return nil
    end
    if hook ~= InputHook.GET_ACTION_VALUE and hook ~= InputHook.IS_ACTION_PRESSED then
        return nil
    end

    local player = entity:ToPlayer()
    local entry = player and players[GetPtrHash(player)]
    local dir = entry and entry.dir or (player and autotest and autotest.intent)
    if not dir then
        return nil
    end

    local value
    if action == ButtonAction.ACTION_LEFT then
        value = math.max(0, -dir.x)
    elseif action == ButtonAction.ACTION_RIGHT then
        value = math.max(0, dir.x)
    elseif action == ButtonAction.ACTION_UP then
        value = math.max(0, -dir.y)
    elseif action == ButtonAction.ACTION_DOWN then
        value = math.max(0, dir.y)
    else
        return nil
    end

    if hook == InputHook.GET_ACTION_VALUE then
        return value
    end
    return value > 0
end

-- Logs what hit the player while testing; never changes the damage.
function mod:onPlayerDamage(entity, amount, _, source)
    if autotest then
        autotest.hits = autotest.hits + 1
    end
    local entry = players[GetPtrHash(entity)]
    if enabled and debugOverlay and entry and entry.plan then
        Isaac.DebugString(string.format("[AutoDodge] HIT amount=%.1f source=%d.%d %s danger=%.2f best=%.2f",
            amount, source and source.Type or -1, source and source.Variant or -1,
            entry.dir and "DODGE" or "idle", entry.plan.intent.danger, entry.plan.best.danger))
    end
end

if AUTOTEST then
    local FORBIDDEN_COST = Planner.config.forbiddenCost
    autotest = include("selftest")({
        collect = collectHazards,
        setEnabled = function(on, hideOverlay)
            enabled, debugOverlay, players = on, on and not hideOverlay, {}
        end,
        tune = function(speedScale, switchWeight)
            SPEED_SCALE, Planner.config.switchWeight = speedScale, switchWeight
        end,
        setGuard = function(on) -- door/trapdoor/item avoidance, off only for control runs
            Planner.config.forbiddenCost = on and FORBIDDEN_COST or 0
        end,
        getDir = function(player)
            local entry = players[GetPtrHash(player)]
            return entry and entry.dir
        end,
    })
end

mod:AddCallback(ModCallbacks.MC_ENTITY_TAKE_DMG, mod.onPlayerDamage, EntityType.ENTITY_PLAYER)
mod:AddCallback(ModCallbacks.MC_POST_UPDATE, mod.onUpdate)
mod:AddCallback(ModCallbacks.MC_POST_RENDER, mod.onRender)
mod:AddCallback(ModCallbacks.MC_INPUT_ACTION, mod.onInputAction)
