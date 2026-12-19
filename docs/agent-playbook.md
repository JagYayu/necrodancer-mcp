# Agent playbook — necrodancer-mcp v0.4.0

**English** · [简体中文](agent-playbook.zh-CN.md) · [README](../README.md) · [Mailbox protocol](mailbox-protocol.md)

This is the short operating checklist for an agent using the delivered README and protocol. Read README.md first for setup, whitelist precondition and the 50-tool reference (14 core + 27 v0.3.0 API-family tools + 9 v0.4.0 read-only diagnostics). For v0.3.0 arguments and guards read [v0.3.0 tool families](v03-tool-families.md); for the nine getters, caps and live evidence see [v0.4.0 read-only diagnostics](v04-tool-families.md); the short rules are below.

## Boundaries

- Local single-player only; never claim multiplayer or replay safety.
- Allowed: read state/view/settings/inventory/known map; pause/resume; ordinary normal-pipeline player actions (directions, wait, the named Bomb); explicit allowlisted user settings; the 27 v0.3.0 API-family tools including the two guarded controls below; and the nine v0.4.0 getter-only diagnostics. The 27 v0.3.0 family tools were not live-tested in this round: do not present their results as game-verified. The nine v0.4.0 bridge methods were all called live after two fix rounds, but profiler/replay evidence has the narrow boundaries below.
- Never assign live game fields (position, HP, enemies, world, turn) or read hidden memory. Do not invent an action id, seed, start-run call or arbitrary settings key.
- One server/owner for the real mailbox. In this DSH workspace use the existing custom-necrodancer-mcp connector tools; do not start a second server or duplicate connector.
- Pause before thinking. Never auto-retry after a timeout or ambiguous outcome.

## Happy path (once the game is in the lobby)

1. Call nd_get_state {}. If it is {"in_run":false}, start a local run manually: reach the lobby floor (Escape closes overlays), then from the default spawn send window-directed keys Down, Down, Left and wait about 1.5 s for the All Zones stair. Call get_state again until in_run:true. There is deliberately no start_run tool.
2. Call nd_pause {}; expect {"paused":true}. Call get_state to confirm the paused snapshot. A short wait and repeat should give identical state including current_turn_id.
3. Call nd_get_view {}. Coordinates: +x right, +y down (up = y−1). A 9×9 radius-4 grid is row-major; only kind floor is a movement candidate. Read tiles and any entity names; entities are informational only. In lobby/out-of-run it returns {"in_run":false}.
4. Pick a floor target from that view, for example (0,−1) only if the returned tile is floor. Call nd_plan_path {"x":...,"y":...}. Expect reachable:true with path/directions; zero steps is valid for the current tile. Wall/unknown/outside/bad integer gives structured refusal; never override it.
5. Call nd_move_to with the same x,y. It takes a fresh view and plan first, refuses before input if invalid or path>8, else makes exactly one run_steps call. Success requires reached:true, which comes from actual final x/y. Call nd_get_view {} again. If reached:false, read state/view and plan anew only from a fresh observation. There is no automatic retry.
6. For one action use nd_step {"direction":"up"|"down"|"left"|"right"|"wait"}; for 1–16 queued steps use nd_run_steps {"actions":[...]} with the same tokens. A result accepted:true,paused:true only says the normal Input.add was accepted and the bridge re-paused. Re-read state/view; it may be a blocked move. act is the old non-paced four-direction tool.
7. Optional: nd_get_inventory {} and nd_get_known_map {}. The ledger is bounded, in-memory, non-authoritative, fed only by validated get_view observations (unknown never stored), resets outside a run or on identity/turn rewind, and must never be used for pathfinding. nd_use_bomb {} is the only special named action (normal BOMB path); re-read state/view/inventory and never assume combat safety.
8. Settings: nd_get_settings {} returns four fixed entries; writable are music_volume, sound_volume (finite [0,1], 0.05 grid) and vsync (JSON boolean). Call nd_set_setting with exactly {"name":"music_volume","value":0.25} etc. Record the previous value, read back, and restore the original before finishing. framerate_limit stays read-only. No raw config edits.

## v0.3.0 API-family tools — short rules

- **Read-only families:** music / beat / time scale, autosave / cutscene state / character selector, chat / blocklist, session / players / instance, leaderboard summary / personal stats / replays / dungeons / win streak, languages / translation / menu data, mods / DLC / levels, and run summary. They send no input and call no mutator. Use them for context (for example music timing or session state), never as permission to invent menu actions.
- **nd_skip_cutscene {}** is a guarded control, not a generic skip. It only works if local single-player is active, a cutscene is active and unfinished, and no replay is playing. Success is only {requested:true}; poll nd_get_cutscene. Errors are not_local_single_player / no_active_cutscene. It accepts no scene argument.
- **nd_set_local_coop_count {count:1..4}** is a guarded lobby-only request. It rejects online, duplicate-window, mid-run and busy states (not_local_single_player / not_in_lobby / busy). If the count already equals before, it returns already_at_count:true. Otherwise it is asynchronous: poll nd_get_session; do not resend or claim applied.
- Capped list calls default to 20 and report truncated where supported: get_chat 1–50, get_blocklist 1–200, list_replays 1–50, list_dungeons 1–50, get_menu 1–20, list_mods 1–50. Use their default/limit arguments; do not retry with a larger max beyond the schema.
- Read-only is not an invariant that data exists: availability:false, failure, unavailable API or null field means not available. Never fill it in. No chat sending, blocklist editing, leaderboard submission, replay loading, language switching, menu activation or mod loading tool exists.
## v0.4.0 read-only diagnostics — short rules

- All nine are getter-only: nd_get_debug_state, nd_get_performance, nd_get_profiler, nd_get_state_control, nd_get_window_state, nd_get_input_state, nd_get_sync_state, nd_get_replay_state, nd_read_log_tail. They never open a console, evaluate Lua, toggle an overlay, start/clear a profiler, inject input or change sync/replay state.
- If input seems ignored, read nd_get_window_state (focused/minimized) and nd_get_input_state; then read nd_get_debug_state for error flags. A missing key is a snapshot, not proof the key was never delivered. any_key_pressed is derived from pressed_keys when the raw getter gives nil; held vs pressed are different sets. A held Shift was not listed in held_keys in the live check — only report what the fields actually show.
- nd_get_state_control is permission flags only: all six true + cooldown_active:false does not guarantee an action. nd_get_sync_state reports action-buffer/rollback/synchronizer values and never requests rollback or resync. nd_get_replay_state reports the current replay player; inactive fields may be absent.
- nd_get_performance.render_performance is a named map; on the live snapshot it had 23 fields. nd_get_profiler with log_count:0 can simply mean performance logging is off. The active-profiler record path and active replay path were not live-exercised.
- nd_get_profiler: limit 1–20, default 5, returns the log tail only. nd_read_log_tail: limit 1–100, default 20; it reads the whole log internally, returns a bounded tail, reports line_count/returned/truncated/clipped and treats an ending newline as no extra line.
- After any timeout, re-read state. Do not retry in a loop.

## Guards and recovery

- not_in_run: the run ended. Do not keep calling controls; go back to the lobby stairs (or stop). get_inventory/get_state/get_view return in_run:false; plan_path returns reachable:false/reason not_in_run; move_to/use_bomb/run_steps/step give safe tool errors.
- not_paused: only nd_step/run_steps/use_bomb need a paused state. Call nd_pause {} and re-read. Do not hand-edit turn fields.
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
- Keep whitelist/config untouched; the Storage permission is a user prerequisite. Report only observed results and clearly mark unverified branches: out_of_bounds, stopped:true run_steps rejection and >8-step cap refusal are unit/source-only, not live. The 27 v0.3.0 API-family tools are source-reviewed and synthetic-fixture tested only, not live-tested. All nine v0.4.0 diagnostic methods were live-called after two fix rounds in a paused local run; profiler was empty (logging off) and replay was inactive, so those deeper branches remain source/unit evidence.

---

Next: [Mailbox protocol](mailbox-protocol.md) · [v0.3.0 API families](v03-tool-families.md) · [v0.4.0 diagnostics](v04-tool-families.md) · [Chinese playbook](agent-playbook.zh-CN.md) · [README](../README.md)
