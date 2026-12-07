-- Run from the repo root: lua tests/planner_test.lua
package.path = "./?.lua;" .. package.path
local Planner = require("planner")

local function world(t)
    t.player = t.player or { x = 0, y = 0, speed = 5, radius = 10 }
    t.threats = t.threats or {}
    return t
end

-- Bullet from the left, aimed straight at the player.
local function bulletFromLeft()
    return { x = -100, y = 0, vx = 8, vy = 0, r = 7 }
end

local tests = {}

tests["no threats: player keeps control"] = function()
    local plan = Planner.plan(world({ intent = { x = 0, y = 1 } }))
    assert(Planner.decide(plan, {}) == nil)
end

tests["incoming bullet: dodges sideways, not along its path"] = function()
    local plan = Planner.plan(world({ threats = { bulletFromLeft() } }))
    assert(Planner.decide(plan, {}) ~= nil, "should engage")
    assert(math.abs(plan.best.dy) > 0.3, "should move off the bullet line")
    assert(plan.best.danger < 0.05, "chosen path should be safe")
end

tests["bullets from both sides: no cancellation, still escapes"] = function()
    local right = { x = 100, y = 0, vx = -8, vy = 0, r = 7 }
    local plan = Planner.plan(world({ threats = { bulletFromLeft(), right } }))
    assert(math.abs(plan.best.dy) > 0.3)
    assert(plan.best.danger < 0.05)
end

tests["wall to the north: escapes south"] = function()
    local plan = Planner.plan(world({
        threats = { bulletFromLeft() },
        blocked = function(_, y) return y < -30 end,
    }))
    assert(plan.best.dy > 0.3, "dy=" .. plan.best.dy)
end

tests["door to the north: escapes south"] = function()
    local plan = Planner.plan(world({
        threats = { bulletFromLeft() },
        forbidden = { { x = 0, y = -60, r = 30 } },
    }))
    assert(plan.best.dy > 0.3, "dy=" .. plan.best.dy)
end

tests["standing next to a door: can still walk away from it"] = function()
    local plan = Planner.plan(world({
        intent = { x = 0, y = 1 },
        forbidden = { { x = 0, y = -20, r = 30 } },
    }))
    assert(plan.intent.cost < 10, "walking away must not be forbidden")
end

tests["safe input is never overridden"] = function()
    local far = { x = 300, y = 300, vx = 0, vy = -1, r = 7 }
    local plan = Planner.plan(world({ threats = { far }, intent = { x = 1, y = 0 } }))
    assert(Planner.decide(plan, {}) == nil)
end

tests["walking into a bullet gets overridden"] = function()
    local plan = Planner.plan(world({ threats = { bulletFromLeft() }, intent = { x = -1, y = 0 } }))
    assert(Planner.decide(plan, {}) ~= nil)
end

tests["laser beam: moves off the beam"] = function()
    local plan = Planner.plan(world({
        segments = { { ax = -200, ay = 5, bx = 200, by = 5, r = 18 } },
    }))
    assert(math.abs(plan.best.dy) > 0.5 and plan.best.danger < plan.intent.danger)
end

tests["dodge in progress: keeps its side on a tie, but not into a door"] = function()
    for _, side in ipairs({ -1, 1 }) do
        local plan = Planner.plan(world({ threats = { bulletFromLeft() }, lastDir = { x = 0, y = side } }))
        assert(plan.best.dy * side > 0.3, "should keep going, dy=" .. plan.best.dy)
    end
    local plan = Planner.plan(world({
        threats = { bulletFromLeft() },
        forbidden = { { x = 0, y = -60, r = 30 } },
        lastDir = { x = 0, y = -1 },
    }))
    assert(plan.best.cost < Planner.config.forbiddenCost, "must not enter the door zone")
    assert(plan.best.danger < 0.05, "chosen path should be safe")
end

local failed = 0
for name, fn in pairs(tests) do
    local ok, err = pcall(fn)
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("  -> " .. tostring(err))))
    if not ok then failed = failed + 1 end
end
if failed > 0 then
    error(failed .. " test(s) failed")
end
