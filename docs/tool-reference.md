# NecroMCP tool reference

This is the single maintained reference for all **84** current `nd_*` MCP tools. The CLI default profile `standard` advertises 50 of them; `minimal` advertises 23 and `full` advertises all 84. Profile selection is described in the [README](../README.md#tool-profiles--50-tools-by-default). Tools outside the active profile are rejected by `tools/call`. Tool descriptions, argument names and annotations below are generated from the live `necrodancer_mcp` tool registry; the Lua / mailbox ground truth is in [the mailbox protocol](mailbox-protocol.md). Update this file in the same change whenever a tool contract changes. Release history lives only in [CHANGELOGS.md](../CHANGELOGS.md).

> Scope: local single-player only. Tested game snapshot v4.2.1-b5713 / Synchrony 4.2.1. Read-only means no game state is changed; state-changing tools are called out below. ⚠ marks tools that deserve extra care. The full surface requires the 15 privileged modules listed in the [README Runtime permissions](../README.md) section; all live evidence was collected with a wildcard whitelist, not a stock config.

## Core run-control, observation and planning (13)

### `nd_get_state` — Get NecroDancer state

Read a snapshot of the active local NecroDancer run: player/entity ids, health, tile position, level, and turn. Returns {in_run:false} outside a run. Read-only; no game state is changed.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_act` — Submit one normal NecroDancer player action

Submit one action through NecroDancer's normal player Input.add path. action accepts an orthogonal direction (up, down, left, right) or a named Action.Special token: wait (Idle), bomb, item_1, item_2, spell_1, spell_2, throw. direction remains a legacy alias for the four directions. action_id accepts any registration id from the live Action.Special enum, including third-party mods (call nd_list_custom_actions first). Returns accepted:true, or accepted:false with reason input_blocked or input_rejected; acceptance does not guarantee the action succeeds. Call nd_get_state afterward. This never writes position, health, enemies, or turn state directly.

**Arguments:**
- `action` (string, optional) — One lowercase action token. Use game knowledge to pick a special action.
- `direction` (string, optional) — Legacy alias for the four movement directions; use action for new code.
- `action_id` (integer, optional) — A live Action.Special enum registration id from nd_list_custom_actions; use for third-party mod action ids.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_pause` — Pause NecroDancer

Pause the current local single-player run through NecroDancer's normal state-control path. Returns {paused:true}; an already paused game is a no-op success. No position or other game data is written. Use nd_get_state or nd_step afterward.

**Arguments:** none.

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_resume` — Resume NecroDancer

Resume a paused local single-player run through NecroDancer's normal state-control path, without a beat count-in. Returns {paused:false}. An already unpaused run is a no-op success when input is clear.

**Arguments:** none.

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_step` — Take one pause-safe NecroDancer action step

Requires an already paused local single-player run. Accepts exactly one of direction (eight directions plus wait), action (named Action token, including diagonals, special item/spell/bomb/throw tokens) or action_id (integer Direction/Special value, e.g. from nd_list_enum). Unpauses via normal state control, submits one gameInput.add, waits for the normal turn and re-pauses before returning. Success is {accepted:true,paused:true,outcome:{...}}; outcome carries the action, scheduled and observed turn ids, before/after light state and numeric hp/position deltas. It is a state delta, not a guarantee of the game's internal Action.Result enum. A rejected input returns accepted:false, reason input_rejected, paused:true. Never writes position, health, enemies, or turn state directly.

**Arguments:**
- `direction` (string, optional) — Legacy direction/ wait token (now also diagonals).
- `action` (string, optional) — Named Action token including diagonals and Special tokens.
- `action_id` (integer, optional) — Registered Action.Direction or Action.Special value from nd_list_enums/nd_get_enum (validated in-game).

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_get_view` — Read the local NecroDancer view

Read-only, local single-player view for inspection. Outside a run it returns {in_run:false}; in a run it returns the get_state fields plus a local tile grid (default radius 4; optional radius 1-8; +x right, +y down), nearby visible entities other than the primary player, counters, inventory/equipment names and truncation flags. Optional include=[...] chooses any non-empty subset of tiles, entities, resources to omit other large payload groups. Tile coverage is perception-gated and may contain unknown cells; this is not an omniscient world dump. Never changes game state.

**Arguments:**
- `radius` (integer, optional) — 
- `include` (array, optional) — 

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_run_steps` — Run a short pause-safe NecroDancer step sequence

Requires a paused local single-player run. Runs 1-16 token sequence steps from the same pause-safe state machine as nd_step: up, down, left, right, diagonals or wait. It submits at most one normal Input.add per token, stops at the first rejection/error, does not retry, and leaves the game paused with a fresh final_state. Returns requested, attempted, completed, stopped (plus stopped_at when stopped), per-step results, and final_state. Accepted input does not by itself guarantee a move. Never writes game fields directly.

**Arguments:**
- `actions` (array, required) — 1-16 lowercase step tokens in execution order.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_get_settings` — Read allowlisted NecroDancer settings

Read-only. Works in lobby or run. Returns the fixed writable list (music_volume, sound_volume, vsync) and four allowlisted settings: music_volume, sound_volume, framerate_limit, vsync. No config file or arbitrary setting keys are exposed.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_set_setting` — Set one allowlisted NecroDancer setting

Set one of the explicit allowlisted user settings using the game's settings API and save user options: music_volume or sound_volume (each a finite number in [0,1] on the 0.05 grid; source-verified same percent setting), or vsync (boolean, a source-verified CHOICE with false/true choices). Returns the previous value and verified readback. Other names, arbitrary keys, wrong types, off-grid/range values and extra fields are rejected locally before any mailbox write.

**Arguments:**
- `name` (string, required) — 
- `value` (number|boolean, required) — A finite number in [0,1] on the 0.05 grid for music_volume/sound_volume, or a JSON boolean for vsync.

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_plan_path` — Plan a floor-only NecroDancer path

Read-only. Fetch a fresh get_view and compute a shortest orthogonal BFS path from the current player to target (x,y) inside that 9x9 view. Only tiles whose kind is exactly floor may be traversed (never unknown, out_of_bounds, wall_or_obstacle, hazard, or item). Returns in_run, reachable, start, target, path records {x,y,direction}, directions for run_steps, steps, and observed_turn_id; unreachable gives reachable:false and a reason. Empty path is valid for the current tile. Entities are not used for safety decisions. No hidden map or input; never changes state.

**Arguments:**
- `x` (integer, required) — Target tile x in the current view.
- `y` (integer, required) — Target tile y in the current view.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_move_to` — Move to one visible floor tile safely

For a paused local single-player run: fetch fresh get_view, plan a shortest floor-only path to (x,y), require length <= 8, then submit EXACTLY that direction list once through nd_run_steps (same pause-safe state machine). Returns the plan, per-step results, final_state, and reached computed from the actual post-call state. Stops with reached:false if any step rejects/errors or the final coordinate differs. Unreachable/unknown/non-floor targets or a too-long path return a structured error before any input. No replan, resend, or retry; a timeout is ambiguous and the caller must re-read get_view. A fresh view is frozen for this plan: world changes while unpaused can invalidate it, and floor is not claimed safe.

**Arguments:**
- `x` (integer, required) — Target tile x in the current view.
- `y` (integer, required) — Target tile y in the current view.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_get_inventory` — Read NecroDancer inventory and equipment details

Read-only. Outside a run returns {in_run:false}. Inside a run returns player_id/entity_id, inventory items in the game array order, equipment items, alphabetically sorted inventory slots with item_ids, stack quantity only when the game exposes itemStack.quantity (not inferred), optional slot/equipped links, optional gold/diamonds counters, totals, and bounded truncation flags. Missing item/equipment components yield empty arrays. Does not invent charges or other game state.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_known_map` — Read the process-local get_view observation cache

Read-only server-local memory, no mailbox call. Returns tiles and counts accumulated only from non-unknown tiles of validated get_view results, plus frontier hints and metadata. authoritative is always false: this is a stale, bounded observation cache, not a map and not a safety guarantee. plan_path never reads it. Cache clears when get_view reports out-of-run, or when level/floor/zone changes or the turn ID rewinds.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._


## API-family tools — music, session, stats, mods and world data (27)

### `nd_get_music` — Read current music state

Read-only. Works in menu or run. Returns a scalar-safe snapshot of the current soundtrack: active flag, whitelisted track parameters, layer count and up to 32 layers (type mask/name, volume, time offset, file basename), current/raw music time, length, looping, pitch, volume and fade flags. Never returns audio handles, filters, beatmaps or raw tables; never calls soundtrack.getTrack (a selector). When no track is active returns {in_run,active:false}.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_beat` — Read the local beat-timing snapshot

Read-only in-run snapshot for the local player from the existing Beatmap instance: current/music beat, fraction, thresholds/times, early/late/overdue flags, rhythm flags, public counters and audio latency/drift. Outside a run returns {in_run:false} and does not lazily create a beatmap. A snapshot is not a guarantee that a future input is in the beat window.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_time_scale` — Read current time-scale state

Read-only in-run snapshot of necro.audio.TimeScale: current scale (second return of getTimeAndScale at the raw music time), room tempo multiplier, region count and up to 16 copied scalar regions, plus scale point count. Infinite region duration is returned as duration_s:null with infinite:true. Never returns live region tables or calls any scale mutator.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_autosave` — Read autosave predicates

Read-only. Returns the AutoSave mode name and whitelisted boolean predicates: saved_session_available (cloud-only check), restore_pending, suspend_pending, loading, current_session_savable, current_session_corrupted. Never loads, saves, backs up or deletes a session.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_cutscene` — Read cutscene state

Read-only snapshot: active, name, playing, pending, finished, duration, playback_time and fade_factor (nil values become null). Works in menu or run; no selectors are fired.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_skip_cutscene` — Skip the currently active cutscene (guarded)

Control: in local single-player only, when a cutscene is active and not finished. Calls the no-argument cutscene.skip() and returns {requested:true}; poll nd_get_cutscene to verify. Rejects otherwise with not_local_single_player or no_active_cutscene. No scene argument or playback seek is accepted.

**Arguments:** none.

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=false, openWorldHint=false._

### `nd_get_character_select` — Read character-selector state

Read-only. Returns open, selected_character, preferred_character and spectating (nullable strings plus booleans). Never opens/closes the selector or writes the preferred character.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_chat` — Read chatbox state and recent chat history

Read-only. Returns visible, chatbox_open, blocking_input, count, history (game order) up to the requested limit (default 20), truncated. Each record has at most name, text (capped), player_id, turn_id and badge name. Never opens the chatbox or sends chat. In local single-player chat history is normally hidden/empty.

**Arguments:**
- `limit` (integer, optional) — Maximum number of records to return (1-50).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_blocklist` — Read the client blocklist

Read-only. Returns count, blocked records (platform_id, name, timestamp, native_id; bounded and capped) and truncated. No add/remove operations exist in this tool.

**Arguments:**
- `limit` (integer, optional) — Maximum number of records to return (1-200).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_session` — Read unified game/session/client/server context

Read-only snapshot that works in menu, lobby, local single-player and network contexts. Returns nested whitelists: game phase flags, session mode/run ids/count, client connection flags/socket type, server socket state, local_single_player flags, local player ids/coop count, session metadata (only public sync fields), room scalar attributes and optional season info. No secrets or raw attribute dumps.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_players` — List current-room players with safe fields

Read-only. Iterates the current player list and returns local_player_id, host_player_id and bounded player records: player_id, name, connected, logged_in, is_host, is_local, is_ready, is_spectating, character, local_coop_parent_id, local_coop_number, controller_id and latency_ms (null when unavailable). Disconnected players are excluded unless include_disconnected is true; no raw attributes.

**Arguments:**
- `include_disconnected` (boolean, optional) — Include disconnected players (default false).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_instance` — Read this window's multi-instance identity

Read-only. Reports multi_window_supported, is_duplicate, duplicate_index, is_embedded, parent_player_id, session_uid, single_player_active and client/server socket type names. Multi-instance is for offline local multiplayer testing via Shift+F5 debug; no window lifecycle mutation.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_set_local_coop_count` — Request a local co-op player count (lobby only)

Guarded local single-player lobby control. Requires count (integer 1-4) and rejects online, duplicate-window or mid-run states. Returns requested, before, dispatched and already_at_count when equal. The request is asynchronous: poll nd_get_session.local_player.local_player_count; never retry blindly. A mid-run increase only adds a spectator, so it is rejected here.

**Arguments:**
- `count` (integer, required) — Requested local co-op player count (1-4; game limit may be lower).

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=false, openWorldHint=false._

### `nd_get_leaderboard_summary` — Read leaderboard context and cached scores

Read-only. Returns available, character, up to 32 targets from LeaderboardContext.getTargets (id, name, ranking mode, flags, cached score, optional decoded speedrun time/deathless streak), truncated and failure. Optional character must be a playable character type; without it the mode context is unchanged. Never submits, updates or saves leaderboard data.

**Arguments:**
- `character` (string, optional) — Optional playable character type name; must exactly match a value from getPlayableCharacterTypes().

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_personal_stats` — Read personal statistics

Read-only. For each playable character return its name plus raw D/T/W PersonalStats.get values as depth_clear, speedrun_time and deathless_wins (null when absent). T and W labels are raw storage keys, not claims of seconds or current streak. No setters or online updateMode.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_replays` — List local replay archive metadata

Read-only. Returns categories, total_files, truncated and up to limit (default 20) replay header metadata from Replay.list()/parseFile(): filename, index, timestamp, version and whitelisted context fields (game_mode, characters, victory, zone, floor, duration, score). Never loads, saves, favorites or deletes; never reads .data payloads.

**Arguments:**
- `limit` (integer, optional) — Maximum number of records to return (1-50).
- `category` (string, optional) — Optional category exactly from Replay.listCategories(); omit for all.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_dungeons` — List local custom dungeon headers

Read-only. Returns total, truncated and up to limit (default 20) dungeon headers including name, title, has_custom_rules, multiplayer and whitelisted local workshop metadata. Uses DungeonFile.list and header-only loadFromStorage(name,false); corrupt entries are marked unreadable. Never writes, deletes, uploads or screenshots.

**Arguments:**
- `limit` (integer, optional) — Maximum number of records to return (1-50).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_win_streak` — Read local win streak state

Read-only. Returns active, leaderboard_id, is_local, streak, valid, warning and lobby_grace from the public WinStreak getters, or available:false when lazy platform-save data is not ready. Never writes platform save data or triggers events.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_languages` — List localization languages

Read-only. Returns selected (raw session translation id or null), loaded language id, and a bounded list of languages with id, builtin, name, iso, author and current. The list wraps Translation.list() plus synthetic built-in en_US. include_metadata defaults true. Never changes language or reloads assets.

**Arguments:**
- `include_metadata` (boolean, optional) — Include optional name/iso/author metadata (default true).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_translate` — Look up localization strings in the loaded language

Read-only. Looks up 1-20 keys (each nonempty, at most 200 chars) with Localization.get(key,nil) in the currently loaded language. Returns loaded and matching results: key, text (null if missing, capped and flagged truncated at 1000 chars). Does not format placeholders or accept a language parameter.

**Arguments:**
- `keys` (array, required) — Localization keys to look up.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_menu` — Read the current menu and a safe entry slice

Read-only. Returns open:false when no menu is open; otherwise current/non_popup/popup names, selection index, selected_id, scalar selected_label, text_entry_active, mouse_control_active, system_ui_pending, count and a page of entries (index, id, label only if scalar string, disabled/selectable only when explicitly false). Never invokes entry callbacks or changes menu state.

**Arguments:**
- `include_entries` (boolean, optional) — Include a page of entries (default true).
- `offset` (integer, optional) — Zero-based offset into the bounded listing.
- `limit` (integer, optional) — Entry page size (default 20).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_mods` — List mods via the public Mods facade

Read-only. scope loaded|all|unloaded (default loaded), optional query filters name/display_name, offset >=0, limit 1-50 (default 20). Returns scope, total (before paging), loaded_count, pending_changes, mods (name, display_name, version, package, priority, activated) and optional asset_mods names. No load/unload/priority/apply changes or updateModList call.

**Arguments:**
- `scope` (string, optional) — Which public Mods list to read (default loaded).
- `query` (string, optional) — Optional case-insensitive name/display-name filter (max 100 chars).
- `offset` (integer, optional) — Zero-based offset into the bounded listing.
- `limit` (integer, optional) — Maximum number of records to return (1-50).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_mod` — Read one mod's public metadata

Read-only. Returns found:false for an unknown name, otherwise a whitelist of public Mods metadata: loaded, activated, priority, version, package, display_name, namespace, author, description (capped), synchrony_version, tags and dependency/dependee names. No paths, arbitrary info tables or load/unload actions.

**Arguments:**
- `name` (string, required) — Exact mod name from nd_list_mods.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_content_availability` — Read DLC and Synchrony availability snapshot

Read-only, cached GameDLC getters. Returns items in fixed order (Amplified, Coldsteel, Goldman, Rift, Synchrony) with id/title/installed/owned/purchasable/loaded, plus derived amplified/synchrony availability and texture flags. Values are a session snapshot, not a live store check; no network calls.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_level_info` — Read current-level details

Read-only. In a run returns whitelisted CurrentLevel scalars: number, zone, depth, floor, loop_id, name, music, boss_type, seed, sequential_number and boolean predicates (is_regular_floor, is_boss, is_final, is_run_final, is_loop_final, is_safe, is_procedural). Outside a run returns {in_run:false}. Never returns mode objects or player options.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_level_plan` — Page the current run's level sequence

Read-only. Requires an in-game level sequence; returns available, loop_id, total, offset, limit, truncated and a bounded page of whitelisted plan entries (number,type,zone,depth,floor,boss,loop_id,is_final,is_loop_final,seed,mode_id); never runState, player options or raw entries. Snapshot can grow while planning is active.

**Arguments:**
- `offset` (integer, optional) — Zero-based offset into the bounded listing.
- `limit` (integer, optional) — Plan page size (default 20).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_run_summary` — Read a pending/decisive/final run summary

Read-only. scope pending (default), decisive or final; absent summary returns {available:false,scope}. Otherwise whitelisted scalars: scope, level, turn_id, victory, duration_seconds, score, optional killer_name/killer_type, player_id. Never dismisses, shows or mutates screens; exact lifecycle timing is source-reviewed only.

**Arguments:**
- `scope` (string, optional) — Which RunSummary getter to read (default pending).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._


## Read-only diagnostics (9)

### `nd_get_debug_state` — Read debug/error gates and counters

Read-only snapshot of debug-related gates and counters: debug console evaluation enabled (DebugEval.isEnabled), evaluator enabled, debug overlay enabled/mode/count, performance enabled, LuaJIT profiler running, tick profiler active and log-limit-reached, Errors hasError/hasLoadTimeErrors/hasOnlyExecutionErrors, ErrorHandler.hasBlockingError, and the in-memory error_mods list (up to 30 names). Never opens the console, runs Lua, changes overlays, calls error collection, or writes anything. A missing getter is omitted.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_performance` — Read performance counters

Read-only snapshot of system.debug.Performance: enabled, lua_jit_profiler_running, framerate, total_frame_time, tick_time, render_time, target_time, plus scalar-copied memory_usage (Lua plus engine providers), system_ram and render_performance maps. Values are raw getter units and are not normalized. Never enables performance, starts a profiler, triggers GC, or calls any setter.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_profiler` — Read a bounded profiler log page

Read-only page from the existing system.debug.Profiler tick log: active, log_limit_reached, log_count, sample_count, number_count, truncated, and recent records (most recent last). limit is 1-20 (default 5). A numeric record is kind=frame_time with value; a table record is kind=sample with scalar times (tick, sleep, render, total) and a 240-char vm_preview when present. Never starts/stops/clears the profiler and never modifies its log or threshold.

**Arguments:**
- `limit` (integer, optional) — Maximum number of recent records to return (1-20).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_state_control` — Read state-control permissions and cooldown

Read-only booleans from necro.client.StateControl: start_allowed, pause_allowed, seek_allowed, restart_allowed, enter_lobby_allowed, change_level_allowed and cooldown_active. Reports permission only; never changes a game state.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_window_state` — Read window focus and view state

Read-only window snapshot: focused, minimized, maximized, fullscreen, system_ui_visible, width, height, view_width, view_height and framerate_limit. Useful when diagnosing input/focus after window changes. Never resizes, refocuses, sets fullscreen, VSync or framerate.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_input_state` — Read the current input frame

Read-only snapshot of system.game.Input: held_keys and pressed_keys (sorted strings, up to 32 each), frame_index, any_key_pressed if the getter returns a scalar, and on_screen_keyboard_visible. Never injects or suppresses input and never opens a text entry.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_sync_state` — Read action-buffer, rollback and sync diagnostics

Read-only diagnostic snapshot. action_buffer: latest_turn_id (when the local player id is available), target_turn_id, next_buffer_id, current_buffer_id, rollback_pending, sequence_sync_active, sequence_sync_complete, participant_player_ids. rollback: oldest_stored_turn_id, minimum_turn_id. synchronizer: game_state_synced, deferred_resync_pending, optional desync_notification. Never requests rollback, resynchronizes, checks or modifies state.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_replay_state` — Read ReplayPlayer status

Read-only ReplayPlayer status: ready, active, lingering, level_transition_pending, auto_start_pending, target_level_reached, auto_skip, level_count, player_count, next_level and auto_skip_target_level. Does not return replay payload data and never prepares, skips, seeks, loads or saves a replay.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_read_log_tail` — Read the tail of the game log

Read the tail of the game log via the read-only system.debug.DebugUtilities.getLogFileContent getter. limit is 1-100 lines (default 20); returns line_count, returned, truncated, clipped and lines with {number, text (at most 500 characters), clipped}. The helper reads the whole log internally, but only this bounded tail is returned. Never edits, clears, rotates or opens a log file.

**Arguments:**
- `limit` (integer, optional) — Maximum number of recent records to return (1-100).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._


## DebugCommand tools (gated, state-changing) (2)

### `nd_list_debug_commands` — List registered NecroDancer DebugCommands

Read-only catalogue of entries in necro.debug.DebugCommands.commands (the registry used by the in-game Lua console), with safe parameter-name hints from DebugUtilities.getParameterNames when available. Does not run a command. Commands registered only via event.debugCommand are callable by name but may not be enumerable in this table.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_run_debug_command` — Run one NecroDancer DebugCommand

Run one command from necro.debug.DebugCommands.commands by name with an optional JSON args array (0-16 items). Requires local single-player and the same DebugEval.isEnabled gate as the in-game Lua console; returns debug_console_disabled if gated off. Mirrors the console's leaderboard-disabled session side effect and marks leaderboard_disabled=true. This is a state-changing debugging interface: commands can spawn, change level, modify game state, etc. It is not a general Lua evaluator and returns only a safe scalar preview of a command return value. The caller must verify effects with nd_get_state/nd_get_view/nd_read_log_tail.

**Arguments:**
- `name` (string, required) — Debug command name, e.g. spawn, level, char, timeScale.
- `args` (array, optional) — Optional positional arguments passed unchanged to the command.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._


## Entity/schema, tile, enum, menu, soundtrack, errors and Lua tools (21)

### `nd_list_entity_types` — List entity prototypes

Read-only paginated index of live ECS entity prototypes (type names) known to the current game schema, including mod-provided types. Optional substring query and component filter. Returns matched query count plus total/offset/returned/truncated and type_names (or entries with component_count when schema details are needed; see the result). Use nd_get_entity_schema for one duplicate.

**Arguments:**
- `query` (string, optional) — Case-insensitive substring of the entity type name.
- `component` (string, optional) — Only types that have this component (must be a registered component name).
- `offset` (integer, optional) — Zero-based page offset.
- `limit` (integer, optional) — Page size (1-200).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_entity_schema` — Read an entity prototype's components and fields

Read-only detailed schema for one ECS entity prototype (type_name): components with field names, source-inferred value type, default, mutability, and enum names where known. component narrows to one component; include_fields=false returns component names/counts only. Field type is inferred from runtime normalizers and must be treated as a source-driven heuristic, not a contract.

**Arguments:**
- `type_name` (string, required) — Exact entity type name from nd_list_entity_types.
- `component` (string, optional) — Optional component name to narrow the result.
- `include_fields` (boolean, optional) — Include field descriptors (default true).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_components` — List ECS component definitions

Read-only index of registered ECS component names (ecs.listComponentNames), including mod components. Optional case-insensitive substring query. Use nd_get_component_schema for fields, defaults and mutability.

**Arguments:**
- `query` (string, optional) — Case-insensitive substring of component name.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_component_schema` — Read one ECS component definition

Read-only schema for one registered component: field names, source-inferred value types, defaults, mutability and enum information where available. Types are inferred dynamically from normalizers; this is not a static API contract.

**Arguments:**
- `component` (string, required) — Exact component name from nd_list_components.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_tiles` — List registered tile types

Read-only bounded index of registered tile ids from necro.game.tile.TileTypes.getMaximumTileID/getTileInfo. Optional query and offset/limit. Use nd_get_tile_schema for scalar metadata about one tile id.

**Arguments:**
- `query` (string, optional) — Case-insensitive substring of tile metadata or name.
- `offset` (integer, optional) — Zero-based page offset.
- `limit` (integer, optional) — Page size (1-200).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_tile_schema` — Read metadata for one tile id

Read-only scalar metadata for a registered tile id via TileTypes.getTileInfo: name, tileset and other scalar fields exposed by the 4.2.1 game. This is runtime tile metadata, not a static schema catalog.

**Arguments:**
- `tile_id` (integer, required) — Tile id from nd_list_tiles.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_segments` — Read dynamic map area/segment info

Read-only current level Segment information: segment count and bounds for level segment 0 plus each numbered segment (x, y, width, height). Uses Segment.getCount/getBounds/getSegmentIDAt on demand; outside a run it reports in_run=false. No map is modified.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_enums` — List enum objects discovered in the loaded Lua runtime

Read-only index of enum tables created with enum.sequence/enum.string/enum.bitmask (and compatible enum-like modules) discovered by scanning the loaded module graph. Includes mod-added enum tables. Optional query/include_values/offset/limit; dynamic values may include aliases. Every record includes accepted_names (full name plus unique dotted suffixes usable for nd_get_enum) and preview_values (the first five entries); include_values=true adds the complete values array. Heuristic discovery is bounded and source-reviewed; see nd_get_enum for exact fields.

**Arguments:**
- `query` (string, optional) — Case-insensitive substring matched against enum name.
- `include_values` (boolean, optional) — Include value entries for each enum (default false).
- `offset` (integer, optional) — Zero-based page offset.
- `limit` (integer, optional) — Page size (1-200).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_enum` — Read one enum's values and metadata

Read-only details of one enum discovered by nd_list_enums: kind (sequence/string/bitmask), values, key aliases, pretty names and raw data where available, plus accepted_names (full name and unique suffixes you can pass here). name must exactly match the discovered enum name or be a unique suffix. Includes enum entries registered dynamically by mods.

**Arguments:**
- `name` (string, required) — Enum name or unique suffix from nd_list_enums.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_custom_actions` — List Action.Special actions including mod custom actions

Read-only list of Action.Special enum entries built from its valueList/keyList, including third-party ids registered by mods. Shows action_id, key, built_in versus is_custom, action category and ability flags when readable. Use the shown action_id with nd_act action_id (or the named action tokens for built-ins).

**Arguments:**
- `include_builtin` (boolean, optional) — Include built-in entries as well as custom entries (default true).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_list_soundtracks` — Read soundtrack artists and character mappings

Read-only soundtrack state: artist ids/names, availability, defaults/exclusions, character list and each character's current artist, active/default/vocalist ids, and whether custom music is enabled. Use nd_set_character_soundtrack to change one character's artist.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_set_character_soundtrack` — Set a character's soundtrack artist

Change the soundtrack artist for one playable character through the same soundtrack.setCharacterArtist path used by the in-game Change Soundtrack menu. artist_id must be a listed Soundtrack.Artist id; 0 clears the override (default). Returns previous/changed state. This changes user-visible audio state and may persist in game configuration.

**Arguments:**
- `character` (string, required) — Playable character type from nd_list_soundtracks.
- `artist_id` (integer|null, required) — Artist id from nd_list_soundtracks, or 0/null to clear.

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_attack_flags` — Read dynamic Attack.Flag and FlagGroup values

Read-only dynamic listing of Attack.Flag entries and FlagGroup membership (bitmask-checked memberships where available). Includes mod-added values because it reads the live enum tables, not a fixed allowlist.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_descent_types` — Read dynamic Descent.Type values

Read-only dynamic listing of Descent.Type values (including mod-added entries) from the live enum tables, with key names, numeric ids and available pretty names.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_query_entities` — Query live ECS entities

Read-only query of current live ECS entities (optionally component-derived). Returns bounded records with id/type_name/x/y/hp/max_hp and total/returned/truncated. type_name, substring name query, offset and limit refine the query. Use nd_get_entity with component/include_fields to read one entity's component fields.

**Arguments:**
- `type_name` (string, optional) — Exact entity type name filter.
- `component` (string, optional) — Only entities with this ECS component.
- `query` (string, optional) — Case-insensitive substring of entity.name.
- `offset` (integer, optional) — Zero-based page offset.
- `limit` (integer, optional) — Page size (1-200).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_entity` — Read one live entity's components/fields

Read-only detail for a live ECS entity by numeric id: type_name, position, hp/max_hp if present, and components. By default returns component names only (fast). Pass component to read one component's fields, or include_fields:true to read fields of every component (slow; component is preferred). Values are JSON-safe approximations (tables clipped, functions omitted). Use nd_query_entities to find ids.

**Arguments:**
- `id` (integer, required) — Live entity id from nd_query_entities.
- `component` (string, optional) — Optional component name to inspect only that component.
- `include_fields` (boolean, optional) — Include all component fields when no component is specified. Slow for entities with many components; prefer component.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_tile_at` — Read the tile metadata at one map coordinate

Read-only lookup of the current run tile at integer map x,y: in_bounds, tile_id, name, solid and scalar tile info. Requires a single-player run; outside a run returns {in_run:false}. Coordinates use +x right, +y down.

**Arguments:**
- `x` (integer, required) — Map x coordinate (+x right).
- `y` (integer, required) — Map y coordinate (+y down).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_errors` — Read live Lua error state and event handler problems

Read-only error diagnostics beyond hasError booleans: error_mods, errorLines and executionErrors obtained via std.getfenv on system.debug.Errors, ScriptLoader load errors, and invalid/duplicate handler counts. Does not call collectErrors and does not clear errors. Bounded to 50 records; scalar error strings clipped to 2000 characters.

**Arguments:** none.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_get_event_handlers` — List registered event handlers or one event's handlers

Read-only events registry inspection via Events.getEventTypes/getRegisteredFunctions/getModificationCount. With event returns that event's handlers (name, key, script, mod owner prefix, mod priority, override count) plus handler_count (after filter) and total_handler_count. Without event lists page events with handler counts; query performs a case-insensitive substring match. Optional mod filter (first dotted script prefix) restricts to that owner in both modes. Limited to 200 items per call; mod and game handlers are included by default.

**Arguments:**
- `event` (string, optional) — Exact event name (omit to list events with counts).
- `query` (string, optional) — Case-insensitive event-name substring when listing.
- `offset` (integer, optional) — Zero-based page offset.
- `limit` (integer, optional) — Page size (1-200).
- `mod` (string, optional) — Optional owner prefix: only handlers whose script belongs to this mod (first dotted prefix of script name).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_menu_action` — Control the current NecroDancer menu without a screen

⚠ State-changing menu control: select, activate, left, right, special or back on the CURRENT menu only, using the same entry action callbacks as the UI. Call nd_get_menu first and use its selected_id/entries. select requires exactly one of id or index; other actions use the current selection. Engine menu texts are not fully exposed: get_menu returns entries where the internal menu exposes them. May run whichever action is selected (including transitions); no blind repeated calls.

**Arguments:**
- `action` (string, required) — 
- `id` (string|number, optional) — For select: entry id from nd_get_menu.
- `index` (integer, optional) — For select: 1-based entry index from nd_get_menu.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_run_lua` — ⚠ Execute arbitrary Lua in the game process (sandbox escape)

⚠ WARNING: executes an arbitrary Lua chunk in the game process via core.StandardLibrary.loadstring, deliberately bypassing the normal mod sandbox. Malicious or mistaken code can read or modify client files, corrupt state, crash the game or invalidate a session; it is a local developer escape hatch, not a safe read-only probe. code is a Lua chunk (<=64000 chars); optional args are passed as ...; max_steps counts VM instructions (1000-50000000, default 2000000) and aborts an over-budget chunk. Returns type-tagged JSON-safe values up to 16 returns. It does NOT automatically wait for game ticks. Do not use for routine reads when a typed nd_* tool exists.

**Arguments:**
- `code` (string, required) — Lua chunk body; use return to get values.
- `args` (array, optional) — Optional positional arguments passed as ... to the chunk.
- `max_steps` (integer, optional) — Instruction budget (VM hook); default 2000000.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._


## Scenario, reload and event-trace tools (7)

### `nd_scenario_spawn` — Spawn an entity with the built-in debug command

⚠ State-changing debug helper. Calls the built-in DebugCommands.spawn(entity_type, dx, dy[, attributes]) command: spawn entity_type relative to the local player with integer offsets dx/dy; optional JSON-object attributes are passed through. Requires an active single-player run and an enabled debug console (DebugEval gate); using it disables leaderboard submissions for this session. This is a live scenario/debug command, not a gameplay-safe action. Inspect the result with nd_query_entities or nd_get_view. Prefer typed nd_* tools when they exist.

**Arguments:**
- `entity_type` (string, required) — Exact entity type name, e.g. from nd_list_entity_types.
- `dx` (integer, optional) — Offset from the local player in tiles (+x right), default 0.
- `dy` (integer, optional) — Offset from the local player in tiles (+y down), default 0.
- `attributes` (object, optional) — Optional attributes object passed through to the debug command.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_scenario_goto_level` — Go to a level number with the built-in debug command

⚠ State-changing debug helper. Calls the built-in DebugCommands.level(level_number), which switches immediately to that level number (same as the debug command). Needs an active single-player run and the DebugEval/debug-console gate; using it disables leaderboard submissions for this session. This is not the normal stairs transition. Confirm the new state with nd_get_state.

**Arguments:**
- `level_number` (integer, required) — Integer level number to pass to DebugCommands.level.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_scenario_select_character` — Select a character with the built-in debug command

⚠ State-changing debug helper. Calls the built-in DebugCommands.char(character), which changes the lobby's selected character for the NEXT run (via lobby.setSelectedCharacter); it does not morph the character currently active in a run (nd_get_state.entity_name may remain Cadence). Needs an active single-player run and the DebugEval/debug-console gate; using it disables leaderboard submissions for this session. Pass an exact type name such as Cadence; use nd_list_entity_types to inspect names. Read the lobby selection with nd_get_character_select.

**Arguments:**
- `character` (string, required) — Character entity type name to pass to the built-in char command.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_scenario_set_time_scale` — Set the room time scale with the built-in debug command

⚠ State-changing debug helper. Calls the built-in DebugCommands.timeScale(factor), which sets the current room TEMPO_MULTIPLIER (same as the debug command). 1 is the normal value. Needs the DebugEval/debug-console gate; using it disables leaderboard submissions for this session. Read the current value with nd_get_time_scale.

**Arguments:**
- `factor` (number, required) — Finite time scale factor from 0.05 to 20 (1 = normal).

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_reload_mod` — Reload one unpacked mod without restarting the game

⚠ Calls the same ModLoader.loadMods path the game uses, after marking this unpacked mod reloadPending. Only a currently mounted, non-packaged mod can be reloaded; inside a run the game must be paused (call nd_pause first). Script top-level code re-runs and in-memory mod state resets. This is a developer reload, not transactional: failures are returned in before/after reports and loader_errors, with the game log as the oracle. Stop nd_trace_events first if a trace is active (reload re-registers selectors and clears trace state). Check nd_get_mod_load_report afterwards to confirm that the module is still mounted.

**Arguments:**
- `name` (string, required) — Exact mounted mod name, e.g. NecroMCP or a test mod namespace.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_get_mod_load_report` — Read one mod's current load report

Read-only report for one mod name: mounted/enabled, version, namespace, priority, package flag, path, how many loaded scripts start with its namespace, ScriptLoader load errors (with total), whether its loaded version matches the target list, pending-change flag and a compact ok verdict. Does not change the mod list.

**Arguments:**
- `name` (string, required) — Exact mod name to inspect.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_trace_events` — Bounded in-memory event trace (start/read/stop/clear)

Observe synchronous event handlers without screenshots. action=start wraps the selector fire function for the named events (events omitted = all selector-backed event types; pass up to 64 exact names from nd_get_event_handlers/nd_list_all_events) and keeps the newest max_events 1-1000 records (default 200), summarizing each argument table to bounded depth/value clips plus seq and duration_ms. action=read returns retained records (optional since_seq, limit; default 200 newest). action=clear empties the in-memory buffer; action=stop restores all wrapped fire functions. The trace is advisory in-process state: it adds overhead, may drop older entries (dropped counter), never alters event payloads except for its tiny wrapper, and is lost on mod reload/relaunch. Call stop when finished. Start while a trace is active errors already_active.

**Arguments:**
- `action` (string, required) — Trace operation.
- `events` (array, optional) — For start: exact selector-backed event type names to wrap. Omit to wrap all event types.
- `max_events` (integer, optional) — For start: maximum retained records, default 200.
- `since_seq` (integer, optional) — For read: return records with seq greater than this value.
- `limit` (integer, optional) — For read: maximum newest records to return, default 200.

_Annotations: readOnlyHint=false, destructiveHint=false, idempotentHint=false, openWorldHint=false._


## Animation/sprite contract diagnostics (2)

### `nd_get_animation_contract` — Read one entity type's sprite and animation frame contract

Read-only contract derived from the live merged ECS prototype: sprite texture, cell width/height, spriteSheet.frameX/frameY, and the maximum 1-based frameX/frameY found in animation frames and frame* fields across sprite/animation components. Reports required columns/rows and compares them with gfx.getImageSize(texture) to catch too-small atlases. validation_status is pass, fail, unknown or not_applicable; violations explain mismatches; sources and optional clips show where values came from. Conservative static prototype scan only: does not run animation logic, check timing, directional rows or rendering, so valid does not prove the visual result. For a namespace sweep use nd_validate_sprite_atlas. A live frame index is readable with nd_get_entity component spriteSheet.

**Arguments:**
- `entity_type` (string, required) — Exact entity type name, e.g. from nd_list_entity_types.
- `include_clips` (boolean, optional) — Include compact animation component names/frame counts, default true.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_validate_sprite_atlas` — Validate sprite atlas capacity for one entity type or a namespace query

Read-only batch form for animation-asset validation. Pass exactly one of entity_type or query. With query, scans sprite-bearing entity types whose names contain the substring (case-insensitive), sorted by name, default limit 20 (max 100). Each item has the same conservative fields as nd_get_animation_contract without clips; returns valid_count, invalid_count, all_valid, results and violations. It only compares texture dimensions with scanned maximum frame indices. Dynamic or unreadable values can make a result unknown; unknown is not a pass. A pass is not a guarantee of animation timing or visual quality.

**Arguments:**
- `entity_type` (string, optional) — Validate exactly this entity type.
- `query` (string, optional) — Validate matching sprite-bearing entity types, e.g. a mod namespace prefix.
- `limit` (integer, optional) — For query mode: maximum sorted entity types to check, default 20.

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._


## Snapshot, scenario fixtures and outcome tools (3)

### `nd_get_snapshot` — Read a trimmed full-run snapshot with explicit pagination

Read-only schema_version=necromcp.snapshot.v1 fine-grained snapshot for the active local run. Sections: run (run_id, seed, level_seed, mode_id, level/floor/zone, current_turn_id, beat_counter, paused), player, actors (all live entities with position sorted by id: hp/facing/beat counters plus bounded scalar fields for common state components: ai, aggro, actionDelay, autoCast, charge, grab, apparition, stun, visibility, hasMoved), tiles, and vision. Default returns all sections; include chooses a subset. All coordinates are tile coordinates (+x right, +y down). actor_offset/actor_limit and tile_offset/tile_limit page the large arrays. actor_query filters actor type_name substring (case-insensitive); actor_components selects actor ECS components to read. Missing components are simply omitted (never an error); use nd_get_entity for exact per-component null/errors. This is NOT perception-gated; unlike nd_get_view it reads the whole level.

**Arguments:**
- `include` (array, optional) — Optional non-empty subset of snapshot sections. Default: all five.
- `actor_offset` (integer, optional) — Zero-based actor offset (default 0).
- `actor_limit` (integer, optional) — Maximum actors returned (0-500, default 200).
- `tile_offset` (integer, optional) — Zero-based tile offset in row-major order (default 0).
- `tile_limit` (integer, optional) — Maximum tiles returned (0-1200, default 300).
- `actor_query` (string, optional) — Optional case-insensitive substring filter on type_name.
- `actor_components` (array, optional) — Optional ECS component names to read as scalar fields for each actor (default is a curated state set).

_Annotations: readOnlyHint=true, destructiveHint=false, idempotentHint=true, openWorldHint=false._

### `nd_scenario_apply` — Validate then apply a bounded in-memory scenario fixture

⚠ State-changing debug/scenario helper (no leaderboard or save safety). Requires an active local run and paused state. operations is a non-empty array of 1-128 objects. Supported ops: clear_ai {op, optional type_name} deletes non-player entities with the ai component; delete_entity {id}; spawn_entity {type_name,x,y} absolute tile via Object.spawn; set_actor {id,hp?,max_hp?,facing?,aggro?,revealed?}; set_component {id,component,field,value} for a schema-known scalar field; set_tile {x,y,tile_name} via tile.setType. ALL operations are validated before any mutation (dry_run:true only validates). Operations are checked against the initial state; they cannot reference an entity id created by an earlier spawn. Validation failure leaves state untouched. Runtime errors during apply are returned as internal_error with partial count; no rollback is promised. Returns before/after compact summaries and applied details.

**Arguments:**
- `operations` (array, required) — Operations applied in order after full validation. See description for allowed op fields.
- `dry_run` (boolean, optional) — If true validate and summarize only; default false.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

### `nd_scenario_reset_run` — Schedule an in-place run restart using the current options

⚠ State-changing debug helper. Requires a paused local single-player run. Calls the game's GameSession.restart(0) with the current run options (no seed/character override); the restart is scheduled asynchronously and this returns before it completes. Poll nd_get_state until in_run is true with a fresh low current_turn_id. Dies/losses or external state may change. No arguments.

**Arguments:** none.

_Annotations: readOnlyHint=false, destructiveHint=true, idempotentHint=false, openWorldHint=false._

## Live-evidence boundary

The earlier 51-tool surface is covered in CHANGELOGS and the skill reference. In the v0.6 pass all 21 added tools were called at least once live; in the v0.7 pass the additions were exercised in a paused local single-player run: enum list/get returned accepted_names and preview_values for `Action.Special` and 18 values; event-handler listing filtered `tick` to the one `NecroMCP_necromcpMailboxPoll` handler (82 total); scenario timeScale 1→2→1, spawn Bat (87→88 entities), goto level 2→1 and select_character Melody all executed (select_character changes the lobby’s next-run selection only, not the active Cadence); `nd_trace_events` start/read/since_seq/limit/clear/stop worked with a 20-record ring (dropped counter increased), restored one wrapper and stopped sequence growth. `nd_reload_mod {name:"NecroMCP"}` successfully unmounted and remounted v0.7.0 via the game’s load path; the reply is followed by a confirming nd_get_mod_load_report. Profiler-active, active-replay, malformed platform data and rare branches remain unit/source-reviewed only.

The v0.8 pass live-called both read-only animation diagnostics on the paused local single-player game. nd_get_animation_contract on Skeleton returned validation_status pass after the field-scoped fix (tellAnimation frames 5–8; max_frame_x=8 from clips, required_width=192, 384×56 texture, 16×2 cells; sprite_sheet frame_x=1 frame_y=1). A 27-type Skeleton-family nd_validate_sprite_atlas query returned 26 pass and one conservative candidate failure: Skeleton4 (texture 192×50 gives 8×2 cells; scanned clips need 12×2 / 288×50). Whether that extra clip is reachable in normal play is unresolved and is a lead to investigate, not a confirmed base-game bug. The first live call counted prototype metadata _ids/_defaults as frame values (a false 138); the module was fixed to read only schema fields and to skip underscore keys, then reloaded. The contract is a static metadata check: animation timing, directional rows and visual results remain unverified. nd_get_errors now returns active error_lines/execution_errors only when has_error is true; leftover arrays are separately named stale_error_lines/stale_execution_errors/stale_error_mods and error_lines_stale flags them.



v1.2 live pass (2026-12-21, paused local Bard AllZones run): nd_get_snapshot returned schema_version necromcp.snapshot.v1, 105 actors, bounds 44×40 / 1760 tiles, vision counts (57 visible / 784 lit / 57 both), run_id, seed 1495066460, level_number 1, current_turn_id 2, paused true; include subsets, actor_limit/offset, tile_limit and actor_query worked, and actor_components [health] returned a health map for Bard. actor_count is all positioned actors and actors_pagination.total is the filtered total. A live call initially rejected the default list because guessed components hasActed/canAct do not exist; removing them fixed the default (empty components can serialize as []). nd_scenario_apply dry_run validated one spawn without changing the Bat count; real spawn made Bat id108 at (1,0) (actors 105→106), a two-op call with an invalid delete failed validation without spawning (count stayed 106), delete_entity 108 restored 105. nd_scenario_reset_run returned restart_scheduled then get_state showed turn 2, x0, hp4; then paused. nd_step action wait/right and action_id 1 returned outcome deltas (x0→1 on right) and paused; empty args were rejected. nd_scenario_apply was also invoked through the real stdio MCP server layer. nd_run_lua with max_output_chars 256 on a 500-char return gave output_chars 500 / output_chars_returned 256 / output_truncated true; get_module("necro.game.system.Action") returned a table and json_encode returned a string. Beat counters were 0 for Bard (rhythm ignored), one live observation; Action.Result/requeue/missed-flag are NOT in outcome. The behavior is live-tested but P1 feedback items (wait_until, error handler cleanup, mailbox queue, snapshot restore) remain unimplemented.

See [the agent playbook](agent-playbook.md) for the safe operating loop, and [the mailbox protocol](mailbox-protocol.md) for raw method contracts.
