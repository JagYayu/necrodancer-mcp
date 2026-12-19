"""NecroMCP v0.3 tool definitions and argument validation.

This module adds the read-mostly API-family surface (audio, session, client
state, statistics, menu/locale data) without growing the core control code.
The Lua bridge keeps the same JSON-RPC mailbox contract as the original 14
tools. All new tools are local single-player friendly; any explicitly guarded
control (cutscene skip, local co-op count) remains marked non-read-only here.
"""

from __future__ import annotations

import json
from typing import Any

READ = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}
WRITE = {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False, "openWorldHint": False}


def _tool(name: str, title: str, description: str, properties: dict[str, Any] | None = None,
          required: list[str] | None = None, *, read_only: bool = True) -> dict[str, Any]:
    schema: dict[str, Any] = {"type": "object", "properties": properties or {}, "additionalProperties": False}
    if required:
        schema["required"] = required
    return {"name": name, "title": title, "description": description, "inputSchema": schema,
            "annotations": dict(READ if read_only else WRITE)}


def _limit(maximum: int) -> dict[str, Any]:
    return {"type": "integer", "minimum": 1, "maximum": maximum,
            "description": f"Maximum number of records to return (1-{maximum})."}


def _offset() -> dict[str, Any]:
    return {"type": "integer", "minimum": 0, "description": "Zero-based offset into the bounded listing."}


def _text(name: str, description: str) -> dict[str, Any]:
    return {"type": "string", "description": description}


def _bool(name: str, description: str) -> dict[str, Any]:
    return {"type": "boolean", "description": description}


TOOL_DEFINITIONS: list[dict[str, Any]] = [
    _tool("nd_get_music", "Read current music state",
          "Read-only. Works in menu or run. Returns a scalar-safe snapshot of the current soundtrack: active flag, whitelisted track parameters, layer count and up to 32 layers (type mask/name, volume, time offset, file basename), current/raw music time, length, looping, pitch, volume and fade flags. Never returns audio handles, filters, beatmaps or raw tables; never calls soundtrack.getTrack (a selector). When no track is active returns {in_run,active:false}."),
    _tool("nd_get_beat", "Read the local beat-timing snapshot",
          "Read-only in-run snapshot for the local player from the existing Beatmap instance: current/music beat, fraction, thresholds/times, early/late/overdue flags, rhythm flags, public counters and audio latency/drift. Outside a run returns {in_run:false} and does not lazily create a beatmap. A snapshot is not a guarantee that a future input is in the beat window."),
    _tool("nd_get_time_scale", "Read current time-scale state",
          "Read-only in-run snapshot of necro.audio.TimeScale: current scale (second return of getTimeAndScale at the raw music time), room tempo multiplier, region count and up to 16 copied scalar regions, plus scale point count. Infinite region duration is returned as duration_s:null with infinite:true. Never returns live region tables or calls any scale mutator."),
    _tool("nd_get_autosave", "Read autosave predicates",
          "Read-only. Returns the AutoSave mode name and whitelisted boolean predicates: saved_session_available (cloud-only check), restore_pending, suspend_pending, loading, current_session_savable, current_session_corrupted. Never loads, saves, backs up or deletes a session."),
    _tool("nd_get_cutscene", "Read cutscene state",
          "Read-only snapshot: active, name, playing, pending, finished, duration, playback_time and fade_factor (nil values become null). Works in menu or run; no selectors are fired."),
    _tool("nd_skip_cutscene", "Skip the currently active cutscene (guarded)",
          "Control: in local single-player only, when a cutscene is active and not finished. Calls the no-argument cutscene.skip() and returns {requested:true}; poll nd_get_cutscene to verify. Rejects otherwise with not_local_single_player or no_active_cutscene. No scene argument or playback seek is accepted.",
          read_only=False),
    _tool("nd_get_character_select", "Read character-selector state",
          "Read-only. Returns open, selected_character, preferred_character and spectating (nullable strings plus booleans). Never opens/closes the selector or writes the preferred character."),
    _tool("nd_get_chat", "Read chatbox state and recent chat history",
          "Read-only. Returns visible, chatbox_open, blocking_input, count, history (game order) up to the requested limit (default 20), truncated. Each record has at most name, text (capped), player_id, turn_id and badge name. Never opens the chatbox or sends chat. In local single-player chat history is normally hidden/empty.",
          {"limit": _limit(50)}),
    _tool("nd_get_blocklist", "Read the client blocklist",
          "Read-only. Returns count, blocked records (platform_id, name, timestamp, native_id; bounded and capped) and truncated. No add/remove operations exist in this tool.", {"limit": _limit(200)}),
    _tool("nd_get_session", "Read unified game/session/client/server context",
          "Read-only snapshot that works in menu, lobby, local single-player and network contexts. Returns nested whitelists: game phase flags, session mode/run ids/count, client connection flags/socket type, server socket state, local_single_player flags, local player ids/coop count, session metadata (only public sync fields), room scalar attributes and optional season info. No secrets or raw attribute dumps."),
    _tool("nd_list_players", "List current-room players with safe fields",
          "Read-only. Iterates the current player list and returns local_player_id, host_player_id and bounded player records: player_id, name, connected, logged_in, is_host, is_local, is_ready, is_spectating, character, local_coop_parent_id, local_coop_number, controller_id and latency_ms (null when unavailable). Disconnected players are excluded unless include_disconnected is true; no raw attributes.",
          {"include_disconnected": _bool("include_disconnected", "Include disconnected players (default false).")}),
    _tool("nd_get_instance", "Read this window's multi-instance identity",
          "Read-only. Reports multi_window_supported, is_duplicate, duplicate_index, is_embedded, parent_player_id, session_uid, single_player_active and client/server socket type names. Multi-instance is for offline local multiplayer testing via Shift+F5 debug; no window lifecycle mutation."),
    _tool("nd_set_local_coop_count", "Request a local co-op player count (lobby only)",
          "Guarded local single-player lobby control. Requires count (integer 1-4) and rejects online, duplicate-window or mid-run states. Returns requested, before, dispatched and already_at_count when equal. The request is asynchronous: poll nd_get_session.local_player.local_player_count; never retry blindly. A mid-run increase only adds a spectator, so it is rejected here.",
          {"count": {"type": "integer", "minimum": 1, "maximum": 4, "description": "Requested local co-op player count (1-4; game limit may be lower)."}}, ["count"], read_only=False),
    _tool("nd_get_leaderboard_summary", "Read leaderboard context and cached scores",
          "Read-only. Returns available, character, up to 32 targets from LeaderboardContext.getTargets (id, name, ranking mode, flags, cached score, optional decoded speedrun time/deathless streak), truncated and failure. Optional character must be a playable character type; without it the mode context is unchanged. Never submits, updates or saves leaderboard data.",
          {"character": _text("character", "Optional playable character type name; must exactly match a value from getPlayableCharacterTypes().")}),
    _tool("nd_get_personal_stats", "Read personal statistics",
          "Read-only. For each playable character return its name plus raw D/T/W PersonalStats.get values as depth_clear, speedrun_time and deathless_wins (null when absent). T and W labels are raw storage keys, not claims of seconds or current streak. No setters or online updateMode."),
    _tool("nd_list_replays", "List local replay archive metadata",
          "Read-only. Returns categories, total_files, truncated and up to limit (default 20) replay header metadata from Replay.list()/parseFile(): filename, index, timestamp, version and whitelisted context fields (game_mode, characters, victory, zone, floor, duration, score). Never loads, saves, favorites or deletes; never reads .data payloads.",
          {"limit": _limit(50), "category": _text("category", "Optional category exactly from Replay.listCategories(); omit for all.")}),
    _tool("nd_list_dungeons", "List local custom dungeon headers",
          "Read-only. Returns total, truncated and up to limit (default 20) dungeon headers including name, title, has_custom_rules, multiplayer and whitelisted local workshop metadata. Uses DungeonFile.list and header-only loadFromStorage(name,false); corrupt entries are marked unreadable. Never writes, deletes, uploads or screenshots.",
          {"limit": _limit(50)}),
    _tool("nd_get_win_streak", "Read local win streak state",
          "Read-only. Returns active, leaderboard_id, is_local, streak, valid, warning and lobby_grace from the public WinStreak getters, or available:false when lazy platform-save data is not ready. Never writes platform save data or triggers events."),
    _tool("nd_list_languages", "List localization languages",
          "Read-only. Returns selected (raw session translation id or null), loaded language id, and a bounded list of languages with id, builtin, name, iso, author and current. The list wraps Translation.list() plus synthetic built-in en_US. include_metadata defaults true. Never changes language or reloads assets.",
          {"include_metadata": _bool("include_metadata", "Include optional name/iso/author metadata (default true).")}),
    _tool("nd_translate", "Look up localization strings in the loaded language",
          "Read-only. Looks up 1-20 keys (each nonempty, at most 200 chars) with Localization.get(key,nil) in the currently loaded language. Returns loaded and matching results: key, text (null if missing, capped and flagged truncated at 1000 chars). Does not format placeholders or accept a language parameter.",
          {"keys": {"type": "array", "items": {"type": "string", "minLength": 1, "maxLength": 200}, "minItems": 1, "maxItems": 20, "description": "Localization keys to look up."}}, ["keys"]),
    _tool("nd_get_menu", "Read the current menu and a safe entry slice",
          "Read-only. Returns open:false when no menu is open; otherwise current/non_popup/popup names, selection index, selected_id, scalar selected_label, text_entry_active, mouse_control_active, system_ui_pending, count and a page of entries (index, id, label only if scalar string, disabled/selectable only when explicitly false). Never invokes entry callbacks or changes menu state.",
          {"include_entries": _bool("include_entries", "Include a page of entries (default true)."), "offset": _offset(), "limit": {"type": "integer", "minimum": 1, "maximum": 20, "description": "Entry page size (default 20)."}}),
    _tool("nd_list_mods", "List mods via the public Mods facade",
          "Read-only. scope loaded|all|unloaded (default loaded), optional query filters name/display_name, offset >=0, limit 1-50 (default 20). Returns scope, total (before paging), loaded_count, pending_changes, mods (name, display_name, version, package, priority, activated) and optional asset_mods names. No load/unload/priority/apply changes or updateModList call.",
          {"scope": {"type": "string", "enum": ["loaded", "all", "unloaded"], "description": "Which public Mods list to read (default loaded)."}, "query": _text("query", "Optional case-insensitive name/display-name filter (max 100 chars)."), "offset": _offset(), "limit": _limit(50)}),
    _tool("nd_get_mod", "Read one mod's public metadata",
          "Read-only. Returns found:false for an unknown name, otherwise a whitelist of public Mods metadata: loaded, activated, priority, version, package, display_name, namespace, author, description (capped), synchrony_version, tags and dependency/dependee names. No paths, arbitrary info tables or load/unload actions.",
          {"name": {"type": "string", "minLength": 1, "maxLength": 128, "description": "Exact mod name from nd_list_mods."}}, ["name"]),
    _tool("nd_get_content_availability", "Read DLC and Synchrony availability snapshot",
          "Read-only, cached GameDLC getters. Returns items in fixed order (Amplified, Coldsteel, Goldman, Rift, Synchrony) with id/title/installed/owned/purchasable/loaded, plus derived amplified/synchrony availability and texture flags. Values are a session snapshot, not a live store check; no network calls."),
    _tool("nd_get_level_info", "Read current-level details",
          "Read-only. In a run returns whitelisted CurrentLevel scalars: number, zone, depth, floor, loop_id, name, music, boss_type, seed, sequential_number and boolean predicates (is_regular_floor, is_boss, is_final, is_run_final, is_loop_final, is_safe, is_procedural). Outside a run returns {in_run:false}. Never returns mode objects or player options."),
    _tool("nd_get_level_plan", "Page the current run's level sequence",
          "Read-only. Requires an in-game level sequence; returns available, loop_id, total, offset, limit, truncated and a bounded page of whitelisted plan entries (number,type,zone,depth,floor,boss,loop_id,is_final,is_loop_final,seed,mode_id); never runState, player options or raw entries. Snapshot can grow while planning is active.",
          {"offset": _offset(), "limit": {"type": "integer", "minimum": 1, "maximum": 20, "description": "Plan page size (default 20)."}}),
    _tool("nd_get_run_summary", "Read a pending/decisive/final run summary",
          "Read-only. scope pending (default), decisive or final; absent summary returns {available:false,scope}. Otherwise whitelisted scalars: scope, level, turn_id, victory, duration_seconds, score, optional killer_name/killer_type, player_id. Never dismisses, shows or mutates screens; exact lifecycle timing is source-reviewed only.",
          {"scope": {"type": "string", "enum": ["pending", "decisive", "final"], "description": "Which RunSummary getter to read (default pending)."}}),
]

NEW_TOOL_NAMES: tuple[str, ...] = tuple(item["name"] for item in TOOL_DEFINITIONS)


def _json_dumps(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def _tool_content(text: str, is_error: bool = False, structured: Any = None) -> dict[str, Any]:
    result: dict[str, Any] = {"content": [{"type": "text", "text": text}]}
    if is_error:
        result["isError"] = True
    if structured is not None:
        result["structuredContent"] = structured
    return result


def _bad(message: str) -> ValueError:
    return ValueError("invalid_arguments: " + message)


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _check_keys(name: str, arguments: dict[str, Any], allowed: set[str]) -> None:
    extra = set(arguments) - allowed
    if extra:
        raise _bad(f"{name} does not accept: {', '.join(sorted(extra))}")


def _as_bool(name: str, value: Any) -> bool:
    if not isinstance(value, bool):
        raise _bad(f"{name} must be a boolean")
    return value


def _bounded_int(arguments: dict[str, Any], key: str, default: int, minimum: int, maximum: int) -> int:
    value = arguments.get(key, default)
    if not _is_int(value) or value < minimum or value > maximum:
        raise _bad(f"{key} must be an integer in [{minimum},{maximum}]")
    return value


_NO_ARG = {
    "nd_get_music", "nd_get_beat", "nd_get_time_scale", "nd_get_autosave",
    "nd_get_cutscene", "nd_get_character_select", "nd_get_session",
    "nd_get_instance", "nd_get_personal_stats", "nd_get_win_streak",
    "nd_get_content_availability", "nd_get_level_info", "nd_skip_cutscene",
}


def validate_v03_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    """Return normalized mailbox params or raise ValueError(invalid_arguments...)."""
    if name not in NEW_TOOL_NAMES:
        raise _bad("unknown v0.3 tool")

    if name in _NO_ARG:
        if arguments:
            raise _bad(f"{name} takes no arguments")
        return {}

    if name == "nd_get_menu":
        _check_keys(name, arguments, {"include_entries", "offset", "limit"})
        out: dict[str, Any] = {}
        if "include_entries" in arguments:
            out["include_entries"] = _as_bool("include_entries", arguments["include_entries"])
        out["offset"] = _bounded_int(arguments, "offset", 0, 0, 2_147_483_647)
        out["limit"] = _bounded_int(arguments, "limit", 20, 1, 20)
        return out

    if name == "nd_get_level_plan":
        _check_keys(name, arguments, {"offset", "limit"})
        return {"offset": _bounded_int(arguments, "offset", 0, 0, 2_147_483_647),
                "limit": _bounded_int(arguments, "limit", 20, 1, 20)}

    if name == "nd_list_mods":
        _check_keys(name, arguments, {"scope", "query", "offset", "limit"})
        scope = arguments.get("scope", "loaded")
        if scope not in {"loaded", "all", "unloaded"}:
            raise _bad("scope must be loaded, all or unloaded")
        query = arguments.get("query", "")
        if not isinstance(query, str) or len(query) > 100:
            raise _bad("query must be a string of at most 100 characters")
        return {"scope": scope, "query": query,
                "offset": _bounded_int(arguments, "offset", 0, 0, 2_147_483_647),
                "limit": _bounded_int(arguments, "limit", 20, 1, 50)}

    if name == "nd_get_mod":
        _check_keys(name, arguments, {"name"})
        val = arguments.get("name")
        if not isinstance(val, str) or not val or len(val) > 128:
            raise _bad("name must be a non-empty string of at most 128 characters")
        return {"name": val}

    if name == "nd_list_replays":
        _check_keys(name, arguments, {"limit", "category"})
        out = {"limit": _bounded_int(arguments, "limit", 20, 1, 50)}
        if "category" in arguments:
            val = arguments["category"]
            if not isinstance(val, str) or len(val) > 100:
                raise _bad("category must be a string of at most 100 characters")
            out["category"] = val
        return out

    if name == "nd_list_dungeons":
        _check_keys(name, arguments, {"limit"})
        return {"limit": _bounded_int(arguments, "limit", 20, 1, 50)}

    if name == "nd_get_chat":
        _check_keys(name, arguments, {"limit"})
        return {"limit": _bounded_int(arguments, "limit", 20, 1, 50)}

    if name == "nd_get_blocklist":
        _check_keys(name, arguments, {"limit"})
        return {"limit": _bounded_int(arguments, "limit", 50, 1, 200)}

    if name == "nd_list_players":
        _check_keys(name, arguments, {"include_disconnected"})
        return {"include_disconnected": _as_bool("include_disconnected", arguments.get("include_disconnected", False))}

    if name == "nd_set_local_coop_count":
        _check_keys(name, arguments, {"count"})
        if "count" not in arguments:
            raise _bad("count is required")
        val = arguments["count"]
        if not _is_int(val) or val < 1 or val > 4:
            raise _bad("count must be an integer in [1,4]")
        return {"count": val}

    if name == "nd_get_leaderboard_summary":
        _check_keys(name, arguments, {"character"})
        if "character" in arguments:
            val = arguments["character"]
            if not isinstance(val, str) or not 1 <= len(val) <= 64:
                raise _bad("character must be a string of 1-64 characters")
            return {"character": val}
        return {}

    if name == "nd_list_languages":
        _check_keys(name, arguments, {"include_metadata"})
        return {"include_metadata": _as_bool("include_metadata", arguments.get("include_metadata", True))}

    if name == "nd_translate":
        _check_keys(name, arguments, {"keys"})
        keys = arguments.get("keys")
        if not isinstance(keys, list) or not 1 <= len(keys) <= 20:
            raise _bad("keys must be a list of 1-20 strings")
        for key in keys:
            if not isinstance(key, str) or not key or len(key) > 200:
                raise _bad("each key must be a non-empty string of at most 200 characters")
        return {"keys": list(keys)}

    if name == "nd_get_run_summary":
        _check_keys(name, arguments, {"scope"})
        scope = arguments.get("scope", "pending")
        if scope not in {"pending", "decisive", "final"}:
            raise _bad("scope must be pending, decisive or final")
        return {"scope": scope}

    raise _bad("unknown v0.3 tool")


def is_v03_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES


def call_v03_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    """Validate arguments, call the mailbox bridge and wrap the result.

    server only needs to expose _bridge_call(method, params).
    """
    try:
        params = validate_v03_arguments(name, arguments)
    except ValueError as exc:
        return _tool_content(str(exc), is_error=True)
    method = name[3:]
    result, error = server._bridge_call(method, params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return _tool_content(f"mailbox protocol error: {name} result must be a JSON object", is_error=True)
    return _tool_content(_json_dumps(result), structured=result)
