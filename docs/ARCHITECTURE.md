# Architecture

Auto Dodge is split into two layers:

| File | Role | Depends on the game API? |
|------|------|--------------------------|
| `planner.lua` | Decides *where* to move. Pure math on plain tables. | No — unit-tested with plain Lua |
| `main.lua` | Reads the room, calls the planner, overrides input, draws the overlay. | Yes |

Keeping the planner free of `Vector`, `Isaac.*` and `Game()` is the key design
choice: the hard logic can be tested in milliseconds without launching the game.

## Frame flow

```
MC_POST_UPDATE (30/s)                     MC_INPUT_ACTION (per input query)
  collectHazards(room)                      if players[hash].dir:
  for each player:                            return dodge value for LEFT/RIGHT/UP/DOWN
    world = {player, threats, segments,     else:
             forbidden, blocked, intent}      return nil (game uses real input)
    plan  = Planner.plan(world)
    dir   = Planner.decide(plan, state)   MC_POST_RENDER (60/s)
    players[hash] = {plan, dir, ...}        X / V toggles, HUD text, debug overlay
```

## Perception (`main.lua`)

`collectHazards` turns `Isaac.GetRoomEntities()` and the room grid into four lists:

| List | Source | Shape |
|------|--------|-------|
| `threats` | Enemy projectiles, active enemies, jump/stomp landing spots, `HAZARD_EFFECTS` | `{x, y, vx, vy, r}` (static zones use `vx = vy = 0`) |
| `segments` | Enemy lasers (`GetEndPoint`), except `LIGHT_RING` | `{ax, ay, bx, by, r}` |
| `forbidden` | Doors, trapdoors/crawlspaces, `FORBIDDEN_EFFECTS` (beam of light), collectible pedestals, shop items | `{x, y, r}` |
| `blocked(x, y)` | `room:IsPositionInRoom` + `room:GetGridCollisionAtPos` | function |

Filters:
- Anything spawned by the player or a familiar, or flagged `FLAG_FRIENDLY`, is ignored.
- Enemies with `ENTCOLL_NONE` (burrowed, invisible) are ignored.
- Enemies in `STATE_JUMP` / `STATE_STOMP` become a static zone of at least `SLAM_RADIUS`.
- Flying players are only blocked by walls; walking players are blocked by rocks, pits and walls.

`readIntent` reads the player's real movement input through `Input.GetActionValue`
with `bypassInput = true`, so the mod's own override doesn't feed back into it.

## Planning (`planner.lua`)

### Candidates
`Planner.plan` evaluates:
- the player's intent direction (or "stand still" when there's no input),
- "stand still",
- `directions` evenly spaced headings (default 16).

### Simulation
`Planner.evaluate` moves the player `speed * stepFrames` pixels per sample for
`steps` samples (default 5 × 3 = 15 frames). At each sample:

1. **Terrain** — probes the leading edge of the hitbox. On collision the player
   stops there and `block = remaining samples / steps` (earlier hit = higher cost).
2. **Danger** — each threat is moved along its velocity to the same time `t`;
   `hazardScore` gives 0 outside `r + playerRadius + clearance`, ramps up to 1 at
   the hitbox edge, and adds +1 on real overlap. Later samples weigh less
   (`timeDecay`).
3. **Forbidden zones** — `forbiddenCost` if the sample is inside a zone *and*
   closer to it than the start position. Skipped when the candidate is aligned
   with the player's intent (`intentAlign`), so the player can still enter doors.

After the loop, a **tail check** assumes the player stops at the final position
and checks each threat's closest approach over the next `tailFrames`. This stops
"run ahead of the bullet along its own line" from looking safe just because the
hit happens after the horizon.

### Cost

```
cost = danger
     + block * blockWeight
     + forbidden
     + intent term:  (1 - dot(dir, intent)) / 2 * intentWeight   (with input)
                     idleMoveCost if moving                        (without input)
```

The cheapest candidate is `plan.best`.

### Decision
`Planner.decide(plan, state)` overrides input only when the player's own path
(`plan.intent.danger`) is dangerous:

- engages above `engageDanger`, releases below `releaseDanger` (hysteresis);
- once engaged, holds for at least `holdFrames` frames;
- returns `{x, y}` of `plan.best`, or `nil` to leave the player in control.

## Input override

`MC_INPUT_ACTION` answers `GET_ACTION_VALUE` and `IS_ACTION_PRESSED` for the four
movement actions of any player with an active `dir`. Shooting and every other
action are untouched.

## Debug overlay (`V`)

- Number around the player: total cost of each candidate, colored green (safe) to red (dangerous).
- `*`: the chosen candidate.
- Text below the player: `DODGE`/`idle`, danger of the player's own path, `vel measured/predicted`.
- Red `x`: where each threat is predicted to be at the end of the horizon.

## Self-test (`selftest.lua`)

Loaded only when `AUTOTEST = true`. `main.lua` passes it a small table of functions
(`collect`, `setEnabled`, `tune`, `setGuard`, `getDir`) and calls back into it:

- `update()` runs before planning on every update: it sets up the scenario, fires the
  test's own bullets and measures the result.
- `intent` replaces the player's input, so scripted walking goes through the same planner.
- `hits` is incremented by the damage callback.
- `render()` draws the caption in `demo` mode.

`MODE` selects the scenario list; see [TESTING.md](TESTING.md). In `impossible` and `demo`
the bullets come from a seeded generator, so on and off draw from the same random
sequence. Aimed shots still follow the player, so the bullets are not identical.

## Configuration reference

### `Planner.config`

| Key | Default | Meaning |
|-----|---------|---------|
| `directions` | 16 | Candidate headings |
| `steps` | 5 | Samples per candidate |
| `stepFrames` | 3 | Frames between samples |
| `tailFrames` | 15 | Post-horizon check for a stopped player |
| `clearance` | 20 | Extra px gap before something counts as danger |
| `timeDecay` | 0.5 | Weight of the last sample is `1 - timeDecay` |
| `blockWeight` | 1.5 | Cost of hitting terrain at the first sample |
| `forbiddenCost` | 100 | Cost of walking into a door/item zone by accident |
| `intentWeight` | 0.6 | Preference for the player's input direction |
| `idleMoveCost` | 0.1 | Bias toward standing still when there's no input |
| `switchWeight` | 0.3 | Cost of reversing a dodge in progress (anti-jitter) |
| `intentAlign` | 0.9 | Dot product that counts as "heading there" |
| `engageDanger` | 0.3 | Danger that starts a dodge |
| `releaseDanger` | 0.1 | Danger that ends a dodge |
| `holdFrames` | 4 | Minimum dodge duration |

### `main.lua`

| Constant | Default | Meaning |
|----------|---------|---------|
| `SPEED_SCALE` | 4.5 | planning speed, px/update at `MoveSpeed` 1.0; below the real 8.7 on purpose (no acceleration model) |
| `LASER_HALF_WIDTH` | 18 | Beam half width |
| `SLAM_RADIUS` | 60 | Minimum landing zone of jumping enemies |
| `DOOR_RADIUS` / `TRAPDOOR_RADIUS` / `PICKUP_RADIUS` | 30 / 30 / 25 | Forbidden zone sizes |
| `HAZARD_EFFECTS` | crack the sky 40, Mom's foot 60 | Effect variant → hazard radius |
| `FORBIDDEN_EFFECTS` | beam of light 30 | Effect variant → forbidden radius |

## Known limitations

- Projectiles are predicted in straight lines; curving, sine, boomerang,
  orbiting and accelerating shots (`ProjectileFlags`) are mispredicted.
- Projectile height is ignored (arcing shots count as threats mid-air).
- Lasers are treated as static during the horizon; rotating and circular lasers aren't modeled.
- Ground hazards (spikes, fires, creep, red poop) are not hazards yet.
- Enemy velocity is extrapolated linearly; chasers and dashers change course.
- The full grid is scanned for trapdoors every update.
- Laser wind-up is only recognised for Vis, Double Vis, Scarred Double Vis and
  Brimstone Head; other beams are seen once they exist, which is usually too late.
- Beams are modelled as straight lines; Vis Versa still hits from off the line.
