<div align="center">

<img src="docs/assets/necromcp-banner.svg" alt="NecroMCP — a local single-player bridge for Crypt of the NecroDancer" width="100%" />

[![Game snapshot](https://img.shields.io/badge/game-v4.2.1--b5713-8b5cf6.svg)](#compatibility-and-validation) [![Transport](https://img.shields.io/badge/MCP-stdio-2d79c7.svg)](#how-it-works) [![Tests](https://img.shields.io/badge/tests-123%20passing-22c55e.svg)](#development) [![Scope](https://img.shields.io/badge/scope-local%20single--player%20only-d97706.svg)](#safety-model) [![License](https://img.shields.io/badge/license-WTFPL-16a34a.svg)](LICENSE)

**English** · [简体中文](README.zh-CN.md) · [Agent playbook](docs/agent-playbook.md) · [Tool reference](docs/tool-reference.md) · [Mailbox protocol](docs/mailbox-protocol.md) · [Docs index](docs/README.md) · [Changelogs](CHANGELOGS.md)

</div>

---

NecroMCP is a small in-game mod plus a local stdio [Model Context Protocol](https://modelcontextprotocol.io/) server for **Crypt of the NecroDancer + Synchrony**. It lets an AI inspect a visibility-limited view of a local single-player run, send ordinary inputs through the game's own input pipeline, and use screenshot-free diagnostics, schema and entity queries, menu actions, enums, soundtracks and dynamic Lua for mod debugging. The server implements **84 nd_* tools**: 13 core, 27 API-family, 9 read-only diagnostics, 2 gated DebugCommand tools, 21 schema/world/menu/soundtrack/Lua tools, 7 scenario/reload/event-trace tools, 2 animation-contract diagnostics, and 3 snapshot/scenario/outcome tools. Its CLI default, `standard`, advertises **50** of them in `tools/list`; `minimal` shows 23 and `full` shows all 84. The single maintained reference is [docs/tool-reference.md](docs/tool-reference.md). Release history lives only in [CHANGELOGS.md](CHANGELOGS.md).

> **Scope.** Local single-player only. Tested on Windows with game v4.2.1-b5713 and Synchrony 4.2.1. It is not a general modding API and makes no multiplayer or replay-safety claim.

## What it can and cannot do

| Provides | Does not claim |
|---|---|
| A visibility-limited view classified as floor/wall_or_obstacle/hazard/item/unknown/out_of_bounds; radius 1–8 and include=tiles/entities/resources | Reading hidden map memory or revealing unrevealed map |
| nd_get_state, inventory, settings, bounded in-memory known map | Assigning live position, HP, world or turn fields |
| Pause-safe nd_step / nd_run_steps and nd_plan_path → nd_move_to (≤8 visible floor steps) | Combat safety or automatic replanning |
| Ordinary actions through gameInput.add: nd_act takes 15 named tokens (eight directions plus wait, bomb, item_1, item_2, spell_1, spell_2 and throw) or an integer action_id validated against Action.Direction or Action.Special | Sending raw keys/clicks or unvalidated action ids |
| DebugCommand listing and gated execution with the same eval.isEnabled() gate as the console | Running debug commands while the console is disabled |
| Read-only schema/world/tile/segment/enum/flag/descent queries, live error and event-handler data | Direct mutation of those data structures |
| Real local menu actions (select/activate/left/right/special/back) on the current menu through its entry callbacks | A generic screen clicker or a guaranteed start-run tool |
| A reversible per-character soundtrack override and a varargs Lua runner with instruction budget | Updating all of your client files for you or making run_lua a safe sandbox |
| Scenario commands (spawn, goto level, select character, time scale), self-reload of an unpacked mod, live load report, and bounded event tracing | Superseding the console gate, transactional reload, or permanent event history |

The core rule remains: observations are read-only; ordinary movement and actions still go through gameInput.add. Deliberately powerful exceptions are explicit and described below: nd_menu_action, nd_set_character_soundtrack, nd_run_debug_command, ⚠ nd_run_lua, the scenario commands (including nd_scenario_apply and nd_scenario_reset_run) and nd_reload_mod. A returned accepted/paused is only acknowledgement — re-read state to see what happened.

v1.2 adds read-only nd_get_snapshot (schema_version necromcp.snapshot.v1; include=run/player/actors/tiles/vision; actor_query; actor_components; offset and limit) for a bounded full-run snapshot. nd_step accepts direction, action or action_id and returns an outcome state delta. nd_scenario_apply validates all 1–128 operations before applying any (dry_run=true validates only; runtime errors may leave partial state, no rollback promise); nd_scenario_reset_run schedules GameSession.restart(0) with the current options. See the tool reference for exact fields and caveats.

## How it works

1. **Python MCP server** — necrodancer_mcp/server.py serves 84 nd_* tools over newline-delimited JSON-RPC on stdio. It validates arguments before any mailbox request, and does the local-only deterministic BFS in planning.py. It is single-request and synchronous: use one server per mailbox.
2. **File mailbox** — %LOCALAPPDATA%\NecroDancer\NecroMCP through Storage.new("NecroMCP", Storage.Location.USER_DATA_TRANSIENT, false). request.json and response.json are published by atomic rename. It is a protocol channel, not the game log.
3. **In-game Lua mod** — mods/NecroMCP/scripts/main.lua is 70 lines of boot glue over 20 inert factory modules under mods/NecroMCP/scripts/necromcp/. Only main registers the single event.tick mailbox poll. No per-module timers are added.

## Quick start

**Requirements:** Windows; game v4.2.1-b5713 with Synchrony 4.2.1; Python 3.11+ and uv (or pip); the NecroMCP mod enabled; and explicit allowlisting of the privileged modules NecroMCP requires (the mailbox needs system.file.Storage; the full surface also needs core.StandardLibrary and the other names in **Runtime permissions** below).

1. **Install the mod.** Copy mods/NecroMCP into %LOCALAPPDATA%\NecroDancer\mods\NecroMCP. Enable NecroMCP from **Customize → Mods** in game. If an older NecroStorageProbe mod is enabled, disable it first.
2. **Allowlist the privileged modules.** Edit `Necrodancer64/config.json` → `wos.game.mods`: see **Runtime permissions** below. A stock whitelist is insufficient and its `necro.mod.*` blacklist vetoes four required modules; this machine ran with `scriptWhitelist:["*"]`, `scriptBlacklist:[]`. The repository never edits your config.
3. **Run the server.** Use exactly one command per MCP host:
   - No persistent install: uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git necrodancer-mcp
   - Or: pip install git+https://github.com/JagYayu/necrodancer-mcp.git, then command necrodancer-mcp
   - Generic host config: {"mcpServers":{"necrodancer-mcp":{"command":"uvx","args":["--from","git+https://github.com/JagYayu/necrodancer-mcp.git","necrodancer-mcp"]}}}
   Diagnostics go to stderr. Do not start two servers against the same mailbox.
4. **Start a local run manually, then pause.** From the single-player hub floor the tested path is Down, Down, Left and wait about 1.5 s on the All Zones stair. Poll nd_get_state until in_run is true, then call nd_pause. nd_menu_action can operate real entries of the current menu (for example pause → Customize → Mods); there is still no dedicated start-run tool, so start the run by walking to the lobby stair.
5. **Follow the safe loop.**
   1. Read nd_get_view (radius 4 by default; +x right, +y down). unknown is not revealed map.
   2. Plan a visible floor target with nd_plan_path; no game input is sent.
   3. Move with nd_move_to: fresh view → BFS → ≤8 steps → one run_steps submission → reached from actual final position. It never auto-replans.
   4. Or step with nd_step (direction, action or action_id) / nd_run_steps (1–16 direction/wait tokens, including diagonals): unpause → wait for a valid beat window → one ordinary input → observe → pause again. nd_step adds an outcome state delta (before/after state, scheduled and observed turns, beat before/after, hp/x/y delta).
   5. Inspect with nd_get_inventory; nd_get_known_map is a non-authoritative in-memory merge of get_view only. Act with nd_act: action tokens or action_id from nd_list_custom_actions; not pause-safe.
   6. Read or write nd_get_settings/nd_set_setting only for allowlisted keys. Write values: music_volume, sound_volume (0–1, step 0.05), vsync (boolean). framerate_limit is read-only. Read back and restore every change.
   7. **Debug without screenshots.** nd_get_debug_state shows gates and nd_get_errors shows live error state. With the console gate enabled, nd_list_debug_commands / nd_run_debug_command run a registered DebugCommand (like spawn ["Slime",1,0]) and mark the session's leaderboard as invalid. For code, ⚠ nd_run_lua uses core.StandardLibrary.loadstring with a debug instruction budget; it is a sandbox escape. For state changes without screenshots, use nd_scenario_* (same DebugCommand gate, leaderboard invalidated), ⚠ nd_reload_mod when paused, nd_trace_events for bounded event observation, nd_list_enums/nd_get_enum for accepted enum aliases, and nd_get_event_handlers with its mod filter.

After a timeout, re-read state — do not auto-resend. The [agent playbook](docs/agent-playbook.md) has the complete checklist and recovery table. Every argument, default and warning for all 84 tools is in the [tool reference](docs/tool-reference.md).

### Tool profiles — 50 tools by default

The server selects its model-visible tool definitions from a named profile. **The CLI default is standard and advertises exactly 50 tools**; this keeps the context budget below the widely recommended 50-tool ceiling without dropping the full registry. minimal exposes 23 essentials and full exposes all 84 tools for advanced work.

- Append `--profile minimal`, `--profile standard` or `--profile full` to the server command, or set `NECRODANCER_MCP_PROFILE` when `--profile` is omitted.
- Run `necrodancer-mcp --list-profiles` to print each profile and its current tool count.
- A tool hidden by the active profile is rejected by `tools/call`. Switch profile and restart the server to use it.
- `standard` includes the core state/action loop, snapshot/scenario tools, schema/enum queries, live error/log diagnostics, animation diagnostics, reload and trace. Niche API-family tools, DebugCommand, menu_action, run_lua and the independent scenario helpers remain available in `full`.
- Profiles are a context-budget choice, not a security boundary.

## Uninstall

1. **Disable the mod and quit the game.** In **Customize → Mods**, switch NecroMCP off, then exit the game completely. Do not delete the mod while a run has it loaded.
2. **Remove the MCP server entry** from your MCP host configuration (for example DSH connector settings) and stop the host or standalone server that launches it.
3. **Preview the on-disk cleanup, then delete.** The package provides a stdlib uninstaller entry point:
   - installed package: `necrodancer-mcp-uninstall` (same as `python -m necrodancer_mcp.uninstall`)
   - ephemeral uvx: `uvx --from git+https://github.com/JagYayu/necrodancer-mcp.git necrodancer-mcp-uninstall`

   The default is a preview. Read the listed targets and add `--yes` to delete. It removes only two owned directories: `%LOCALAPPDATA%\NecroDancer\mods\NecroMCP` (checked by mod.json namespace/name `NecroMCP` and `scripts/main.lua`) and `%LOCALAPPDATA%\NecroDancer\NecroMCP` (the mailbox; only request.json, response.json and response.json.tmp are allowed). A directory with unexpected files is refused and nothing is deleted. `--keep-mod` or `--keep-mailbox` skips one side; only use `--force` after inspecting an unexpected directory. `--json` prints a machine-readable report; `--mods-root`, `--mailbox-dir`, or the `NECRODANCER_MODS` / `NECRODANCER_MAILBOX` environment variables override paths.
4. **Uninstall the Python package** if you installed it persistently: `pip uninstall necrodancer-mcp`, or `uv tool uninstall necrodancer-mcp` for a uv tool install. A uvx launch uses an ephemeral environment, so there is no package to remove. The uninstaller never edits MCP host configuration, game configuration, saves, Steam files or other mods.

### Runtime permissions (read before expecting every tool)

NecroMCP is an internal-API bridge, not a stock-permission mod. In the 4.2.1 `dump/config.json`, `wos.game.mods.scriptWhitelist` allows `necro.*` and a short list of `system.*` modules, and `scriptBlacklist` contains `necro.mod.*`. NecroMCP directly requires **15 modules outside that whitelist**:

```text
core.ScriptLoader
core.StandardLibrary
necro.mod.AssetMod
necro.mod.ModApproval
necro.mod.ModDependency
necro.mod.Mods
system.debug.DebugUtilities
system.debug.Errors
system.debug.Evaluator
system.debug.Performance
system.debug.Profiler
system.file.Storage
system.game.Session
system.game.Window
system.mod.ModLoader
```

`scriptBlacklist` wins over `scriptWhitelist` (`ModScriptProvider.lua:68-93`); an exact whitelist therefore also needs `necro.mod.*` removed from the blacklist. This machine’s tested `Necrodancer64/config.json` had `scriptWhitelist:["*"]`, `scriptBlacklist:[]`, which is why all live results passed — a stock config is not proven equivalent. The mod never edits config: set these names (or the wildcard) yourself and restart. `system.file.Storage` alone starts the mailbox but later tools report `api_unavailable`.

`getfenv` is not available as a mod global (`ScriptLoader.lua:60-72,306-310`). The reload/error helpers call the `std.getfenv` field of `require("core.StandardLibrary")` (`StandardLibrary.lua:31`); that module is subject to the same whitelist.

## Safety model

- Ordinary observation is read-only. The bridge never directly assigns position, HP, enemy, world or turn fields; movement and normal actions use gameInput.add. Configuration is limited to the allowlisted settings.
- **Pause before thinking.** Paused state and view are stable. Only the pause-safe step/move loop unpauses and then pauses again.
- **Privileged exceptions are deliberate.** nd_run_debug_command is console-gated and disqualifies leaderboards for the session. nd_menu_action invokes real menu entry callbacks and can change navigation/state. nd_set_character_soundtrack changes a persisted preference; restore it. ⚠ nd_run_lua can read or modify client files; it is not a sandbox.
- **The view is not the map.** unknown means not revealed, not safe. A plan is a floor-only route over currently returned tiles — not a prediction of enemies or hazards.
- **Fail closed.** Invalid targets, caps and argument mismatches are rejected before any mailbox request. A timeout is ambiguous; re-read state first.
- **Whitelist is your decision.** NecroMCP requires 15 privileged modules (listed under **Runtime permissions**), including system.file.Storage and core.StandardLibrary. The repository never edits your config.json. This test machine used a wildcard whitelist; do not generalize that to stock config.

## Known limits

- Local single-player only. No multiplayer or replay-safety claim; no direct assignment of live game state.
- There is no dedicated start-run tool; the tested path is the hub All Zones stair. Only Windows, game v4.2.1-b5713 and Synchrony 4.2.1 were tested.
- The 27 API-family tools are source-reviewed and unit/synthetic-fixture tested; they are not all live-tested. Field presence and lazy platform data may vary.
- All nine read-only diagnostics were called live in a paused local run (two fix rounds). The profiler log was empty because performance logging was off; replay was observed only while inactive.
- The 21 v0.6 tools were each called at least once live. Live checks found and fixed three defects during that pass: missing standard-library globals in the Lua runner, zero enum discovery because ScriptLoader does not use package.loaded, and a full-component get_entity dump taking over 15 s. After the final reload default nd_get_entity takes about 0.25 s; component returns fields, and include_fields:true is opt-in because it is slow.
- Active-profiler records, active-replay branches, uncommon availability paths, out_of_bounds/stopped:true/>8-step refusals and profiler mutators remain source/unit-checked only.
- The seven added tools were called live in a paused local single-player run. `nd_scenario_select_character` changes the lobby’s next-run selection only (the active Cadence does not change). `nd_reload_mod` is not transactional and a successful reply should be confirmed with `nd_get_mod_load_report`. `nd_trace_events` is bounded and in-memory; call stop when done. Omitted-events `all` tracing remains source/unit-tested only.
- A plan is not a safety guarantee. get_view shows only revealed cells; BFS ignores hidden map and future enemy motion.
- No claim that nd_menu_action handles every menu or that nd_run_lua can load arbitrary modules. run_lua's require failed for some loaded-less modules (metatableCache error); std fields work. Pass arguments as Lua varargs ... (no args global). Keep the instruction budget and treat syntax/budget errors as failures.
- Do not run two servers against one mailbox.

## Documentation

| Document | Read it for |
|---|---|
| [Agent playbook](docs/agent-playbook.md) · [中文](docs/agent-playbook.zh-CN.md) | Safe workflow, guards, recovery and hand-off. |
| [Tool reference](docs/tool-reference.md) · [中文](docs/tool-reference.zh-CN.md) | The single reference for all 84 nd_* tools: arguments, annotations, warnings. |
| [Mailbox protocol](docs/mailbox-protocol.md) · [中文](docs/mailbox-protocol.zh-CN.md) | Wire contract for protocol v1 and raw methods. |
| [Docs index](docs/README.md) | How the documents fit together. |
| [Changelogs](CHANGELOGS.md) · [中文](CHANGELOGS.zh-CN.md) | Release history only. |
| [NecroDancer Modding Skill](https://github.com/JagYayu/necrodancer-modding-skill) | Source-grounded modding knowledge and bridge usage notes. |

## Development

python -m unittest discover -s tests -v

- 123 standard-library unit tests cover protocol, pause-safe steps, all tool contracts and Lua module invariants.
- Source of truth: necrodancer_mcp/ (server, mailbox, planning and tool registries) and mods/NecroMCP/scripts/necromcp/ (20 Lua modules; main.lua is 70-line boot glue, one event.tick registration).
- scripts/smoke_client.py is an independent stdio smoke client.
- Contribution rules: see [CONTRIBUTING.md](CONTRIBUTING.md). Issues are welcome; this repository does not accept pull requests.

## Compatibility and validation

| Area | Verified | Boundary |
|---|---|---|
| Core bridge, pause-safe steps, view, settings, planning, inventory, bomb | Real local single-player run on Windows | One snapshot; no multiplayer/replay test |
| Protocol errors and edge cases | 123 unit tests and source review | Some branches are source/unit-only |
| API-family tools (27) | Source review, unit/contract tests, synthetic Lua fixtures | Not all live-tested |
| Read-only diagnostics (9) | All nine called live in a paused local run; two fix rounds | Profiler empty, replay inactive; active branches source/unit-only |
| v0.6 tools (21) | Each called live; final reload fixed runtime bugs | Rare availability branches, active profiler/replay remain source/unit-only |
| Scenario, reload and event-trace tools (7) | Each called live in a paused run; reload and trace fixes re-tested | Omitted-events all trace; active profiler/replay remain source/unit-only |
| Starting a run | Manual walk to the lobby stair; menu actions available | No dedicated start-run tool |
| Unlisted versions/characters/modes/languages | Not certified | Re-test after game updates |

## License

WTFPL v2 — see [LICENSE](LICENSE).
