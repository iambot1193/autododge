-- Pure planning core: no Isaac API calls, plain numbers only, so it can be
-- unit-tested with any Lua 5.1+ interpreter (see tests/planner_test.lua).
--
-- Idea: instead of summing repulsion vectors (which cancel out and push the
-- player into walls), sample candidate headings, simulate the player along
-- each for a short horizon against predicted hazard positions, and pick the
-- cheapest one. Terrain, doors and the player's own input are just cost terms.

local Planner = {}

-- Tuning knobs. All distances in world pixels, times in update frames (30/s).
Planner.config = {
    directions = 16,     -- candidate headings sampled around the player
    steps = 5,           -- simulation samples per candidate
    stepFrames = 3,      -- frames between samples (horizon = steps * stepFrames)
    tailFrames = 15,     -- after the horizon, how long a stopped player is still checked
    clearance = 20,      -- extra gap between hitboxes before it counts as danger
    timeDecay = 0.5,     -- later samples weigh less: weight goes 1 -> 1 - timeDecay
    blockWeight = 1.5,   -- cost of a path that runs into terrain (scaled by how early)
    forbiddenCost = 100, -- walking deeper into a door/item zone the player isn't heading for
    intentWeight = 0.6,  -- preference for the direction the player is pressing
    idleMoveCost = 0.1,  -- with no input, small bias toward standing still
    switchWeight = 0.3,  -- cost of reversing the current dodge (anti-jitter; half for a 90 degree turn)
    intentAlign = 0.9,   -- dot() above this means "the player is heading there"
    engageDanger = 0.3,  -- start overriding input once the player's own path is this dangerous
    releaseDanger = 0.1, -- ...and stop only when it drops below this (hysteresis)
    holdFrames = 4,      -- minimum frames a dodge lasts once started (anti-jitter)
}

local sqrt = math.sqrt

local function distToSegment(px, py, ax, ay, bx, by)
    local abx, aby = bx - ax, by - ay
    local lenSq = abx * abx + aby * aby
    local t = 0
    if lenSq > 1e-6 then
        t = ((px - ax) * abx + (py - ay) * aby) / lenSq
        t = math.max(0, math.min(t, 1))
    end
    local cx, cy = ax + abx * t - px, ay + aby * t - py
    return sqrt(cx * cx + cy * cy)
end

-- 0 outside the danger zone, ramps to 1 at the hitbox edge, +1 on actual overlap.
local function hazardScore(dist, zone, hit)
    if dist >= zone then
        return 0
    end
    local s = (zone - dist) / zone
    if dist < hit then
        s = s + 1
    end
    return s
end

-- Simulates moving along (dx, dy) (unit vector, or 0,0 to stand still).
-- Returns total cost, danger part alone, and whether terrain stopped the path.
function Planner.evaluate(world, dx, dy, cfg)
    cfg = cfg or Planner.config
    local p = world.player
    local pr = p.radius
    local x, y = p.x, p.y
    local moving = dx ~= 0 or dy ~= 0
    local intent = world.intent
    local towardIntent = intent ~= nil and moving and (dx * intent.x + dy * intent.y) >= cfg.intentAlign
    local stepLen = p.speed * cfg.stepFrames
    local steps = cfg.steps

    local danger, block, forbidden = 0, 0, 0
    local stopped = not moving

    for s = 1, steps do
        local t = s * cfg.stepFrames

        if not stopped then
            local nx, ny = x + dx * stepLen, y + dy * stepLen
            -- Probe the leading edge of the hitbox, not the center.
            if world.blocked and world.blocked(nx + dx * pr, ny + dy * pr) then
                stopped = true
                block = (steps - s + 1) / steps
            else
                x, y = nx, ny
            end
        end

        local w = 1 - cfg.timeDecay * (s - 1) / math.max(1, steps - 1)

        for _, h in ipairs(world.threats or {}) do
            local hx, hy = h.x + h.vx * t - x, h.y + h.vy * t - y
            local hit = h.r + pr
            danger = danger + w * hazardScore(sqrt(hx * hx + hy * hy), hit + cfg.clearance, hit)
        end

        for _, seg in ipairs(world.segments or {}) do
            local hit = seg.r + pr
            danger = danger + w * hazardScore(distToSegment(x, y, seg.ax, seg.ay, seg.bx, seg.by), hit + cfg.clearance, hit)
        end

        -- Only penalize getting *closer* inside a zone, so a player already
        -- standing next to a door can still walk away from it.
        if moving and not towardIntent and forbidden == 0 then
            for _, f in ipairs(world.forbidden or {}) do
                local fx, fy = f.x - x, f.y - y
                local d = sqrt(fx * fx + fy * fy)
                local ox, oy = f.x - p.x, f.y - p.y
                if d < f.r + pr and d < sqrt(ox * ox + oy * oy) then
                    forbidden = cfg.forbiddenCost
                    break
                end
            end
        end
    end

    -- Tail: assume the player stops at the end of the path and check whether
    -- a threat still runs into them. Without this, "outrun the bullet along
    -- its own line" looks safe just because the hit lands after the horizon.
    local horizon = steps * cfg.stepFrames
    for _, h in ipairs(world.threats or {}) do
        local rx, ry = h.x + h.vx * horizon - x, h.y + h.vy * horizon - y
        local velSq = h.vx * h.vx + h.vy * h.vy
        local t = 0
        if velSq > 1e-6 then
            t = math.max(0, math.min(-(rx * h.vx + ry * h.vy) / velSq, cfg.tailFrames))
        end
        local cx, cy = rx + h.vx * t, ry + h.vy * t
        local hit = h.r + pr
        danger = danger + (1 - cfg.timeDecay) * hazardScore(sqrt(cx * cx + cy * cy), hit + cfg.clearance, hit)
    end

    local cost = danger + block * cfg.blockWeight + forbidden
    if intent then
        local align = moving and (dx * intent.x + dy * intent.y) or 0
        cost = cost + (1 - align) * 0.5 * cfg.intentWeight
    elseif moving then
        cost = cost + cfg.idleMoveCost
    end
    local last = world.lastDir
    if last then
        cost = cost + (1 - (dx * last.x + dy * last.y)) * 0.5 * cfg.switchWeight
    end

    return cost, danger, block > 0
end

-- world = {
--   player    = {x, y, speed (px/frame), radius},
--   threats   = {{x, y, vx, vy, r}, ...}  moving circles (vx = vy = 0 for static zones)
--   segments  = {{ax, ay, bx, by, r}, ...} beams
--   forbidden = {{x, y, r}, ...}          doors, pedestals, trapdoors
--   blocked   = function(x, y) -> bool    terrain / room bounds
--   intent    = {x, y} unit vector, or nil when no movement input
--   lastDir   = {x, y} direction of the dodge in progress, or nil
-- }
-- Returns {candidates = {...}, best = candidate, intent = candidate}.
function Planner.plan(world, cfg)
    cfg = cfg or Planner.config
    local candidates = {}

    local function add(dx, dy)
        local c = { dx = dx, dy = dy }
        c.cost, c.danger, c.blocked = Planner.evaluate(world, dx, dy, cfg)
        candidates[#candidates + 1] = c
        return c
    end

    local intent = world.intent
    local intentCandidate = intent and add(intent.x, intent.y) or add(0, 0)
    if intent then
        add(0, 0)
    end
    for i = 0, cfg.directions - 1 do
        local a = i * 2 * math.pi / cfg.directions
        add(math.cos(a), math.sin(a))
    end

    local best = candidates[1]
    for i = 2, #candidates do
        if candidates[i].cost < best.cost then
            best = candidates[i]
        end
    end

    return { candidates = candidates, best = best, intent = intentCandidate }
end

-- Turns a plan into an override direction, or nil to leave the player in
-- control. `state` is a per-player table that persists between frames.
function Planner.decide(plan, state, cfg)
    cfg = cfg or Planner.config
    local threshold = state.active and cfg.releaseDanger or cfg.engageDanger
    local hold = state.hold or 0

    if plan.intent.danger <= threshold and hold <= 0 then
        state.active = false
        return nil
    end

    if not state.active then
        hold = cfg.holdFrames
    end
    state.active = true
    state.hold = math.max(0, hold - 1)
    return { x = plan.best.dx, y = plan.best.dy }
end

return Planner
