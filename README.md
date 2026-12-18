<div align="center">

<img src="docs/assets/necromcp-banner.svg" alt="NecroMCP — a local single-player bridge for Crypt of the NecroDancer" width="100%" />

[![Version](https://img.shields.io/badge/version-v0.2.0-2563eb.svg)](https://github.com/JagYayu/necrodancer-mcp/releases/tag/v0.2.0)
[![Game snapshot](https://img.shields.io/badge/game-v4.2.1--b5713-8b5cf6.svg)](#compatibility-and-validation)
[![Transport](https://img.shields.io/badge/MCP-stdio-2d79c7.svg)](#how-it-works)
[![Tests](https://img.shields.io/badge/tests-68%20passing-22c55e.svg)](#development)
[![Scope](https://img.shields.io/badge/scope-local%20single--player%20only-d97706.svg)](#safety-model)
[![License](https://img.shields.io/badge/license-WTFPL-16a34a.svg)](LICENSE)

**English** · [简体中文](README.zh-CN.md) · [Agent playbook](docs/agent-playbook.md) · [Mailbox protocol](docs/mailbox-protocol.md) · [Docs index](docs/README.md)

</div>

---

NecroMCP is a small in-game mod plus a local stdio [Model Context Protocol](https://modelcontextprotocol.io/) server for **Crypt of the NecroDancer + Synchrony**. It lets an AI read a visibility-limited view of a local single-player run, pause, inspect inventory, plan a short route and send ordinary player inputs — through the game's own input pipeline, not by editing live memory or game fields.

> **Scope.** Local single-player only. Tested on Windows with game **v4.2.1-b5713** and **Synchrony 4.2.1**. It is not a general modding API and makes no multiplayer or replay-safety claim.

## Why NecroMCP

| What it offers | What it deliberately does not do |
|---|---|
| A 9×9, radius-4 view, centred on the player, classified as `floor`, `wall_or_obstacle`, `hazard`, `item`, `unknown` or `out_of_bounds` | Read hidden map memory or reveal unrevealed map |
| `get_state`, `get_inventory`, `get_settings` and a bounded in-memory `get_known_map` | Assign live position, HP, enemies, world or turn fields |
| Pause-safe `step` / `run_steps` input, plus `plan_path` → `move_to` for routes of at most 8 visible floor steps | Start a run for you, automate menus, or promise combat safety |
| Four allowlisted settings: three validated writable ones — `music_volume`, `sound_volume`, `vsync` — plus read-only `framerate_limit` | Accept arbitrary setting keys, arbitrary action ids or arbitrary Lua |
| One named special action, `necrodancer_use_bomb` (normal `Action.Special.BOMB`) | Expose an arbitrary action-id integer or an exploit console |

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

1. **Python MCP server** — `necrodancer_mcp/server.py` exposes 14 `necrodancer_*` tools over newline-delimited JSON-RPC on stdio. It validates arguments and performs the local-only deterministic BFS (`planning.py`). It is a synchronous, single-request server: no pipelining and no second server for the same mailbox.
2. **File mailbox** — `%LOCALAPPDATA%\NecroDancer\NecroMCP` via `Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false)`. The client writes `request.json.tmp` then atomically renames to `request.json`; the bridge publishes `response.json` the same way. It is a protocol channel, not the game log.
3. **In-game Lua mod** — `deliverable/NecroMCP/scripts/main.lua` polls the mailbox on `event.tick`. The pause-safe operations wait for a controllable state and a valid beat window, send ordinary input through `Input.add`, observe the turn, and pause again. The full v1 wire contract is in [docs/mailbox-protocol.md](docs/mailbox-protocol.md).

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
uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0 necrodancer-mcp
```

Or install it:

```sh
pip install git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0
necrodancer-mcp
```

Configure your MCP host to launch that command over stdio. For a generic client that uses the `mcpServers` spelling:

```json
{
  "mcpServers": {
    "necrodancer-mcp": {
      "command": "uvx",
      "args": ["--from", "git+https://github.com/JagYayu/necrodancer-mcp.git@v0.2.0", "necrodancer-mcp"]
    }
  }
}
```

Diagnostics go to stderr. Keep **one** server per machine mailbox and never start another while a request is pending.

### 4 · Start a local run manually, then pause

From the single-player lobby floor, the default-spawn path used in testing was **Down, Down, Left**, then wait about **1.5 s** to step onto the All Zones stair. Call `necrodancer_get_state` until `in_run` is true, then call `necrodancer_pause`. Pausing is the safe state for reading and thinking.

There is **no start-run tool and no menu automation**. Other characters, modes and UI languages were not certified. The recorded UI text was Chinese.

### 5 · Follow the safe loop

1. **Read** `necrodancer_get_view`: a 9×9, radius-4 grid centred on the player. +x is right, +y is down. `unknown` is not revealed map.
2. **Plan** a visible floor tile (not the player tile) with `necrodancer_plan_path`: a deterministic four-neighbour, floor-only BFS; no game input.
3. **Move** with `necrodancer_move_to`: it replans from a fresh view, refuses paths longer than 8 steps, sends the plan once via `run_steps`, and reports `reached:true` only from the actual final position. It never replans automatically.
4. **Or step directly** with `necrodancer_step` / `necrodancer_run_steps` (1–16 tokens: `up`, `down`, `left`, `right`, `wait`). Each accepted step unpauses, waits for a valid beat window, sends exactly one normal input, observes the turn and pauses again.
5. **Inspect** with `necrodancer_get_inventory`; `necrodancer_get_known_map` is a non-authoritative in-memory merge of `get_view` only; `necrodancer_use_bomb` is the one named special action.
6. **Settings:** `necrodancer_get_settings`; `necrodancer_set_setting` accepts `music_volume` / `sound_volume` (finite, [0,1], 0.05 grid) and `vsync` (JSON boolean). Read back and restore every value you change.

After a **timeout**, re-read state — do not auto-resend. `accepted:true` or `paused:true` says only that input was accepted; re-read state to see the result. The complete operating checklist and recovery table are in the [agent playbook](docs/agent-playbook.md).

## Tools (14)

### Observe

| Tool | What it returns |
|---|---|
| `necrodancer_get_state` | Snapshot of `in_run` and run fields: player/entity ids, Cadence name, hp/max_hp, x/y, level_number/floor/zone, current_turn_id. Outside a run: exactly `{"in_run":false}`. |
| `necrodancer_get_view` | State plus a radius-4, 9×9 classified grid and nearby visible entities; resource and truncation flags. |
| `necrodancer_get_inventory` | Bounded observed inventory/equipment records, slot contents/counts/totals, optional gold/diamonds, truncation flags. |
| `necrodancer_get_known_map` | Non-authoritative, bounded in-memory ledger fed only by validated `get_view` responses; resets outside a run or on identity/turn rewind. |
| `necrodancer_get_settings` | Allowlisted settings and writable names; works in the lobby. |

### Move and act

| Tool | What it does |
|---|---|
| `necrodancer_plan_path` | Fresh view → deterministic, shortest, floor-only four-neighbour BFS to integer x,y. Returns start, target, path, directions and steps; **no game input**. |
| `necrodancer_move_to` | Fresh view → plan → cap 8 → submit the plan once through `run_steps`; success only from actual final x/y; no auto-replan. |
| `necrodancer_step` | One pause-safe token: `up` / `down` / `left` / `right` / `wait`. Unpause → beat window → one `Input.add` → observe → repause. |
| `necrodancer_run_steps` | 1–16 step tokens sequentially via the pause-safe cycle; per-step results; `stopped_at` on the first rejection; no retry. |
| `necrodancer_act` | Legacy four-direction input via normal `Input.add`; not pause-safe. Prefer the pause-safe step path. |
| `necrodancer_use_bomb` | The only named special action: normal `Action.Special.BOMB` through the pause-safe path; no action-id integer. |

### Run control and configuration

| Tool | What it does |
|---|---|
| `necrodancer_pause` | Pause a loaded local single-player run; idempotent. |
| `necrodancer_resume` | Unpause with `stateControl.unpause(0)`. Usually pause / step / move_to is all that is needed. |
| `necrodancer_set_setting` | Set one of the three writable allowlisted settings through `settingsStorage`, with validation, readback, save and restore-on-error. `framerate_limit` is read-only. |

## Safety model

- **No direct state mutation.** The bridge has no endpoint that assigns position, HP, enemy, world or turn state. Observations are read-only; movement and actions use ordinary player input; configuration uses the allowlisted settings API.
- **Pause before thinking.** Reading a paused view and a paused state is stable. Only the pause-safe actions unpause, and they pause again after observing the result.
- **The view is not the map.** `unknown` means not revealed, not safe. A path is a route over currently returned floor tiles, not a prediction of enemy movement or hazards.
- **Fail closed, don't retry blindly.** Invalid targets and paths over 8 steps are rejected before any input. A timeout is ambiguous; read `necrodancer_get_state` first and never resend the same request automatically.
- **Whitelist is a user decision.** `system.file.Storage` is an internal, whitelist-gated API. The repository never edits your `config.json`.

## Known limits and non-claims

- **Local single-player only.** No multiplayer or replay-safety claim; no direct assignment of live game state.
- **Manual start only.** There is no `start_run` tool; the supported path is the lobby All Zones stair. Only game v4.2.1-b5713 / Synchrony 4.2.1 on Windows was tested.
- **Storage is an internal, whitelist-gated API.** Other installs need an explicit user change; re-test after game updates.
- **A plan is not a safety guarantee.** `get_view` shows only revealed cells; floor-only BFS does not account for entity occupancy, hidden map or future changes. `move_to`'s `reached:false` keeps evidence and never replans. No combat-safety claim.
- **Timeouts are ambiguous.** An act / use_bomb / move_to may already have been queued. Re-read state; never auto-resend. `current_turn_id` is a high-rate global snapshot counter, not an action count.
- **Not live-tested branches:** an `out_of_bounds` tile, a `stopped:true` `run_steps` rejection envelope, and a `move_to` refusal for a path over 8 steps are covered by source/unit tests only. Truncation uses bounded/returned flags.
- **Do not run two servers** against the same mailbox.

## Documentation

| Document | Read it for |
|---|---|
| [Agent playbook](docs/agent-playbook.md) · [中文](docs/agent-playbook.zh-CN.md) | The short operating checklist: boundaries, happy path, guards and recovery, safe hand-off. |
| [Mailbox protocol v1](docs/mailbox-protocol.md) · [中文](docs/mailbox-protocol.zh-CN.md) | The wire contract: files, schema, methods, error codes and appendices. |
| [Docs index](docs/README.md) | The map of every document, including the Chinese editions and source-of-truth code paths. |
| [Research notes](research/phase5-pause-safe-step) · [Tests](tests) | Acceptance observations and executable contract checks. |
| [NecroDancer Modding Skill](https://github.com/JagYayu/necrodancer-modding-skill) | Source-grounded NecroDancer modding knowledge and the optional usage notes for this bridge. |

## Development

```sh
python -m unittest discover -s tests -v
```

- **68 standard-library unit tests** cover the protocol, pause-safe step contract and Phase 6/7 tools.
- `scripts/smoke_client.py` is an independent stdio smoke client.
- Source of truth: `necrodancer_mcp/` (server, mailbox, planning) and `deliverable/NecroMCP/` (Lua mod). The mailbox is `%LOCALAPPDATA%\NecroDancer\NecroMCP`.
- The package is version **0.2.0**. The recorded environment is Windows + game v4.2.1-b5713 + Synchrony 4.2.1.

## Compatibility and validation

| Area | Verified | Boundary |
|---|---|---|
| Core bridge, pause-safe steps, view, settings, planning, inventory, bomb | Real local single-player run on Windows, game v4.2.1-b5713 | One snapshot; no multiplayer/replay test |
| Protocol errors and edge cases | 68 unit tests and source review | Some branches are source/unit-only (see Known limits) |
| Starting a run | Manual walk to the lobby stair only | No start-run tool, no menu automation |
| Unlisted versions, characters, modes, languages | Not certified | Re-test after a game update |

## Contributing

**NecroMCP does not accept pull requests.** Please use the [issue tracker](https://github.com/JagYayu/necrodancer-mcp/issues) for reproducible bug reports and design discussion. The companion [necrodancer-modding-skill](https://github.com/JagYayu/necrodancer-modding-skill) has a separate contribution policy and does welcome issues, pull requests and new skills.

## License

WTFPL v2 — see [LICENSE](LICENSE).
