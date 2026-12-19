# NecroMCP changelogs

All release history lives here. Newest entries first. The root READMEs describe the current surface and deliberately contain no version badge or release pin.

## v0.6.0 — 2026-12-19

### Added

- **21 schema/world/menu/soundtrack/Lua tools** (72 nd_* total, 40 readOnlyHint? see annotations: 18 v0.6 read-only; 3 state-changing): nd_list_entity_types, nd_get_entity_schema, nd_list_components, nd_get_component_schema, nd_list_tiles, nd_get_tile_schema, nd_get_segments, nd_list_enums, nd_get_enum, nd_list_custom_actions, nd_list_soundtracks, nd_set_character_soundtrack, nd_get_attack_flags, nd_get_descent_types, nd_query_entities, nd_get_entity, nd_get_tile_at, nd_get_errors, nd_get_event_handlers, nd_menu_action, nd_run_lua.
- **Dynamic action ids.** nd_act accepts an integer action_id (validated against Action.Special.valueList) in addition to the 11 named tokens / legacy direction alias. See nd_list_custom_actions.
- **Single current tool reference.** docs/tool-reference.md and docs/tool-reference.zh-CN.md replace the v0.3/v0.4/v0.5 tool-family files.
- **Repo cleanup.** mods/NecroMCP replaces deliverable/NecroMCP; CONTRIBUTING.md (issues only, no PRs) extracted from README; maintainer-only research removed; root README has no project version pins.
- **Warnings.** ⚠ nd_run_lua uses core.StandardLibrary.loadstring and a debug instruction budget; it is a sandbox escape and can read/modify client files. ⚠ nd_menu_action invokes real menu callbacks. nd_set_character_soundtrack is reversible (0/null clears override).

### Live-evidence fixes

- run_lua set a proper environment: std table, std fields via __index, and cached-first require. Args are passed as Lua varargs (...) — there is no args global.
- Enum discovery found 0 via package.loaded. It reads ScriptLoader.loadAll upvalue loadedScripts[].exports and falls back to package.loaded: 235 enums, including unique suffix lookup (Action.Special).
- Full get_entity took >15s (274 components). Default now returns component names only; component returns fields; include_fields:true opts into the slow full dump. After final reload default call ~0.25s.
- get_entity_schema/get_component_schema/get_tile_schema/get_segments/query_entities/get_tile_at/event handlers/errors/run_lua/menu_action/soundtrack/set + action_id were called live at least once.

### Changed

- Tests: 99 standard-library unit tests. Mod Lua: main.lua is 59 lines and 15 inert modules.
- v0.6 live checks: nd_act action_id:11 spawned BombLit and consumed Bomb; soundtrack Cadence 1→7→1; run_lua returned multiple typed results, accepted varargs, stopped a loop by budget and reported a load error.

### Boundary

- Some paths remain source/unit-only: active profiler records, active replay branches, uncommon availability paths. Local single-player only; no multiplayer/replay safety claim.

## v0.5.0 — 2026-12-19

### Added

- **Visible-view controls.** `nd_get_view` accepts optional `radius` (integer 1–8; default 4) and `include` (a non-empty, duplicate-free subset of `tiles`, `entities` and `resources`). Validation and the exploration ledger still use the full snapshot; projection happens only in the reply. This keeps large reads smaller when an agent only needs entity or tile data.
- **Normal-action tokens for `nd_act`.** `action` accepts `up`, `down`, `left`, `right`, `wait`, `bomb`, `item_1`, `item_2`, `spell_1`, `spell_2` or `throw`. They map to the corresponding directions and `Action.Special` entries and still go through `gameInput.add`. The old `direction` field remains as a four-direction alias.
- **Gated DebugCommand tools.** `nd_list_debug_commands` lists the built-in `necro.debug.DebugCommands.commands` registry (names, and safe parameter hints when available). `nd_run_debug_command` runs one registered command by `name` with an optional `args` array (0–16 values) after the same `DebugEval.isEnabled()` gate as the in-game Lua console. It mirrors the console's session-level `debugConsole.used` leaderboard disqualification and reports a bounded scalar result preview. It is not a general Lua evaluator.
- Bilingual `docs/tool-reference.md` and `docs/tool-reference.zh-CN.md` describe the changed surface, gates, results and safety boundaries.

### Changed

- The MCP tool surface is **51 tools**: 13 core, 27 API-family, 9 read-only diagnostics and 2 DebugCommand tools. All keep the `nd_` prefix.
- `mods/NecroMCP/scripts/necromcp/v05_debug.lua` adds the debug handlers as an inert module; `main.lua` is a 42-line boot glue and still has exactly one `event.tick` registration. `readers.lua`, `actions.lua`, `requests.lua` and `server.py` handle the new view and action contracts.
- Unit tests rise from 87 to 91 (new `tests/test_phase25_v05_contract.py` plus updated action/view expectations).

### Fixed

- During live verification, `nd_list_debug_commands` first returned 0 commands: `DebugCommands.commands` is a proxy whose built-ins live behind `__index`, so `pairs` alone sees nothing. The handler now merges the proxy table entries with the fixed list of 48 built-in command names for the v4.2.1-b5713 snapshot; live result: command_count 48. This is the only v0.5.0 live-fix round; 91 tests pass.

### Removed

- **`nd_use_bomb` is removed.** Use `nd_act` with `{"action":"bomb"}`. The old bomb mailbox/control helpers remain internal dead code only and are not advertised.

## v0.4.0 — 2026-12-19

- Added nine read-only diagnostics: `nd_get_debug_state`, `nd_get_performance`, `nd_get_profiler`, `nd_get_state_control`, `nd_get_window_state`, `nd_get_input_state`, `nd_get_sync_state`, `nd_get_replay_state` and `nd_read_log_tail`. They only read getters and never open a console, change profiler state, inject input, request rollback/resync or load replays.
- Two live-test → fix rounds corrected the paired `render_performance` values, the derived `any_key_pressed` field, and `read_log_tail`'s `returned` field/trailing-newline count.
- Tool count 50; 87 unit tests. Bilingual protocol/docs rewrite and SVGs.

## v0.3.0 — 2026-12-19

- Added 27 API-family tools: music/beat/time scale, autosave/cutscene/character-select state, chat/blocklist, session/players/instance/local co-op, leaderboard/personal stats/replays/dungeons/win streak, localization/menu data, mods/DLC/level data and run summary. Two are guarded controls (`nd_skip_cutscene`, `nd_set_local_coop_count`); the rest are read-only.
- Split `main.lua` into a small boot file plus inert Lua factory modules; `nd_*` prefix for the whole tool surface; renamed the repository to `necrodancer-mcp`; expanded bilingual docs.
- Tool count 41; 83 unit tests. Most API-family tools are source-reviewed and unit/synthetic-fixture tested only.

## v0.2.0 — 2026-12-18

- First public local single-player bridge: `nd_*` tools for state/view, pause/resume/step, bounded `run_steps`, deterministic `plan_path`/`move_to`, inventory, allowlisted settings, known map and the named bomb action; 68 unit tests. Initial public GitHub release.
