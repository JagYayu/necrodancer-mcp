from __future__ import annotations

import copy
import unittest

from necrodancer_mcp import v05_tools
from necrodancer_mcp.server import ACT_TOKENS, McpStdioServer, _get_view_problem, _tool_definitions
from test_phase6_server import FakeMailbox, valid_view

V05_NAMES = ["nd_list_debug_commands", "nd_run_debug_command"]


def view_with_radius(radius: int) -> dict:
    snapshot = valid_view()
    snapshot["view"]["radius"] = radius
    snapshot["view"]["tiles"] = [
        {"x": x, "y": y, "kind": "floor"}
        for y in range(-radius, radius + 1) for x in range(-radius, radius + 1)
    ]
    return snapshot


class V05ViewAndDebugCommandContract(unittest.TestCase):
    def test_v05_surface_and_annotations(self):
        definitions = _tool_definitions()
        names = [d["name"] for d in definitions]
        self.assertEqual(len(names), 79)
        self.assertNotIn("nd_use_bomb", names)
        self.assertEqual(tuple(v05_tools.NEW_TOOL_NAMES), tuple(V05_NAMES))
        start = names.index(V05_NAMES[0])
        self.assertEqual(names[start:start + 2], V05_NAMES)
        self.assertTrue(definitions[start]["annotations"]["readOnlyHint"])
        self.assertFalse(definitions[start + 1]["annotations"]["readOnlyHint"])
        self.assertTrue(definitions[start + 1]["annotations"]["destructiveHint"])
        self.assertEqual(definitions[start + 1]["inputSchema"]["properties"]["name"]["type"], "string")
        self.assertEqual(definitions[start + 1]["inputSchema"]["properties"]["args"]["maxItems"], 16)

    def test_nd_act_action_tokens_and_legacy_direction_alias(self):
        self.assertIn("item_1", ACT_TOKENS)
        for token in ACT_TOKENS:
            box = FakeMailbox({"accepted": True})
            result = McpStdioServer(box)._call_act({"action": token})
            self.assertFalse(result.get("isError", False), token)
            self.assertEqual(box.calls, [("act", {"direction": token})])
        box = FakeMailbox({"accepted": True})
        self.assertFalse(McpStdioServer(box)._call_act({"direction": "up"}).get("isError"))
        self.assertEqual(box.calls, [("act", {"direction": "up"})])
        for args in ({"action": "wait2"}, {"action": 1}, {"direction": "wait"}, {}, {"action": "up", "direction": "up"}):
            box = FakeMailbox()
            self.assertTrue(McpStdioServer(box)._call_act(args).get("isError"), args)
            self.assertEqual(box.calls, [])

    def test_get_view_radius_include_and_validation(self):
        box = FakeMailbox(view_with_radius(2))
        result = McpStdioServer(box)._call_get_view({"radius": 2})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_view", {"radius": 2})])
        self.assertEqual(result["structuredContent"]["view"]["radius"], 2)
        self.assertEqual(len(result["structuredContent"]["view"]["tiles"]), 25)
        box = FakeMailbox(valid_view())
        original = box.outcomes[0]
        result = McpStdioServer(box)._call_get_view({"include": ["entities"]})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_view", {})])
        view = result["structuredContent"]["view"]
        self.assertIn("entities", view)
        self.assertNotIn("tiles", view)
        self.assertNotIn("resources", view)
        self.assertIn("tiles", original["view"])
        self.assertIsNot(result["structuredContent"], original)
        for args in ({"radius": 0}, {"radius": 9}, {"radius": True}, {"radius": "4"},
                     {"include": []}, {"include": ["tiles", "tiles"]}, {"include": ["wat"]},
                     {"include": "tiles"}, {"extra": 1}):
            box = FakeMailbox()
            self.assertTrue(McpStdioServer(box)._call_get_view(args).get("isError"), args)
            self.assertEqual(box.calls, [])
        self.assertIsNone(_get_view_problem(view_with_radius(8)))
        broken = view_with_radius(2)
        broken["view"]["tiles"] = broken["view"]["tiles"][:-1]
        self.assertIsNotNone(_get_view_problem(broken))

    def test_v05_validation_dispatch_and_lua_has_no_extra_tick(self):
        self.assertEqual(v05_tools.validate_v05_arguments("nd_list_debug_commands", {}), {})
        self.assertEqual(v05_tools.validate_v05_arguments("nd_run_debug_command", {"name": "spawn", "args": ["Slime", 1, 0]}), {"name": "spawn", "args": ["Slime", 1, 0]})
        self.assertEqual(v05_tools.validate_v05_arguments("nd_run_debug_command", {"name": "level"}), {"name": "level", "args": []})
        for name, args in (("nd_list_debug_commands", {"x": 1}), ("nd_run_debug_command", {}), ("nd_run_debug_command", {"name": "bad name"}), ("nd_run_debug_command", {"name": "x", "args": "no"}), ("nd_run_debug_command", {"name": "x", "args": list(range(17))})):
            with self.subTest(name=name, args=args):
                with self.assertRaises(ValueError): v05_tools.validate_v05_arguments(name, args)
        box = FakeMailbox({"command_count": 1, "commands": [{"name": "spawn"}]})
        result = McpStdioServer(box)._call_get_view({}) if False else v05_tools.call_v05_tool(McpStdioServer(box), "nd_list_debug_commands", {})
        self.assertFalse(result.get("isError", False)); self.assertEqual(box.calls, [("list_debug_commands", {})])
        source = (__import__("pathlib").Path(__file__).resolve().parents[1] / "mods" / "NecroMCP" / "scripts" / "necromcp" / "v05_debug.lua").read_text(encoding="utf-8")
        self.assertNotIn("event.tick.add", source)
        self.assertIn("necro.debug.DebugCommands", source)
        self.assertIn("debugEval.isEnabled", source)
        self.assertIn("list_debug_commands = listDebugCommands", source)
        self.assertIn("BUILTIN_DEBUG_COMMAND_NAMES", source)
        self.assertIn('"spawn"', source)
        self.assertIn('"timeScale"', source)
        self.assertNotIn('    "pairs",', source)
        self.assertNotIn('    "next",', source)
        self.assertNotIn('    "ipairs",', source)
        self.assertIn("args must be an array of 0-16 JSON values", source)

        self.assertIn("run_debug_command = runDebugCommand", source)
        names = [line.strip().strip(",").strip('"') for line in source.splitlines() if line.startswith('    "')]
        self.assertEqual(len(names), 48)
        self.assertIn("spawn", names)
        self.assertNotIn("pairs", names)


if __name__ == "__main__":
    unittest.main()
