# NecroMCP v0.3.0 — API-family tool reference

> **Historical snapshot (v0.3.0).** Counts and the not-live-tested evidence statement below describe that release. The later v0.5.0 surface has 51 tools and 91 tests; see [view, actions and DebugCommand tools](v05-tool-families.md) and the [README](../README.md).

**English** · [简体中文](v03-tool-families.zh-CN.md) · [README](../README.md) · [Agent playbook](agent-playbook.md) · [Mailbox protocol](mailbox-protocol.md) · [Docs index](README.md)

This page documents the **27 API-family tools added in NecroMCP v0.3.0**. They join the 14 core run-control tools, giving **41 `nd_*` MCP tools** in total. The external tool name is `nd_` + the bare mailbox method name (for example `nd_get_music` → `get_music`). It is still mailbox protocol version 1 with the same JSON-RPC, envelope and timeout rules.

> **Evidence boundary.** The v0.3.0 additions were source-reviewed against the game v4.2.1-b5713 snapshot, unit/contract-tested, and exercised with synthetic Lua fixtures. **They were not live-tested in the game in this round.** Field presence can vary with game state, mods and platform saves; checks that return `available:false` are not successes and availability flags are not promises.

## At a glance

| Count | Meaning |
|---|---|
| 41 | total MCP tools in v0.3.0 (14 core + 27 API-family) |
| 31 | tools annotated read-only; read calls never send player input |
| 27 | new API-family tools: **25 read-only + 2 guarded controls** |
| 2 | new controls: `nd_skip_cutscene`, `nd_set_local_coop_count` |
| 1 | mailbox protocol version; no new wire files or request types |

## Shared contract

- **Local single-player only.** No multiplayer or replay-safety claim is made for any tool on this page. Several getters report information about the current client or network context; this does not make the bridge a network/remote-control service.
- **Argument validation is local.** Every schema has `additionalProperties:false`; extra keys, wrong JSON types and out-of-range numbers return a tool error starting `invalid_arguments:` before a mailbox request is sent. Omitted optional fields have documented defaults.
- **Read-only means no mutation call.** The getters only read the public values listed below. They do not call menu callbacks or mutators; arrays and text have hard caps and report truncation where the source reports it. Optional values may be omitted or `null` when nil.
- **Two new controls are narrow.** `nd_skip_cutscene` is a yes/no request for an active, unfinished cutscene; `nd_set_local_coop_count` is an async lobby-only request. Neither accepts a scene argument, command string, arbitrary action id or arbitrary state field. Read state again after a control; `requested`/`dispatched` is not evidence of a completed change.
- **Unavailable data is not fabricated.** A missing game module gives a tool error with `api_unavailable`; a missing feature/summary returns an availability flag (`available:false`) where documented. Some platform-save-backed values can legitimately be unavailable before they load.
- **After a timeout, re-read state and do not resend blindly**, as with every other NecroMCP tool.

## 1 · Music, beat and time scale (3)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_get_music` | none | Works in menu or a run. `active`, whitelisted scalar track parameters, a layer count and at most 32 layers (type mask/names, volume, time offset, file basename), current and raw music time, length, looping, pitch, volume and fade flags. It never returns audio handles, filters, beatmaps or raw tables, and never calls `soundtrack.getTrack` (a selector). When no track is active: `{in_run, active:false}`. |
| `nd_get_beat` | none | In-run only; outside a run returns `{in_run:false}` without lazily creating a beatmap. Reads the existing local Beatmap instance: current/music beat, fraction, thresholds/times, early/late/overdue flags, rhythm flags, public counters, audio latency/drift. A snapshot is not a guarantee that a future input lands in the beat window. |
| `nd_get_time_scale` | none | In-run only. Reports the current scale returned by `getTimeAndScale(music.getRawTime())`, the room tempo multiplier, up to 16 copied scalar regions and the scale-point count. An infinite region has `duration_s:null` and `infinite:true`. Never returns live region tables or calls a scale mutator. |

## 2 · Autosave, cutscene and character selector (4)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_get_autosave` | none | Read-only predicates: mode name, `saved_session_available` (cloud-only check), `restore_pending`, `suspend_pending`, `loading`, `current_session_savable`, `current_session_corrupted`. Never loads, saves, backs up or deletes a session. |
| `nd_get_cutscene` | none | Safe snapshot in menu or run: active, name, playing, pending, finished, duration, playback time and fade factor. Nil-valued fields are reported as null. No selected cutscene is fired. |
| `nd_skip_cutscene` | none | **Guarded control.** Requires local single-player active, an active unfinished cutscene, and no active replay playback. Calls no-argument `cutscene.skip()` in a protected call and returns `requested:true`; poll `nd_get_cutscene` to verify. Otherwise it is a structured error: `not_local_single_player` or `no_active_cutscene`. No scene argument, playback seek or arbitrary skip target. |
| `nd_get_character_select` | none | Read-only: open, selected_character, preferred_character (nullable strings) and spectating (boolean). Never opens/closes the selector or writes the preferred character. |

## 3 · Chat and blocklist (2)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_get_chat` | `limit` integer 1–50, default 20 | Chatbox flags plus `count`, `history` up to limit, and `truncated`. Each history record is bounded to name, text (capped), player_id, turn_id and badge name. Chat history is normally hidden/empty in local single-player. Never opens the chatbox or sends a message. |
| `nd_get_blocklist` | `limit` integer 1–200, default 50 | `count`, blocked records (platform_id, name, timestamp, native_id), `truncated`. Read only: there is no add/remove blocklist tool. |

## 4 · Session, players, instance and local co-op (4)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_get_session` | none | One unified, whitelisted snapshot for menu, lobby and run: game phase flags, session mode/run ids/level count, client connection flags/socket type, server socket state, local-single-player flags, local player ids and co-op count, session metadata (public sync fields only), scalar room attributes and optional season info. No secrets or raw attribute dumps. |
| `nd_list_players` | `include_disconnected` boolean, default false | `local_player_id`, `host_player_id` and bounded player records: player_id, name, connected, logged_in, is_host, is_local, is_ready, is_spectating, character, local_coop_parent_id, local_coop_number, controller_id, latency_ms (null when unavailable). No raw player attributes. |
| `nd_get_instance` | none | This window's multi-instance identity: multi_window_supported, is_duplicate, duplicate_index, is_embedded, parent_player_id, session_uid, single_player_active and client/server socket type names. Multi-instance is an offline local multiplayer testing feature (Shift+F5 debug); this tool **does not** create or close windows. |
| `nd_set_local_coop_count` | `count` integer 1–4 (required) | **Guarded control, lobby only.** Rejects online, duplicate-window and mid-run states; guard errors include `not_local_single_player`, `not_in_lobby`, `busy`. Same count returns `requested`, `before`, `dispatched:false`, `already_at_count:true`. Otherwise it issues the async request and returns `dispatched:true`; it is not applied yet. Poll `nd_get_session` → local player/co-op count; never retry blindly. A mid-run increase would only add a spectator, so it is rejected. |

## 5 · Leaderboards, statistics, replays and dungeons (5)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_get_leaderboard_summary` | `character` optional string 1–64 chars | Read-only, bounded to 32 targets from the mode context: available, character, targets (id, name, ranking mode, flags, cached score, optional decoded speedrun time or deathless streak), truncated and failure. Omit `character` to keep the default mode context. Optional character must match a playable character type name exactly. Never submits, updates or saves leaderboard data. |
| `nd_get_personal_stats` | none | For each playable character: name plus raw D/T/W `PersonalStats.get` values as `depth_clear`, `speedrun_time` and `deathless_wins` (null when absent). T/W labels are raw storage keys, not claims of seconds or a current streak. No setters or online updateMode. |
| `nd_list_replays` | `limit` 1–50 default 20; `category` optional ≤100 chars | Returns categories, total_files, truncated and replay header metadata (filename, index, timestamp, version, whitelisted context: game_mode, characters, victory, zone, floor, duration, score). Never loads, favorites or deletes a replay and never reads `.data` payloads. |
| `nd_list_dungeons` | `limit` 1–50 default 20 | Local custom dungeon headers only: name, title, has_custom_rules, multiplayer, whitelisted workshop metadata. Corrupt rows are marked `unreadable`. Never writes, deletes, uploads or screenshots. |
| `nd_get_win_streak` | none | active, leaderboard_id, is_local, streak, valid, warning, lobby_grace from public getters; returns `available:false` when lazy platform-save data is not ready. Never writes platform data or triggers events. |

## 6 · Localization and menu data (3)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_list_languages` | `include_metadata` boolean, default true | `selected` (raw session translation id, nullable), loaded language id and a bounded language list: id, builtin, name, iso, author, current. Wraps `Translation.list()` plus the synthetic built-in `en_US`. Never changes language or reloads assets. |
| `nd_translate` | `keys` array of 1–20 non-empty strings, each ≤200 chars (required) | Looks up keys in the currently loaded language via `Localization.get(key,nil)`: returns `loaded` and per-key results with text (null if missing, capped at 1000 characters and flagged truncated). Does not format placeholders or accept a language parameter. |
| `nd_get_menu` | `include_entries` bool default true; `offset` ≥0 default 0; `limit` 1–20 default 20 | When no menu is open returns `open:false`. Otherwise current/non_popup/popup names, selection, selected_id, scalar selected_label, text_entry_active, mouse_control_active, system_ui_pending, count and a safe page of entries. Entry labels are included only when scalar; disabled/selectable only when explicitly false. Never invokes entry callbacks or changes menu state: this is data, not menu automation. |

## 7 · Mods, DLC and level data (5)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_list_mods` | `scope` loaded\|all\|unloaded (default loaded); `query` optional ≤100 chars; `offset` ≥0; `limit` 1–50 default 20 | `scope`, total before paging, loaded_count, pending_changes and rows: name, display_name, version, package, priority, activated; optional asset_mods names. Query matches name/display_name case-insensitively. No load/unload/update/priority actions. |
| `nd_get_mod` | `name` string 1–128 required | `found:false` for an unknown name; otherwise loaded, activated, priority, version, package, display_name, namespace, author, description (capped), synchrony_version, tags and dependency/dependee names. No paths or arbitrary info tables. |
| `nd_get_content_availability` | none | Cached snapshot from `GameDLC` getters for the fixed ids Amplified, Coldsteel, Goldman, Rift, Synchrony: id, title, installed, owned, purchasable, loaded; plus derived amplified/synchrony availability and texture flags. A session snapshot, not a live store check; no network calls. |
| `nd_get_level_info` | none | In-run only; outside returns `in_run:false`. Whitelisted CurrentLevel scalars: number, zone, depth, floor, loop_id, name, music, boss_type, seed, sequential_number and boolean predicates (is_regular_floor, is_boss, is_final, is_run_final, is_loop_final, is_safe, is_procedural). Never mode objects or player options. |
| `nd_get_level_plan` | `offset` ≥0 default 0; `limit` 1–20 default 20 | Requires an in-game level sequence; returns available, loop_id, total, offset, limit, truncated and a bounded page of whitelisted planned levels (number, type, zone, depth, floor, boss, loop_id, is_final, is_loop_final, seed, mode_id). Never exposes runState or player options. Snapshot can grow while planning is active. |

## 8 · Run summary (1)

| Tool | Arguments | Returns / notes |
|---|---|---|
| `nd_get_run_summary` | `scope`: pending\|decisive\|final (default pending) | Absent summary → `available:false` and the requested scope. Otherwise whitelisted scalars: scope, level, turn_id, victory, duration_seconds, score, optional killer_name/killer_type, player_id. Never dismisses, shows or mutates screens. Exact lifecycle timing is source-reviewed only. |

## Conflicts with the older 14-tool text

The historical Phase 5–7 protocol appendices still describe the milestones they recorded (14 tools at the end of Phase 7; 68 tests then). They are history, not the current surface. v0.3.0 adds an additive appendix to both protocol editions, and this page is the detailed reference for the 27 new tools. No old `necrodancer_*` tool aliases remain; every old tool now starts with `nd_`.

## Validation performed

- Python: **83** standard-library tests pass. They cover the original contracts plus the 41-name surface, local validation, default/max limits, read/write annotations, dispatch to bare methods, and the inert Lua-module invariant.
- Lua: all 10 files passed Lua 5.1 syntax compilation. Every new handler was exercised through an auto-stub fixture (all 27 reachable), then through a rich happy-path fixture for all families and the two guard paths. These are **synthetic** tests, not an in-game run.
- Python performance: the hot paths in `docs.py`, `source.py`, `wiki.py` and `sectiontext.py` were optimized with output-equivalence checks; the skill-side details live outside this repository.
- Not validated live: getter values, availability flags, platform-save-backed data, guards, and any game state effect of the two controls. Re-test after game updates.

## Source of truth

- [`necrodancer_mcp/v03_tools.py`](../necrodancer_mcp/v03_tools.py) — normative tool names, titles, descriptions, argument schemas, limits and annotations.
- [`deliverable/NecroMCP/scripts/necromcp/v03_readers.lua`](../deliverable/NecroMCP/scripts/necromcp/v03_readers.lua) — the 27 handlers and their guards.
- [`necrodancer_mcp/server.py`](../necrodancer_mcp/server.py) — registers the definitions and dispatches `nd_*` to the mailbox.
- [`docs/mailbox-protocol.md`](mailbox-protocol.md) § Phase 23 addendum — wire-level summary; `research/necromcp-v03/` (private maintenance survey notes, not shipped) — surveys and the synthetic fixtures.