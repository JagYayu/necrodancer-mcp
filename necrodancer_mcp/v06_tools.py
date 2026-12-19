"""NecroMCP v0.6 schemas, live entities, menu control, dynamic Lua execution.

The first group of tools performs bounded read-only inspection of runtime schema
and live ECS data.  Three tools intentionally act: nd_set_character_soundtrack,
nd_menu_action, and nd_run_lua.  Their annotations and descriptions state the
boundary explicitly.  nd_run_lua is an escape hatch and is marked destructive.
"""

from __future__ import annotations

import json
from typing import Any

READ = {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}
WRITE = {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False}
DANGER = {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False}


def _tool(name: str, title: str, description: str, properties: dict[str, Any] | None = None,
          required: list[str] | None = None, annotations: dict[str, bool] | None = None) -> dict[str, Any]:
    schema: dict[str, Any] = {"type": "object", "properties": properties or {}, "additionalProperties": False}
    if required:
        schema["required"] = required
    return {"name": name, "title": title, "description": description, "inputSchema": schema,
            "annotations": dict(annotations or READ)}


_INT = lambda minimum, maximum, description: {"type": "integer", "minimum": minimum, "maximum": maximum, "description": description}
_STR = lambda description, maximum=200: {"type": "string", "maxLength": maximum, "description": description}
_BOOL = lambda description: {"type": "boolean", "description": description}


TOOL_DEFINITIONS: list[dict[str, Any]] = [
    _tool("nd_list_entity_types", "List entity prototypes",
          "Read-only paginated index of live ECS entity prototypes (type names) known to the current game schema, including mod-provided types. Optional substring query and component filter. Returns matched query count plus total/offset/returned/truncated and type_names (or entries with component_count when schema details are needed; see the result). Use nd_get_entity_schema for one duplicate.",
          {"query": _STR("Case-insensitive substring of the entity type name.", 100),
           "component": _STR("Only types that have this component (must be a registered component name)."),
           "offset": _INT(0, 1000000, "Zero-based page offset."), "limit": _INT(1, 200, "Page size (1-200).")}),
    _tool("nd_get_entity_schema", "Read an entity prototype's components and fields",
          "Read-only detailed schema for one ECS entity prototype (type_name): components with field names, source-inferred value type, default, mutability, and enum names where known. component narrows to one component; include_fields=false returns component names/counts only. Field type is inferred from runtime normalizers and must be treated as a source-driven heuristic, not a contract.",
          {"type_name": _STR("Exact entity type name from nd_list_entity_types.", 200),
           "component": _STR("Optional component name to narrow the result."),
           "include_fields": _BOOL("Include field descriptors (default true).")}, ["type_name"]),
    _tool("nd_list_components", "List ECS component definitions",
          "Read-only index of registered ECS component names (ecs.listComponentNames), including mod components. Optional case-insensitive substring query. Use nd_get_component_schema for fields, defaults and mutability.",
          {"query": _STR("Case-insensitive substring of component name.", 100)}),
    _tool("nd_get_component_schema", "Read one ECS component definition",
          "Read-only schema for one registered component: field names, source-inferred value types, defaults, mutability and enum information where available. Types are inferred dynamically from normalizers; this is not a static API contract.",
          {"component": _STR("Exact component name from nd_list_components.")}, ["component"]),
    _tool("nd_list_tiles", "List registered tile types",
          "Read-only bounded index of registered tile ids from necro.game.tile.TileTypes.getMaximumTileID/getTileInfo. Optional query and offset/limit. Use nd_get_tile_schema for scalar metadata about one tile id.",
          {"query": _STR("Case-insensitive substring of tile metadata or name.", 100),
           "offset": _INT(0, 1000000, "Zero-based page offset."), "limit": _INT(1, 200, "Page size (1-200).")}),
    _tool("nd_get_tile_schema", "Read metadata for one tile id",
          "Read-only scalar metadata for a registered tile id via TileTypes.getTileInfo: name, tileset and other scalar fields exposed by the 4.2.1 game. This is runtime tile metadata, not a static schema catalog.",
          {"tile_id": _INT(0, 1000000, "Tile id from nd_list_tiles.")}, ["tile_id"]),
    _tool("nd_get_segments", "Read dynamic map area/segment info",
          "Read-only current level Segment information: segment count and bounds for level segment 0 plus each numbered segment (x, y, width, height). Uses Segment.getCount/getBounds/getSegmentIDAt on demand; outside a run it reports in_run=false. No map is modified."),
    _tool("nd_list_enums", "List enum objects discovered in the loaded Lua runtime",
          "Read-only index of enum tables created with enum.sequence/enum.string/enum.bitmask (and compatible enum-like modules) discovered by scanning the loaded module graph. Includes mod-added enum tables. Optional query/include_values/offset/limit; dynamic values may include aliases. Every record includes accepted_names (full name plus unique dotted suffixes usable for nd_get_enum) and preview_values (the first five entries); include_values=true adds the complete values array. Heuristic discovery is bounded and source-reviewed; see nd_get_enum for exact fields.",
          {"query": _STR("Case-insensitive substring matched against enum name.", 200),
           "include_values": _BOOL("Include value entries for each enum (default false)."),
           "offset": _INT(0, 1000000, "Zero-based page offset."), "limit": _INT(1, 200, "Page size (1-200).")}),
    _tool("nd_get_enum", "Read one enum's values and metadata",
          "Read-only details of one enum discovered by nd_list_enums: kind (sequence/string/bitmask), values, key aliases, pretty names and raw data where available, plus accepted_names (full name and unique suffixes you can pass here). name must exactly match the discovered enum name or be a unique suffix. Includes enum entries registered dynamically by mods.",
          {"name": _STR("Enum name or unique suffix from nd_list_enums.", 300)}, ["name"]),
    _tool("nd_list_custom_actions", "List Action.Special actions including mod custom actions",
          "Read-only list of Action.Special enum entries built from its valueList/keyList, including third-party ids registered by mods. Shows action_id, key, built_in versus is_custom, action category and ability flags when readable. Use the shown action_id with nd_act action_id (or the named action tokens for built-ins).",
          {"include_builtin": _BOOL("Include built-in entries as well as custom entries (default true).")}),
    _tool("nd_list_soundtracks", "Read soundtrack artists and character mappings",
          "Read-only soundtrack state: artist ids/names, availability, defaults/exclusions, character list and each character's current artist, active/default/vocalist ids, and whether custom music is enabled. Use nd_set_character_soundtrack to change one character's artist."),
    _tool("nd_set_character_soundtrack", "Set a character's soundtrack artist",
          "Change the soundtrack artist for one playable character through the same soundtrack.setCharacterArtist path used by the in-game Change Soundtrack menu. artist_id must be a listed Soundtrack.Artist id; 0 clears the override (default). Returns previous/changed state. This changes user-visible audio state and may persist in game configuration.",
          {"character": _STR("Playable character type from nd_list_soundtracks.", 200),
           "artist_id": {"type": ["integer", "null"], "description": "Artist id from nd_list_soundtracks, or 0/null to clear."}},
          ["character", "artist_id"], WRITE),
    _tool("nd_get_attack_flags", "Read dynamic Attack.Flag and FlagGroup values",
          "Read-only dynamic listing of Attack.Flag entries and FlagGroup membership (bitmask-checked memberships where available). Includes mod-added values because it reads the live enum tables, not a fixed allowlist."),
    _tool("nd_get_descent_types", "Read dynamic Descent.Type values",
          "Read-only dynamic listing of Descent.Type values (including mod-added entries) from the live enum tables, with key names, numeric ids and available pretty names."),
    _tool("nd_query_entities", "Query live ECS entities",
          "Read-only query of current live ECS entities (optionally component-derived). Returns bounded records with id/type_name/x/y/hp/max_hp and total/returned/truncated. type_name, substring name query, offset and limit refine the query. Use nd_get_entity with component/include_fields to read one entity's component fields.",
          {"type_name": _STR("Exact entity type name filter.", 200),
           "component": _STR("Only entities with this ECS component."),
           "query": _STR("Case-insensitive substring of entity.name.", 200),
           "offset": _INT(0, 1000000, "Zero-based page offset."), "limit": _INT(1, 200, "Page size (1-200).")}),
    _tool("nd_get_entity", "Read one live entity's components/fields",
          "Read-only detail for a live ECS entity by numeric id: type_name, position, hp/max_hp if present, and components. By default returns component names only (fast). Pass component to read one component's fields, or include_fields:true to read fields of every component (slow; component is preferred). Values are JSON-safe approximations (tables clipped, functions omitted). Use nd_query_entities to find ids.",
          {"id": _INT(1, 1000000000, "Live entity id from nd_query_entities."),
           "component": _STR("Optional component name to inspect only that component."),
           "include_fields": {"type": "boolean", "description": "Include all component fields when no component is specified. Slow for entities with many components; prefer component."}}, ["id"]),
    _tool("nd_get_tile_at", "Read the tile metadata at one map coordinate",
          "Read-only lookup of the current run tile at integer map x,y: in_bounds, tile_id, name, solid and scalar tile info. Requires a single-player run; outside a run returns {in_run:false}. Coordinates use +x right, +y down.",
          {"x": {"type": "integer", "description": "Map x coordinate (+x right)."},
           "y": {"type": "integer", "description": "Map y coordinate (+y down)."}}, ["x", "y"]),
    _tool("nd_get_errors", "Read live Lua error state and event handler problems",
          "Read-only error diagnostics beyond hasError booleans: error_mods, errorLines and executionErrors obtained via std.getfenv on system.debug.Errors, ScriptLoader load errors, and invalid/duplicate handler counts. Does not call collectErrors and does not clear errors. Bounded to 50 records; scalar error strings clipped to 2000 characters."),
    _tool("nd_get_event_handlers", "List registered event handlers or one event's handlers",
          "Read-only events registry inspection via Events.getEventTypes/getRegisteredFunctions/getModificationCount. With event returns that event's handlers (name, key, script, mod owner prefix, mod priority, override count) plus handler_count (after filter) and total_handler_count. Without event lists page events with handler counts; query performs a case-insensitive substring match. Optional mod filter (first dotted script prefix) restricts to that owner in both modes. Limited to 200 items per call; mod and game handlers are included by default.",
          {"event": _STR("Exact event name (omit to list events with counts).", 200),
           "query": _STR("Case-insensitive event-name substring when listing.", 200),
           "offset": _INT(0, 1000000, "Zero-based page offset."), "limit": _INT(1, 200, "Page size (1-200)."),
           "mod": _STR("Optional owner prefix: only handlers whose script belongs to this mod (first dotted prefix of script name).", 200)}),
    _tool("nd_menu_action", "Control the current NecroDancer menu without a screen",
          "⚠ State-changing menu control: select, activate, left, right, special or back on the CURRENT menu only, using the same entry action callbacks as the UI. Call nd_get_menu first and use its selected_id/entries. select requires exactly one of id or index; other actions use the current selection. Engine menu texts are not fully exposed: get_menu returns entries where the internal menu exposes them. May run whichever action is selected (including transitions); no blind repeated calls.",
          {"action": {"type": "string", "enum": ["select", "activate", "left", "right", "special", "back"]},
           "id": {"type": ["string", "number"], "description": "For select: entry id from nd_get_menu."},
           "index": _INT(1, 10000, "For select: 1-based entry index from nd_get_menu.")}, ["action"], DANGER),
    _tool("nd_run_lua", "⚠ Execute arbitrary Lua in the game process (sandbox escape)",
          "⚠ WARNING: executes an arbitrary Lua chunk in the game process via core.StandardLibrary.loadstring, deliberately bypassing the normal mod sandbox. Malicious or mistaken code can read or modify client files, corrupt state, crash the game or invalidate a session; it is a local developer escape hatch, not a safe read-only probe. code is a Lua chunk (<=64000 chars); optional args are passed as ...; max_steps counts VM instructions (1000-50000000, default 2000000) and aborts an over-budget chunk. Returns type-tagged JSON-safe values up to 16 returns. It does NOT automatically wait for game ticks. Do not use for routine reads when a typed nd_* tool exists.",
          {"code": {"type": "string", "minLength": 1, "maxLength": 64000, "description": "Lua chunk body; use return to get values."},
           "args": {"type": "array", "items": {}, "description": "Optional positional arguments passed as ... to the chunk."},
           "max_steps": _INT(1000, 50000000, "Instruction budget (VM hook); default 2000000.")}, ["code"], DANGER),
]

NEW_TOOL_NAMES = tuple(item["name"] for item in TOOL_DEFINITIONS)


def _bad(message: str) -> ValueError:
    return ValueError(f"invalid_arguments: {message}")


def _str_or_number(value: Any) -> bool:
    return (isinstance(value, str) and len(value) <= 300) or (isinstance(value, (int, float)) and not isinstance(value, bool))


def validate_v06_arguments(name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    if name not in NEW_TOOL_NAMES:
        raise _bad("unknown v0.6 tool")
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
            if key == "artist_id" and name == "nd_set_character_soundtrack":
                continue
            raise _bad(f"{key} cannot be null")
        typ = rule.get("type")
        if typ == "integer":
            if type(value) is not int:
                raise _bad(f"{key} must be an integer")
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
            if value == "" and key != "query":
                raise _bad(f"{key} must not be empty")
        elif typ == "boolean":
            if type(value) is not bool:
                raise _bad(f"{key} must be boolean")
        elif typ == "array":
            if not isinstance(value, list):
                raise _bad(f"{key} must be an array")
        elif isinstance(typ, list):
            if "null" in typ and value is None:
                continue
            if "integer" in typ and type(value) is int:
                pass
            elif "string" in typ and isinstance(value, str):
                pass
            elif "number" in typ and isinstance(value, (int, float)) and not isinstance(value, bool):
                pass
            else:
                raise _bad(f"{key} has the wrong type")
    if name == "nd_menu_action" and arguments.get("action", "select") == "select":
        if (arguments.get("id") is None) == (arguments.get("index") is None):
            raise _bad("select requires exactly one of id or index")
    return dict(arguments)


def is_v06_tool(name: str) -> bool:
    return name in NEW_TOOL_NAMES


def call_v06_tool(server: Any, name: str, arguments: dict[str, Any]) -> dict[str, Any]:
    try:
        params = validate_v06_arguments(name, arguments)
    except ValueError as exc:
        return {"content": [{"type": "text", "text": str(exc)}], "isError": True}
    result, error = server._bridge_call(name[3:], params)
    if error is not None:
        return error
    if not isinstance(result, dict):
        return {"content": [{"type": "text", "text": f"mailbox protocol error: {name} result must be a JSON object"}], "isError": True}
    text = json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    return {"content": [{"type": "text", "text": text}], "structuredContent": result}
