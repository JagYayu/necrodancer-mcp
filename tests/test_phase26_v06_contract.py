from __future__ import annotations

import json
import unittest
from pathlib import Path

from necrodancer_mcp import v06_tools
from necrodancer_mcp.server import McpStdioServer, _tool_definitions

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "mods" / "NecroMCP" / "scripts" / "necromcp"

V06_NAMES = [
    "nd_list_entity_types", "nd_get_entity_schema", "nd_list_components",
    "nd_get_component_schema", "nd_list_tiles", "nd_get_tile_schema",
    "nd_get_segments", "nd_list_enums", "nd_get_enum", "nd_list_custom_actions",
    "nd_list_soundtracks", "nd_set_character_soundtrack", "nd_get_attack_flags",
    "nd_get_descent_types", "nd_query_entities", "nd_get_entity", "nd_get_tile_at",
    "nd_get_errors", "nd_get_event_handlers", "nd_menu_action", "nd_run_lua",
]
NO_ARG = {"nd_get_segments", "nd_list_soundtracks", "nd_get_attack_flags", "nd_get_descent_types", "nd_get_errors"}
STATE_CHANGING = {"nd_set_character_soundtrack", "nd_menu_action", "nd_run_lua"}


class V06RegistryContract(unittest.TestCase):
    def test_81_tools_add_21_v06_definitions(self):
        definitions = _tool_definitions()
        names = [d["name"] for d in definitions]
        self.assertEqual(len(names), 81)
        self.assertEqual(len(set(names)), 81)
        self.assertEqual(tuple(v06_tools.NEW_TOOL_NAMES), tuple(V06_NAMES))
        start = names.index(V06_NAMES[0])
        self.assertEqual(names[start:start + 21], V06_NAMES)
        by_name = {d["name"]: d for d in definitions}
        for name in V06_NAMES:
            self.assertIs(by_name[name]["inputSchema"]["additionalProperties"], False, name)
            self.assertTrue(by_name[name]["description"], name)

    def test_annotations_are_explicit_for_read_only_and_state_changing_tools(self):
        by_name = {d["name"]: d for d in _tool_definitions()}
        for name in V06_NAMES:
            ann = by_name[name]["annotations"]
            self.assertIs(ann["openWorldHint"], False, name)
            self.assertEqual(ann["readOnlyHint"], name not in STATE_CHANGING, name)
        for name in STATE_CHANGING:
            self.assertIs(by_name[name]["annotations"]["idempotentHint"], name == "nd_set_character_soundtrack", name)
        self.assertTrue(by_name["nd_menu_action"]["annotations"]["destructiveHint"])
        self.assertTrue(by_name["nd_run_lua"]["annotations"]["destructiveHint"])
        self.assertFalse(by_name["nd_set_character_soundtrack"]["annotations"]["destructiveHint"])
        self.assertIn("⚠", by_name["nd_run_lua"]["description"])
        self.assertIn("StandardLibrary.loadstring", by_name["nd_run_lua"]["description"])
        self.assertIn("sandbox", by_name["nd_run_lua"]["description"])

    def test_act_action_id_schema_is_optional_and_typed_integer(self):
        by_name = {d["name"]: d for d in _tool_definitions()}
        act = by_name["nd_act"]
        self.assertEqual(act["inputSchema"]["properties"]["action_id"]["type"], "integer")
        self.assertIn({"required": ["action_id"]}, act["inputSchema"]["anyOf"])
        self.assertIn("nd_list_custom_actions", act["description"])

    def test_validation_defaults_bounds_and_strict_arguments(self):
        v = v06_tools.validate_v06_arguments
        for name in NO_ARG:
            self.assertEqual(v(name, {}), {}, name)
        self.assertEqual(v("nd_get_entity_schema", {"type_name": "Player"}), {"type_name": "Player"})
        self.assertEqual(v("nd_get_entity_schema", {"type_name": "Player", "include_fields": False}), {"type_name": "Player", "include_fields": False})
        self.assertEqual(v("nd_get_tile_schema", {"tile_id": 0}), {"tile_id": 0})
        self.assertEqual(v("nd_list_entity_types", {"limit": 200, "offset": 0, "query": "ring"}), {"limit": 200, "offset": 0, "query": "ring"})
        self.assertEqual(v("nd_list_enums", {"include_values": True}), {"include_values": True})
        self.assertEqual(v("nd_get_enum", {"name": "Action.Special"}), {"name": "Action.Special"})
        self.assertEqual(v("nd_list_custom_actions", {"include_builtin": False}), {"include_builtin": False})
        self.assertEqual(v("nd_set_character_soundtrack", {"character": "Cadence", "artist_id": None}), {"character": "Cadence", "artist_id": None})
        self.assertEqual(v("nd_get_entity", {"id": 1}), {"id": 1})
        self.assertEqual(v("nd_get_entity", {"id": 1, "include_fields": True}), {"id": 1, "include_fields": True})
        with self.assertRaises(ValueError): v("nd_get_entity", {"id": 1, "include_fields": "yes"})
        self.assertEqual(v("nd_get_tile_at", {"x": -2, "y": 3}), {"x": -2, "y": 3})
        self.assertEqual(v("nd_menu_action", {"action": "activate"}), {"action": "activate"})
        self.assertEqual(v("nd_menu_action", {"action": "select", "id": "continue"}), {"action": "select", "id": "continue"})
        self.assertEqual(v("nd_run_lua", {"code": "return 1"}), {"code": "return 1"})
        self.assertEqual(v("nd_run_lua", {"code": "return ...", "args": [1, "a"], "max_steps": 100000}), {"code": "return ...", "args": [1, "a"], "max_steps": 100000})

        bad = [
            ("nd_get_entity_schema", {}), ("nd_get_entity_schema", {"type_name": ""}),
            ("nd_list_entity_types", {"limit": 0}), ("nd_list_entity_types", {"limit": 201}),
            ("nd_list_entity_types", {"limit": True}), ("nd_list_entity_types", {"offset": -1}),
            ("nd_get_tile_schema", {"tile_id": -1}), ("nd_get_tile_schema", {"tile_id": True}),
            ("nd_get_enum", {"name": "x" * 301}), ("nd_get_enum", {}),
            ("nd_set_character_soundtrack", {"character": "Cadence"}),
            ("nd_set_character_soundtrack", {"character": "Cadence", "artist_id": True}),
            ("nd_get_entity", {"id": 0}), ("nd_get_entity", {"id": True}),
            ("nd_get_tile_at", {"x": 1.5, "y": 0}), ("nd_get_tile_at", {"x": 0}),
            ("nd_menu_action", {}), ("nd_menu_action", {"action": "show"}),
            ("nd_menu_action", {"action": "select"}),
            ("nd_menu_action", {"action": "select", "id": "continue", "index": 1}),
            ("nd_run_lua", {}), ("nd_run_lua", {"code": ""}), ("nd_run_lua", {"code": "x" * 64001}),
            ("nd_run_lua", {"code": "return 1", "args": "no"}),
            ("nd_run_lua", {"code": "return 1", "max_steps": 999}),
            ("nd_run_lua", {"code": "return 1", "max_steps": 50000001}),
            ("nd_list_soundtracks", {"x": 1}), ("nd_run_lua", {"code": "return 1", "extra": 1}),
        ]
        for name, args in bad:
            with self.subTest(name=name, args=args):
                with self.assertRaises(ValueError):
                    v(name, args)

    def test_all_21_tools_dispatch_to_the_expected_mailbox_method(self):
        sample = {
            "nd_list_entity_types": {}, "nd_get_entity_schema": {"type_name": "Player"},
            "nd_list_components": {}, "nd_get_component_schema": {"component": "Health"},
            "nd_list_tiles": {}, "nd_get_tile_schema": {"tile_id": 1}, "nd_get_segments": {},
            "nd_list_enums": {}, "nd_get_enum": {"name": "Action.Special"},
            "nd_list_custom_actions": {}, "nd_list_soundtracks": {},
            "nd_set_character_soundtrack": {"character": "Cadence", "artist_id": 0},
            "nd_get_attack_flags": {}, "nd_get_descent_types": {}, "nd_query_entities": {},
            "nd_get_entity": {"id": 1}, "nd_get_tile_at": {"x": 0, "y": 0},
            "nd_get_errors": {}, "nd_get_event_handlers": {},
            "nd_menu_action": {"action": "back"},
            "nd_run_lua": {"code": "return 1"},
        }
        for name in V06_NAMES:
            class Stub:
                def __init__(self): self.calls = []
                def _bridge_call(self, method, params):
                    self.calls.append((method, params))
                    return {"value": 7}, None
            stub = Stub()
            result = v06_tools.call_v06_tool(stub, name, sample[name])
            with self.subTest(name=name):
                self.assertFalse(result.get("isError", False), result)
                self.assertEqual(stub.calls, [(name[3:], sample[name])])
                self.assertEqual(result["structuredContent"], {"value": 7})
                self.assertEqual(json.loads(result["content"][0]["text"]), {"value": 7})

    def test_invalid_calls_never_hit_bridge_and_errors_are_safe(self):
        class Stub:
            def __init__(self): self.calls = 0
            def _bridge_call(self, method, params):
                self.calls += 1
                return {"never": True}, None

        stub = Stub()
        result = v06_tools.call_v06_tool(stub, "nd_run_lua", {"code": ""})
        self.assertTrue(result.get("isError"))
        self.assertIn("invalid_arguments", result["content"][0]["text"])
        self.assertEqual(stub.calls, 0)
        class ErrStub:
            def _bridge_call(self, method, params): return None, {"content": [{"type": "text", "text": "bridge error (invalid_params): no"}], "isError": True}
        self.assertTrue(v06_tools.call_v06_tool(ErrStub(), "nd_get_errors", {}).get("isError"))
        class BadStub:
            def _bridge_call(self, method, params): return "not a dict", None
        self.assertTrue(v06_tools.call_v06_tool(BadStub(), "nd_get_errors", {}).get("isError"))

    def test_lua_v06_mods_are_inert_and_main_keeps_one_tick(self):
        main = (ROOT / "mods" / "NecroMCP" / "scripts" / "main.lua").read_text(encoding="utf-8")
        self.assertEqual(main.count("event.tick.add"), 1)
        for name in ("v06_schema.lua", "v06_world.lua", "v06_menu.lua", "v06_script.lua"):
            text = (SCRIPTS / name).read_text(encoding="utf-8")
            self.assertNotIn("event.tick.add", text, name)
        script = (SCRIPTS / "v06_script.lua").read_text(encoding="utf-8")
        self.assertIn("core.StandardLibrary", script)
        self.assertIn(".loadstring", script)
        self.assertIn("sethook", script)
        self.assertIn("budget_exceeded", script)
        world = (SCRIPTS / "v06_world.lua").read_text(encoding="utf-8")
        self.assertIn("entitiesWithComponents", world)
        self.assertIn("getEventTypes", world)
        schema = (SCRIPTS / "v06_schema.lua").read_text(encoding="utf-8")
        for word in ("list_entity_types", "get_component_schema", "list_enums", "list_custom_actions", "get_descent_types"):
            self.assertIn(word, schema)

    def test_text_action_id_path_and_invalid_inputs(self):
        from test_phase6_server import FakeMailbox
        box = FakeMailbox({"accepted": True})
        result = McpStdioServer(box)._call_act({"action_id": 42})
        self.assertFalse(result.get("isError", False), result)
        self.assertEqual(box.calls, [("act", {"action_id": 42})])
        for args in ({"action_id": True}, {"action_id": 1.5}, {"action_id": "42"},
                     {"action_id": 42, "action": "wait"}, {"action_id": 42, "direction": "up"}, {}):
            box = FakeMailbox()
            self.assertTrue(McpStdioServer(box)._call_act(args).get("isError"), args)
            self.assertEqual(box.calls, [], args)
        actions_src = (SCRIPTS / "actions.lua").read_text(encoding="utf-8")
        requests_src = (SCRIPTS / "requests.lua").read_text(encoding="utf-8")
        self.assertIn("explicitActionID", actions_src)
        self.assertIn("action.Special.valueList", actions_src)
        self.assertIn("action_id", requests_src)
        self.assertIn("act requires exactly one of direction", requests_src)


if __name__ == "__main__":
    unittest.main()
