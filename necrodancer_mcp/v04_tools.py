"""NecroMCP v0.4 read-only diagnostics definitions and validation.

These nine tools expose only getter-backed debugging views. They never call
DebugCommands, DebugEval.runScriptInChat, evaluator.execute, profiler start/stop,
window setters, input injection, state controls, or error collection.
"""

from __future__ import annotations

import json
from typing import Any

READ = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}


def _tool(name: str, title: str, description: str, properties: dict[str, Any] | None = None) -> dict[str, Any]:
    schema: dict[str, Any] = {"type": "object", "properties": properties or {}, "additionalProperties": False}
    return {"name": name, "title": title, "description": description, "inputSchema": schema,
            "annotations": dict(READ)}


def _limit(maximum: int) -> dict[str, Any]:
    return {"type": "integer", "minimum": 1, "maximum": maximum,
            "description": f"Maximum number of recent records to return (1-{maximum})."}


TOOL_DEFINITIONS: list[dict[str, Any]] = [
    _tool("nd_get_debug_state", "Read debug/error gates and counters",
          "Read-only snapshot of debug-related gates and counters: debug console evaluation enabled (DebugEval.isEnabled), evaluator enabled, debug overlay enabled/mode/count, performance enabled, LuaJIT profiler running, tick profiler active and log-limit-reached, Errors hasError/hasLoadTimeErrors/hasOnlyExecutionErrors, ErrorHandler.hasBlockingError, and the in-memory error_mods list (up to 30 names). Never opens the console, runs Lua, changes overlays, calls error collection, or writes anything. A missing getter is omitted."),
    _tool("nd_get_performance", "Read performance counters",
          "Read-only snapshot of system.debug.Performance: enabled, lua_jit_profiler_running, framerate, total_frame_time, tick_time, render_time, target_time, plus scalar-copied memory_usage (Lua plus engine providers), system_ram and render_performance maps. Values are raw getter units and are not normalized. Never enables performance, starts a profiler, triggers GC, or calls any setter."),
    _tool("nd_get_profiler", "Read a bounded profiler log page",
          "Read-only page from the existing system.debug.Profiler tick log: active, log_limit_reached, log_count, sample_count, number_count, truncated, and recent records (most recent last). limit is 1-20 (default 5). A numeric record is kind=frame_time with value; a table record is kind=sample with scalar times (tick, sleep, render, total) and a 240-char vm_preview when present. Never starts/stops/clears the profiler and never modifies its log or threshold.", {"limit": _limit(20)}),
    _tool("nd_get_state_control", "Read state-control permissions and cooldown",
          "Read-only booleans from necro.client.StateControl: start_allowed, pause_allowed, seek_allowed, restart_allowed, enter_lobby_allowed, change_level_allowed and cooldown_active. Reports permission only; never changes a game state."),
    _tool("nd_get_window_state", "Read window focus and view state",
          "Read-only window snapshot: focused, minimized, maximized, fullscreen, system_ui_visible, width, height, view_width, view_height and framerate_limit. Useful when diagnosing input/focus after window changes. Never resizes, refocuses, sets fullscreen, VSync or framerate."),
    _tool("nd_get_input_state", "Read the current input frame",
          "Read-only snapshot of system.game.Input: held_keys and pressed_keys (sorted strings, up to 32 each), frame_index, any_key_pressed if the getter returns a scalar, and on_screen_keyboard_visible. Never injects or suppresses input and never opens a text entry."),
    _tool("nd_get_sync_state", "Read action-buffer, rollback and sync diagnostics",
          "Read-only diagnostic snapshot. action_buffer: latest_turn_id (when the local player id is available), target_turn_id, next_buffer_id, current_buffer_id, rollback_pending, sequence_sync_active, sequence_sync_complete, participant_player_ids. rollback: oldest_stored_turn_id, minimum_turn_id. synchronizer: game_state_synced, deferred_resync_pending, optional desync_notification. Never requests rollback, resynchronizes, checks or modifies state."),
    _tool("nd_get_replay_state", "Read ReplayPlayer status",
          "Read-only ReplayPlayer status: ready, active, lingering, level_transition_pending, auto_start_pending, target_level_reached, auto_skip, level_count, player_count, next_level and auto_skip_target_level. Does not return replay payload data and never prepares, skips, seeks, loads or saves a replay."),
    _tool("nd_read_log_tail", "Read the tail of the game log",
          "Read the tail of the game log via the read-only system.debug.DebugUtilities.getLogFileContent getter. limit is 1-100 lines (default 20); returns line_count, returned, truncated, clipped and lines with {number, text (at most 500 characters), clipped}. The helper reads the whole log internally, but only this bounded tail is returned. Never edits, clears, rotates or opens a log file.", {"limit": _limit(100)}),
]

NEW_TOOL_NAMES = tuple(item["name"] for item in TOOL_DEFINITIONS)
_NO_ARG = {name for name in NEW_TOOL_NAMES if name not in {"nd_get_profiler", "nd_read_log_tail"}}


def _bad(message: str) -> ValueError:
    return ValueError(f"invalid_arguments: {message}")


def validate_v04_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    if name not in NEW_TOOL_NAMES:
        raise _bad("unknown v0.4 tool")
    if name in _NO_ARG:
        if arguments:
            raise _bad(f"{name} takes no arguments")
        return {}
    extra = set(arguments) - {"limit"}
    if extra:
        raise _bad(f"{name} does not accept: {', '.join(sorted(extra))}")
    value = arguments.get("limit", 5 if name == "nd_get_profiler" else 20)
    maximum = 20 if name == "nd_get_profiler" else 100
    if type(value) is not int or value < 1 or value > maximum:
        raise _bad(f"limit must be an integer in [1,{maximum}]")
    return {"limit": value}


def is_v04_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES


def call_v04_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    try:
        params = validate_v04_arguments(name, arguments)
    except ValueError as exc:
        text = str(exc)
        return {"content": [{"type": "text", "text": text}], "isError": True}
    result, error = server._bridge_call(name[3:], params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return {"content": [{"type": "text", "text": f"mailbox protocol error: {name} result must be a JSON object"}], "isError": True}
    text = json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return {"content": [{"type": "text", "text": text}], "structuredContent": result}
