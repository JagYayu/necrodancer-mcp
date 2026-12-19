"""NecroMCP v0.5 debug-command tools.

The first is a read-only catalogue. The second invokes a registered command
through necro.debug.DebugCommands.commands after the same DebugEval.isEnabled
gate the in-game Lua console uses. This is an intentional, guarded state-changing
debugging interface; not a general Lua evaluator.
"""

from __future__ import annotations

import json
import re
from typing import Any

NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]{0,95}$")

TOOL_DEFINITIONS: list[dict[str, Any]] = [
    {
        "name": "nd_list_debug_commands",
        "title": "List registered NecroDancer DebugCommands",
        "description": (
            "Read-only catalogue of entries in necro.debug.DebugCommands.commands "
            "(the registry used by the in-game Lua console), with safe parameter-name "
            "hints from DebugUtilities.getParameterNames when available. Does not run "
            "a command. Commands registered only via event.debugCommand are callable "
            "by name but may not be enumerable in this table."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
    },
    {
        "name": "nd_run_debug_command",
        "title": "Run one NecroDancer DebugCommand",
        "description": (
            "Run one command from necro.debug.DebugCommands.commands by name with "
            "an optional JSON args array (0-16 items). Requires local single-player "
            "and the same DebugEval.isEnabled gate as the in-game Lua console; "
            "returns debug_console_disabled if gated off. Mirrors the console's "
            "leaderboard-disabled session side effect and marks leaderboard_disabled=true. "
            "This is a state-changing debugging interface: commands can spawn, "
            "change level, modify game state, etc. It is not a general Lua evaluator "
            "and returns only a safe scalar preview of a command return value. "
            "The caller must verify effects with nd_get_state/nd_get_view/nd_read_log_tail."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "name": {"type": "string", "description": "Debug command name, e.g. spawn, level, char, timeScale."},
                "args": {"type": "array", "items": {}, "minItems": 0, "maxItems": 16, "description": "Optional positional arguments passed unchanged to the command."},
            },
            "required": ["name"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False},
    },
]

NEW_TOOL_NAMES = tuple(item["name"] for item in TOOL_DEFINITIONS)


def _bad(message: str) -> ValueError:
    return ValueError("invalid_arguments: " + message)


def validate_v05_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    if name not in NEW_TOOL_NAMES:
        raise _bad("unknown v0.5 tool")
    if name == "nd_list_debug_commands":
        if arguments:
            raise _bad("nd_list_debug_commands takes no arguments")
        return {}
    extra = set(arguments) - {"name", "args"}
    if extra:
        raise _bad("nd_run_debug_command does not accept: " + ", ".join(sorted(extra)))
    command_name = arguments.get("name")
    if not isinstance(command_name, str) or NAME_RE.fullmatch(command_name) is None:
        raise _bad("name must match [A-Za-z_][A-Za-z0-9_]{0,95}")
    args = arguments.get("args", [])
    if not isinstance(args, list) or len(args) > 16:
        raise _bad("args must be an array of 0-16 JSON values")
    return {"name": command_name, "args": args}


def is_v05_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES


def call_v05_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    try:
        params = validate_v05_arguments(name, arguments)
    except ValueError as exc:
        return {"content": [{"type": "text", "text": str(exc)}], "isError": True}
    result, error = server._bridge_call(name[3:], params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return {"content": [{"type": "text", "text": f"mailbox protocol error: {name} result must be a JSON object"}], "isError": True}
    text = json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return {"content": [{"type": "text", "text": text}], "structuredContent": result}
