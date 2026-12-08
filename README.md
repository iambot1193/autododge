# Auto Dodge — The Binding of Isaac: Repentance mod

A Lua mod that steers the player away from projectiles, lasers, enemies and
attack telegraphs, while leaving the player in control whenever their own
movement is already safe.

![The same bullet storm side by side: mod off on the left, mod on on the right](docs/media/demo.gif)

*Up to 60 bullets per second, same random sequence. Left: mod off, standing still. Right: mod on.*

[Watch the full demo in the browser](https://iambot1193.github.io/autododge/): four scenarios, each with the mod off, then on.

## Results

Measured in the game (Repentance+ v1.9.7.20) by the mod's own self-test. Hits taken in
15 seconds, three random sequences per scenario. "Off" is a player standing still, not a
human playing. In this table every hit counts: the invincibility after a hit is cancelled.

| Scenario | Mod on | Mod off |
|----------|--------|---------|
| `walls`: full-width bullet rows with one 90 px gap, about one per second | 0, 0, 0 | 8, 14, 13 |
| `reflex`: 5 aimed shots per second, about 0.3 s from spawn to impact | 0, 1, 0 | 53, 60, 51 |
| `storm-15`: up to 15 bullets per second from the room edges | 1, 0, 0 | 8, 5, 6 |
| `rings`: 20-bullet ring every 0.5 s plus 3 aimed shots per second | 0, 4, 12 | 49, 47, 50 |
| `storm-30` | 1, 1, 6 | 16, 15, 26 |
| `hell`: `reflex` + `storm-15` + Monstro, two Pooters and a Double Vis | 11, 19, 13 | 102, 78, 81 |
| `storm-60` | 5, 7, 23 | 35, 31, 48 |

Surrounded by 4 to 32 enemies, with normal invincibility, the mod stayed under 6 hits
(three full hearts at half a heart per hit) in 34 of 36 runs of 15 seconds. Standing
still reached 6 hits in all 12 runs, after 7 to 9 seconds.

The video is a separate run of 10 seconds per part, using the first random sequence, which
was the mod's best one for `rings`, `storm-60` and `hell` in the table. Hits in the video,
on / off: `reflex` 0 / 35, `rings` 3 / 34, `storm-60` 6 / 45, `hell` 12 / 48.

Known weak spots: creep on the floor, some boss attacks (Bloat,
Monstro II) and Vis Versa beams. All results: [docs/DEVLOG.md](docs/DEVLOG.md) (PT-BR).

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
docs/index.html        Page that plays the demo video (GitHub Pages)
docs/media/            Demo video and GIF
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

`selftest.lua` plays scenarios inside the game and writes the results to `log.txt`. Set
`AUTOTEST = true` in `main.lua`, pick a `MODE` in `selftest.lua` and start a run. It takes
over the player, so use a run you don't mind losing.

## Tuning

Knobs live in `Planner.config` (planner) and at the top of `main.lua`.
`SPEED_SCALE` is the planning speed in pixels per update. It is deliberately lower
than the real top speed (8.7), which performed worse in `selftest.lua`; compare
settings there (`MODE = "tune"`) before changing it.

## Roadmap

- Projectile trajectories beyond straight lines (`ProjectileFlags`: curving,
  sine, boomerang, orbiting, accelerating) and arc height for falling shots
- Rotating and circular lasers, Vis Versa beams, boss laser telegraphs
- Ground hazards: spikes, fires, creep, red poop
- Player i-frames and special characters (The Forgotten, Tainted Lazarus)
- Per-room caching of grid scans

## License

[MIT](LICENSE). Unofficial fan project, not affiliated with the creators of the game.
