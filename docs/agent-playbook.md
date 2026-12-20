# Agent playbook — NecroMCP

**English** · [简体中文](agent-playbook.zh-CN.md) · [README](../README.md) · [Mailbox protocol](mailbox-protocol.md)

This is the short operating checklist for an agent using the delivered README and protocol. Read README.md first for setup, whitelist precondition and the 84-tool reference (13 core + 27 API-family + 9 read-only diagnostics + 2 DebugCommand tools + 21 schema/world/menu/soundtrack/Lua tools + 7 scenario/reload/event-trace tools + 2 animation-contract diagnostics + 3 snapshot/scenario/outcome tools). For argument details read [API-family tools](tool-reference.md), [read-only diagnostics](tool-reference.md) and the [view, action and DebugCommand reference](tool-reference.md); the short rules are below.

**Tool profile check:** the CLI default `standard` profile advertises 50 definitions in `tools/list` (`minimal` 23; `full` all 84). If this playbook names a tool that your connector does not list, switch the host to `--profile full` (or set `NECRODANCER_MCP_PROFILE=full`) and restart that server. `necrodancer-mcp --list-profiles` prints the current counts. The playbook documents the full registry; a call to a profile-hidden tool is rejected with a `--profile full` hint.

## Boundaries

- Local single-player only; never claim multiplayer or replay safety.
- Allowed: read state/view/settings/inventory/known map; pause/resume; ordinary normal-pipeline player actions through `nd_act` (15 named tokens) or the pause-safe step tools; explicit allowlisted user settings; the 27 API-family tools including the two guarded controls below; the nine getter-only diagnostics; and the two gated DebugCommand tools. The 27 API-family tools were not live-tested: do not present their results as game-verified. The nine diagnostic bridge methods were all called live after two fix rounds, but profiler/replay evidence has the narrow boundaries below. Debug commands are a separate, state-changing privilege: read their gate and side-effect rules below before calling.
- Never assign live game fields (position, HP, enemies, world, turn) or read hidden memory. Do not invent an action id, seed, start-run call or arbitrary settings key.
- One server/owner for the real mailbox. In this DSH workspace use the existing custom-necrodancer-mcp connector tools; do not start a second server or duplicate connector.
- Pause before thinking. Never auto-retry after a timeout or ambiguous outcome.

## Happy path (once the game is in the lobby)

1. Call nd_get_state {}. If it is {"in_run":false}, start a local run manually: reach the lobby floor (Escape closes overlays), then from the default spawn send window-directed keys Down, Down, Left and wait about 1.5 s for the All Zones stair. Call get_state again until in_run:true. There is deliberately no start_run tool.
2. Call nd_pause {}; expect {"paused":true}. Call get_state to confirm the paused snapshot. A short wait and repeat should give identical state including current_turn_id.
3. Call nd_get_view {}. Coordinates: +x right, +y down (up = y−1). The default 9×9 radius-4 grid is row-major; optional `radius` (1–8) and `include` (subset of tiles/entities/resources) trim the reply without changing the ledger. Only kind floor is a movement candidate. Read tiles and any entity names; entities are informational only. In lobby/out-of-run it returns {"in_run":false}.
4. Pick a floor target from that view, for example (0,−1) only if the returned tile is floor. Call nd_plan_path {"x":...,"y":...}. Expect reachable:true with path/directions; zero steps is valid for the current tile. Wall/unknown/outside/bad integer gives structured refusal; never override it.
5. Call nd_move_to with the same x,y. It takes a fresh view and plan first, refuses before input if invalid or path>8, else makes exactly one run_steps call. Success requires reached:true, which comes from actual final x/y. Call nd_get_view {} again. If reached:false, read state/view and plan anew only from a fresh observation. There is no automatic retry.
6. Use nd_step with exactly one of {"direction":...}, {"action":...} or {"action_id":...}. direction accepts eight directions plus wait; action accepts eight directions plus wait and bomb,item_1,item_2,spell_1,spell_2,throw; action_id accepts any live Action.Direction or Action.Special value (see nd_list_enums/nd_get_enum). nd_run_steps takes 1–16 direction/wait tokens. nd_step returns {accepted,paused} plus outcome (before_state, after_state, scheduled_turn_id, observed_turn_id, beat_before, beat_after, numeric delta, position_changed, hp_changed) after the normal turn is observed. This is a state delta, not the game internal Action.Result enum. Accepted:true alone only says Input.add was accepted and the bridge re-paused; re-read state/view. nd_act is not pause-safe: it sends one normal gameInput.add call and returns accepted. It is unrelated to DebugCommands.
7. Optional: nd_get_inventory {} and nd_get_known_map {}. The ledger is bounded, in-memory, non-authoritative, fed only by validated get_view observations (unknown never stored), resets outside a run or on identity/turn rewind, and must never be used for pathfinding. For bomb/item/spell actions use nd_act with the corresponding action token; re-read state/view/inventory and never assume combat safety. nd_use_bomb was removed.
8. Settings: nd_get_settings {} returns four fixed entries; writable are music_volume, sound_volume (finite [0,1], 0.05 grid) and vsync (JSON boolean). Call nd_set_setting with exactly {"name":"music_volume","value":0.25} etc. Record the previous value, read back, and restore the original before finishing. framerate_limit stays read-only. No raw config edits.
9. Debug only: nd_get_debug_state {} first. If the debug-console gate is enabled, nd_list_debug_commands {} enumerates the registry and nd_run_debug_command {"name":"spawn","args":["Slime",1,0]} runs one built-in DebugCommand. This is state-changing, mirrors the console and sets the session leaderboard flag; re-read state afterwards. If the console is disabled the tool returns debug_console_disabled.


## v1.2 snapshot, scenario and outcome rules

- **nd_get_snapshot** is read-only and reads the whole level (not perception-gated like nd_get_view). Default returns all five sections; include selects run/player/actors/tiles/vision. actor_limit default 200 max 500; tile_limit default 300 max 1200. actor_count is all positioned entities; actors_pagination.total is the filtered total after actor_query. actor_components reads bounded scalar fields; missing components are omitted, not errors. schema_version is necromcp.snapshot.v1.
- **nd_scenario_apply** is a state-changing debug/scenario helper. Use dry_run:true first. All 1–128 operations validate against the initial state before any mutation; it cannot reference an id spawned by an earlier op. Runtime failure may leave partial state (no rollback). Supported ops: clear_ai, delete_entity, spawn_entity, set_actor, set_component, set_tile. No leaderboard/save safety is claimed.
- **nd_scenario_reset_run** requires a paused local single-player run and only schedules GameSession.restart(0) with the current options. Poll nd_get_state until a fresh in_run with a low current_turn_id; re-read run_id/seed with nd_get_snapshot include=[run].

## API-family tools — short rules

- **Read-only families:** music / beat / time scale, autosave / cutscene state / character selector, chat / blocklist, session / players / instance, leaderboard summary / personal stats / replays / dungeons / win streak, languages / translation / menu data, mods / DLC / levels, and run summary. They send no input and call no mutator. Use them for context (for example music timing or session state), never as permission to invent menu actions.
- **nd_skip_cutscene {}** is a guarded control, not a generic skip. It only works if local single-player is active, a cutscene is active and unfinished, and no replay is playing. Success is only {requested:true}; poll nd_get_cutscene. Errors are not_local_single_player / no_active_cutscene. It accepts no scene argument.
- **nd_set_local_coop_count {count:1..4}** is a guarded lobby-only request. It rejects online, duplicate-window, mid-run and busy states (not_local_single_player / not_in_lobby / busy). If the count already equals before, it returns already_at_count:true. Otherwise it is asynchronous: poll nd_get_session; do not resend or claim applied.
- Capped list calls default to 20 and report truncated where supported: get_chat 1–50, get_blocklist 1–200, list_replays 1–50, list_dungeons 1–50, get_menu 1–20, list_mods 1–50. Use their default/limit arguments; do not retry with a larger max beyond the schema.
- Read-only is not an invariant that data exists: availability:false, failure, unavailable API or null field means not available. Never fill it in. No chat sending, blocklist editing, leaderboard submission, replay loading, language switching or mod loading tool exists. Menu control is separate and constrained: nd_menu_action operates only real entries of the current menu; see the tool reference.
## Read-only diagnostics — short rules

- All nine are getter-only: nd_get_debug_state, nd_get_performance, nd_get_profiler, nd_get_state_control, nd_get_window_state, nd_get_input_state, nd_get_sync_state, nd_get_replay_state, nd_read_log_tail. They never open a console, evaluate Lua, toggle an overlay, start/clear a profiler, inject input or change sync/replay state.
- If input seems ignored, read nd_get_window_state (focused/minimized) and nd_get_input_state; then read nd_get_debug_state for error flags. A missing key is a snapshot, not proof the key was never delivered. any_key_pressed is derived from pressed_keys when the raw getter gives nil; held vs pressed are different sets. A held Shift was not listed in held_keys in the live check — only report what the fields actually show.
- nd_get_state_control is permission flags only: all six true + cooldown_active:false does not guarantee an action. nd_get_sync_state reports action-buffer/rollback/synchronizer values and never requests rollback or resync. nd_get_replay_state reports the current replay player; inactive fields may be absent.
- nd_get_performance.render_performance is a named map; on the live snapshot it had 23 fields. nd_get_profiler with log_count:0 can simply mean performance logging is off. The active-profiler record path and active replay path were not live-exercised.
- nd_get_profiler: limit 1–20, default 5, returns the log tail only. nd_read_log_tail: limit 1–100, default 20; it reads the whole log internally, returns a bounded tail, reports line_count/returned/truncated/clipped and treats an ending newline as no extra line.
- After any timeout, re-read state. Do not retry in a loop.

## DebugCommand tools — short rules

- nd_list_debug_commands is a read-only catalogue of necro.debug.DebugCommands.commands (names plus parameter hints when available). It does not execute. nd_run_debug_command is a **state-changing** tool, not a read-only diagnostic.
- Both check the same necro.debug.DebugEval.isEnabled() gate as the Shift+F4 Lua console. If it is false, nd_run_debug_command returns debug_console_disabled; do not try to bypass it. With the console enabled it may pass arguments to any registered command: spawn, level, char, timeScale, etc. Only valid command names (letters/digits/underscore; up to 96 chars) and a JSON args array (0–16 values) are accepted. There is also nd_run_lua: a separate ⚠ sandbox-escape tool using StandardLibrary.loadstring with an instruction budget; it is not a safe evaluator. Pass args as varargs; do not use it for permission-sensitive work.
- Before running, read state and choose the narrowest command. Success only means the command did not raise; it does not show gameplay safety. After running, re-read nd_get_state / nd_get_view / nd_get_inventory and nd_read_log_tail when relevant.
- It mirrors the console: the session leaderboard is disqualified (leaderboard_disabled:true), and no persistent setting is changed. Never use it in multiplayer, for leaderboard claims, or in place of ordinary player input. Unknown names yield unknown_command; other failures debug_command_failed; missing APIs api_unavailable; malformed calls invalid_params.

## Guards and recovery

- not_in_run: the run ended. Do not keep calling controls; go back to the lobby stairs (or stop). get_inventory/get_state/get_view return in_run:false; plan_path returns reachable:false/reason not_in_run; move_to/use_bomb/run_steps/step give safe tool errors.
- not_paused: only nd_step/run_steps need a paused state. Call nd_pause {} and re-read. Do not hand-edit turn fields.
- input_rejected or accepted:false: the bridge is still paused (step/act etc. say so where applicable). Read state; choose a fresh view/plan. Do not assume a move.
- No game response within ...: the mailbox timed out; for an action it may already be queued. Read nd_get_state first; do not resend the request. Check the game/mod/connector before retrying. The server already cleans only its four protocol files.
- state_transition_timeout / state_control_rejected: the pause-safe machine could not confirm the requested paused state. Re-read state; do not send further actions blindly.
- invalid_target / invalid_params / invalid_arguments: local validation rejected the call before mailbox/input. Fix only the arguments from the documented schema. A cap refusal from move_to sends no input; re-plan from fresh state.
- No path/move target: plan_path follows only floor tiles. Unknown, wall_or_obstacle, hazard, item and out_of_bounds are forbidden. Floor entities are not a collision guarantee; if the actual result is blocked, stop and re-read.
- Plan was valid earlier but world changed: never reuse stale path coordinates. Fresh get_view → think → plan_path → move_to again.

## Stop and hand off

- In a run: pause via nd_pause {}. To leave by the game's normal menu, from the pause menu with "继续游戏" selected press Down six times, Enter on "退出至大厅", then Enter to confirm "是". Confirm get_state returns {"in_run":false}.
- Restore changed settings and read them back; final known state should be music_volume 0, sound_volume 0.4, framerate_limit 120, vsync false on this machine unless a user explicitly chooses otherwise.
- Leave old NecroStorageProbe disabled; do not delete evidence. End your own standalone server with stdin EOF/Ctrl+C only with no request in flight. Do not delete request.json while a request is pending.
- Keep whitelist/config untouched; the full 15-module permission prerequisite is in the README **Runtime permissions** section. Do not claim a stock config works: all live evidence was collected with `scriptWhitelist:["*"]` / `scriptBlacklist:[]`. Report only observed results and clearly mark unverified branches: out_of_bounds, stopped:true run_steps rejection and >8-step cap refusal are unit/source-only, not live. The 27 API-family tools are source-reviewed and synthetic-fixture tested only, not live-tested. All nine diagnostic methods were live-called after two fix rounds in a paused local run; profiler was empty (logging off) and replay was inactive, so those deeper branches remain source/unit evidence. Current view/action/DebugCommand live evidence is recorded on the [v05 reference](tool-reference.md) and in the maintainer research notes.

---

Next: [Mailbox protocol](mailbox-protocol.md) · [API families](tool-reference.md) · [read-only diagnostics](tool-reference.md) · [view/action/DebugCommand](tool-reference.md) · [Chinese playbook](agent-playbook.zh-CN.md) · [README](../README.md)
