from __future__ import annotations

import io
import unittest
from contextlib import redirect_stdout

from necrodancer_mcp.profiles import (
    DEFAULT_PROFILE,
    MINIMAL_TOOL_NAMES,
    PROFILE_NAMES,
    STANDARD_TOOL_NAMES,
    resolve_profile,
    visible_tool_names,
)
from necrodancer_mcp.server import McpStdioServer, _tool_definitions, build_parser, main


class FakeMailbox:
    def __init__(self, result=None):
        self.result = result if result is not None else {"in_run": False}
        self.calls = []

    def request(self, method, params):
        self.calls.append((method, params))
        return self.result


class ToolProfileTests(unittest.TestCase):
    def test_default_and_all_profiles_stay_within_budget_and_cover_the_registry(self):
        full = [d["name"] for d in _tool_definitions()]
        minimal = [d["name"] for d in _tool_definitions("minimal")]
        standard = [d["name"] for d in _tool_definitions("standard")]
        self.assertEqual(len(full), 84)
        self.assertEqual(DEFAULT_PROFILE, "standard")
        self.assertEqual(len(standard), 50)
        self.assertEqual(len(minimal), 23)
        self.assertEqual(set(standard), set(STANDARD_TOOL_NAMES))
        self.assertEqual(set(minimal), set(MINIMAL_TOOL_NAMES))
        self.assertTrue(set(minimal) <= set(standard) <= set(full))
        self.assertEqual([d["name"] for d in _tool_definitions("full")], full)
        self.assertEqual([d["name"] for d in _tool_definitions()], full)
        self.assertLessEqual(len(standard), 50)

    def test_unknown_profile_and_bad_resolution_are_rejected(self):
        with self.assertRaises(ValueError):
            visible_tool_names("nope")
        self.assertEqual(resolve_profile(None), "standard")
        self.assertEqual(resolve_profile(" FULL "), "full")
        self.assertEqual(resolve_profile("minimal"), "minimal")
        with self.assertRaises(ValueError):
            resolve_profile("nope")
        parser = build_parser()
        self.assertEqual(parser.parse_args(["--profile", "standard"]).profile, "standard")

    def test_tools_list_is_filtered_but_full_is_opt_in(self):
        standard = McpStdioServer(FakeMailbox(), profile="standard")
        response = standard._handle_request({"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, "tools/list")
        self.assertEqual(len(response["result"]["tools"]), 50)
        self.assertEqual({d["name"] for d in response["result"]["tools"]}, set(STANDARD_TOOL_NAMES))
        full = McpStdioServer(FakeMailbox(), profile="full")
        response = full._handle_request({"jsonrpc": "2.0", "id": 2, "method": "tools/list"}, "tools/list")
        self.assertEqual(len(response["result"]["tools"]), 84)

    def test_hidden_tools_are_rejected_and_visible_ones_dispatch(self):
        srv = McpStdioServer(FakeMailbox(), profile="standard")
        hidden = {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "nd_get_music", "arguments": {}}}
        response = srv._handle_request(hidden, "tools/call")
        self.assertIn("error", response)
        self.assertIn("profile standard", response["error"]["message"])
        self.assertIn("--profile full", response["error"]["message"])
        visible = {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "nd_get_state", "arguments": {}}}
        response = srv._handle_request(visible, "tools/call")
        self.assertIn("result", response)
        self.assertNotIn("error", response)

    def test_list_profiles_command_and_main_are_restored(self):
        out = io.StringIO()
        with redirect_stdout(out):
            code = main(["--list-profiles"])
        self.assertEqual(code, 0)
        text = out.getvalue()
        self.assertIn("minimal: 23 tools", text)
        self.assertIn("standard: 50 tools (default)", text)
        self.assertIn("full: 84 tools", text)
        self.assertEqual(PROFILE_NAMES, ("minimal", "standard", "full"))
        self.assertTrue(callable(main))


if __name__ == "__main__":
    unittest.main()
