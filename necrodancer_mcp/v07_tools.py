"""NecroMCP v0.7: typed scenario commands, mod reload/report, and bounded event trace."""

from __future__ import annotations

import json
import math
from typing import Any

READ = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}
DANGER = {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False}
TRACE = {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False, "openWorldHint": False}

_INT = lambda minimum, maximum, description: {"type": "integer", "minimum": minimum, "maximum": maximum, "description": description}
_STR = lambda description, maximum=200: {"type": "string", "minLength": 1, "maxLength": maximum, "description": description}

TOOL_DEFINITIONS: list[dict[str, Any]] = [
    {
        "name": "nd_scenario_spawn",
        "title": "Spawn an entity with the built-in debug command",
        "description": "⚠ State-changing debug helper. Calls the built-in DebugCommands.spawn(entity_type, dx, dy[, attributes]) command: spawn entity_type relative to the local player with integer offsets dx/dy; optional JSON-object attributes are passed through. Requires an active single-player run and an enabled debug console (DebugEval gate); using it disables leaderboard submissions for this session. This is a live scenario/debug command, not a gameplay-safe action. Inspect the result with nd_query_entities or nd_get_view. Prefer typed nd_* tools when they exist.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["entity_type"], "properties": {
            "entity_type": _STR("Exact entity type name, e.g. from nd_list_entity_types.", 200),
            "dx": _INT(-64, 64, "Offset from the local player in tiles (+x right), default 0."),
            "dy": _INT(-64, 64, "Offset from the local player in tiles (+y down), default 0."),
            "attributes": {"type": "object", "additionalProperties": True, "description": "Optional attributes object passed through to the debug command."},
        }},
        "annotations": DANGER,
    },
    {
        "name": "nd_scenario_goto_level",
        "title": "Go to a level number with the built-in debug command",
        "description": "⚠ State-changing debug helper. Calls the built-in DebugCommands.level(level_number), which switches immediately to that level number (same as the debug command). Needs an active single-player run and the DebugEval/debug-console gate; using it disables leaderboard submissions for this session. This is not the normal stairs transition. Confirm the new state with nd_get_state.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["level_number"], "properties": {
            "level_number": _INT(1, 999, "Integer level number to pass to DebugCommands.level."),
        }},
        "annotations": DANGER,
    },
    {
        "name": "nd_scenario_select_character",
        "title": "Select a character with the built-in debug command",
        "description": "⚠ State-changing debug helper. Calls the built-in DebugCommands.char(character), which changes the lobby's selected character for the NEXT run (via lobby.setSelectedCharacter); it does not morph the character currently active in a run (nd_get_state.entity_name may remain Cadence). Needs an active single-player run and the DebugEval/debug-console gate; using it disables leaderboard submissions for this session. Pass an exact type name such as Cadence; use nd_list_entity_types to inspect names. Read the lobby selection with nd_get_character_select.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["character"], "properties": {
            "character": _STR("Character entity type name to pass to the built-in char command."),
        }},
        "annotations": DANGER,
    },
    {
        "name": "nd_scenario_set_time_scale",
        "title": "Set the room time scale with the built-in debug command",
        "description": "⚠ State-changing debug helper. Calls the built-in DebugCommands.timeScale(factor), which sets the current room TEMPO_MULTIPLIER (same as the debug command). 1 is the normal value. Needs the DebugEval/debug-console gate; using it disables leaderboard submissions for this session. Read the current value with nd_get_time_scale.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["factor"], "properties": {
            "factor": {"type": "number", "minimum": 0.05, "maximum": 20, "description": "Finite time scale factor from 0.05 to 20 (1 = normal)."},
        }},
        "annotations": DANGER,
    },
    {
        "name": "nd_reload_mod",
        "title": "Reload one unpacked mod without restarting the game",
        "description": "⚠ Calls the same ModLoader.loadMods path the game uses, after marking this unpacked mod reloadPending. Only a currently mounted, non-packaged mod can be reloaded; inside a run the game must be paused (call nd_pause first). Script top-level code re-runs and in-memory mod state resets. This is a developer reload, not transactional: failures are returned in before/after reports and loader_errors, with the game log as the oracle. Stop nd_trace_events first if a trace is active (reload re-registers selectors and clears trace state). Check nd_get_mod_load_report afterwards to confirm that the module is still mounted.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["name"], "properties": {
            "name": _STR("Exact mounted mod name, e.g. NecroMCP or a test mod namespace."),
        }},
        "annotations": DANGER,
    },
    {
        "name": "nd_get_mod_load_report",
        "title": "Read one mod's current load report",
        "description": "Read-only report for one mod name: mounted/enabled, version, namespace, priority, package flag, path, how many loaded scripts start with its namespace, ScriptLoader load errors (with total), whether its loaded version matches the target list, pending-change flag and a compact ok verdict. Does not change the mod list.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["name"], "properties": {
            "name": _STR("Exact mod name to inspect."),
        }},
        "annotations": READ,
    },
    {
        "name": "nd_trace_events",
        "title": "Bounded in-memory event trace (start/read/stop/clear)",
        "description": "Observe synchronous event handlers without screenshots. action=start wraps the selector fire function for the named events (events omitted = all selector-backed event types; pass up to 64 exact names from nd_get_event_handlers/nd_list_all_events) and keeps the newest max_events 1-1000 records (default 200), summarizing each argument table to bounded depth/value clips plus seq and duration_ms. action=read returns retained records (optional since_seq, limit; default 200 newest). action=clear empties the in-memory buffer; action=stop restores all wrapped fire functions. The trace is advisory in-process state: it adds overhead, may drop older entries (dropped counter), never alters event payloads except for its tiny wrapper, and is lost on mod reload/relaunch. Call stop when finished. Start while a trace is active errors already_active.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["action"], "properties": {
            "action": {"type": "string", "enum": ["start", "read", "stop", "clear"], "description": "Trace operation."},
            "events": {"type": "array", "items": {"type": "string", "minLength": 1, "maxLength": 120}, "minItems": 1, "maxItems": 64, "description": "For start: exact selector-backed event type names to wrap. Omit to wrap all event types."},
            "max_events": _INT(1, 1000, "For start: maximum retained records, default 200."),
            "since_seq": _INT(0, 1000000000, "For read: return records with seq greater than this value."),
            "limit": _INT(1, 1000, "For read: maximum newest records to return, default 200."),
        }},
        "annotations": TRACE,
    },
]

NEW_TOOL_NAMES = tuple(item["name"] for item in TOOL_DEFINITIONS)


def _bad(message: str) -> ValueError:
    return ValueError(f"invalid_arguments: {message}")


def validate_v07_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    if name not in NEW_TOOL_NAMES:
        raise _bad("unknown v0.7 tool")
    if not isinstance(arguments, dict):
        raise _bad("arguments must be an object")
    spec = next(item for item in TOOL_DEFINITIONS if item["name"] == name)["inputSchema"]
    props = spec.get("properties", {})
    extra = set(arguments) - set(props)
    if extra:
        raise _bad(f"{name} does not accept: {', '.join(sorted(extra))}")
    for required in spec.get("required", []):
        if required not in arguments:
            raise _bad(f"{name} requires {required}")
    for key, value in arguments.items():
        rule = props[key]
        if value is None:
            raise _bad(f"{key} cannot be null")
        typ = rule.get("type")
        if typ == "integer":
            if type(value) is not int:
                raise _bad(f"{key} must be an integer")
            if "minimum" in rule and value < rule["minimum"]:
                raise _bad(f"{key} must be >= {rule['minimum']}")
            if "maximum" in rule and value > rule["maximum"]:
                raise _bad(f"{key} must be <= {rule['maximum']}")
        elif typ == "number":
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise _bad(f"{key} must be a finite number")
            if "minimum" in rule and value < rule["minimum"]:
                raise _bad(f"{key} must be >= {rule['minimum']}")
            if "maximum" in rule and value > rule["maximum"]:
                raise _bad(f"{key} must be <= {rule['maximum']}")
        elif typ == "string":
            if not isinstance(value, str):
                raise _bad(f"{key} must be a string")
            if len(value) > rule.get("maxLength", 100000):
                raise _bad(f"{key} is too long")
            if len(value) < rule.get("minLength", 0):
                raise _bad(f"{key} is too short")
            if "enum" in rule and value not in rule["enum"]:
                raise _bad(f"{key} must be one of {', '.join(rule['enum'])}")
        elif typ == "array":
            if not isinstance(value, list):
                raise _bad(f"{key} must be an array")
            if len(value) < rule.get("minItems", 0):
                raise _bad(f"{key} is too short")
            if len(value) > rule.get("maxItems", 100000):
                raise _bad(f"{key} is too long")
            items = rule.get("items", {})
            if items.get("type") == "string":
                for i, item in enumerate(value):
                    if not isinstance(item, str):
                        raise _bad(f"{key}[{i}] must be a string")
                    if len(item) < items.get("minLength", 0) or len(item) > items.get("maxLength", 100000):
                        raise _bad(f"{key}[{i}] has an invalid length")
                if name == "nd_trace_events" and key == "events" and len(set(value)) != len(value):
                    raise _bad("events must not contain duplicate names")
        elif typ == "object":
            if not isinstance(value, dict):
                raise _bad(f"{key} must be an object")
    if name == "nd_trace_events":
        action = arguments["action"]
        if action != "start" and ({"events", "max_events"} & set(arguments)):
            raise _bad("events/max_events are only valid with action=start")
        if action != "read" and ({"since_seq", "limit"} & set(arguments)):
            raise _bad("since_seq/limit are only valid with action=read")
    return dict(arguments)


def is_v07_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES


def call_v07_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    try:
        params = validate_v07_arguments(name, arguments)
    except ValueError as exc:
        return {"content": [{"type": "text", "text": str(exc)}], "isError": True}
    result, error = server._bridge_call(name[3:], params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return {"content": [{"type": "text", "text": f"mailbox protocol error: {name} result must be a JSON object"}], "isError": True}
    text = json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return {"content": [{"type": "text", "text": text}], "structuredContent": result}
