-- Isaac glue: reads the room into plain tables, asks the planner for a
-- direction each update, and overrides movement input when it must dodge.
local mod = RegisterMod("AutoDodge", 1)
local Planner = include("planner")

local TOGGLE_KEY = Keyboard.KEY_X
local DEBUG_KEY = Keyboard.KEY_V

-- px per update frame at MoveSpeed 1.0. Calibration knob: the debug overlay
-- prints measured vs predicted speed ("vel a/b"); adjust until they match.
local SPEED_SCALE = 4.5
local LASER_HALF_WIDTH = 18
local SLAM_RADIUS = 60 -- jumping/stomping enemy landing zone
local DOOR_RADIUS = 30
local TRAPDOOR_RADIUS = 30
local PICKUP_RADIUS = 25
local OVERLAY_RADIUS = 40

-- Effects that hurt where they stand (telegraphs, shadows). Value = radius.
local HAZARD_EFFECTS = {
    [EffectVariant.CRACK_THE_SKY] = 40,
    [EffectVariant.MOM_FOOT_STOMP] = 60,
}
-- Effects the player must not walk into by accident. Value = radius.
local FORBIDDEN_EFFECTS = {
    [EffectVariant.HEAVEN_LIGHT_DOOR] = 30,
}

local game = Game()
local enabled = false
local debugOverlay = false
local bypassInput = false -- true while we read the player's real input
local players = {}        -- GetPtrHash(player) -> {state, plan, dir, position, ...}
local lastThreats = {}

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
            if npc and npc:IsActiveEnemy(false)
                and not npc:HasEntityFlags(EntityFlag.FLAG_FRIENDLY)
                and npc.EntityCollisionClass ~= EntityCollisionClass.ENTCOLL_NONE then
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
        if g and g:GetType() == GridEntityType.GRIDENTITY_TRAPDOOR then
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

function mod:onUpdate()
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
            blocked = terrainCheck(room, player:CanFly()),
            intent = readIntent(player),
        }

        entry.plan = Planner.plan(world)
        entry.dir = Planner.decide(entry.plan, entry.state)
        entry.position = player.Position
        entry.speed = speed
        entry.velocity = player.Velocity:Length()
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
    local dir = entry and entry.dir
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

mod:AddCallback(ModCallbacks.MC_POST_UPDATE, mod.onUpdate)
mod:AddCallback(ModCallbacks.MC_POST_RENDER, mod.onRender)
mod:AddCallback(ModCallbacks.MC_INPUT_ACTION, mod.onInputAction)
