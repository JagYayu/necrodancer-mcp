"""Minimal stdio MCP server for the NecroDancer local single-player bridge.

It exposes nd_get_state (read-only) and nd_act (one fixed
direction through the normal input API). It speaks newline-delimited JSON-RPC
2.0 (MCP stdio transport) and never writes to stdout except protocol messages.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys
import traceback
from pathlib import Path
from typing import Any, TextIO

from . import __version__
from .profiles import DEFAULT_PROFILE, PROFILE_ENV, PROFILE_NAMES, resolve_profile, visible_tool_names
from .mailbox import (
    DEFAULT_TIMEOUT_MS,
    MailboxClient,
    MailboxProtocolError,
    MailboxResponseError,
    MailboxTimeout,
    default_mailbox_dir,
)

MCP_PROTOCOL_VERSION = "2025-06-18"
SUPPORTED_PROTOCOL_VERSIONS = ("2025-06-18", "2025-03-26", "2024-11-05")
ACT_DIRECTIONS = ("up", "down", "left", "right", "up_right", "up_left", "down_left", "down_right")
ACT_TOKENS = ("up", "down", "left", "right", "up_right", "up_left", "down_left", "down_right", "wait", "bomb", "item_1", "item_2", "spell_1", "spell_2", "throw")
STEP_TOKENS = ("up", "down", "left", "right", "up_right", "up_left", "down_left", "down_right", "wait")
RUN_STEPS_MAX = 16
VIEW_RADIUS = 4
VIEW_RADIUS_MIN = 1
VIEW_RADIUS_MAX = 8
VIEW_INCLUDE = ("tiles", "entities", "resources")
VIEW_TILE_KINDS = {"floor", "wall_or_obstacle", "hazard", "item", "unknown", "out_of_bounds"}
from .planning import ExplorationLedger, plan_path
from .v03_tools import TOOL_DEFINITIONS as V03_TOOL_DEFINITIONS, call_v03_tool, is_v03_tool
from .v04_tools import TOOL_DEFINITIONS as V04_TOOL_DEFINITIONS, call_v04_tool, is_v04_tool
from .v05_tools import TOOL_DEFINITIONS as V05_TOOL_DEFINITIONS, call_v05_tool, is_v05_tool
from .v06_tools import TOOL_DEFINITIONS as V06_TOOL_DEFINITIONS, call_v06_tool, is_v06_tool
from .v07_tools import TOOL_DEFINITIONS as V07_TOOL_DEFINITIONS, call_v07_tool, is_v07_tool
from .v08_tools import TOOL_DEFINITIONS as V08_TOOL_DEFINITIONS, call_v08_tool, is_v08_tool
from .v09_tools import TOOL_DEFINITIONS as V09_TOOL_DEFINITIONS, call_v09_tool, is_v09_tool

SETTINGS_ALLOWLIST = ("music_volume", "sound_volume", "framerate_limit", "vsync")
SETTINGS_WRITABLE = ("music_volume", "sound_volume", "vsync")
VOLUME_SETTINGS = ("music_volume", "sound_volume")
AUDIO_VOLUME_STEP = 0.05
MUSIC_VOLUME_STEP = AUDIO_VOLUME_STEP
MOVE_TO_MAX_STEPS = 8
INVENTORY_RECORD_LIMIT = 64
INVENTORY_SLOT_LIMIT = 32
INVENTORY_SLOT_ITEM_LIMIT = 64


def _json_dumps(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def _tool_content(text: str, is_error: bool = False, structured: Any = None) -> dict[str, Any]:
    result: dict[str, Any] = {"content": [{"type": "text", "text": text}]}
    if is_error:
        result["isError"] = True
    if structured is not None:
        result["structuredContent"] = structured
    return result



_STATE_NUMERIC_KEYS = (
    "player_id", "entity_id", "hp", "max_hp", "x", "y",
    "level_number", "floor", "zone", "current_turn_id",
)
_VIEW_KEYS = {"orientation", "radius", "tiles", "entities", "entity_count_total", "resources", "truncated"}
_VIEW_ORIENTATION = "+x right, +y down; up is y-1"
_SETTINGS_KEYS = {
    "music_volume": "audio.music.volume",
    "sound_volume": "audio.sound.volume",
    "framerate_limit": "display.framerate",
    "vsync": "display.vsync",
}


def _is_finite_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _valid_state_fields(snapshot: Any, extra_keys: tuple[str, ...] = ()) -> bool:
    """Validate the shared get_state fields; extra_keys is for get_view's envelope."""
    if not isinstance(snapshot, dict) or snapshot.get("in_run") is not True:
        return False
    if set(snapshot) != {"in_run", "entity_name", *_STATE_NUMERIC_KEYS, *extra_keys}:
        return False
    if not isinstance(snapshot.get("entity_name"), str):
        return False
    return all(_is_finite_number(snapshot.get(key)) for key in _STATE_NUMERIC_KEYS)


def _get_view_problem(snapshot: Any) -> str | None:
    if isinstance(snapshot, dict) and snapshot.get("in_run") is False:
        return None if set(snapshot) == {"in_run"} else "get_view outside-run result must be exactly {in_run:false}"
    if not _valid_state_fields(snapshot, ("view",)):
        return "get_view state fields are missing or have the wrong types"
    view = snapshot.get("view")
    if not isinstance(view, dict) or set(view) != _VIEW_KEYS:
        return "get_view view fields are missing or unexpected"
    radius = view.get("radius")
    if (view.get("orientation") != _VIEW_ORIENTATION or not _is_int(radius)
            or radius < VIEW_RADIUS_MIN or radius > VIEW_RADIUS_MAX):
        return "get_view orientation/radius mismatch"
    side = 2 * radius + 1
    px, py = snapshot["x"], snapshot["y"]
    tiles = view.get("tiles")
    if not isinstance(tiles, list) or len(tiles) != side * side:
        return "get_view tiles must be a row-major square array for its radius"
    for i, tile in enumerate(tiles):
        if not isinstance(tile, dict) or set(tile) != {"x", "y", "kind"}:
            return "get_view tile record shape mismatch"
        if tile.get("x") != px - radius + (i % side) or tile.get("y") != py - radius + (i // side):
            return "get_view tile order/coordinates mismatch"
        if tile.get("kind") not in VIEW_TILE_KINDS:
            return "get_view tile kind is not allowlisted"
    entities = view.get("entities")
    if not isinstance(entities, list) or len(entities) > 24:
        return "get_view entities must be a list of at most 24"
    for entity in entities:
        if not isinstance(entity, dict) or not {"id", "name", "x", "y"} <= set(entity) <= {"id", "name", "x", "y", "kind", "hp", "max_hp"}:
            return "get_view entity record shape mismatch"
        if not _is_finite_number(entity.get("id")) or not isinstance(entity.get("name"), str):
            return "get_view entity id/name type mismatch"
        if not _is_finite_number(entity.get("x")) or not _is_finite_number(entity.get("y")):
            return "get_view entity coordinate type mismatch"
        if "kind" in entity and entity["kind"] != "item":
            return "get_view entity kind is invalid"
        if ("hp" in entity and not _is_finite_number(entity["hp"])) or ("max_hp" in entity and not _is_finite_number(entity["max_hp"])):
            return "get_view entity health type mismatch"
    total = view.get("entity_count_total")
    if not _is_int(total) or total < len(entities):
        return "get_view entity_count_total is invalid"
    resources = view.get("resources")
    if not isinstance(resources, dict) or not {"inventory", "inventory_total", "equipment", "equipment_total"} <= set(resources) <= {"inventory", "inventory_total", "equipment", "equipment_total", "gold", "diamonds"}:
        return "get_view resources shape mismatch"
    for key in ("inventory", "equipment"):
        names = resources.get(key)
        if not isinstance(names, list) or len(names) > 16 or not all(isinstance(n, str) for n in names):
            return "get_view inventory/equipment names are invalid"
        total_items = resources.get(key + "_total")
        if not _is_int(total_items) or total_items < len(names):
            return "get_view inventory/equipment totals are invalid"
    for key in ("gold", "diamonds"):
        if key in resources and not _is_finite_number(resources[key]):
            return "get_view resource counter type mismatch"
    truncated = view.get("truncated")
    if not isinstance(truncated, dict) or set(truncated) != {"entities", "inventory", "equipment"}:
        return "get_view truncated flags shape mismatch"
    if not all(isinstance(value, bool) for value in truncated.values()):
        return "get_view truncated flags must be booleans"
    return None


def _project_view(snapshot: dict[str, Any], include: tuple[str, ...] | None) -> dict[str, Any]:
    """Return only the requested view payload groups; small metadata always stays."""
    if include is None:
        return snapshot
    view = snapshot.get("view")
    if not isinstance(view, dict):
        return snapshot
    projected: dict[str, Any] = {
        "orientation": view["orientation"],
        "radius": view["radius"],
        "entity_count_total": view["entity_count_total"],
        "truncated": view["truncated"],
    }
    for key in include:
        projected[key] = view[key]
    result = dict(snapshot)
    result["view"] = projected
    return result

def _setting_value_problem(name: str, value: Any) -> str | None:
    """Validate one allowlisted writable setting value before any mailbox call."""
    if name not in SETTINGS_WRITABLE:
        return "name must be exactly: " + ", ".join(SETTINGS_WRITABLE)
    if name in VOLUME_SETTINGS:
        if not _is_finite_number(value) or value < 0 or value > 1:
            return f"{name} value must be a finite number in [0,1]"
        if abs(value / AUDIO_VOLUME_STEP - round(value / AUDIO_VOLUME_STEP)) > 1e-6:
            return f"{name} value must be on the 0.05 step grid"
        return None
    if name == "vsync":
        return None if isinstance(value, bool) else "vsync value must be a boolean"
    return f"{name} is read-only"


def _settings_problem(summary: Any) -> str | None:
    if not isinstance(summary, dict) or set(summary) != {"writable", "settings"}:
        return "get_settings result shape mismatch"
    if summary.get("writable") != list(SETTINGS_WRITABLE):
        return "get_settings writable list mismatch"
    entries = summary.get("settings")
    if not isinstance(entries, list) or len(entries) != len(SETTINGS_ALLOWLIST):
        return "get_settings allowlist entries missing"
    for entry, name in zip(entries, SETTINGS_ALLOWLIST):
        if not isinstance(entry, dict) or set(entry) != {"name", "key", "value"}:
            return "get_settings setting entry shape mismatch"
        if entry.get("name") != name or entry.get("key") != _SETTINGS_KEYS[name]:
            return "get_settings allowlist key mismatch"
        value = entry.get("value")
        if name in VOLUME_SETTINGS:
            if _setting_value_problem(name, value) is not None:
                return "get_settings volume value type/range mismatch"
        elif name == "vsync":
            if not isinstance(value, bool):
                return "get_settings vsync value must be boolean"
        elif not _is_finite_number(value):
            return "get_settings value type mismatch"
    return None


def _setting_write_problem(result: Any) -> str | None:
    if not isinstance(result, dict) or set(result) != {"name", "key", "previous", "value", "saved"}:
        return "set_setting result shape mismatch"
    name = result.get("name")
    if name not in SETTINGS_WRITABLE:
        return "set_setting result name is not writable"
    if result.get("key") != _SETTINGS_KEYS[name] or result.get("saved") is not True:
        return "set_setting result identity/saved mismatch"
    for key in ("previous", "value"):
        problem = _setting_value_problem(name, result.get(key))
        if problem is not None:
            return "set_setting result " + problem
    return None


def _inventory_record_problem(record: Any) -> str | None:
    if not isinstance(record, dict) or not {"id", "name"} <= set(record) <= {"id", "name", "quantity", "slot", "equipped"}:
        return "get_inventory item record shape mismatch"
    if not _is_finite_number(record.get("id")) or not isinstance(record.get("name"), str):
        return "get_inventory item id/name type mismatch"
    if "quantity" in record and (not _is_finite_number(record["quantity"]) or record["quantity"] < 0):
        return "get_inventory item quantity type/range mismatch"
    if "slot" in record and not isinstance(record["slot"], str):
        return "get_inventory item slot type mismatch"
    if "equipped" in record and not isinstance(record["equipped"], bool):
        return "get_inventory item equipped type mismatch"
    return None


def _get_inventory_problem(result: Any) -> str | None:
    if isinstance(result, dict) and result.get("in_run") is False:
        return None if set(result) == {"in_run"} else "get_inventory outside-run result must be exactly {in_run:false}"
    required = {"in_run", "player_id", "entity_id", "inventory", "inventory_total", "equipment", "equipment_total", "slots", "slot_count", "truncated"}
    allowed = required | {"gold", "diamonds"}
    if not isinstance(result, dict) or not required <= set(result) <= allowed or result.get("in_run") is not True:
        return "get_inventory result field set mismatch"
    for key in ("player_id", "entity_id"):
        if not _is_finite_number(result.get(key)):
            return "get_inventory player/entity id type mismatch"
    for key in ("gold", "diamonds"):
        if key in result and not _is_finite_number(result[key]):
            return "get_inventory counter type mismatch"
    for key, total_key in (("inventory", "inventory_total"), ("equipment", "equipment_total")):
        items = result.get(key)
        if not isinstance(items, list) or len(items) > INVENTORY_RECORD_LIMIT:
            return "get_inventory item list is too large or not a list"
        if any(_inventory_record_problem(record) is not None for record in items):
            return "get_inventory item record is invalid"
        total = result.get(total_key)
        if not _is_int(total) or total < len(items):
            return "get_inventory item total is invalid"
    slots = result.get("slots")
    if not isinstance(slots, list) or len(slots) > INVENTORY_SLOT_LIMIT:
        return "get_inventory slots is too large or not a list"
    names: list[str] = []
    for slot in slots:
        if not isinstance(slot, dict) or set(slot) != {"slot", "count", "item_ids"}:
            return "get_inventory slot record shape mismatch"
        name = slot.get("slot")
        ids = slot.get("item_ids")
        if not isinstance(name, str) or not name or not isinstance(ids, list) or len(ids) > INVENTORY_SLOT_ITEM_LIMIT:
            return "get_inventory slot name/item_ids invalid"
        if not _is_int(slot.get("count")) or slot["count"] < len(ids) or not all(_is_finite_number(i) for i in ids):
            return "get_inventory slot count/ids invalid"
        names.append(name)
    if names != sorted(names) or len(names) != len(set(names)):
        return "get_inventory slots must be sorted unique slot names"
    slot_count = result.get("slot_count")
    if not _is_int(slot_count) or slot_count < len(slots):
        return "get_inventory slot_count is invalid"
    flags = result.get("truncated")
    if not isinstance(flags, dict) or set(flags) != {"inventory", "equipment", "slots"} or not all(isinstance(v, bool) for v in flags.values()):
        return "get_inventory truncated flags mismatch"
    if result["inventory_total"] > len(result["inventory"]) and flags["inventory"] is not True:
        return "get_inventory inventory truncation flag missing"
    if result["equipment_total"] > len(result["equipment"]) and flags["equipment"] is not True:
        return "get_inventory equipment truncation flag missing"
    if slot_count > len(slots) and flags["slots"] is not True:
        return "get_inventory slots truncation flag missing"
    if any(slot["count"] > len(slot["item_ids"]) for slot in slots) and flags["slots"] is not True:
        return "get_inventory slot item truncation flag missing"
    return None


def _run_steps_problem(result: Any, actions: list[str]) -> str | None:
    if not isinstance(result, dict):
        return "run_steps result is not an object"
    required = {"requested", "attempted", "completed", "stopped", "results", "final_state"}
    if not required <= set(result) <= required | {"stopped_at"}:
        return "run_steps result field set mismatch"
    if result.get("requested") != len(actions):
        return "run_steps requested count mismatch"
    attempted, completed = result.get("attempted"), result.get("completed")
    if not _is_int(attempted) or not _is_int(completed) or not 0 <= completed <= attempted <= len(actions):
        return "run_steps counts are invalid"
    stopped = result.get("stopped")
    if not isinstance(stopped, bool):
        return "run_steps stopped is not boolean"
    steps = result.get("results")
    if not isinstance(steps, list) or len(steps) != attempted:
        return "run_steps results length mismatch"
    if not isinstance(result.get("final_state"), dict):
        return "run_steps final_state is not an object"
    accepted_seen = 0
    for i, (record, action) in enumerate(zip(steps, actions), 1):
        if not isinstance(record, dict) or record.get("index") != i or record.get("action") != action:
            return "run_steps record index/action mismatch"
        if record.get("ok") is False:
            if set(record) != {"index", "action", "ok", "error"} or not isinstance(record.get("error"), dict):
                return "run_steps error record shape mismatch"
            if set(record["error"]) != {"code", "message"} or not isinstance(record["error"].get("code"), str) or not isinstance(record["error"].get("message"), str):
                return "run_steps error record detail mismatch"
            continue
        if record.get("paused") is not True or not isinstance(record.get("accepted"), bool):
            return "run_steps step record needs accepted and paused:true"
        if record["accepted"] is True:
            if set(record) not in ({"index", "action", "accepted", "paused"}, {"index", "action", "accepted", "paused", "outcome"}) or ("outcome" in record and not isinstance(record.get("outcome"), dict)):
                return "run_steps accepted record has unexpected fields"
            accepted_seen += 1
        else:
            if set(record) != {"index", "action", "accepted", "reason", "paused"} or record.get("reason") != "input_rejected":
                return "run_steps rejected record has unexpected fields"
    if completed != accepted_seen:
        return "run_steps completed count does not equal accepted records"
    if stopped:
        stopping = result.get("stopped_at")
        if not _is_int(stopping) or stopping != attempted:
            return "run_steps stopped_at must equal attempted"
        if attempted == 0 or accepted_seen != attempted - 1:
            return "run_steps must stop only at the first non-accepted record"
        last = steps[-1]
        if last.get("ok") is not False and last.get("accepted") is True:
            return "run_steps claims stopped after a successful last record"
    else:
        if "stopped_at" in result:
            return "run_steps stopped:false must omit stopped_at"
        if attempted != len(actions) or completed != attempted:
            return "run_steps successful result must complete all requested steps"
    return None

def _get_state_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_get_state",
        "title": "Get NecroDancer state",
        "description": (
            "Read a snapshot of the active local NecroDancer run: player/entity "
            "ids, health, tile position, level, and turn. Returns {in_run:false} "
            "outside a run. Read-only; no game state is changed."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    }


def _tool_definitions(profile: str = "full") -> list[dict[str, Any]]:
    definitions = [
        _get_state_tool_definition(),
        _act_tool_definition(),
        _pause_tool_definition(),
        _resume_tool_definition(),
        _step_tool_definition(),
        _get_view_tool_definition(),
        _run_steps_tool_definition(),
        _get_settings_tool_definition(),
        _set_setting_tool_definition(),
        _plan_path_tool_definition(),
        _move_to_tool_definition(),
        _get_inventory_tool_definition(),
        _get_known_map_tool_definition(),
        *V03_TOOL_DEFINITIONS,
        *V04_TOOL_DEFINITIONS,
        *V05_TOOL_DEFINITIONS,
        *V06_TOOL_DEFINITIONS,
        *V07_TOOL_DEFINITIONS,
        *V08_TOOL_DEFINITIONS,
        *V09_TOOL_DEFINITIONS,
    ]
    wanted = visible_tool_names(profile)
    if wanted is None:
        return definitions
    allowed = set(wanted)
    return [definition for definition in definitions if definition.get("name") in allowed]


def _act_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_act",
        "title": "Submit one normal NecroDancer player action",
        "description": (
            "Submit one action through NecroDancer's normal player Input.add path. "
            "action accepts an orthogonal direction (up, down, left, right) or a named "
            "Action.Special token: wait (Idle), bomb, item_1, item_2, spell_1, spell_2, "
            "throw. direction remains a legacy alias for the four directions. "
            "action_id accepts any registration id from the live Action.Special enum, "
            "including third-party mods (call nd_list_custom_actions first). "
            "Returns accepted:true, or accepted:false with reason input_blocked or "
            "input_rejected; acceptance does not guarantee the action succeeds. "
            "Call nd_get_state afterward. This never writes position, health, enemies, "
            "or turn state directly."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {
                    "type": "string",
                    "enum": list(ACT_TOKENS),
                    "description": "One lowercase action token. Use game knowledge to pick a special action.",
                },
                "direction": {
                    "type": "string",
                    "enum": list(ACT_DIRECTIONS),
                    "description": "Legacy alias for the four movement directions; use action for new code.",
                },
                "action_id": {
                    "type": "integer",
                    "description": "A live Action.Special enum registration id from nd_list_custom_actions; use for third-party mod action ids.",
                },
            },
            "anyOf": [{"required": ["action"]}, {"required": ["direction"]}, {"required": ["action_id"]}],
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": True,
            "idempotentHint": False,
            "openWorldHint": False,
        },
    }

def _pause_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_pause",
        "title": "Pause NecroDancer",
        "description": (
            "Pause the current local single-player run through NecroDancer's normal "
            "state-control path. Returns {paused:true}; an already paused game is a "
            "no-op success. No position or other game data is written. Use "
            "nd_get_state or nd_step afterward."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    }


def _resume_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_resume",
        "title": "Resume NecroDancer",
        "description": (
            "Resume a paused local single-player run through NecroDancer's normal "
            "state-control path, without a beat count-in. Returns {paused:false}. "
            "An already unpaused run is a no-op success when input is clear."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    }


def _step_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_step",
        "title": "Take one pause-safe NecroDancer action step",
        "description": (
            "Requires an already paused local single-player run. Accepts exactly one of "
            "direction (eight directions plus wait), action (named Action token, including "
            "diagonals, special item/spell/bomb/throw tokens) or action_id (integer Direction/Special "
            "value, e.g. from nd_list_enum). Unpauses via normal state control, submits one "
            "gameInput.add, waits for the normal turn and re-pauses before returning. "
            "Success is {accepted:true,paused:true,outcome:{...}}; outcome carries the action, "
            "scheduled and observed turn ids, before/after light state and numeric hp/position deltas. "
            "It is a state delta, not a guarantee of the game's internal Action.Result enum. "
            "A rejected input returns accepted:false, reason input_rejected, paused:true. "
            "Never writes position, health, enemies, or turn state directly."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "direction": {"type": "string", "enum": list(STEP_TOKENS), "description": "Legacy direction/ wait token (now also diagonals)."},
                "action": {"type": "string", "enum": list(ACT_TOKENS), "description": "Named Action token including diagonals and Special tokens."},
                "action_id": {"type": "integer", "description": "Registered Action.Direction or Action.Special value from nd_list_enums/nd_get_enum (validated in-game)."},
            },
            "anyOf": [{"required": ["direction"]}, {"required": ["action"]}, {"required": ["action_id"]}],
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": True,
            "idempotentHint": False,
            "openWorldHint": False,
        },
    }

def _get_view_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_get_view",
        "title": "Read the local NecroDancer view",
        "description": (
            "Read-only, local single-player view for inspection. Outside a run it "
            "returns {in_run:false}; in a run it returns the get_state fields plus "
            "a local tile grid (default radius 4; optional radius 1-8; +x right, "
            "+y down), nearby visible entities other than the primary player, "
            "counters, inventory/equipment names and truncation flags. Optional "
            "include=[...] chooses any non-empty subset of tiles, entities, resources "
            "to omit other large payload groups. Tile coverage is perception-gated "
            "and may contain unknown cells; this is not an omniscient world dump. "
            "Never changes game state."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "radius": {"type": "integer", "minimum": VIEW_RADIUS_MIN, "maximum": VIEW_RADIUS_MAX, "default": VIEW_RADIUS},
                "include": {"type": "array", "items": {"type": "string", "enum": list(VIEW_INCLUDE)}, "minItems": 1, "maxItems": 3, "uniqueItems": True},
            },
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    }

def _run_steps_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_run_steps",
        "title": "Run a short pause-safe NecroDancer step sequence",
        "description": (
            "Requires a paused local single-player run. Runs 1-16 token sequence "
            "steps from the same pause-safe state machine as nd_step: "
            "up, down, left, right, diagonals or wait. It submits at most one normal Input.add "
            "per token, stops at the first rejection/error, does not retry, and "
            "leaves the game paused with a fresh final_state. Returns requested, "
            "attempted, completed, stopped (plus stopped_at when stopped), per-step "
            "results, and final_state. Accepted input does not by itself guarantee "
            "a move. Never writes game fields directly."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "actions": {
                    "type": "array",
                    "items": {"type": "string", "enum": list(STEP_TOKENS)},
                    "minItems": 1,
                    "maxItems": RUN_STEPS_MAX,
                    "description": "1-16 lowercase step tokens in execution order.",
                }
            },
            "required": ["actions"],
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": True,
            "idempotentHint": False,
            "openWorldHint": False,
        },
    }


def _get_settings_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_get_settings",
        "title": "Read allowlisted NecroDancer settings",
        "description": (
            "Read-only. Works in lobby or run. Returns the fixed writable list "
            "(music_volume, sound_volume, vsync) and four allowlisted settings: "
            "music_volume, sound_volume, framerate_limit, vsync. No config file "
            "or arbitrary setting keys are exposed."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    }


def _set_setting_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_set_setting",
        "title": "Set one allowlisted NecroDancer setting",
        "description": (
            "Set one of the explicit allowlisted user settings using the game's "
            "settings API and save user options: music_volume or sound_volume "
            "(each a finite number in [0,1] on the 0.05 grid; source-verified same "
            "percent setting), or vsync (boolean, a source-verified CHOICE with "
            "false/true choices). Returns the previous value and verified readback. "
            "Other names, arbitrary keys, wrong types, off-grid/range values and "
            "extra fields are rejected locally before any mailbox write."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "name": {"type": "string", "enum": list(SETTINGS_WRITABLE)},
                "value": {
                    "description": "A finite number in [0,1] on the 0.05 grid for music_volume/sound_volume, or a JSON boolean for vsync.",
                    "oneOf": [
                        {"type": "number", "minimum": 0, "maximum": 1},
                        {"type": "boolean"},
                    ],
                },
            },
            "required": ["name", "value"],
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    }


def _plan_path_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_plan_path",
        "title": "Plan a floor-only NecroDancer path",
        "description": (
            "Read-only. Fetch a fresh get_view and compute a shortest orthogonal BFS "
            "path from the current player to target (x,y) inside that 9x9 view. "
            "Only tiles whose kind is exactly floor may be traversed (never unknown, "
            "out_of_bounds, wall_or_obstacle, hazard, or item). Returns in_run, "
            "reachable, start, target, path records {x,y,direction}, directions for "
            "run_steps, steps, and observed_turn_id; unreachable gives reachable:false "
            "and a reason. Empty path is valid for the current tile. Entities are not "
            "used for safety decisions. No hidden map or input; never changes state."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "x": {"type": "integer", "description": "Target tile x in the current view."},
                "y": {"type": "integer", "description": "Target tile y in the current view."},
            },
            "required": ["x", "y"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
    }


def _move_to_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_move_to",
        "title": "Move to one visible floor tile safely",
        "description": (
            "For a paused local single-player run: fetch fresh get_view, plan a "
            f"shortest floor-only path to (x,y), require length <= {MOVE_TO_MAX_STEPS}, then submit "
            "EXACTLY that direction list once through nd_run_steps (same "
            "pause-safe state machine). Returns the plan, per-step results, final_state, "
            "and reached computed from the actual post-call state. Stops with "
            "reached:false if any step rejects/errors or the final coordinate differs. "
            "Unreachable/unknown/non-floor targets or a too-long path return a structured "
            "error before any input. No replan, resend, or retry; a timeout is ambiguous "
            "and the caller must re-read get_view. A fresh view is frozen for this plan: "
            "world changes while unpaused can invalidate it, and floor is not claimed safe."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "x": {"type": "integer", "description": "Target tile x in the current view."},
                "y": {"type": "integer", "description": "Target tile y in the current view."},
            },
            "required": ["x", "y"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False},
    }


def _get_inventory_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_get_inventory",
        "title": "Read NecroDancer inventory and equipment details",
        "description": (
            "Read-only. Outside a run returns {in_run:false}. Inside a run returns "
            "player_id/entity_id, inventory items in the game array order, equipment "
            "items, alphabetically sorted inventory slots with item_ids, stack quantity "
            "only when the game exposes itemStack.quantity (not inferred), optional "
            "slot/equipped links, optional gold/diamonds counters, totals, and bounded "
            "truncation flags. Missing item/equipment components yield empty arrays. "
            "Does not invent charges or other game state."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
    }


def _use_bomb_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_use_bomb",
        "title": "Submit one normal NecroDancer bomb action",
        "description": (
            "Requires a paused local single-player run. Uses the same pause-safe "
            "unpause, valid beat window, single normal Input.add, observe, repause "
            "state machine as nd_step, but with the one named non-movement "
            "action Action.Special.BOMB. No arbitrary action id or numeric action "
            "argument is accepted. Returns accepted:true,paused:true or "
            "accepted:false,reason:input_rejected,paused:true; acceptance alone does "
            "not claim explosion or consumption. Caller re-reads get_inventory/get_view."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": False, "destructiveHint": True, "idempotentHint": False, "openWorldHint": False},
    }


def _get_known_map_tool_definition() -> dict[str, Any]:
    return {
        "name": "nd_get_known_map",
        "title": "Read the process-local get_view observation cache",
        "description": (
            "Read-only server-local memory, no mailbox call. Returns tiles and counts "
            "accumulated only from non-unknown tiles of validated get_view results, "
            "plus frontier hints and metadata. authoritative is always false: this "
            "is a stale, bounded observation cache, not a map and not a safety "
            "guarantee. plan_path never reads it. Cache clears when get_view reports "
            "out-of-run, or when level/floor/zone changes or the turn ID rewinds."
        ),
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
    }


class McpStdioServer:
    """Synchronous, one-request-at-a-time MCP JSON-RPC server."""

    def __init__(self, mailbox: MailboxClient, in_stream: TextIO | None = None, out_stream: TextIO | None = None, profile: str = "full"):
        visible_tool_names(profile)
        self.mailbox = mailbox
        self.profile = profile
        self.ledger = ExplorationLedger()
        self.in_stream = in_stream or sys.stdin
        self.out_stream = out_stream or sys.stdout

    def _send(self, message: dict[str, Any]) -> None:
        self.out_stream.write(_json_dumps(message) + "\n")
        self.out_stream.flush()

    @staticmethod
    def _error_response(request_id: Any, code: int, message: str) -> dict[str, Any]:
        return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}}

    @staticmethod
    def _success_response(request_id: Any, result: dict[str, Any]) -> dict[str, Any]:
        return {"jsonrpc": "2.0", "id": request_id, "result": result}

    def serve(self) -> None:
        for line in self.in_stream:
            if not line.strip():
                continue
            try:
                message = json.loads(line)
            except json.JSONDecodeError as exc:
                self._send(self._error_response(None, -32700, f"Parse error: {exc.msg}"))
                continue
            if not isinstance(message, dict):
                self._send(self._error_response(None, -32600, "Invalid Request: expected a JSON object"))
                continue

            has_id = "id" in message
            if message.get("jsonrpc") != "2.0":
                if has_id:
                    self._send(self._error_response(message.get("id"), -32600, "Invalid Request: jsonrpc must be 2.0"))
                continue

            method = message.get("method")
            if not isinstance(method, str):
                if has_id:
                    self._send(self._error_response(message.get("id"), -32600, "Invalid Request: method must be a string"))
                continue

            # Notifications have no id and MUST NOT receive a JSON-RPC response.
            if not has_id:
                continue

            try:
                response = self._handle_request(message, method)
            except Exception as exc:  # keep the stdio loop alive on a handler bug
                print(f"[necrodancer-mcp] handler exception: {exc}", file=sys.stderr, flush=True)
                traceback.print_exc(file=sys.stderr)
                response = self._error_response(message.get("id"), -32603, f"Internal error: {type(exc).__name__}: {exc}")
            if response is not None:
                self._send(response)

    def _handle_request(self, message: dict[str, Any], method: str) -> dict[str, Any] | None:
        request_id = message.get("id")
        params = message.get("params", {})
        if params is None:
            params = {}
        if not isinstance(params, dict):
            return self._error_response(request_id, -32602, "Invalid params: params must be an object")

        if method == "initialize":
            requested = params.get("protocolVersion")
            negotiated = requested if requested in SUPPORTED_PROTOCOL_VERSIONS else MCP_PROTOCOL_VERSION
            return self._success_response(
                request_id,
                {
                    "protocolVersion": negotiated,
                    "capabilities": {"tools": {"listChanged": False}},
                    "serverInfo": {"name": "necrodancer-mcp", "version": __version__},
                    "instructions": (
                        "NecroDancer local single-player bridge. Call nd_get_state "
                        "to read the game; a tool result with isError=true is a failure. "
                        f"Active tool profile: {self.profile}. "
                        + ("All 84 tools are visible." if self.profile == "full" else "Use --profile full for the full 84-tool surface when a needed tool is not listed.")
                    ),
                },
            )

        if method == "ping":
            return self._success_response(request_id, {})

        if method == "tools/list":
            return self._success_response(request_id, {"tools": _tool_definitions(self.profile)})

        if method == "tools/call":
            name = params.get("name")
            arguments = params.get("arguments", {})
            if not isinstance(name, str):
                return self._error_response(request_id, -32602, "Invalid params: tools/call name must be a string")
            if arguments is None:
                arguments = {}
            if not isinstance(arguments, dict):
                return self._error_response(request_id, -32602, "Invalid params: arguments must be an object")
            wanted = visible_tool_names(self.profile)
            if wanted is not None and name not in wanted:
                return self._error_response(
                    request_id, -32602,
                    f"Unknown tool for active profile {self.profile}: {name}. Use --profile full to expose all 84 tools.",
                )
            if name == "nd_get_state":
                return self._success_response(request_id, self._call_get_state(arguments))
            if name == "nd_act":
                return self._success_response(request_id, self._call_act(arguments))
            if name == "nd_pause":
                return self._success_response(request_id, self._call_pause(arguments))
            if name == "nd_resume":
                return self._success_response(request_id, self._call_resume(arguments))
            if name == "nd_step":
                return self._success_response(request_id, self._call_step(arguments))
            if name == "nd_get_view":
                return self._success_response(request_id, self._call_get_view(arguments))
            if name == "nd_run_steps":
                return self._success_response(request_id, self._call_run_steps(arguments))
            if name == "nd_get_settings":
                return self._success_response(request_id, self._call_get_settings(arguments))
            if name == "nd_set_setting":
                return self._success_response(request_id, self._call_set_setting(arguments))
            if name == "nd_plan_path":
                return self._success_response(request_id, self._call_plan_path(arguments))
            if name == "nd_move_to":
                return self._success_response(request_id, self._call_move_to(arguments))
            if name == "nd_get_inventory":
                return self._success_response(request_id, self._call_get_inventory(arguments))
            if name == "nd_get_known_map":
                return self._success_response(request_id, self._call_get_known_map(arguments))
            if is_v03_tool(name):
                return self._success_response(request_id, call_v03_tool(self, name, arguments))
            if is_v04_tool(name):
                return self._success_response(request_id, call_v04_tool(self, name, arguments))
            if is_v05_tool(name):
                return self._success_response(request_id, call_v05_tool(self, name, arguments))
            if is_v06_tool(name):
                return self._success_response(request_id, call_v06_tool(self, name, arguments))
            if is_v07_tool(name):
                return self._success_response(request_id, call_v07_tool(self, name, arguments))
            if is_v08_tool(name):
                return self._success_response(request_id, call_v08_tool(self, name, arguments))
            if is_v09_tool(name):
                return self._success_response(request_id, call_v09_tool(self, name, arguments))
            return self._error_response(request_id, -32602, f"Unknown tool: {name}")

        return self._error_response(request_id, -32601, f"Method not found: {method}")

    def _bridge_call(self, method: str, params: dict[str, Any]) -> tuple[dict[str, Any] | None, dict[str, Any] | None]:
        try:
            return self.mailbox.request(method, params), None
        except MailboxTimeout as exc:
            return None, _tool_content(str(exc), is_error=True)
        except MailboxResponseError as exc:
            return None, _tool_content(f"bridge error ({exc.code}): {exc.message}", is_error=True)
        except MailboxProtocolError as exc:
            return None, _tool_content(f"mailbox protocol error: {exc}", is_error=True)
        except OSError as exc:
            return None, _tool_content(f"mailbox I/O error: {exc}", is_error=True)

    def _call_pause(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content(
                "invalid_arguments: nd_pause takes no arguments",
                is_error=True,
            )
        result, error = self._bridge_call("pause", {})
        if error is not None:
            return error
        if not isinstance(result, dict) or set(result) != {"paused"} or result.get("paused") is not True:
            return _tool_content(
                "mailbox protocol error: pause result must be exactly {paused: true}",
                is_error=True,
            )
        return _tool_content(_json_dumps(result), structured=result)

    def _call_resume(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content(
                "invalid_arguments: nd_resume takes no arguments",
                is_error=True,
            )
        result, error = self._bridge_call("resume", {})
        if error is not None:
            return error
        if not isinstance(result, dict) or set(result) != {"paused"} or result.get("paused") is not False:
            return _tool_content(
                "mailbox protocol error: resume result must be exactly {paused: false}",
                is_error=True,
            )
        return _tool_content(_json_dumps(result), structured=result)

    def _call_step(self, arguments: dict[str, Any]) -> dict[str, Any]:
        allowed = {"direction", "action", "action_id"}
        if not set(arguments) <= allowed or len(arguments) != 1:
            return _tool_content("invalid_arguments: nd_step requires exactly one of direction, action or action_id", is_error=True)
        if "direction" in arguments and (not isinstance(arguments["direction"], str) or arguments["direction"] not in STEP_TOKENS):
            return _tool_content("invalid_direction: direction must be exactly one of: " + ", ".join(STEP_TOKENS), is_error=True)
        if "action" in arguments and (not isinstance(arguments["action"], str) or arguments["action"] not in ACT_TOKENS):
            return _tool_content("invalid_action: action must be exactly one of: " + ", ".join(ACT_TOKENS), is_error=True)
        if "action_id" in arguments and (isinstance(arguments["action_id"], bool) or not _is_int(arguments["action_id"])):
            return _tool_content("invalid_action_id: action_id must be an integer Action.Direction or Action.Special value", is_error=True)
        result, error = self._bridge_call("step", dict(arguments))
        if error is not None:
            return error
        if not isinstance(result, dict) or not isinstance(result.get("accepted"), bool) or result.get("paused") is not True:
            return _tool_content("mailbox protocol error: step result needs boolean accepted and paused: true", is_error=True)
        if result["accepted"] is True:
            valid = set(result) == {"accepted", "paused"} or (set(result) == {"accepted", "paused", "outcome"} and isinstance(result.get("outcome"), dict))
        else:
            valid = set(result) == {"accepted", "paused", "reason"} and result.get("reason") in {"input_rejected"}
        if not valid:
            return _tool_content("mailbox protocol error: step result has an unexpected shape", is_error=True)
        return _tool_content(_json_dumps(result), structured=result)

    def _read_view_snapshot(self, radius: int = VIEW_RADIUS) -> tuple[dict[str, Any] | None, dict[str, Any] | None]:
        """Fetch one validated fresh view, then transparently update the local ledger."""
        wire_params = {} if radius == VIEW_RADIUS else {"radius": radius}
        snapshot, error = self._bridge_call("get_view", wire_params)
        if error is not None:
            return None, error
        problem = _get_view_problem(snapshot)
        if problem is not None:
            return None, _tool_content("mailbox protocol error: " + problem, is_error=True)
        assert snapshot is not None
        self.ledger.observe(snapshot)
        return snapshot, None

    def _call_get_view(self, arguments: dict[str, Any]) -> dict[str, Any]:
        unknown = set(arguments) - {"radius", "include"}
        if unknown:
            return _tool_content("invalid_arguments: nd_get_view accepts only optional radius and include", is_error=True)
        radius = arguments.get("radius", VIEW_RADIUS)
        if not _is_int(radius) or radius < VIEW_RADIUS_MIN or radius > VIEW_RADIUS_MAX:
            return _tool_content(f"invalid_arguments: radius must be an integer from {VIEW_RADIUS_MIN} to {VIEW_RADIUS_MAX}", is_error=True)
        include = arguments.get("include")
        if include is not None:
            if (not isinstance(include, list) or not 1 <= len(include) <= len(VIEW_INCLUDE)
                    or any(not isinstance(item, str) or item not in VIEW_INCLUDE for item in include)
                    or len(set(include)) != len(include)):
                return _tool_content("invalid_arguments: include must be a non-empty unique subset of: tiles, entities, resources", is_error=True)
            include = tuple(include)
        snapshot, error = self._read_view_snapshot(radius)
        if error is not None:
            return error
        assert snapshot is not None
        result = _project_view(snapshot, include)
        return _tool_content(_json_dumps(result), structured=result)

    def _call_run_steps(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if set(arguments) != {"actions"}:
            return _tool_content(
                "invalid_arguments: nd_run_steps requires exactly one field, actions",
                is_error=True,
            )
        actions = arguments["actions"]
        if not isinstance(actions, list) or not 1 <= len(actions) <= RUN_STEPS_MAX:
            return _tool_content(
                "invalid_actions: actions must be an array of 1-16 step tokens",
                is_error=True,
            )
        if any(not isinstance(action, str) or action not in STEP_TOKENS for action in actions):
            return _tool_content(
                "invalid_actions: every action must be exactly one of: up, down, left, right, wait",
                is_error=True,
            )
        actions = list(actions)
        previous_timeout = getattr(self.mailbox, "timeout_ms", DEFAULT_TIMEOUT_MS)
        self.mailbox.timeout_ms = max(previous_timeout, 1000 + 1000 * len(actions))
        try:
            result, error = self._bridge_call("run_steps", {"actions": actions})
        finally:
            self.mailbox.timeout_ms = previous_timeout
        if error is not None:
            return error
        problem = _run_steps_problem(result, actions)
        if problem is not None:
            return _tool_content("mailbox protocol error: " + problem, is_error=True)
        assert result is not None
        return _tool_content(_json_dumps(result), structured=result)

    def _call_get_settings(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content("invalid_arguments: nd_get_settings takes no arguments", is_error=True)
        result, error = self._bridge_call("get_settings", {})
        if error is not None:
            return error
        problem = _settings_problem(result)
        if problem is not None:
            return _tool_content("mailbox protocol error: " + problem, is_error=True)
        assert result is not None
        return _tool_content(_json_dumps(result), structured=result)

    def _call_set_setting(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if set(arguments) != {"name", "value"}:
            return _tool_content("invalid_arguments: nd_set_setting requires exactly name and value", is_error=True)
        name = arguments.get("name")
        if not isinstance(name, str) or name not in SETTINGS_WRITABLE:
            return _tool_content("invalid_params: name must be exactly: " + ", ".join(SETTINGS_WRITABLE), is_error=True)
        value = arguments["value"]
        problem = _setting_value_problem(name, value)
        if problem is not None:
            return _tool_content("invalid_params: " + problem, is_error=True)
        result, error = self._bridge_call("set_setting", {"name": name, "value": value})
        if error is not None:
            return error
        problem = _setting_write_problem(result)
        if problem is None and (not isinstance(result, dict) or result.get("name") != name):
            problem = "set_setting readback returned a different setting name"
        if problem is None:
            assert isinstance(result, dict)
            if name in VOLUME_SETTINGS:
                if not isinstance(result["value"], (int, float)) or isinstance(result["value"], bool) or abs(result["value"] - value) > 1e-9:
                    problem = "set_setting readback does not equal the requested value"
            elif result["value"] is not value:
                problem = "set_setting readback does not equal the requested boolean"
        if problem is not None:
            return _tool_content("mailbox protocol error: " + problem, is_error=True)
        assert result is not None
        return _tool_content(_json_dumps(result), structured=result)

    def _call_plan_path(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if set(arguments) != {"x", "y"}:
            return _tool_content("invalid_arguments: nd_plan_path requires exactly x and y integer fields", is_error=True)
        x, y = arguments.get("x"), arguments.get("y")
        if not _is_int(x) or not _is_int(y):
            return _tool_content("invalid_target: x and y must be JSON integers", is_error=True)
        snapshot, error = self._read_view_snapshot()
        if error is not None:
            return error
        assert snapshot is not None
        try:
            result = plan_path(snapshot, x, y)
        except ValueError as exc:
            return _tool_content("planning error: " + str(exc), is_error=True)
        return _tool_content(_json_dumps(result), structured=result)

    def _call_move_to(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if set(arguments) != {"x", "y"}:
            return _tool_content("invalid_arguments: nd_move_to requires exactly x and y integer fields", is_error=True)
        x, y = arguments.get("x"), arguments.get("y")
        if not _is_int(x) or not _is_int(y):
            return _tool_content("invalid_target: x and y must be JSON integers", is_error=True)
        snapshot, error = self._read_view_snapshot()
        if error is not None:
            return error
        assert snapshot is not None
        try:
            plan = plan_path(snapshot, x, y)
        except ValueError as exc:
            return _tool_content("planning error: " + str(exc), is_error=True)

        def refusal(code: str, message: str) -> dict[str, Any]:
            payload = dict(plan)
            payload.update({
                "cap": MOVE_TO_MAX_STEPS, "reached": False, "input_sent": False,
                "reason": code, "error": {"code": code, "message": message},
            })
            return _tool_content(message, is_error=True, structured=payload)

        if not plan.get("reachable"):
            reason = str(plan.get("reason") or "unreachable")
            return refusal(reason, f"move_to target is not reachable ({reason}); no input was sent")
        planned_steps = plan["steps"]
        if planned_steps > MOVE_TO_MAX_STEPS:
            return refusal("path_too_long", f"path has {planned_steps} steps, above cap {MOVE_TO_MAX_STEPS}; no input was sent")
        if planned_steps == 0:
            final_state = {key: value for key, value in snapshot.items() if key != "view"}
            payload = dict(plan)
            payload.update({
                "cap": MOVE_TO_MAX_STEPS, "run_steps_called": False, "requested": 0,
                "attempted": 0, "completed": 0, "stopped": False, "results": [],
                "final_state": final_state, "reached": True,
            })
            return _tool_content(_json_dumps(payload), structured=payload)

        run_result = self._call_run_steps({"actions": list(plan["directions"])})
        if run_result.get("isError") is True:
            message = "run_steps failed"
            for entry in run_result.get("content", []):
                if isinstance(entry, dict) and isinstance(entry.get("text"), str):
                    message = entry["text"]
                    break
            payload = dict(plan)
            payload.update({
                "cap": MOVE_TO_MAX_STEPS, "run_steps_called": True, "reached": False,
                "reason": "run_steps_error", "error": {"code": "run_steps_error", "message": message},
            })
            return _tool_content("move_to stopped after run_steps error: " + message, is_error=True, structured=payload)
        steps_result = run_result.get("structuredContent")
        if not isinstance(steps_result, dict):
            return _tool_content("mailbox protocol error: run_steps returned no structured result for move_to", is_error=True)
        final_state = steps_result.get("final_state")
        if not isinstance(final_state, dict):
            return _tool_content("mailbox protocol error: move_to run_steps result has no final_state object", is_error=True)
        reached = (steps_result.get("stopped") is False and final_state.get("in_run") is True
                   and final_state.get("x") == x and final_state.get("y") == y)
        payload = dict(plan)
        payload.update({
            "cap": MOVE_TO_MAX_STEPS, "run_steps_called": True,
            "requested": steps_result.get("requested"), "attempted": steps_result.get("attempted"),
            "completed": steps_result.get("completed"), "stopped": steps_result.get("stopped"),
            "results": steps_result.get("results"), "final_state": final_state, "reached": reached,
        })
        if "stopped_at" in steps_result:
            payload["stopped_at"] = steps_result["stopped_at"]
        if not reached:
            if steps_result.get("stopped") is True:
                results = steps_result.get("results")
                last = results[-1] if isinstance(results, list) and results else None
                if isinstance(last, dict) and last.get("ok") is False and isinstance(last.get("error"), dict):
                    reason = str(last["error"].get("code") or "step_error")
                elif isinstance(last, dict):
                    reason = str(last.get("reason") or "step_rejected")
                else:
                    reason = "stopped"
            elif final_state.get("in_run") is not True:
                reason = "not_in_run"
            else:
                reason = "final_position_mismatch"
            payload["reason"] = reason
        return _tool_content(_json_dumps(payload), structured=payload)

    def _call_get_inventory(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content("invalid_arguments: nd_get_inventory takes no arguments", is_error=True)
        result, error = self._bridge_call("get_inventory", {})
        if error is not None:
            return error
        problem = _get_inventory_problem(result)
        if problem is not None:
            return _tool_content("mailbox protocol error: " + problem, is_error=True)
        assert result is not None
        return _tool_content(_json_dumps(result), structured=result)

    def _call_use_bomb(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content("invalid_arguments: nd_use_bomb takes no arguments", is_error=True)
        result, error = self._bridge_call("bomb", {})
        if error is not None:
            return error
        if not isinstance(result, dict) or not isinstance(result.get("accepted"), bool) or result.get("paused") is not True:
            return _tool_content("mailbox protocol error: bomb result needs boolean accepted and paused: true", is_error=True)
        if result["accepted"] is True:
            valid = set(result) == {"accepted", "paused"}
        else:
            valid = set(result) == {"accepted", "paused", "reason"} and result.get("reason") in {"input_rejected"}
        if not valid:
            return _tool_content("mailbox protocol error: bomb result has an unexpected shape", is_error=True)
        return _tool_content(_json_dumps(result), structured=result)

    def _call_get_known_map(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content("invalid_arguments: nd_get_known_map takes no arguments", is_error=True)
        result = self.ledger.as_dict()
        return _tool_content(_json_dumps(result), structured=result)

    def _call_get_state(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if arguments:
            return _tool_content(
                "invalid_arguments: nd_get_state takes no arguments",
                is_error=True,
            )
        snapshot, error = self._bridge_call("get_state", {})
        if error is not None:
            return error
        assert snapshot is not None
        if isinstance(snapshot, dict) and snapshot.get("in_run") is False and self.ledger.active:
            self.ledger.reset("not_in_run")

        text = _json_dumps(snapshot)
        return _tool_content(text, structured=snapshot)

    def _call_act(self, arguments: dict[str, Any]) -> dict[str, Any]:
        if set(arguments) == {"direction"}:
            action = arguments["direction"]
            valid = isinstance(action, str) and action in ACT_DIRECTIONS
            if not valid:
                return _tool_content("invalid_direction: direction must be exactly one of: up, down, left, right", is_error=True)
            return self._act_bridge_call({"direction": action})
        if set(arguments) == {"action"}:
            action = arguments["action"]
            valid = isinstance(action, str) and action in ACT_TOKENS
            if not valid:
                return _tool_content("invalid_action: action must be exactly one of: " + ", ".join(ACT_TOKENS), is_error=True)
            return self._act_bridge_call({"direction": action})
        if set(arguments) == {"action_id"}:
            action_id = arguments["action_id"]
            if type(action_id) is not int:
                return _tool_content("invalid_action_id: action_id must be an integer from nd_list_custom_actions", is_error=True)
            return self._act_bridge_call({"action_id": action_id})
        return _tool_content("invalid_arguments: nd_act requires exactly one field: action, action_id, or legacy direction", is_error=True)

    def _act_bridge_call(self, payload: dict[str, Any]) -> dict[str, Any]:
        result, error = self._bridge_call("act", payload)
        if error is not None:
            return error
        assert result is not None
        if not isinstance(result.get("accepted"), bool):
            return _tool_content("mailbox protocol error: act result has no boolean accepted field", is_error=True)
        return _tool_content(_json_dumps(result), structured=result)


def _positive_int(value: str) -> int:
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="necrodancer-mcp",
        description="Stdio MCP server for the NecroDancer local single-player file mailbox bridge.",
    )
    parser.add_argument(
        "--mailbox-dir",
        type=Path,
        default=None,
        help="mailbox directory (default: %%LOCALAPPDATA%%\\NecroDancer\\NecroMCP)",
    )
    parser.add_argument(
        "--timeout-ms",
        type=_positive_int,
        default=DEFAULT_TIMEOUT_MS,
        help="per-call wait for a matching game response (default: 1000 ms)",
    )
    parser.add_argument(
        "--profile",
        choices=PROFILE_NAMES,
        default=None,
        help=(
            "tool-list profile (default: standard = 50 tools, minimal = 23, full = 84). "
            "Also read from NECRODANCER_MCP_PROFILE when omitted."
        ),
    )
    parser.add_argument(
        "--list-profiles",
        action="store_true",
        help="print the available profiles and their visible tool counts, then exit",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)

    if args.list_profiles:
        for profile_name in PROFILE_NAMES:
            marker = " (default)" if profile_name == DEFAULT_PROFILE else ""
            print(f"{profile_name}: {len(_tool_definitions(profile_name))} tools{marker}")
        return 0

    requested_profile = args.profile if args.profile is not None else os.environ.get(PROFILE_ENV)
    try:
        profile = resolve_profile(requested_profile)
    except ValueError as exc:
        print(f"[necrodancer-mcp] {exc}", file=sys.stderr, flush=True)
        return 2

    # JSON-RPC stdio is UTF-8 newline-delimited regardless of the Windows code page.
    for stream in (sys.stdin, sys.stdout):
        try:
            stream.reconfigure(encoding="utf-8", newline="\n")
        except (AttributeError, ValueError):
            pass

    mailbox_dir = args.mailbox_dir if args.mailbox_dir is not None else default_mailbox_dir()
    mailbox = MailboxClient(mailbox_dir, args.timeout_ms)
    try:
        mailbox.cleanup_stale()
    except OSError as exc:
        print(f"[necrodancer-mcp] startup cleanup failed: {exc}", file=sys.stderr, flush=True)
        return 2
    print(
        f"[necrodancer-mcp] ready mailbox={mailbox_dir} timeout_ms={args.timeout_ms} profile={profile} "
        f"tools={len(_tool_definitions(profile))}",
        file=sys.stderr,
        flush=True,
    )

    McpStdioServer(mailbox, profile=profile).serve()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

