# NecroMCP v0.4.0 — read-only diagnostics reference

> **Historical snapshot (v0.4.0).** Counts and diagnostics below describe that release. The current v0.5.0 surface has 51 tools and 91 tests; see [view, actions and DebugCommand tools](v05-tool-families.md) and [CHANGELOGS.md](../CHANGELOGS.md).

**English** · [简体中文](v04-tool-families.zh-CN.md) · [README](../README.md) · [Agent playbook](agent-playbook.md) · [Mailbox protocol](mailbox-protocol.md) · [Docs index](README.md)

This page documents the **nine read-only diagnostics added in NecroMCP v0.4.0**. They join the 14 core run-control tools and the 27 v0.3.0 API-family tools, giving **50 nd_* MCP tools** in total. The external tool name is nd_ + the bare mailbox method name (for example nd_get_debug_state → get_debug_state). It is still mailbox protocol version 1 with the same JSON-RPC, envelope and timeout rules.

> **Evidence boundary.** All nine bridge methods were called live on 2026-12-19 in a paused, restored local single-player run (game v4.2.1-b5713). Two live-test → fix rounds repaired three shape defects (below). The 87 standard-library tests pass. The profiler log was empty because performance logging was off, replay state was observed only while inactive, and unusual availability paths remain source/unit-checked. This page does not claim multiplayer, online, anti-cheat or replay-safety guarantees.

## At a glance

| Count | Meaning |
|---|---|
| 50 | total MCP tools in v0.4.0 (14 core + 27 API-family + 9 diagnostics) |
| 40 | tools annotated readOnlyHint:true (the nine new ones are all read-only) |
| 9 | new diagnostic methods: no arguments except the two bounded tails |
| 0 | new state-changing controls, request types or wire files |

## Shared contract and safety boundary

- **Getters only.** Every handler reads only the public getters listed below. There is no debug-command execution, Lua evaluation, console-open/close, overlay setter, profiler start/stop/clear, window focus change, input injection, rollback/resync request, replay load or log edit.
- **No configuration changes.** The flags are reported, not changed. nd_get_debug_state saying debug_console.enabled:true only reports a gate; it does not mean a console is open.
- **Bounded output.** Text is clipped and counts are explicit. profiler recent is the last limit of the log; lines is the last limit of the log file. Optional fields are omitted when a getter is unavailable or nil; absence is not a promise about the feature.
- **A snapshot is not a lock.** Window, input, sync and state-control flags can change between any two calls.
- **Local validation first.** Every schema has additionalProperties:false. Unknown arguments and wrong types fail before a mailbox request. After any timeout, re-read state instead of resending blindly.
- **Readable but not cheap.** read_log_tail calls the game helper that reads the whole log text, then returns only the tail. On very large logs that call is proportional to the whole file.

## 1 · Debug, error, overlay and perf gates — nd_get_debug_state

No arguments. Returns five nested groups of flags:

- debug_console: enabled (DebugEval.isEnabled), evaluator_enabled (system.debug.Evaluator.isEnabled). They are reported separately because the console is gated by both.
- overlay: enabled (isOverlayEnabled), mode (getOverlayMode), count (getOverlayCount).
- performance: enabled (system.debug.Performance.isEnabled), lua_jit_profiler_running (isLuaJITProfilerRunning).
- profiler: active (isActive), log_limit_reached (isLogLimitReached).
- errors: has_error (Errors.hasError), has_load_time_errors, has_only_execution_errors, has_blocking_error (ErrorHandler.hasBlockingError), and error_mods — up to 30 sorted names, each clipped to 120 characters. The list is [] when the getter returns no table, not a claim that no error exists.

Live observation at the paused restored run: debug_console {enabled:true, evaluator_enabled:true}, overlay {enabled:false, mode:1, count:12}, performance {enabled:false, lua_jit_profiler_running:false}, profiler {active:false, log_limit_reached:false}, errors all false with error_mods:[].

Does not call DebugCommands, evaluator.runScript, overlay setters, Errors.collectErrors or any mutator.

## 2 · Performance and profiler log

### nd_get_performance — no arguments

- enabled, lua_jit_profiler_running
- framerate, total_frame_time, tick_time, render_time, target_time (the game returns these as numbers; time values are in seconds)
- memory_usage: a bounded scalar map (live: {Lua: bytes}; the getter calls collectgarbage(count) as a measurement)
- system_ram: a bounded scalar map (live keys: totalRAM, freeRAM, bufferRAM, sharedRAM, totalSwap, freeSwap)
- render_performance: a named map built from the engine's alternating label/value array. Live map has 23 names: cpuTimeFrame, cpuTime, gpuTime, waitRender, waitSubmit, numDraw, maxGpuLatency, gpuFrameNum, numDynamicIndexBuffers, numDynamicVertexBuffers, numFrameBuffers, numIndexBuffers, numTextures, numVertexBuffers, textureMemoryUsed, rtMemoryUsed, numTriangles, gpuMemoryMax, gpuMemoryUsed, maxEncoders, encTime, height, width.

The render_performance map is decoded by pairing rawRender[i] (label) with rawRender[i+1] (value), up to 48 pairs. It is not an array of numeric-indexed objects. It only reports values when the raw table exists.

### nd_get_profiler — optional limit 1–20, default 5

Returns active, log_limit_reached, log_count, sample_count, number_count, truncated and recent.

- recent contains the last limit entries, in log order. A numeric log entry becomes {kind:"frame_time", value:<finite number>}. A table entry becomes {kind:"sample", times?:{tick,sleep,render,total}, vm_preview?:string (≤240 chars), index?:number}. Anything else becomes {kind:"other"}.
- truncated is true when log_count > limit. sample_count and number_count are counted over the whole log, not only the tail.
- Does not start, stop, clear or mutate the profiler. If profiling is off, expect log_count:0 and recent:[] (as observed live); that is a valid inactive answer, not proof the reader has sampled real records. Active-record parsing remains source/unit reviewed only.

## 3 · State-control permission flags — nd_get_state_control

No arguments. Copies six booleans from the game's state-control object: start_allowed (isStartAllowed), pause_allowed (isPauseAllowed), seek_allowed (isSeekAllowed), restart_allowed (isRestartAllowed), enter_lobby_allowed (isEnterLobbyAllowed), change_level_allowed (isChangeLevelAllowed); plus cooldown_active (isCooldownActive).

They are permission predicates (for example host checks in the source), not commands and not promises that a transition will succeed. Live paused run: all six true, cooldown_active:false. This tool never starts, stops, seeks, restarts or changes anything.

## 4 · Window and input state

### nd_get_window_state — no arguments

Booleans focused, minimized, maximized, fullscreen, system_ui_visible; numbers width, height, view_width, view_height, framerate_limit. Live: 1280×720 window, view 1137.777…×640, limit 120. Before the CUA window show, minimized:true and focused:false matched the really minimized window; immediately after show, focused:true and minimized:false. view_width can be fractional. Does not move, resize, minimize, maximize, focus or change framerate_limit.

### nd_get_input_state — no arguments

- held_keys and pressed_keys: sorted arrays of the key names from the input frame, each bounded to 32 and clipped. pressed_keys is the frame's transient press set and can be empty when a call arrives a few frames after the press.
- frame_index: input frame number.
- any_key_pressed: true when the game's anyKeyPressed() flag is true; otherwise derived from whether pressed_keys is non-empty. The raw getter returns nil on most frames in the live snapshot, so this derivation is intentional.
- on_screen_keyboard_visible, when the getter returns a boolean.

Live check: while Up was held for 120 ms, held_keys:["up"], pressed_keys:[], any_key_pressed:false; after release, [],[],false. A separately held Shift did not appear in held_keys; treat this as the game's input-frame snapshot, not a full keyboard state dump. No input is injected.

## 5 · Sync, rollback and replay state

### nd_get_sync_state — no arguments

- action_buffer: latest_turn_id for the local player (only when playerList.getLocalPlayerID() is finite), target_turn_id (−1 live), next_buffer_id, current_buffer_id, rollback_pending, sequence_sync_active, sequence_sync_complete, participant_player_ids (numeric ids, ≤16).
- rollback: oldest_stored_turn_id, minimum_turn_id.
- synchronizer: game_state_synced, deferred_resync_pending, and optional desync_notification (a bounded scalar tree; omitted when the getter is nil).

Live: current_buffer_id 3, next_buffer_id 4, latest_turn_id 249, target_turn_id −1, participants [1], rollback false/false/false; oldest_stored_turn_id 1, minimum_turn_id 0; game_state_synced true, deferred_resync_pending false. All read calls; no rollback, resync or state mutation is offered.

### nd_get_replay_state — no arguments

Booleans ready, active, lingering, level_transition_pending, auto_start_pending, target_level_reached, auto_skip; numeric player_count, and when their getters return finite numbers: level_count, next_level, auto_skip_target_level. Live while no replay was active: player_count 0 and all flags false; the optional level fields were omitted because their getters returned nil. Never starts, seeks, loads or ends a replay.

## 6 · Bounded game-log tail — nd_read_log_tail

Optional limit 1–100, default 20. Reads the same log text as system.debug.DebugUtilities.getLogFileContent(), strips a CR before each newline, and returns:

- line_count — total number of lines after the trailing newline is not counted as an extra line;
- returned — number of entries in lines;
- truncated — first line returned is after line 1;
- clipped — true if any returned line was clipped to 500 characters;
- lines — [{number: 1-based line number, text: up to 500 characters, clipped: this line was truncated}].

Live after the fix: limit 3 → line_count 81, returned 3, truncated true, lines numbered 79–81; limit 10 → line_count 92, returned 10, last line numbered 92. No log clearing, writing, opening or filtering tool is added. The tail still reflects whatever game logging is enabled.

## What two live-test → fix rounds changed

| Round | Live observation | Fix |
|---|---|---|
| 1 | nd_get_performance.render_performance came back as a numeric-key object because the raw getter is an alternating label/value array. | Pair every two entries into a named map; cap 48 fields. 23 named live fields afterwards. |
| 1 | nd_get_input_state omitted any_key_pressed because input.anyKeyPressed() returned nil in ordinary frames. | Keep true when the getter is true; otherwise derive from #pressed_keys > 0; always provide the field when pressed_keys exists. |
| 2 | nd_read_log_tail lacked the documented returned field and counted the trailing newline as an empty line. | Add returned = #lines and drop the final empty element before numbering and truncation. |

After the fixes all nine methods again returned status ok in the live local run. The six other methods (debug state, profiler, state control, window state, sync state, replay state) were unchanged by the second round.

## Arguments and errors

There are no arguments for get_debug_state, get_performance, get_state_control, get_window_state, get_input_state, get_sync_state, get_replay_state. Each rejects any property with invalid_arguments:. get_profiler accepts only limit (integer 1–20, default 5). read_log_tail accepts only limit (integer 1–100, default 20). The Python validators reject non-integers, booleans used as numbers, missing defaults out of range and extra properties. At mailbox level, an unavailable module is api_unavailable; invalid calls are invalid_params. Look at the structured error code and re-read state; do not retry in a loop.

## Source of truth

- [../necrodancer_mcp/v04_tools.py](../necrodancer_mcp/v04_tools.py) — names, descriptions, argument schemas, limits and annotations.
- [../deliverable/NecroMCP/scripts/necromcp/v04_readers.lua](../deliverable/NecroMCP/scripts/necromcp/v04_readers.lua) — the nine getter-only handlers and shape/cap rules after the live fixes.
- [../deliverable/NecroMCP/scripts/main.lua](../deliverable/NecroMCP/scripts/main.lua) — module merge (v03.handlers plus v04.handlers) and the single tick registration.
- [../tests/test_phase24_v04_contract.py](../tests/test_phase24_v04_contract.py) — contract, validation, read-only annotation and shape assertions.
- [mailbox-protocol.md](mailbox-protocol.md) — Phase 24 addendum, wire-level summary. Local research evidence is private maintenance material, not shipped.
