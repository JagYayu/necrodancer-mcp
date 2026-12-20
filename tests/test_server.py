from __future__ import annotations

import json
import unittest

from necrodancer_mcp.mailbox import MailboxResponseError, MailboxTimeout
from necrodancer_mcp.server import ACT_DIRECTIONS, ACT_TOKENS, STEP_TOKENS, McpStdioServer, _tool_definitions


class FakeMailbox:
    def __init__(self, *outcomes):
        self.outcomes = list(outcomes)
        self.calls = []

    def request(self, method, params):
        self.calls.append((method, params))
        outcome = self.outcomes.pop(0)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


class ServerToolTests(unittest.TestCase):
    def test_tool_list_has_the_13_core_27_v03_9_v04_2_v05_and_21_v06_tools(self):
        from necrodancer_mcp.v03_tools import NEW_TOOL_NAMES
        from necrodancer_mcp.v04_tools import NEW_TOOL_NAMES as V04_NEW_TOOL_NAMES
        from necrodancer_mcp.v05_tools import NEW_TOOL_NAMES as V05_NEW_TOOL_NAMES
        from necrodancer_mcp.v06_tools import NEW_TOOL_NAMES as V06_NEW_TOOL_NAMES
        from necrodancer_mcp.v07_tools import NEW_TOOL_NAMES as V07_NEW_TOOL_NAMES
        from necrodancer_mcp.v08_tools import NEW_TOOL_NAMES as V08_NEW_TOOL_NAMES
        from necrodancer_mcp.v09_tools import NEW_TOOL_NAMES as V09_NEW_TOOL_NAMES
        definitions = _tool_definitions()
        names = [d["name"] for d in definitions]
        self.assertEqual(names, [
            "nd_get_state", "nd_act", "nd_pause",
            "nd_resume", "nd_step", "nd_get_view",
            "nd_run_steps", "nd_get_settings", "nd_set_setting",
            "nd_plan_path", "nd_move_to", "nd_get_inventory",
            "nd_get_known_map",
        ] + list(NEW_TOOL_NAMES) + list(V04_NEW_TOOL_NAMES) + list(V05_NEW_TOOL_NAMES) + list(V06_NEW_TOOL_NAMES) + list(V07_NEW_TOOL_NAMES) + list(V08_NEW_TOOL_NAMES) + list(V09_NEW_TOOL_NAMES))
        self.assertEqual(len(definitions), 84)
        for definition in definitions[13:]:
            self.assertIs(definition["inputSchema"]["additionalProperties"], False)
            self.assertEqual(definition["annotations"]["readOnlyHint"], definition["name"] not in {"nd_skip_cutscene", "nd_set_local_coop_count", "nd_run_debug_command", "nd_set_character_soundtrack", "nd_menu_action", "nd_run_lua", "nd_scenario_spawn", "nd_scenario_goto_level", "nd_scenario_select_character", "nd_scenario_set_time_scale", "nd_reload_mod", "nd_trace_events", "nd_scenario_apply", "nd_scenario_reset_run"})
            self.assertFalse(definition["annotations"]["openWorldHint"])
        act = definitions[1]
        self.assertEqual(act["inputSchema"]["properties"]["action"]["enum"], list(ACT_TOKENS))
        self.assertEqual(act["inputSchema"]["properties"]["direction"]["enum"], list(ACT_DIRECTIONS))
        self.assertEqual(act["inputSchema"]["anyOf"], [{"required": ["action"]}, {"required": ["direction"]}, {"required": ["action_id"]}])
        self.assertIs(act["inputSchema"]["additionalProperties"], False)
        self.assertFalse(act["annotations"]["readOnlyHint"])
        for control in definitions[2:4]:
            self.assertEqual(control["inputSchema"]["properties"], {})
            self.assertIs(control["inputSchema"]["additionalProperties"], False)
            self.assertTrue(control["annotations"]["idempotentHint"])
        step = definitions[4]
        self.assertEqual(step["inputSchema"]["properties"]["direction"]["enum"],
                         list(STEP_TOKENS))
        for index, expected_read_only in ((5, True), (6, False), (7, True), (8, False)):
            self.assertEqual(definitions[index]["annotations"]["readOnlyHint"], expected_read_only)
        self.assertEqual(definitions[6]["inputSchema"]["properties"]["actions"]["items"]["enum"], list(STEP_TOKENS))
        self.assertEqual(definitions[6]["inputSchema"]["properties"]["actions"]["minItems"], 1)
        self.assertEqual(definitions[6]["inputSchema"]["properties"]["actions"]["maxItems"], 16)
        self.assertEqual(definitions[8]["inputSchema"]["properties"]["name"]["enum"], ["music_volume", "sound_volume", "vsync"])
        self.assertIs(definitions[8]["inputSchema"]["additionalProperties"], False)
        for index, expected_read_only in ((9, True), (10, False), (11, True), (12, True)):
            self.assertEqual(definitions[index]["annotations"]["readOnlyHint"], expected_read_only)
        self.assertEqual(definitions[9]["inputSchema"]["required"], ["x", "y"])
        self.assertEqual(definitions[10]["inputSchema"]["required"], ["x", "y"])
        self.assertEqual(step["inputSchema"]["anyOf"], [{"required": ["direction"]}, {"required": ["action"]}, {"required": ["action_id"]}])
        self.assertFalse(step["annotations"]["readOnlyHint"])
        self.assertFalse(step["annotations"]["idempotentHint"])

    def test_valid_act_passes_one_direction_to_the_mailbox(self):
        box = FakeMailbox({"accepted": True})
        server = McpStdioServer(box)
        result = server._call_act({"direction": "up"})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("act", {"direction": "up"})])
        self.assertEqual(json.loads(result["content"][0]["text"]), {"accepted": True})
        self.assertEqual(result["structuredContent"], {"accepted": True})

    def test_every_allowed_direction_maps_through_verbatim(self):
        for direction in ("up", "down", "left", "right"):
            with self.subTest(direction=direction):
                box = FakeMailbox({"accepted": False, "reason": "input_blocked"})
                result = McpStdioServer(box)._call_act({"direction": direction})
                self.assertEqual(box.calls, [("act", {"direction": direction})])
                self.assertEqual(result["structuredContent"], {"accepted": False, "reason": "input_blocked"})

    def test_invalid_direction_is_rejected_before_any_mailbox_write(self):
        for direction in ("diagonal", "UP", "", "up ", None, 1):
            with self.subTest(direction=direction):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_act({"direction": direction})
                self.assertTrue(result.get("isError"))
                self.assertIn("invalid_direction:", result["content"][0]["text"])
                self.assertEqual(box.calls, [])

    def test_missing_or_extra_arguments_are_rejected_before_any_mailbox_write(self):
        for arguments in ({}, {"direction": "up", "extra": True}, {"direction": "up", "player_id": 1}):
            with self.subTest(arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_act(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])

    def test_not_in_run_is_a_tool_error_from_bridge(self):
        box = FakeMailbox(MailboxResponseError("not_in_run", "act requires a loaded local run"))
        result = McpStdioServer(box)._call_act({"direction": "right"})
        self.assertTrue(result.get("isError"))
        self.assertIn("bridge error (not_in_run)", result["content"][0]["text"])

    def test_act_timeout_has_no_game_response_text(self):
        box = FakeMailbox(MailboxTimeout("no game response within 5 ms for act (request abc)"))
        result = McpStdioServer(box)._call_act({"direction": "down"})
        self.assertTrue(result.get("isError"))
        self.assertTrue(result["content"][0]["text"].startswith("no game response within"))

    def test_get_state_still_takes_no_arguments(self):
        box = FakeMailbox()
        result = McpStdioServer(box)._call_get_state({"anything": 1})
        self.assertTrue(result.get("isError"))
        self.assertEqual(box.calls, [])

    def test_tools_call_dispatch_uses_get_state_or_act_by_name(self):
        box = FakeMailbox({"in_run": False})
        server = McpStdioServer(box)
        message = {"jsonrpc": "2.0", "id": 7, "method": "tools/call",
                   "params": {"name": "nd_get_state", "arguments": {}}}
        response = server._handle_request(message, "tools/call")
        self.assertEqual(response["result"]["structuredContent"], {"in_run": False})
        self.assertEqual(box.calls, [("get_state", {})])

    def test_unknown_tool_is_a_jsonrpc_error_not_mailbox_call(self):
        box = FakeMailbox()
        server = McpStdioServer(box)
        message = {"jsonrpc": "2.0", "id": 8, "method": "tools/call",
                   "params": {"name": "run_lua", "arguments": {}}}
        response = server._handle_request(message, "tools/call")
        self.assertIn("error", response)
        self.assertEqual(box.calls, [])



    def test_pause_and_resume_run_one_empty_bridge_request(self):
        for method_name, wire, expected in (
            ("nd_pause", "pause", {"paused": True}),
            ("nd_resume", "resume", {"paused": False}),
        ):
            with self.subTest(tool=method_name):
                box = FakeMailbox(expected)
                server = McpStdioServer(box)
                result = getattr(server, "_call_" + wire)({})
                self.assertFalse(result.get("isError", False))
                self.assertEqual(box.calls, [(wire, {})])
                self.assertEqual(json.loads(result["content"][0]["text"]), expected)
                self.assertEqual(result["structuredContent"], expected)

    def test_step_passes_only_an_allowed_direction_and_requires_paused_success(self):
        for direction in ACT_DIRECTIONS + ("wait",):
            with self.subTest(direction=direction):
                box = FakeMailbox({"accepted": True, "paused": True})
                result = McpStdioServer(box)._call_step({"direction": direction})
                self.assertFalse(result.get("isError", False))
                self.assertEqual(box.calls, [("step", {"direction": direction})])
                self.assertEqual(result["structuredContent"], {"accepted": True, "paused": True})
        box = FakeMailbox({"accepted": False, "reason": "input_rejected", "paused": True})
        result = McpStdioServer(box)._call_step({"direction": "left"})
        self.assertEqual(box.calls, [("step", {"direction": "left"})])
        self.assertEqual(result["structuredContent"],
                         {"accepted": False, "reason": "input_rejected", "paused": True})

    def test_bad_control_arguments_are_rejected_before_any_mailbox_write(self):
        for arguments in ({"unexpected": True}, {"direction": "up"}):
            with self.subTest(tool="pause", arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_pause(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])
        for arguments in ({"unexpected": True}, {"direction": "up"}):
            with self.subTest(tool="resume", arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_resume(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])
        for arguments in ({}, {"direction": "diagonal"}, {"direction": "up", "extra": True},
                          {"direction": "UP"}, {"direction": None}, {"player_id": 1}):
            with self.subTest(tool="step", arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_step(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])

    def test_control_results_are_validated_before_they_are_returned(self):
        cases = [
            ("_call_pause", {"paused": False}),
            ("_call_pause", {"paused": True, "extra": 1}),
            ("_call_resume", {"paused": True}),
            ("_call_resume", {}),
            ("_call_step", {"accepted": True}),
            ("_call_step", {"accepted": True, "paused": False}),
            ("_call_step", {"accepted": False, "paused": True}),
            ("_call_step", {"accepted": False, "reason": "input_rejected", "paused": False}),
        ]
        for method_name, outcome in cases:
            with self.subTest(method=method_name, outcome=outcome):
                box = FakeMailbox(outcome)
                result = getattr(McpStdioServer(box), method_name)({"direction": "up"} if method_name == "_call_step" else {})
                self.assertTrue(result.get("isError"))
                self.assertIn("mailbox protocol error", result["content"][0]["text"])

    def test_control_bridge_errors_and_timeouts_are_tool_errors(self):
        box = FakeMailbox(MailboxResponseError("not_in_run", "step requires a loaded local run"))
        result = McpStdioServer(box)._call_step({"direction": "right"})
        self.assertTrue(result.get("isError"))
        self.assertIn("bridge error (not_in_run)", result["content"][0]["text"])
        self.assertEqual(box.calls, [("step", {"direction": "right"})])
        box = FakeMailbox(MailboxTimeout("no game response within 5 ms for pause (request abc)"))
        result = McpStdioServer(box)._call_pause({})
        self.assertTrue(result.get("isError"))
        self.assertTrue(result["content"][0]["text"].startswith("no game response within"))

    def test_tools_call_dispatches_all_three_control_tools_by_name(self):
        for name, wire, outcome in (
            ("nd_pause", "pause", {"paused": True}),
            ("nd_resume", "resume", {"paused": False}),
            ("nd_step", "step", {"accepted": True, "paused": True}),
        ):
            with self.subTest(tool=name):
                box = FakeMailbox(outcome)
                server = McpStdioServer(box)
                arguments = {"direction": "up"} if wire == "step" else {}
                message = {"jsonrpc": "2.0", "id": 9, "method": "tools/call",
                           "params": {"name": name, "arguments": arguments}}
                response = server._handle_request(message, "tools/call")
                self.assertEqual(response["result"]["structuredContent"], outcome)
                self.assertEqual(box.calls, [(wire, arguments)])

if __name__ == "__main__":
    unittest.main()
