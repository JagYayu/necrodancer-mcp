## v1.3.0 — 2026-12-21

### Added

- **Named MCP tool profiles.** The CLI default `standard` profile advertises exactly 50 of the 84 `nd_*` definitions in `tools/list`; `minimal` exposes 23 essentials; `full` is the explicit opt-in for all 84. Select with `--profile minimal|standard|full` or `NECRODANCER_MCP_PROFILE`; `--list-profiles` prints counts. A tool outside the active profile is rejected by `tools/call` with a `--profile full` hint. Profiles live in `necrodancer_mcp/profiles.py`.
- Restored the stdio CLI entry point (`build_parser` / `main` were missing since v0.6.0): `python -m necrodancer_mcp --help` and the console script work again. This release also publishes all pending v1.2.0 snapshot/scenario/outcome work.

### Changed

- Tests 118 → 123 (new profile, filtering, hidden-call and CLI tests); tool registry unchanged at 84 (63 readOnlyHint); 70-line main.lua + 20 inert modules (21 Lua files).
- README, agent playbooks and the single tool reference document the 50-tool default and the minimal/full alternatives.

## v1.2.0 — 2026-12-21

### Added

- **`nd_get_snapshot`** (read-only, schema version `necromcp.snapshot.v1`): a trimmed, paginated full-run snapshot with selectable sections `run`, `player`, `actors`, `tiles`, `vision`; independent actor/tile offsets and limits (500/1200 caps), case-insensitive actor type filter, and requested ECS components. It deliberately reads the whole level (not perception-gated) and is different from the bounded local `nd_get_view`.
- **`nd_scenario_apply`** (⚠ state-changing): validate-first batch of 1–128 in-memory fixture operations — `clear_ai`, `delete_entity`, `spawn_entity`, `set_actor`, `set_component`, `set_tile`; `dry_run:true` only validates. Validation failure leaves state untouched; runtime errors during apply report the partial count and promise no rollback.
- **`nd_scenario_reset_run`**: schedules a fresh run via the game's own restart path with current run options (no seed/character override); returns `restart_scheduled` and needs polling.
- **`nd_step`** now accepts an `action` token or `action_id` as well as a direction and can attach one concise `outcome`: before/after state, scheduled/observed turn ids, beat counter, dx/dy/HP deltas and position_changed/hp_changed. This is observed before/after state — it does not expose the game's per-action Result enum.
- **15 named action tokens**: eight directions, wait, bomb, item_1, item_2, spell_1, spell_2, throw. `nd_act` and `nd_step` accept validated numeric `action_id` values from the game's Direction or Special enums (use `nd_list_enums`/`nd_list_custom_actions` first).
- **`nd_run_lua` output bounds** (`max_output_chars`, default 20000, range 256–2000000) with honest `output_truncated`/`output_chars`/`output_chars_returned`/`output_clipped_strings` metadata, plus `get_module(name)` and `json_encode(value)` helpers inside the chunk environment.
- Live 2026-12-21 (Bard, AllZones level 1 seed 1495066460): 105-actor/1760-tile snapshot paging; scenario spawn/delete + an atomic validation failure; reset_run → turn 2; right/wait/action_id steps with outcome; output truncation; get_module/json_encode.

### Changed

- **84 `nd_*` tools (63 readOnlyHint), 118 tests, 70-line main.lua + 20 inert modules (21 Lua files).** The v1.2 additions remain local-only until published.
- Outcome is a before/after observation only; wait_until, script-handler cleanup, mailbox queues, snapshot restore and a richer action-result contract remain deferred.

## v1.1.0 — 2026-12-20

### Added

- Two read-only diagnostics: `nd_get_animation_contract` (entity sprite/frame contract from the live merged ECS prototype, maximum 1-based frameX/frameY from field-scoped animation data, required grid vs `gfx.getImageSize`) and `nd_validate_sprite_atlas` (bounded entity_type or substring query, pass/fail/unknown per type). Window-less release checks for the field-reported missing animation atlas bug.
- Companion Skill release workflow (`references/release.md`, `scripts/release_check.py`): R0 freeze, R1 explicit 72×72 RGBA icon / 320×160 RGB banner, R2 AIGC metadata and exact warning prefix, R3 README split, R4 evidence matrix, R5 native mod.io upload/receipt gates.

### Changed

- `nd_get_errors` now treats `has_error` as authoritative; leftover records are exposed only as `stale_error_lines`, `stale_error_line_count`, `stale_execution_errors`, `stale_execution_error_count`, `stale_error_mods`, with `error_lines_stale` and `error_snapshot_source`. Current arrays are empty when has_error is false.
- 81 `nd_*` tools (62 readOnlyHint), 113 tests, 67-line main.lua + 19 inert modules (20 Lua files). Docs updated to the single current tool reference.
- Live 2026-12-20: Skeleton contract passes after a field-scoped scan fix (the first live pass counted `_ids`/`_defaults` metadata and returned false max 138); `validate_sprite_atlas` query Skeleton limit 100 = 27 types, 26 pass, 1 candidate Skeleton4 (unresolved lead, not confirmed base-game bug); Bat contract via real MCP, valid. Contract is static metadata only; timing/render remains unverified.

## v1.0.1 — 2026-12-19

### Added

- `necrodancer-mcp-uninstall` (also `python -m necrodancer_mcp.uninstall`): preview by default, then `--yes` removes only the validated `%LOCALAPPDATA%\NecroDancer\mods\NecroMCP` and mailbox `%LOCALAPPDATA%\NecroDancer\NecroMCP` directories. It recognizes mod.json namespace/name `NecroMCP` plus `scripts/main.lua` and allows only request.json, response.json and response.json.tmp in the mailbox; unexpected entries block both deletions unless `--force` is explicitly chosen. Supports `--keep-mod`, `--keep-mailbox`, `--json`, `--mods-root`, `--mailbox-dir`. It does not touch game config, saves, Steam files other mods, the Python package, or MCP host configuration.
- Bilingual README Uninstall sections (disable the mod and exit the game first, remove the host entry, preview then delete, uninstall the Python package if persistent) and 5 uninstall tests (suite 104 → 109 tests).

### Changed

- Metadata and smoke client now report 1.0.1. Tool surface unchanged: 79 `nd_*` tools, 66-line main.lua + 18 inert modules, one event.tick registration. README test counts and a leftover 59-line main.lua mention were corrected.

## v1.0.0 — 2026-12-19

### Corrected

- **Runtime permissions audit.** The 4.2.1 default `wos.game.mods.scriptWhitelist` allows `necro.*` and a short `system.*` list while its `scriptBlacklist` contains `necro.mod.*`. NecroMCP directly requires 15 modules outside that whitelist: `core.ScriptLoader`, `core.StandardLibrary`, `necro.mod.AssetMod`, `necro.mod.ModApproval`, `necro.mod.ModDependency`, `necro.mod.Mods`, `system.debug.DebugUtilities`, `system.debug.Errors`, `system.debug.Evaluator`, `system.debug.Performance`, `system.debug.Profiler`, `system.file.Storage`, `system.game.Session`, `system.game.Window`, `system.mod.ModLoader`. The blacklist wins (`ModScriptProvider.lua:68-93`), so an exact whitelist must also remove `necro.mod.*`. All live evidence so far was collected with `scriptWhitelist:["*"]` / `scriptBlacklist:[]` in the 64-bit game config; a stock config is not proven and is now explicitly marked so. The repository never edits config.
- `getfenv` is not a normal mod global. The reload/error helpers use the `std.getfenv` field from `require("core.StandardLibrary")`; that module is whitelist-gated too (`StandardLibrary.lua:31`, `ScriptLoader.lua:60-72,306-310`). No implementation change was needed.
- READMEs, both agent playbooks, both tool-reference scope lines, the Skill NecroMCP reference, Lua topic and troubleshooting table now carry the audit. **No tool definitions or Lua code changed in this release.**

### Changed

- Release metadata and smoke client now report 1.0.0. Still 79 `nd_*` tools, 104 tests, 66-line main.lua plus 18 inert modules, one event.tick registration.

# NecroMCP changelogs

All release history lives here. Newest entries first. The root READMEs describe the current surface and deliberately contain no version badge or release pin.

## v0.7.0 — 2026-12-19

### Added

- **Seven scenario, reload and event-trace tools** (79 nd_* total). The four demo scenario helpers call built-in DebugCommands: nd_scenario_spawn, nd_scenario_goto_level, nd_scenario_select_character (lobby next-run selection only) and nd_scenario_set_time_scale. nd_reload_mod reloads one mounted unpacked mod through ModLoader.loadMods; nd_get_mod_load_report reads mount/enabled/version/script-count/load-error state; nd_trace_events start/read/clear/stop wraps selector fire functions and keeps a bounded ring (max_events 1–1000, default 200) with seq/args/duration_ms and dropped counts.
- Enum records now expose accepted_names and preview_values (first five; full values with include_values=true). Event-handler rows expose mod and nd_get_event_handlers accepts a mod filter.
- The single tool reference covers all 79 tools, including the new scenario/reload/trace group and live-evidence boundary.

### Live-evidence fixes

- nd_reload_mod first reported "could not locate ModLoader reloadPending table": reloadPending is a file-scope global used through isExactModLoaded, not an upvalue of loadMods. The fixed lookup uses std.getfenv(modLoader.loadMods).reloadPending, then calls ModLoader.loadMods; live self-reload of NecroMCP succeeded and the next report showed mounted 0.7.0 with no load errors.
- nd_trace_events initially forwarded its action field to the per-action validator. The handler now strips action first. Live: tick trace retained 20 records, dropped increased, read(since_seq)/limit worked, clear reset seq, stop restored one wrapper and seq stopped growing. A bad event name was rejected.
- nd_scenario_select_character description corrected: DebugCommands.char changes lobby.setSelectedCharacter for the next run, not the active Cadence entity.
- Live checks also covered accepted_names/preview_values for Action.Special (18 values), event handler mod filter, timeScale 1→2→1, spawn Bat (87→88 entities) and goto level 2→1.

### Changed

- 104 standard-library unit tests; main.lua is 66 lines plus 18 inert modules (19 Lua files), still exactly one event.tick registration.
- New test contract for the seven v0.7 tools; enums and event-handler filters were added without removing earlier tools.

### Boundary

- Local single-player only. Scenario helpers share the DebugCommand gate and invalidate leaderboards for the session; nd_reload_mod is not transactional and needs a paused pause-safe state inside a run. Omitted-events (all) tracing, active profiler/replay and rare error branches remain source/unit-only.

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
