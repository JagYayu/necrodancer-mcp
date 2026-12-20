"""NecroMCP v1.2: trimmed full snapshot and scenario facility helpers."""
from __future__ import annotations
import json
from typing import Any

READ = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}
DANGER = {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False}

TOOL_DEFINITIONS: list[dict[str, Any]] = [
    {
        "name": "nd_get_snapshot",
        "title": "Read a trimmed full-run snapshot with explicit pagination",
        "description": "Read-only schema_version=necromcp.snapshot.v1 fine-grained snapshot for the active local run. Sections: run (run_id, seed, level_seed, mode_id, level/floor/zone, current_turn_id, beat_counter, paused), player, actors (all live entities with position sorted by id: hp/facing/beat counters plus bounded scalar fields for common state components: ai, aggro, actionDelay, autoCast, charge, grab, apparition, stun, visibility, hasMoved), tiles, and vision. Default returns all sections; include chooses a subset. All coordinates are tile coordinates (+x right, +y down). actor_offset/actor_limit and tile_offset/tile_limit page the large arrays. actor_query filters actor type_name substring (case-insensitive); actor_components selects actor ECS components to read. Missing components are simply omitted (never an error); use nd_get_entity for exact per-component null/errors. This is NOT perception-gated; unlike nd_get_view it reads the whole level.",
        "inputSchema": {"type": "object", "additionalProperties": False, "properties": {
            "include": {"type": "array", "items": {"type": "string", "enum": ["run", "player", "actors", "tiles", "vision"]}, "minItems": 1, "maxItems": 5, "uniqueItems": True, "description": "Optional non-empty subset of snapshot sections. Default: all five."},
            "actor_offset": {"type": "integer", "minimum": 0, "description": "Zero-based actor offset (default 0)."},
            "actor_limit": {"type": "integer", "minimum": 0, "maximum": 500, "description": "Maximum actors returned (0-500, default 200)."},
            "tile_offset": {"type": "integer", "minimum": 0, "description": "Zero-based tile offset in row-major order (default 0)."},
            "tile_limit": {"type": "integer", "minimum": 0, "maximum": 1200, "description": "Maximum tiles returned (0-1200, default 300)."},
            "actor_query": {"type": "string", "maxLength": 120, "description": "Optional case-insensitive substring filter on type_name."},
            "actor_components": {"type": "array", "items": {"type": "string", "minLength": 1, "maxLength": 80}, "minItems": 1, "maxItems": 32, "uniqueItems": True, "description": "Optional ECS component names to read as scalar fields for each actor (default is a curated state set)."},
        }},
        "annotations": READ,
    },
    {
        "name": "nd_scenario_apply",
        "title": "Validate then apply a bounded in-memory scenario fixture",
        "description": "⚠ State-changing debug/scenario helper (no leaderboard or save safety). Requires an active local run and paused state. operations is a non-empty array of 1-128 objects. Supported ops: clear_ai {op, optional type_name} deletes non-player entities with the ai component; delete_entity {id}; spawn_entity {type_name,x,y} absolute tile via Object.spawn; set_actor {id,hp?,max_hp?,facing?,aggro?,revealed?}; set_component {id,component,field,value} for a schema-known scalar field; set_tile {x,y,tile_name} via tile.setType. ALL operations are validated before any mutation (dry_run:true only validates). Operations are checked against the initial state; they cannot reference an entity id created by an earlier spawn. Validation failure leaves state untouched. Runtime errors during apply are returned as internal_error with partial count; no rollback is promised. Returns before/after compact summaries and applied details.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["operations"], "properties": {
            "operations": {"type": "array", "minItems": 1, "maxItems": 128, "items": {"type": "object", "additionalProperties": True}, "description": "Operations applied in order after full validation. See description for allowed op fields."},
            "dry_run": {"type": "boolean", "description": "If true validate and summarize only; default false."},
        }},
        "annotations": DANGER,
    },
    {
        "name": "nd_scenario_reset_run",
        "title": "Schedule an in-place run restart using the current options",
        "description": "⚠ State-changing debug helper. Requires a paused local single-player run. Calls the game's GameSession.restart(0) with the current run options (no seed/character override); the restart is scheduled asynchronously and this returns before it completes. Poll nd_get_state until in_run is true with a fresh low current_turn_id. Dies/losses or external state may change. No arguments.",
        "inputSchema": {"type": "object", "additionalProperties": False, "properties": {}},
        "annotations": DANGER,
    },
]

NEW_TOOL_NAMES = tuple(t["name"] for t in TOOL_DEFINITIONS)

def _bad(message: str) -> ValueError:
    return ValueError("invalid_arguments: " + message)

def validate_v09_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    if not isinstance(arguments, dict):
        raise _bad("arguments must be an object")
    if name == "nd_scenario_reset_run":
        if arguments:
            raise _bad("nd_scenario_reset_run takes no arguments")
        return {}
    if name == "nd_get_snapshot":
        allowed = {"include", "actor_offset", "actor_limit", "tile_offset", "tile_limit", "actor_query", "actor_components"}
        if not set(arguments) <= allowed:
            raise _bad("unknown snapshot parameter")
        for key in ("actor_offset", "actor_limit", "tile_offset", "tile_limit"):
            if key in arguments and (isinstance(arguments[key], bool) or not isinstance(arguments[key], int)):
                raise _bad(key + " must be an integer")
        for key in ("actor_query",):
            if key in arguments and (not isinstance(arguments[key], str) or len(arguments[key]) > 120):
                raise _bad(key + " must be a string of at most 120 characters")
        for key in ("include", "actor_components"):
            if key in arguments:
                value = arguments[key]
                if not isinstance(value, list) or not value or len(value) != len(set(value)) or any(not isinstance(x, str) for x in value):
                    raise _bad(key + " must be a non-empty unique array of strings")
        if "include" in arguments and any(x not in {"run", "player", "actors", "tiles", "vision"} for x in arguments["include"]):
            raise _bad("include must contain only run, player, actors, tiles, vision")
        return dict(arguments)
    if name == "nd_scenario_apply":
        if set(arguments) - {"operations", "dry_run"}:
            raise _bad("nd_scenario_apply accepts only operations and dry_run")
        operations = arguments.get("operations")
        if not isinstance(operations, list) or not 1 <= len(operations) <= 128 or any(not isinstance(x, dict) for x in operations):
            raise _bad("operations must be an array of 1-128 objects")
        if "dry_run" in arguments and not isinstance(arguments["dry_run"], bool):
            raise _bad("dry_run must be a boolean")
        return dict(arguments)
    raise _bad("unknown v0.9 tool")

def is_v09_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES

def call_v09_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    try:
        params = validate_v09_arguments(name, arguments)
    except ValueError as exc:
        return {"content": [{"type": "text", "text": str(exc)}], "isError": True}
    result, error = server._bridge_call(name[3:], params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return {"content": [{"type": "text", "text": f"mailbox protocol error: {name} result must be a JSON object"}], "isError": True}
    text = json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return {"content": [{"type": "text", "text": text}], "structuredContent": result}
