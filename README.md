# [L4D2] AutoStrafer

A standalone SourceMod air-strafing plugin for **Left 4 Dead 2**, porting the AutoStrafer module from [shavit's Timer (`shavit-tas`)](https://github.com/shavitush/bhoptimer). All shavit and Counter-Strike dependencies are stripped out, with the original math from `tas-xutax.inc` and `tas-oblivious.inc` inlined into a single `.sp` file.

> **Disclaimer:** This plugin is a movement-assist / TAS tool intended for private servers, testing, practice, or fun servers.

## Features

- **4 strafe modes:** 1-Tick (Optimal), Autogain, Autogain (No Speed Loss), and Basic.
- **No external dependencies or gamedata:** Requires only stock SourceMod includes (`sourcemod`, `sdktools`, `clientprefs`). Probes `m_surfaceFriction` dynamically via `FindDataMapInfo` and safely falls back to `1.0` if absent.
- **L4D2-aware guards:**
  - Runs only while airborne (`MOVETYPE_WALK`, `m_nWaterLevel <= 1`).
  - Blocks Survivors when incapacitated, hanging from a ledge, or pinned by any Special Infected (Hunter, Smoker, Jockey, Charger pummel/carry).
  - When Special Infected are allowed (`sm_autostrafer_survivors_only 0`), blocks ghosts, Infected currently pinning a Survivor, and active Charger charges.
- **In-game menu & hold binds:** Single-page settings menu (`!tasm` / `!strafemenu`) plus `+autostrafe` / `-autostrafe` hold-to-strafe console binds.
- **Persistent preferences:** Saves each player's toggle, mode, key override, `autogainbss`, and power via `clientprefs` cookies across map changes and reconnects.
- **Stable input handling:** Tracks `m_flMaxspeed` dynamically (falling back to `220.0` if `0.0`), scales 1-Tick speed for ducking (`0.34`), caches tick interval, resets yaw delta tracking after disabled/blocked states to prevent snap strafes, and guards math/velocity writes against `NaN`.

*Not ported from `shavit-tas`: ground autoprestrafe, edge jump, auto-jump on start, timescale, zones/checkpoints, and replay recorder hooks.*

## Installation

1. Download `autostrafer.smx` from the **Releases** page, or compile `autostrafer.sp` yourself with SourceMod's `spcomp`:
   ```bash
   spcomp autostrafer.sp
   ```
2. Place `autostrafer.smx` into `left4dead2/addons/sourcemod/plugins/`.
3. Restart the server or run `sm plugins load autostrafer` in console.
4. Edit the auto-generated config at `left4dead2/cfg/sourcemod/autostrafer.cfg` as needed.

## Strafe Modes

| ID | Mode | How It Works | Alters Velocity Directly? |
| :--- | :--- | :--- | :--- |
| `1` | **1-Tick (Optimal)** | Ported from `tas-xutax.inc`. Solves the exact 2D `(forwardmove, sidemove)` vector for maximum air acceleration each tick, falling back to pure `±450` sidemove when turning faster than `maxDelta * power`. | No (input-only; engine computes physics) |
| `2` | **Autogain** | Ported from `tas-oblivious.inc`. Compares actual vs. optimal `addspeed` and writes the boosted velocity (rotated onto the current heading) directly to `m_vecVelocity` / `m_vecAbsVelocity`. Ignores `!strafeoverride`. | **Yes** (synthetic) |
| `3` | **Autogain NSL** | "No Speed Loss" Autogain variant. Uses `\|addspeed - _addspeed\|` without the `30` clamp on `addspeed` and scales ducking input by `0.34`. | **Yes** (synthetic) |
| `4` | **Basic** | Sets sidemove to `±450` based on mouse yaw turn direction since the previous tick. | No (input-only) |

## Chat Commands & Binds

You can use `!` (public) or `/` (silent) in chat, or the `sm_` prefix in console.

| Command | Arguments | Description |
| :--- | :--- | :--- |
| `!autostrafe` / `!autostrafer` | `[0\|1]` | Toggles AutoStrafer on/off, or sets it explicitly. |
| `!strafetype` | `[0\|1\|2\|3\|4]` | Sets mode (`0` = Off, `1` = 1-Tick, `2` = Autogain, `3` = Autogain NSL, `4` = Basic). Values `1–4` also enable the plugin. No argument cycles `1 → 2 → 3 → 4 → 1`. |
| `!strafeoverride` | `[0\|1\|2]` | Key-override mode for **1-Tick** and **Basic** only: `0` = Normal (pauses on `W`/`S`, overrides `A`/`D`), `1` = W Okay (pauses on `S` only), `2` = All (pauses on any `WASD` key). No argument cycles. |
| `!autogainbss` | `[0\|1]` | Toggles/sets the Basic Strafer assist inside **Autogain** and **Autogain NSL** for mouse-based steering. |
| `!strafepower` | `<0.0 - max>` | Sets the **1-Tick** power multiplier (default `1.0`, clamped to `0.0`–`sm_autostrafer_max_power`, rounded to 2 decimal places). No argument prints the current value. |
| `!strafemenu` / `!tasm` | *(none)* | Opens the single-page settings menu (includes **Reset to Defaults**). |

**Console hold binds** *(do not overwrite saved cookie preferences)*:
```cfg
bind mouse5 +autostrafe
// Aliases: +autostrafe / -autostrafe, +autostrafer / -autostrafer
```

## Server ConVars

Auto-generated in `cfg/sourcemod/autostrafer.cfg`:

| ConVar | Default | Range | Description |
| :--- | :--- | :--- | :--- |
| `sm_autostrafer_default_enabled` | `0` | `0–1` | Starting enabled state for players without saved cookies. |
| `sm_autostrafer_default_mode` | `1` | `1–4` | Starting mode (`1`=1-Tick, `2`=Autogain, `3`=Autogain NSL, `4`=Basic). |
| `sm_autostrafer_max_power` | `2.0` | `0.1–10.0` | Maximum allowed value for `!strafepower`. |
| `sm_autostrafer_survivors_only` | `1` | `0–1` | Restricts usage to Survivors (Team 2). |
| `sm_autostrafer_admin_flag` | `""` | flags | Required admin flag(s) (e.g., `"b"`, `"z"`). Empty allows everyone. |
| `sm_autostrafer_grace_tick` | `0` | `0–1` | Allows strafing on the first tick touching the ground (for auto-bhop servers). |

## Notes for L4D2

- Default L4D2 settings use **`sv_airaccelerate 10`** and **30 tick**. At 30 tick, `1-Tick` and `Basic` stay strictly inside the engine's normal air-physics ceiling; raising `sv_airaccelerate` or tickrate produces much faster speed gains.
- The air wishspeed cap is set to `30.0` (`AIR_SPEED_CAP`) and max input move is `450.0` (`MAX_MOVE`).

## Credits

- **[shavit's Timer (`shavit-tas.sp`)](https://github.com/shavitush/bhoptimer)** — xutaxkamay, oblivious, KiD Fearless, rtldg
- **[KiD-TAS (`tas-xutax.inc`)](https://github.com/kidfearless/KiD-TAS)** — xutaxkamay, KiD Fearless
- **[autogain (`tas-oblivious.inc`)](https://github.com/defiy/autogain)** *(mirror: [PMArkive/autogain](https://github.com/PMArkive/autogain))* — oblivious

## License

Licensed under the **GNU General Public License v3.0 (GPL-3.0)**, matching the upstream `shavit-tas`, `tas-oblivious`, and `tas-xutax` sources.
