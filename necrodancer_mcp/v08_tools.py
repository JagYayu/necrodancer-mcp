"""NecroMCP v0.8: read-only animation-contract and sprite-atlas diagnostics."""

from __future__ import annotations

import json
import math
from typing import Any

READ = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}

TOOL_DEFINITIONS: list[dict[str, Any]] = [
    {
        "name": "nd_get_animation_contract",
        "title": "Read one entity type's sprite and animation frame contract",
        "description": "Read-only contract derived from the live merged ECS prototype: sprite texture, cell width/height, spriteSheet.frameX/frameY, and the maximum 1-based frameX/frameY found in animation frames and frame* fields across sprite/animation components. Reports required columns/rows and compares them with gfx.getImageSize(texture) to catch too-small atlases. validation_status is pass, fail, unknown or not_applicable; violations explain mismatches; sources and optional clips show where values came from. Conservative static prototype scan only: does not run animation logic, check timing, directional rows or rendering, so valid does not prove the visual result. For a namespace sweep use nd_validate_sprite_atlas. A live frame index is readable with nd_get_entity component spriteSheet.",
        "inputSchema": {"type": "object", "additionalProperties": False, "required": ["entity_type"], "properties": {
            "entity_type": {"type": "string", "minLength": 1, "maxLength": 200, "description": "Exact entity type name, e.g. from nd_list_entity_types."},
            "include_clips": {"type": "boolean", "description": "Include compact animation component names/frame counts, default true."},
        }},
        "annotations": READ,
    },
    {
        "name": "nd_validate_sprite_atlas",
        "title": "Validate sprite atlas capacity for one entity type or a namespace query",
        "description": "Read-only batch form for animation-asset validation. Pass exactly one of entity_type or query. With query, scans sprite-bearing entity types whose names contain the substring (case-insensitive), sorted by name, default limit 20 (max 100). Each item has the same conservative fields as nd_get_animation_contract without clips; returns valid_count, invalid_count, all_valid, results and violations. It only compares texture dimensions with scanned maximum frame indices. Dynamic or unreadable values can make a result unknown; unknown is not a pass. A pass is not a guarantee of animation timing or visual quality.",
        "inputSchema": {"type": "object", "additionalProperties": False, "properties": {
            "entity_type": {"type": "string", "minLength": 1, "maxLength": 200, "description": "Validate exactly this entity type."},
            "query": {"type": "string", "minLength": 1, "maxLength": 200, "description": "Validate matching sprite-bearing entity types, e.g. a mod namespace prefix."},
            "limit": {"type": "integer", "minimum": 1, "maximum": 100, "description": "For query mode: maximum sorted entity types to check, default 20."},
        }},
        "annotations": READ,
    },
]

NEW_TOOL_NAMES = tuple(item["name"] for item in TOOL_DEFINITIONS)


def _bad(message: str) -> ValueError:
    return ValueError(f"invalid_arguments: {message}")


def validate_v08_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    if name not in NEW_TOOL_NAMES:
        raise _bad("unknown v0.8 tool")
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
        elif typ == "boolean":
            if type(value) is not bool:
                raise _bad(f"{key} must be a boolean")
        elif typ == "string":
            if not isinstance(value, str):
                raise _bad(f"{key} must be a string")
            if len(value) > rule.get("maxLength", 100000):
                raise _bad(f"{key} is too long")
            if len(value) < rule.get("minLength", 0):
                raise _bad(f"{key} is too short")
        elif typ == "number":
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise _bad(f"{key} must be a finite number")
    if name == "nd_validate_sprite_atlas":
        has_type = "entity_type" in arguments
        has_query = "query" in arguments
        if has_type == has_query:
            raise _bad("pass exactly one of entity_type or query")
        if has_type and "limit" in arguments:
            raise _bad("limit is only valid with query")
    return dict(arguments)


def is_v08_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES


def call_v08_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    try:
        params = validate_v08_arguments(name, arguments)
    except ValueError as exc:
        return {"content": [{"type": "text", "text": str(exc)}], "isError": True}
    result, error = server._bridge_call(name[3:], params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return {"content": [{"type": "text", "text": f"mailbox protocol error: {name} result must be a JSON object"}], "isError": True}
    text = json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return {"content": [{"type": "text", "text": text}], "structuredContent": result}
