# NecroMCP

A local single-player stdio MCP bridge for Crypt of the NecroDancer / Synchrony.

[中文说明](README.zh-CN.md) · [Agent playbook](docs/agent-playbook.md) · [Mailbox protocol](docs/mailbox-protocol.md)

NecroMCP is an experimental in-game mod plus a local MCP server. Through the ordinary player input pipeline it lets an AI read a visibility-limited view of a local single-player run, pause or resume, take steps, plan a short path and move to it, inspect inventory, and use the one named Bomb action. Four read-only settings and three writable settings are exposed.

Tested on Windows with game v4.2.1-b5713 and Synchrony 4.2.1. Local single-player only. It is not a general modding API and makes no multiplayer or replay-safety claim.

## Requirements

- Windows; verified with Crypt of the NecroDancer v4.2.1-b5713 and Synchrony 4.2.1.
- Python 3.11+ and [uv](https://docs.astral.sh/uv/) (the server uses only the standard library).
- The NecroMCP mod installed and enabled.
- The user must explicitly allow `system.file.Storage` in the game's mod script whitelist (see below).

## Quick start

### 1. Install and enable the mod

Copy the `deliverable/NecroMCP` folder to `%LOCALAPPDATA%\NecroDancer\mods\NecroMCP`. Start the game and enable NecroMCP from the in-game Mods screen (Customize → Mods). If an old NecroStorageProbe is enabled, disable it first: it writes its own probe file whenever it loads.

### 2. Allow system.file.Storage

The bridge requires the game's internal storage module. In the `Necrodancer64/config.json` next to the game executable, set `wos.game.mods.scriptWhitelist` to include `system.file.Storage` and do not list it in `scriptBlacklist`. Prefer the exact module name over `"*"`. A default install does not necessarily allow it. This repository does not edit your game's config.

### 3. Run the MCP server over stdio

Using uv, without a persistent install:

```sh
uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0 necrodancer-mcp
```

Or install it:

```sh
pip install git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0
necrodancer-mcp
```

The server speaks newline-delimited JSON-RPC on stdin/stdout; diagnostics go to stderr. Use one server per machine mailbox; do not start a second server while a request is pending. See docs/agent-playbook.md for the short operating checklist and docs/mailbox-protocol.md for the protocol.

### 4. Start a local run (manual) and pause it

From the single-player lobby floor, the default spawn path used in testing is Down, Down, Left and wait about 1.5 s; this steps onto the All Zones stair and starts a run. Call necrodancer_get_state until in_run is true, then call necrodancer_pause. Pausing is the safe state for reading and thinking.

There is no start_run tool and no menu automation. Other characters, modes and UI languages were not certified. The recorded UI text was Chinese.

### 5. Normal loop

1. Read necrodancer_get_view: a 9×9, radius-4 grid centred on the player. +x is right, +y is down. Kinds: floor, wall_or_obstacle, hazard, item, unknown, out_of_bounds. unknown is not revealed map.
2. Choose a visible floor tile (not the player tile) and call necrodancer_plan_path. It is a deterministic four-neighbour, floor-only BFS.
3. necrodancer_move_to replans from a fresh view, refuses paths longer than 8 steps, sends the plan once through run_steps and reports reached:true only from the actual final position. It never replans automatically.
4. Lower level: necrodancer_step or necrodancer_run_steps (1–16 tokens, up/down/left/right/wait). Each accepted step unpauses, waits for a valid beat window, sends exactly one normal input, observes the turn and pauses again.
5. Optional: necrodancer_get_inventory, necrodancer_get_known_map (non-authoritative in-memory merge of get_view only), necrodancer_use_bomb.
6. Settings: necrodancer_get_settings; necrodancer_set_setting accepts music_volume/sound_volume finite [0,1] on the 0.05 grid, or vsync boolean. Read back and restore values you change.

After a timeout, re-read state; do not auto-resend. accepted:true or paused:true means only that input was accepted — re-read state to see the result.

## Tools (14)

| Tool | Kind | Purpose |
|---|---|---|
| necrodancer_get_state | read | Snapshot: in_run and the run fields (player/entity ids, Cadence name, hp/max_hp, x/y, level_number/floor/zone, current_turn_id); exactly {"in_run":false} outside a run. |
| necrodancer_act | input | Legacy four-direction input via normal Input.add (up/down/left/right only; not pause-safe). Prefer the pause-safe step path. |
| necrodancer_pause | control | Pause a loaded local single-player run; idempotent. |
| necrodancer_resume | control | Unpause with stateControl.unpause(0). Usually pause/step/move_to is all that is needed. |
| necrodancer_step | input | One pause-safe step token: up/down/left/right/wait. Unpause → beat window → one Input.add → observe → repause. |
| necrodancer_get_view | read | State plus a radius-4 9×9 classified grid, nearby visible entities and resource/truncation flags. |
| necrodancer_run_steps | input | 1–16 step tokens sequentially via the pause-safe cycle; per-step results, stopped_at on first rejection, no retry. |
| necrodancer_get_settings | read | Allowlisted settings and the writable names; works in the lobby. |
| necrodancer_set_setting | config | One of three allowlisted settings through settingsStorage, with validation, readback, save and restore-on-error. |
| necrodancer_plan_path | read/local | Fresh view → deterministic shortest floor-only four-neighbour BFS to integer x,y; returns reachable/start/target/path/directions/steps; no game input. |
| necrodancer_move_to | input/local | Fresh view → plan → cap 8 → submit the plan once via run_steps; reaches only from actual final x/y; no auto-replan. |
| necrodancer_get_inventory | read | Bounded observed inventory/equipment records, slot contents/counts/totals, optional gold/diamonds, truncation flags. |
| necrodancer_use_bomb | input | The only named special action: normal Action.Special.BOMB through the pause-safe path; no action-id integer. |
| necrodancer_get_known_map | read/local | Non-authoritative bounded in-memory ledger fed only by validated get_view responses; resets outside a run or on identity/turn rewind. |

## Known limits and non-claims

- **Local single-player only.** No multiplayer or replay-safety claim; no direct assignment of live position, HP, enemies, world or turn state. Changes are normal player inputs or explicit user settings.
- **Manual start only.** There is no start_run tool; the supported path is the lobby All Zones stair. Only game v4.2.1-b5713 / Synchrony 4.2.1 on Windows was tested.
- **Storage is an internal, whitelist-gated API.** It works only when the whitelist allows it. Other installs need an explicit user change; re-test after game updates.
- **A plan is not a safety guarantee.** get_view shows only revealed cells. Floor-only BFS does not account for entity occupancy, hidden map or future changes. move_to's reached:false keeps evidence and never replans. No combat-safety claim.
- **Timeouts are ambiguous.** An act/use_bomb/move_to may already have been queued. Re-read state; never auto-resend. current_turn_id is a high-rate global snapshot counter, not an action count.
- **Not live-tested branches:** an out_of_bounds tile, a stopped:true run_steps rejection envelope, and a move_to refusal for a path over 8 steps are covered by source/unit tests only. Truncation uses bounded/returned flags.
- Do not run two servers against the same mailbox.

## Development

- Unit tests (standard library): `python -m unittest discover -s tests -v` — 68 tests.
- `scripts/smoke_client.py` is an independent stdio smoke client.
- The source of truth for the bridge is `necrodancer_mcp/` and the mod files are under `deliverable/NecroMCP/`. The Steam user-data mailbox is `%LOCALAPPDATA%\NecroDancer\NecroMCP` through `Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false)`.
- Detailed design: [mailbox-protocol.md](docs/mailbox-protocol.md); concise agent checklist: [agent-playbook.md](docs/agent-playbook.md).
- Companion skill and source-grounded modding references: https://github.com/JagYayu/necrodancer-modding-skill

## License

WTFPL v2 — see [LICENSE](LICENSE).
