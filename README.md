<div align="center">

<img src="docs/assets/necromcp-banner.svg" alt="NecroMCP — a local single-player bridge for Crypt of the NecroDancer" width="100%" />

[![Game snapshot](https://img.shields.io/badge/game-v4.2.1--b5713-8b5cf6.svg)](#compatibility-and-validation)
[![Transport](https://img.shields.io/badge/MCP-stdio-2d79c7.svg)](#how-it-works)
[![Tests](https://img.shields.io/badge/tests-91%20passing-22c55e.svg)](#development)
[![Scope](https://img.shields.io/badge/scope-local%20single--player%20only-d97706.svg)](#safety-model)
[![License](https://img.shields.io/badge/license-WTFPL-16a34a.svg)](LICENSE)

**English** · [简体中文](README.zh-CN.md) · [Agent playbook](docs/agent-playbook.md) · [Mailbox protocol](docs/mailbox-protocol.md) · [Docs index](docs/README.md)

</div>

---

NecroMCP is a small in-game mod plus a local stdio [Model Context Protocol](https://modelcontextprotocol.io/) server for **Crypt of the NecroDancer + Synchrony**. It lets an AI read a visibility-limited view of a local single-player run, pause, inspect inventory, plan a short route, send ordinary player inputs through the game's own input pipeline, and inspect a growing set of diagnostics without taking screenshots. The server exposes **51 nd_* tools**: 13 core run-control tools, 27 API-family tools (25 read-only, two guarded controls), nine read-only diagnostics, and two gated DebugCommand tools. Version history lives only in [CHANGELOGS.md](CHANGELOGS.md).

> **Scope.** Local single-player only. Tested on Windows with game **v4.2.1-b5713** and **Synchrony 4.2.1**. It is not a general modding API and makes no multiplayer or replay-safety claim.

## Why NecroMCP

| What it offers | What it deliberately does not do |
|---|---|
| A visibility-limited view classified as `floor`, `wall_or_obstacle`, `hazard`, `item`, `unknown` or `out_of_bounds`; default radius 4 (9×9), optional `radius` 1–8 and `include` = `tiles` / `entities` / `resources` | Read hidden map memory or reveal unrevealed map |
| `get_state`, `get_inventory`, `get_settings` and a bounded in-memory `get_known_map` | Assign live position, HP, enemies, world or turn fields |
| Pause-safe `step` / `run_steps` input, plus `plan_path` → `move_to` for routes of at most 8 visible floor steps | Start a run for you, automate menus, or promise combat safety |
| Four allowlisted settings: three validated writable ones — `music_volume`, `sound_volume`, `vsync` — plus read-only `framerate_limit` | Accept arbitrary setting keys, arbitrary action ids or arbitrary Lua |
| `nd_act` accepts 11 named normal action tokens — directions and `wait`/`bomb`/`item_1`/`item_2`/`spell_1`/`spell_2`/`throw` — through the normal `gameInput.add` path | Expose an arbitrary action-id integer; send a key or click without a validated action token |
| Gated DebugCommand registry access: `nd_list_debug_commands` and `nd_run_debug_command` (same gate as the in-game console) | Run debug commands while the console is disabled, or execute arbitrary Lua strings |
| Read-mostly family data: music/beat/time scale, session/players, chat history, languages/menus, stats/replays/dungeons, mods/DLC/levels and run summaries | Send chat, add blocklist entries, submit leaderboard data, load replay payloads, change language, open menus, or load/unload mods |

**The core idea:** observation is read-only; every change to the run goes through ordinary player inputs or an explicit, allowlisted user setting. A returned `accepted`/`paused` flag only says that the input was accepted — read state again to see what actually happened.

## How it works

```mermaid
flowchart LR
    A["MCP host / AI"] -->|"stdio · JSON-RPC"| B["necrodancer-mcp<br/>Python server"]
    B -->|"atomic request.json"| C[("File mailbox<br/>%LOCALAPPDATA%/NecroDancer/NecroMCP")]
    C -->|"response.json"| B
    C --> D["NecroMCP Lua mod<br/>polls on event.tick"]
    D -->|"ordinary game inputs"| E["Single-player run"]
    E -->|"visible game state"| D
```

1. **Python MCP server** — `necrodancer_mcp/server.py` exposes 51 `nd_*` tools (13 core control/read tools, 27 API-family tools in `v03_tools.py`, nine read-only diagnostics in `v04_tools.py` and two DebugCommand tools in `v05_tools.py`) over newline-delimited JSON-RPC on stdio. It validates arguments and performs the local-only deterministic BFS (`planning.py`). It is a synchronous, single-request server: no pipelining and no second server for the same mailbox.
2. **File mailbox** — `%LOCALAPPDATA%\NecroDancer\NecroMCP` via `Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false)`. The client writes `request.json.tmp` then atomically renames to `request.json`; the bridge publishes `response.json` the same way. It is a protocol channel, not the game log.
3. **In-game Lua mod** — `deliverable/NecroMCP/scripts/main.lua` is a 42-line boot glue. The implementation is split into inert factory modules under `deliverable/NecroMCP/scripts/necromcp/` (protocol, context, readers, settings, actions, control, requests, mailbox, `v03_readers`, `v04_readers` and `v05_debug`). Only the boot file registers the single `event.tick` mailbox poll. The pause-safe operations wait for a controllable state and a valid beat window, send ordinary input through `Input.add`, observe the turn, and pause again. The full v1 wire contract is in [docs/mailbox-protocol.md](docs/mailbox-protocol.md).

Only Python's standard library is needed at runtime. The package installs the `necrodancer-mcp` console entry point.

## Quick start

### Requirements

- **Windows** with Crypt of the NecroDancer **v4.2.1-b5713** and Synchrony **4.2.1** (the tested snapshot).
- **Python 3.11+** and [uv](https://docs.astral.sh/uv/) — or `pip` if you prefer a persistent install.
- The **NecroMCP mod** installed and enabled in the game.
- You must explicitly allow `system.file.Storage` in the game's mod script whitelist.

### 1 · Install and enable the mod

Copy the [`deliverable/NecroMCP`](deliverable/NecroMCP) folder into:

```text
%LOCALAPPDATA%\NecroDancer\mods\NecroMCP
```

Start the game and enable **NecroMCP** from the in-game Mods screen (**Customize → Mods**). If an older `NecroStorageProbe` is enabled, disable it first — it writes its own probe file whenever it loads.

### 2 · Allow `system.file.Storage`

The bridge needs the game's internal storage module. In `Necrodancer64/config.json` next to the game executable, add `system.file.Storage` to `wos.game.mods.scriptWhitelist` and do not list it in `scriptBlacklist`. Prefer this exact module name over `"*"`. A default install does not necessarily allow it. This repository does not edit your game config.

### 3 · Run the server over stdio

Run without a persistent install:

```sh
uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git necrodancer-mcp
```

Or install it:

```sh
pip install git+https://github.com/JagYayu/necrodancer-mcp.git
necrodancer-mcp
```

Configure your MCP host to launch that command over stdio. For a generic client that uses the `mcpServers` spelling:

```json
{
  "mcpServers": {
    "necrodancer-mcp": {
      "command": "uvx",
      "args": ["--from", "git+https://github.com/JagYayu/necrodancer-mcp.git", "necrodancer-mcp"]
    }
  }
}
```

Diagnostics go to stderr. Keep **one** server per machine mailbox and never start another while a request is pending.

### 4 · Start a local run manually, then pause

From the single-player lobby floor, the default-spawn path used in testing was **Down, Down, Left**, then wait about **1.5 s** to step onto the All Zones stair. Call `nd_get_state` until `in_run` is true, then call `nd_pause`. Pausing is the safe state for reading and thinking.

There is **no start-run tool and no menu automation**. Other characters, modes and UI languages were not certified. The recorded UI text was Chinese.

### 5 · Follow the safe loop

1. **Read** `nd_get_view`: a 9×9, radius-4 grid centred on the player. +x is right, +y is down. `unknown` is not revealed map.
2. **Plan** a visible floor tile (not the player tile) with `nd_plan_path`: a deterministic four-neighbour, floor-only BFS; no game input.
3. **Move** with `nd_move_to`: it replans from a fresh view, refuses paths longer than 8 steps, sends the plan once via `run_steps`, and reports `reached:true` only from the actual final position. It never replans automatically.
4. **Or step directly** with `nd_step` / `nd_run_steps` (1–16 tokens: `up`, `down`, `left`, `right`, `wait`). Each accepted step unpauses, waits for a valid beat window, sends exactly one normal input, observes the turn and pauses again.
5. **Inspect** with `nd_get_inventory`; `nd_get_known_map` is a non-authoritative in-memory merge of `get_view` only. **Act** with `nd_act` using one of the 11 named action tokens; the four directions remain accepted through the legacy `direction` alias. `nd_act` is not pause-safe — prefer `nd_step` / `nd_run_steps` for movement.
6. **Settings:** `nd_get_settings`; `nd_set_setting` accepts `music_volume` / `sound_volume` (finite, [0,1], 0.05 grid) and `vsync` (JSON boolean). Read back and restore every value you change.
7. **Debug without screenshots:** `nd_get_debug_state` reports the debug-console gates. If the console is enabled, `nd_list_debug_commands` lists registered commands and `nd_run_debug_command` runs one by name with an array of arguments (for example `spawn` with `["Slime",1,0]`). This mirrors the in-game console and sets its session-level leaderboard disqualification. Read state afterwards.

After a **timeout**, re-read state — do not auto-resend. `accepted:true` or `paused:true` says only that input was accepted; re-read state to see the result. The complete operating checklist and recovery table are in the [agent playbook](docs/agent-playbook.md).

## Tools (51)

### Core run-control tools (13)

### Observe

| Tool | What it returns |
|---|---|
| `nd_get_state` | Snapshot of `in_run` and run fields: player/entity ids, Cadence name, hp/max_hp, x/y, level_number/floor/zone, current_turn_id. Outside a run: exactly `{"in_run":false}`. |
| `nd_get_view` | State plus a classified grid (default radius 4 → 9×9), nearby visible entities, resources and truncation flags. Optional `radius` (1–8) and `include` (subset of `tiles`, `entities`, `resources`) reduce large payloads; `get_view` still feeds the full snapshot to the ledger. |
| `nd_get_inventory` | Bounded observed inventory/equipment records, slot contents/counts/totals, optional gold/diamonds, truncation flags. |
| `nd_get_known_map` | Non-authoritative, bounded in-memory ledger fed only by validated `get_view` responses; resets outside a run or on identity/turn rewind. |
| `nd_get_settings` | Allowlisted settings and writable names; works in the lobby. |

### Move and act

| Tool | What it does |
|---|---|
| `nd_plan_path` | Fresh view → deterministic, shortest, floor-only four-neighbour BFS to integer x,y. Returns start, target, path, directions and steps; **no game input**. |
| `nd_move_to` | Fresh view → plan → cap 8 → submit the plan once through `run_steps`; success only from actual final x/y; no auto-replan. |
| `nd_step` | One pause-safe token: `up` / `down` / `left` / `right` / `wait`. Unpause → beat window → one `Input.add` → observe → repause. |
| `nd_run_steps` | 1–16 step tokens sequentially via the pause-safe cycle; per-step results; `stopped_at` on the first rejection; no retry. |
| `nd_act` | Submit one named normal action via `gameInput.add`: `up`, `down`, `left`, `right`, `wait`, `bomb`, `item_1`, `item_2`, `spell_1`, `spell_2`, `throw`. The legacy `direction` field accepts the four directions only. Not pause-safe; no arbitrary action-id integer. |

### Run control and configuration

| Tool | What it does |
|---|---|
| `nd_pause` | Pause a loaded local single-player run; idempotent. |
| `nd_resume` | Unpause with `stateControl.unpause(0)`. Usually pause / step / move_to is all that is needed. |
| `nd_set_setting` | Set one of the three writable allowlisted settings through `settingsStorage`, with validation, readback, save and restore-on-error. `framerate_limit` is read-only. |

### API-family tools (27)

These tools add read-mostly inspection across music and beat timing, autosave/cutscene state, chat history and blocklist, session/player/instance information, statistics and archives, localization/menus, mods/DLC/levels and run summaries. **They are source-reviewed, unit-tested and exercised with synthetic Lua fixtures — not live-tested in the game.** Exactly two are guarded controls: `nd_skip_cutscene` and `nd_set_local_coop_count` (lobby only); the other 25 are read-only. Arguments, return fields, caps and guard errors are documented in [API-family tools](docs/v03-tool-families.md).

| Family | Tools |
|---|---|
| Music, beat and time scale (3) | `nd_get_music`, `nd_get_beat`, `nd_get_time_scale` |
| Autosave, cutscene and character select (4) | `nd_get_autosave`, `nd_get_cutscene`, `nd_skip_cutscene`, `nd_get_character_select` |
| Chat and blocklist (2) | `nd_get_chat`, `nd_get_blocklist` |
| Session, players, instance and local co-op (4) | `nd_get_session`, `nd_list_players`, `nd_get_instance`, `nd_set_local_coop_count` |
| Leaderboards, stats, replays and dungeons (5) | `nd_get_leaderboard_summary`, `nd_get_personal_stats`, `nd_list_replays`, `nd_list_dungeons`, `nd_get_win_streak` |
| Localization and menu data (3) | `nd_list_languages`, `nd_translate`, `nd_get_menu` |
| Mods, DLC and level data (5) | `nd_list_mods`, `nd_get_mod`, `nd_get_content_availability`, `nd_get_level_info`, `nd_get_level_plan` |
| Run summary (1) | `nd_get_run_summary` |

### Read-only diagnostics (9)

These nine tools only read getters. They never execute debug commands or Lua, change overlay/performance flags, start or clear the profiler, refocus the window, inject input, request rollback/resync, load replays or edit logs. Optional fields are omitted when their getter is unavailable. All nine were called live in a paused local single-player run after two live-test → fix rounds; see [read-only diagnostics](docs/v04-tool-families.md) for exact fields, limits and the fixes.

| Tool | Returns | Limit |
|---|---|---|
| `nd_get_debug_state` | `debug_console`, `overlay`, `performance`, `profiler` and `errors` gate/state flags; `error_mods` (up to 30 names) | — |
| `nd_get_performance` | framerate and tick/render/frame timings; memory_usage, system_ram, and named render_performance values | — |
| `nd_get_profiler` | active / log-limit flags, log and sample counts, `truncated`, and `recent` frame_time / sample records (`times`, `vm_preview`) | `limit` 1–20, default 5 |
| `nd_get_state_control` | start / pause / seek / restart / enter-lobby / change-level permission booleans, plus `cooldown_active` | — |
| `nd_get_window_state` | focused, minimized, maximized, fullscreen, system_ui_visible, window and view dimensions, framerate_limit | — |
| `nd_get_input_state` | held_keys, pressed_keys (sorted, at most 32 each), frame_index, any_key_pressed, on_screen_keyboard_visible | — |
| `nd_get_sync_state` | action-buffer turn/buffer ids and pending flags, participant ids, rollback turn bounds, sync/resync flags and optional desync_notification | — |
| `nd_get_replay_state` | ReplayPlayer flags, plus player_count and replay-level fields when their getters return values | — |
| `nd_read_log_tail` | line_count, returned, truncated, clipped, lines: `{number, text (≤500 chars), clipped}` | `limit` 1–100, default 20 |

### Debug-command tools (2)

These two tools expose the game's built-in DebugCommand registry without the Shift+F4 chatbox. They are **not read-only**. Both check the same `eval.isEnabled()` gate as the Lua console; with the console disabled they return `debug_console_disabled`. `nd_list_debug_commands` takes no arguments and lists registered command names and, when available, parameter names. `nd_run_debug_command` takes `name` plus an optional `args` array (at most 16 JSON values) and invokes that command through the game's DebugCommands dispatcher. It mirrors the console's session-level leaderboard disqualification (`debugConsole.used` is set) and does not execute arbitrary Lua strings. Success, unknown-command and command-error outcomes are reported distinctly. Details, examples and limits: [DebugCommand tools](docs/v05-tool-families.md).

## Safety model

- **No direct state fields.** The bridge has no endpoint that assigns position, HP, enemy, world or turn state. Observations are read-only; movement and actions use ordinary player input; configuration uses the allowlisted settings API. All nine diagnostics are getter-only read views. Two narrow controls call public game methods after explicit guards: `nd_skip_cutscene` (an active unfinished cutscene in local single-player) and `nd_set_local_coop_count` (local single-player lobby only, async request).
- **Pause before thinking.** Reading a paused view and a paused state is stable. Only the pause-safe actions unpause, and they pause again after observing the result.
- **Debug commands are privileged.** `nd_list_debug_commands` only lists names. `nd_run_debug_command` calls a registered DebugCommand with validated arguments, within the same gate as the built-in console. It can change the local single-player run outside ordinary player input, and like the console it disables leaderboards for the session. It is not multiplayer-safe; never use it to claim normal gameplay applicability.
- **The view is not the map.** `unknown` means not revealed, not safe. A path is a route over currently returned floor tiles, not a prediction of enemy movement or hazards.
- **Fail closed, don't retry blindly.** Invalid targets and paths over 8 steps are rejected before any input. A timeout is ambiguous; read `nd_get_state` first and never resend the same request automatically.
- **Whitelist is a user decision.** `system.file.Storage` is an internal, whitelist-gated API. The repository never edits your `config.json`.

## Known limits and non-claims

- **Local single-player only.** No multiplayer or replay-safety claim; no direct assignment of live game state.
- **Manual start only.** There is no `start_run` tool; the supported path is the lobby All Zones stair. Only game v4.2.1-b5713 / Synchrony 4.2.1 on Windows was tested.
- **Diagnostic live evidence is narrow.** All nine diagnostic bridge methods answered in a paused local run after two fix rounds; the profiler log was empty because performance logging was off, and replay state was observed only while inactive. Active-profiler records, active-replay branches and uncommon availability paths remain source/unit-checked. The diagnostics themselves add no state-changing tool; the separate DebugCommand tools do.
- **The 27 API-family tools are not live-tested.** Their getters, guards and caps are source-reviewed and exercised by unit tests plus synthetic Lua fixtures. Field presence and lazy platform data may vary; availability flags are not promises.
- **Storage is an internal, whitelist-gated API.** Other installs need an explicit user change; re-test after game updates.
- **A plan is not a safety guarantee.** `get_view` shows only revealed cells; floor-only BFS does not account for entity occupancy, hidden map or future changes. `move_to`'s `reached:false` keeps evidence and never replans. No combat-safety claim.
- **Timeouts are ambiguous.** An `act` / `move_to` may already have been queued. Re-read state; never auto-resend. `current_turn_id` is a high-rate global snapshot counter, not an action count.
- **Not live-tested branches:** an `out_of_bounds` tile, a `stopped:true` `run_steps` rejection envelope, and a `move_to` refusal for a path over 8 steps are covered by source/unit tests only. Truncation uses bounded/returned flags.
- **Do not run two servers** against the same mailbox.

## Documentation

| Document | Read it for |
|---|---|
| [Agent playbook](docs/agent-playbook.md) · [中文](docs/agent-playbook.zh-CN.md) | The short operating checklist: boundaries, happy path, guards and recovery, safe hand-off. |
| [Mailbox protocol v1](docs/mailbox-protocol.md) · [中文](docs/mailbox-protocol.zh-CN.md) | The wire contract: files, schema, methods, error codes and appendices. |
| [API-family tools](docs/v03-tool-families.md) · [中文](docs/v03-tool-families.zh-CN.md) | The 27 read-mostly tools: parameters, caps, case-by-case safety guards and live-evidence boundaries. |
| [Read-only diagnostics](docs/v04-tool-families.md) · [中文](docs/v04-tool-families.zh-CN.md) | The nine getter-only debug views: fields, bounds, the safety boundary and the two live-test → fix rounds. |
| [DebugCommand and current-tool addendum](docs/v05-tool-families.md) · [中文](docs/v05-tool-families.zh-CN.md) | The current radius/include view, the 11 action tokens behind `nd_act` and the gated DebugCommand tools with examples. |
| [Docs index](docs/README.md) | The map of every document, including the Chinese editions and source-of-truth code paths. |
| [Research notes](research/phase5-pause-safe-step) · [Tests](tests) | Acceptance observations and executable contract checks. |
| [NecroDancer Modding Skill](https://github.com/JagYayu/necrodancer-modding-skill) | Source-grounded NecroDancer modding knowledge and the optional usage notes for this bridge. |

## Development

```sh
python -m unittest discover -s tests -v
```

- **91 standard-library unit tests** cover the protocol, pause-safe step contract, Phase 6/7 tools, API-family and diagnostic definitions, the current view/action/debug contracts and Lua module invariants.
- `scripts/smoke_client.py` is an independent stdio smoke client.
- Source of truth: `necrodancer_mcp/` (server, mailbox, planning and tool registries), the Lua modules in `deliverable/NecroMCP/scripts/necromcp/` and the mailbox protocol. The mailbox is `%LOCALAPPDATA%\NecroDancer\NecroMCP`.
- The recorded environment is Windows + game v4.2.1-b5713 + Synchrony 4.2.1. Behavior changes are listed in [CHANGELOGS.md](CHANGELOGS.md).

## Compatibility and validation

| Area | Verified | Boundary |
|---|---|---|
| Core bridge, pause-safe steps, view, settings, planning, inventory, bomb | Real local single-player run on Windows, game v4.2.1-b5713 | One snapshot; no multiplayer/replay test |
| Protocol errors and edge cases | 91 unit tests and source review | Some branches are source/unit-only (see Known limits) |
| API-family tools (27) | Source review, unit/contract tests and synthetic Lua fixtures | Not live game-tested; availability flags and capped/omitted fields apply |
| Read-only diagnostics (9) | All nine bridge methods called live in a paused local run; two fix rounds; 91 unit tests | Profiler log empty (performance logging off), replay inactive; unusual availability paths source/unit-only |
| Starting a run | Manual walk to the lobby stair only | No start-run tool, no menu automation |
| Unlisted versions, characters, modes, languages | Not certified | Re-test after a game update |

## Contributing

**NecroMCP does not accept pull requests.** Please use the [issue tracker](https://github.com/JagYayu/necrodancer-mcp/issues) for reproducible bug reports and design discussion. The companion [necrodancer-modding-skill](https://github.com/JagYayu/necrodancer-modding-skill) has a separate contribution policy and does welcome issues, pull requests and new skills.

## License

WTFPL v2 — see [LICENSE](LICENSE).
