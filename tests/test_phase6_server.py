from __future__ import annotations

import copy
import unittest

from necrodancer_mcp.server import McpStdioServer


STATE = {
    "in_run": True, "player_id": 1, "entity_id": 1, "entity_name": "Cadence",
    "hp": 6, "max_hp": 6, "x": 0, "y": 0, "level_number": 1,
    "floor": 1, "zone": 1, "current_turn_id": 100,
}


def valid_view():
    snapshot = copy.deepcopy(STATE)
    snapshot["view"] = {
        "orientation": "+x right, +y down; up is y-1",
        "radius": 4,
        "tiles": [
            {"x": x, "y": y, "kind": "floor"}
            for y in range(-4, 5) for x in range(-4, 5)
        ],
        "entities": [{"id": 2, "name": "slime", "x": 1, "y": 0, "hp": 2, "max_hp": 2}],
        "entity_count_total": 1,
        "resources": {
            "gold": 3, "diamonds": 0, "inventory": ["dagger"],
            "inventory_total": 1, "equipment": [], "equipment_total": 0,
        },
        "truncated": {"entities": False, "inventory": False, "equipment": False},
    }
    return snapshot


def valid_settings():
    return {
        "writable": ["music_volume", "sound_volume", "vsync"],
        "settings": [
            {"name": "music_volume", "key": "audio.music.volume", "value": 0.25},
            {"name": "sound_volume", "key": "audio.sound.volume", "value": 0.4},
            {"name": "framerate_limit", "key": "display.framerate", "value": 120},
            {"name": "vsync", "key": "display.vsync", "value": False},
        ],
    }


def step_result(accepted=True, action="wait"):
    if accepted:
        return {"accepted": True, "paused": True}
    return {"accepted": False, "reason": "input_rejected", "paused": True}


def full_run_result(actions):
    return {
        "requested": len(actions),
        "attempted": len(actions),
        "completed": len(actions),
        "stopped": False,
        "results": [
            {"index": i, "action": action, **step_result(True, action)}
            for i, action in enumerate(actions, 1)
        ],
        "final_state": copy.deepcopy(STATE),
    }


class FakeMailbox:
    def __init__(self, *outcomes, timeout_ms=1000):
        self.outcomes = list(outcomes)
        self.calls = []
        self.timeout_ms = timeout_ms
        self.observed_timeouts = []

    def request(self, method, params):
        self.calls.append((method, params))
        self.observed_timeouts.append(self.timeout_ms)
        outcome = self.outcomes.pop(0)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


class Phase6ServerTests(unittest.TestCase):
    def test_get_view_returns_fully_validated_snapshot_and_no_args_only(self):
        box = FakeMailbox(valid_view())
        result = McpStdioServer(box)._call_get_view({})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_view", {})])
        self.assertEqual(result["structuredContent"], valid_view())
        box = FakeMailbox()
        self.assertTrue(McpStdioServer(box)._call_get_view({"x": 1}).get("isError"))
        self.assertEqual(box.calls, [])

    def test_get_view_outside_run_is_read_only_and_invalid_shapes_are_rejected(self):
        box = FakeMailbox({"in_run": False})
        result = McpStdioServer(box)._call_get_view({})
        self.assertEqual(result["structuredContent"], {"in_run": False})
        for mutate in (
            lambda s: s["view"]["tiles"].pop(),
            lambda s: s["view"]["tiles"][0].__setitem__("kind", "lava"),
            lambda s: s["view"]["tiles"][0].__setitem__("x", 99),
            lambda s: s["view"].__setitem__("extra", True),
            lambda s: s["view"]["truncated"].__setitem__("entities", 1),
            lambda s: s["view"]["resources"].__setitem__("gold", "3"),
            lambda s: s["view"].__setitem__("entities", [{"id": 2, "name": "x", "x": 0}]),
        ):
            bad = valid_view()
            mutate(bad)
            with self.subTest(bad=bad):
                result = McpStdioServer(FakeMailbox(bad))._call_get_view({})
                self.assertTrue(result.get("isError"))
                self.assertIn("mailbox protocol error", result["content"][0]["text"])

    def test_get_settings_validates_allowlist_and_rejects_arguments(self):
        box = FakeMailbox(valid_settings())
        result = McpStdioServer(box)._call_get_settings({})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_settings", {})])
        self.assertEqual(result["structuredContent"], valid_settings())
        box = FakeMailbox()
        self.assertTrue(McpStdioServer(box)._call_get_settings({"x": 1}).get("isError"))
        self.assertEqual(box.calls, [])
        bad = valid_settings()
        bad["writable"].append("framerate_limit")
        self.assertTrue(McpStdioServer(FakeMailbox(bad))._call_get_settings({}).get("isError"))

    def test_set_setting_accepts_grid_values_only_and_uses_explicit_allowlist(self):
        for value in (0, 0.05, 0.25, 0.3, 0.55, 1):
            with self.subTest(value=value):
                outcome = {
                    "name": "music_volume", "key": "audio.music.volume",
                    "previous": 0.0, "value": value, "saved": True,
                }
                box = FakeMailbox(outcome)
                result = McpStdioServer(box)._call_set_setting({"name": "music_volume", "value": value})
                self.assertFalse(result.get("isError", False))
                self.assertEqual(box.calls, [("set_setting", {"name": "music_volume", "value": value})])
                self.assertEqual(result["structuredContent"], outcome)

    def test_set_setting_bad_name_fields_and_values_never_reach_the_mailbox(self):
        bad_args = [
            {}, {"name": "music_volume"}, {"name": "music_volume", "value": 0.5, "extra": 1},
            {"name": "vsync", "value": 0.5}, {"name": "audio.music.volume", "value": 0.5},
            {"name": "music_volume", "value": -0.05}, {"name": "music_volume", "value": 1.05},
            {"name": "sound_volume", "value": 0.33}, {"name": "vsync", "value": "yes"}, {"name": "vsync", "value": 1},
            {"name": "music_volume", "value": 0.01}, {"name": "music_volume", "value": 0.33},
            {"name": "music_volume", "value": True}, {"name": "music_volume", "value": "0.5"},
            {"name": "music_volume", "value": None}, {"name": "music_volume", "value": float("nan")},
        ]
        for arguments in bad_args:
            with self.subTest(arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_set_setting(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])

    def test_set_setting_rejects_invalid_response_readback(self):
        for outcome in (
            {"name": "music_volume", "key": "audio.music.volume", "previous": 0, "value": 0.4, "saved": True},
            {"name": "music_volume", "key": "audio.music.volume", "previous": 0, "value": 0.55, "saved": True},
            {"name": "music_volume", "key": "audio.music.volume", "previous": 0, "value": 0.5, "saved": False},
        ):
            with self.subTest(outcome=outcome):
                result = McpStdioServer(FakeMailbox(outcome))._call_set_setting({"name": "music_volume", "value": 0.5})
                self.assertTrue(result.get("isError"))
                self.assertIn("mailbox protocol error", result["content"][0]["text"])

    def test_run_steps_accepts_paced_sequence_and_grants_bounded_timeout(self):
        for actions in (["wait"], ["wait", "left", "up", "wait"], ["right"] * 16):
            with self.subTest(actions=actions):
                box = FakeMailbox(full_run_result(actions), timeout_ms=1000)
                result = McpStdioServer(box)._call_run_steps({"actions": actions})
                self.assertFalse(result.get("isError", False))
                self.assertEqual(box.calls, [("run_steps", {"actions": actions})])
                self.assertEqual(box.observed_timeouts, [max(1000, 1000 + 1000 * len(actions))])
                self.assertEqual(box.timeout_ms, 1000)  # restored after the call

    def test_run_steps_larger_configured_timeout_is_not_reduced(self):
        box = FakeMailbox(full_run_result(["wait"]), timeout_ms=5000)
        result = McpStdioServer(box)._call_run_steps({"actions": ["wait"]})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.observed_timeouts, [5000])

    def test_run_steps_stopped_results_and_bad_shapes(self):
        actions = ["wait", "left"]
        stopped_rejected = full_run_result(actions)
        stopped_rejected.update({"attempted": 2, "completed": 1, "stopped": True, "stopped_at": 2})
        stopped_rejected["results"][1] = {"index": 2, "action": "left", **step_result(False)}
        result = McpStdioServer(FakeMailbox(stopped_rejected))._call_run_steps({"actions": actions})
        self.assertFalse(result.get("isError", False))
        stopped_error = copy.deepcopy(stopped_rejected)
        stopped_error["results"][1] = {
            "index": 2, "action": "left", "ok": False,
            "error": {"code": "state_transition_timeout", "message": "timed out"},
        }
        result = McpStdioServer(FakeMailbox(stopped_error))._call_run_steps({"actions": actions})
        self.assertFalse(result.get("isError", False))
        for bad in (
            {**full_run_result(actions), "stopped": True, "stopped_at": 1},
            {**full_run_result(actions), "stopped_at": 2},
            {**full_run_result(actions), "completed": 1},
            {**full_run_result(actions), "attempted": 1},
            {**full_run_result(actions), "results": full_run_result(actions)["results"][:1]},
            stopped_rejected,
        ):
            with self.subTest(bad=bad):
                # The stopped_rejected fixture is only invalid for the wrong declared counts;
                # it is excluded from the expected-success iteration by fixing its count here.
                if bad.get("stopped") is True and bad.get("results") == stopped_rejected["results"] and bad.get("completed") == 1:
                    continue
                result = McpStdioServer(FakeMailbox(bad))._call_run_steps({"actions": actions})
                self.assertTrue(result.get("isError"))

    def test_run_steps_bad_arguments_never_reach_the_mailbox(self):
        for arguments in (
            {}, {"actions": []}, {"actions": ["up"] * 17}, {"actions": "up"},
            {"actions": ["wait", "diagonal"]}, {"actions": ["UP"]}, {"actions": [None]},
            {"actions": ["wait", 1]}, {"actions": ["wait"], "extra": True}, {"actions": None},
        ):
            with self.subTest(arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_run_steps(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])

    def test_new_tools_dispatch_through_tools_call_by_name(self):
        cases = (
            ("necrodancer_get_view", {}, valid_view()),
            ("necrodancer_get_settings", {}, valid_settings()),
            ("necrodancer_run_steps", {"actions": ["wait"]}, full_run_result(["wait"])),
            ("necrodancer_set_setting", {"name": "music_volume", "value": 0.5},
             {"name": "music_volume", "key": "audio.music.volume", "previous": 0.0, "value": 0.5, "saved": True}),
        )
        for index, (name, arguments, outcome) in enumerate(cases):
            with self.subTest(tool=name):
                box = FakeMailbox(outcome)
                message = {"jsonrpc": "2.0", "id": 30 + index, "method": "tools/call",
                           "params": {"name": name, "arguments": arguments}}
                response = McpStdioServer(box)._handle_request(message, "tools/call")
                self.assertIn("result", response)
                self.assertEqual(response["result"]["structuredContent"], outcome)
                self.assertEqual(len(box.calls), 1)


if __name__ == "__main__":
    unittest.main()
