# Auto Dodge — The Binding of Isaac: Repentance mod

A Lua mod that steers the player away from projectiles, lasers, enemies and
attack telegraphs, while leaving the player in control whenever their own
movement is already safe.

## Controls

| Key | Action |
|-----|--------|
| `X` | Toggle auto-dodge on/off |
| `V` | Toggle debug overlay (while enabled) |

## How it works

Every update (30/s) the mod runs a small **sampling-based motion planner**:

1. **Perceive** (`main.lua`) — the room is read into plain tables:
   - moving circles: enemy projectiles and enemies (position, velocity, hitbox size);
   - static zones: jump/stomp landing spots and telegraph effects;
   - segments: laser beams;
   - forbidden zones: doors, trapdoors, beams of light, item pedestals and shop items;
   - a terrain probe: walls, rocks and pits (pits and rocks are ignored for flying players).
2. **Plan** (`planner.lua`) — 16 headings plus "stand still" plus "what the
   player is pressing" are simulated for 15 frames. Each candidate is scored:
   - **danger**: overlap with predicted hazard positions, earlier frames weigh more,
     plus a tail check that the player isn't hit right after stopping;
   - **terrain**: paths that hit a wall early cost more;
   - **forbidden**: walking deeper into a door/item zone is effectively banned,
     unless the player is heading there on purpose;
   - **intent**: deviation from the player's own input.
3. **Decide** — if the player's own path is safe, nothing is overridden. Otherwise
   the cheapest candidate replaces movement input (`MC_INPUT_ACTION`), with
   hysteresis and a minimum hold time to avoid jitter.

Why a planner instead of summing repulsion vectors (the first version): summed
vectors cancel out when threats come from opposite sides, push the player into
walls, and can't tell whether the destination is safe.

## Project layout

```
main.lua               Isaac API glue: perception, input override, overlay
planner.lua            Pure planning core, no game API, unit-testable
tests/planner_test.lua Plain-Lua tests for the planner
selftest.lua           In-game self-test, off unless AUTOTEST = true in main.lua
metadata.xml           Mod metadata
docs/ARCHITECTURE.md   Design, cost function, config reference, known limitations
docs/TESTING.md        In-game test checklist (PT-BR)
docs/DEVLOG.md         Development log and handoff notes (PT-BR)
TODO.md                Next steps (PT-BR)
```

## Install

Copy (or symlink) this folder into
`<Steam>/steamapps/common/The Binding of Isaac Rebirth/mods/autododge`
and enable it in the Mods menu. Requires Repentance.

## Tests

The planner has no game dependency, so it runs on any Lua 5.1+ interpreter:

```
lua tests/planner_test.lua
```

## Tuning

Knobs live in `Planner.config` (planner) and at the top of `main.lua`.
`SPEED_SCALE` is the planning speed in pixels per update. It is deliberately lower
than the real top speed (8.7), which performed worse in `selftest.lua`; compare
settings there (`MODE = "tune"`) before changing it.

## Roadmap

- Projectile trajectories beyond straight lines (`ProjectileFlags`: curving,
  sine, boomerang, orbiting, accelerating) and arc height for falling shots
- Rotating and circular lasers, charge-up telegraphs beyond the plain Vis
- Ground hazards: spikes, fires, creep, red poop
- Player i-frames and special characters (The Forgotten, Tainted Lazarus)
- Per-room caching of grid scans
