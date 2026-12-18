from __future__ import annotations

import copy
import unittest

from necrodancer_mcp.mailbox import MailboxTimeout
from necrodancer_mcp.planning import plan_path
from necrodancer_mcp.server import (
    MOVE_TO_MAX_STEPS, SETTINGS_WRITABLE, McpStdioServer, _get_inventory_problem,
)
from test_phase6_server import STATE, FakeMailbox, full_run_result, valid_settings, valid_view


def set_kind(snapshot, x, y, kind):
    for tile in snapshot["view"]["tiles"]:
        if tile["x"] == x and tile["y"] == y:
            tile["kind"] = kind
            return
    raise KeyError((x, y))


def floor_route():
    snap = valid_view()
    for tile in snap["view"]["tiles"]:
        tile["kind"] = "wall_or_obstacle"
    coords = [(0, 0), (0, -1), (0, -2), (0, -3), (1, -3), (2, -3), (3, -3),
              (3, -2), (3, -1), (3, 0), (4, 0), (4, 1), (4, 2), (4, 3), (4, 4)]
    for x, y in coords:
        set_kind(snap, x, y, "floor")
    return snap


def inventory_result():
    return {
        "in_run": True, "player_id": 1, "entity_id": 1, "gold": 0, "diamonds": 0,
        "inventory": [
            {"id": 201, "name": "Bomb", "quantity": 3, "slot": "bomb", "equipped": False},
            {"id": 202, "name": "WeaponDagger", "slot": "weapon", "equipped": True},
            {"id": 203, "name": "ShovelBasic", "slot": "shovel", "equipped": True},
        ],
        "inventory_total": 3,
        "equipment": [{"id": 202, "name": "WeaponDagger", "slot": "weapon", "equipped": True}],
        "equipment_total": 1,
        "slots": [
            {"slot": "bomb", "count": 1, "item_ids": [201]},
            {"slot": "shovel", "count": 1, "item_ids": [203]},
            {"slot": "weapon", "count": 1, "item_ids": [202]},
        ],
        "slot_count": 3,
        "truncated": {"inventory": False, "equipment": False, "slots": False},
    }


class Phase7PlanningServerTests(unittest.TestCase):
    def test_plan_path_uses_one_fresh_view_updates_ledger_and_returns_shortest_path(self):
        box = FakeMailbox(valid_view())
        srv = McpStdioServer(box)
        result = srv._call_plan_path({"x": 2, "y": -2})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_view", {})])
        plan = result["structuredContent"]
        self.assertEqual(plan["directions"], ["up", "up", "right", "right"])
        self.assertEqual(plan["steps"], 4)
        self.assertEqual(len(plan["path"]), 4)
        self.assertEqual(plan["start"], {"x": 0, "y": 0})
        self.assertEqual(plan["target"], {"x": 2, "y": -2})
        self.assertEqual(plan["observed_turn_id"], 100)
        self.assertEqual(srv.ledger.as_dict()["tile_count"], 81)

    def test_plan_path_invalid_targets_are_rejected_before_any_mailbox_call(self):
        for arguments in ({}, {"x": 0}, {"x": 0, "y": 0, "extra": True},
                          {"x": True, "y": 0}, {"x": 0, "y": False}, {"x": 0.5, "y": 0},
                          {"x": "0", "y": 0}, {"x": None, "y": 0}):
            with self.subTest(arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_plan_path(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])

    def test_plan_path_does_not_consult_ledger_for_a_newer_unknown_view(self):
        box = FakeMailbox(valid_view(), valid_view())
        srv = McpStdioServer(box)
        self.assertTrue(srv._call_plan_path({"x": 1, "y": 0})["structuredContent"]["reachable"])
        limited = valid_view()
        for tile in limited["view"]["tiles"]:
            tile["kind"] = "unknown"
        set_kind(limited, 0, 0, "floor")
        box.outcomes[0] = limited
        result = srv._call_plan_path({"x": 1, "y": 0})
        self.assertFalse(result.get("isError", False))
        self.assertFalse(result["structuredContent"]["reachable"])
        self.assertEqual(result["structuredContent"]["reason"], "target_not_floor")
        self.assertGreater(srv.ledger.as_dict()["tile_count"], 0)
        self.assertEqual(box.calls, [("get_view", {}), ("get_view", {})])

    def test_move_to_sends_the_exact_path_once_and_returns_reached_true(self):
        snap = valid_view()
        plan = plan_path(snap, 1, -1)
        final = copy.deepcopy(STATE)
        final.update({"x": 1, "y": -1})
        run_result = full_run_result(plan["directions"])
        run_result["final_state"] = final
        box = FakeMailbox(snap, run_result)
        srv = McpStdioServer(box)
        result = srv._call_move_to({"x": 1, "y": -1})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls[0], ("get_view", {}))
        self.assertEqual(box.calls[1], ("run_steps", {"actions": plan["directions"]}))
        self.assertEqual(len(box.calls), 2)
        self.assertEqual(box.observed_timeouts[1], max(1000, 1000 + 1000 * len(plan["directions"])))
        self.assertEqual(box.timeout_ms, 1000)
        out = result["structuredContent"]
        self.assertTrue(out["reached"])
        self.assertEqual(out["path"], plan["path"])
        self.assertEqual(out["directions"], plan["directions"])
        self.assertEqual(out["final_state"], final)
        self.assertEqual(out["completed"], len(plan["directions"]))
        self.assertFalse(out["stopped"])

    def test_move_to_current_tile_has_empty_path_and_skips_run_steps(self):
        box = FakeMailbox(valid_view())
        result = McpStdioServer(box)._call_move_to({"x": 0, "y": 0})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_view", {})])
        out = result["structuredContent"]
        self.assertTrue(out["reached"])
        self.assertEqual(out["steps"], 0)
        self.assertEqual(out["path"], [])
        self.assertEqual(out["results"], [])
        self.assertFalse(out["run_steps_called"])
        self.assertEqual(out["final_state"], STATE)

    def test_move_to_refuses_unreachable_unknown_hazard_and_too_long_before_input(self):
        unreachable = valid_view()
        for tile in unreachable["view"]["tiles"]:
            tile["kind"] = "wall_or_obstacle"
        set_kind(unreachable, 0, 0, "floor")
        set_kind(unreachable, 2, 0, "floor")
        cases = [(unreachable, 2, 0, "no_floor_path", None)]
        for kind in ("unknown", "hazard"):
            s = valid_view()
            set_kind(s, 1, 0, kind)
            cases.append((s, 1, 0, "target_not_floor", kind))
        cases.append((floor_route(), 4, 4, "path_too_long", None))
        for snap, x, y, expected_code, expected_kind in cases:
            with self.subTest(code=expected_code, x=x, y=y):
                box = FakeMailbox(snap)
                result = McpStdioServer(box)._call_move_to({"x": x, "y": y})
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [("get_view", {})])
                out = result["structuredContent"]
                self.assertFalse(out["reached"])
                self.assertIs(out["input_sent"], False)
                self.assertEqual(out["error"]["code"], expected_code)
                self.assertEqual(out["reason"], expected_code)
                if expected_kind is not None:
                    self.assertEqual(out["target_kind"], expected_kind)

    def test_move_to_rejection_mismatch_and_timeout_are_reached_false_no_retry(self):
        snap = valid_view()
        plan = plan_path(snap, 1, -1)
        actions = plan["directions"]
        stopped = {
            "requested": len(actions), "attempted": 1, "completed": 0, "stopped": True,
            "stopped_at": 1,
            "results": [{"index": 1, "action": actions[0], "accepted": False,
                         "reason": "input_rejected", "paused": True}],
            "final_state": copy.deepcopy(STATE),
        }
        box = FakeMailbox(snap, stopped)
        result = McpStdioServer(box)._call_move_to({"x": 1, "y": -1})
        self.assertFalse(result.get("isError", False))
        out = result["structuredContent"]
        self.assertFalse(out["reached"])
        self.assertTrue(out["stopped"])
        self.assertEqual(out["reason"], "input_rejected")
        self.assertEqual(out["stopped_at"], 1)
        self.assertEqual(len(box.calls), 2)

        mismatch = full_run_result(actions)
        mismatch["final_state"] = copy.deepcopy(STATE)
        box2 = FakeMailbox(snap, mismatch)
        result2 = McpStdioServer(box2)._call_move_to({"x": 1, "y": -1})
        self.assertFalse(result2.get("isError", False))
        self.assertFalse(result2["structuredContent"]["reached"])
        self.assertEqual(result2["structuredContent"]["reason"], "final_position_mismatch")
        self.assertEqual(len(box2.calls), 2)

        box3 = FakeMailbox(snap, MailboxTimeout("no game response within 4000 ms for run_steps (request abc)"))
        result3 = McpStdioServer(box3)._call_move_to({"x": 1, "y": -1})
        self.assertTrue(result3.get("isError"))
        out3 = result3["structuredContent"]
        self.assertFalse(out3["reached"])
        self.assertEqual(out3["reason"], "run_steps_error")
        self.assertIn("no game response within", result3["content"][0]["text"])
        self.assertEqual(len(box3.calls), 2)
        self.assertEqual(box3.timeout_ms, 1000)

    def test_move_to_rejects_extra_fields_and_bad_types_before_view(self):
        for arguments in ({"x": 1, "y": -1, "directions": ["up"]}, {"x": True, "y": 0},
                          {"x": "1", "y": -1}, {}, {"x": 1, "y": -1, "extra": 1}):
            with self.subTest(arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_move_to(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])


class Phase7InventoryAndSettingsServerTests(unittest.TestCase):
    def test_get_inventory_returns_validated_richer_snapshot_and_checks_arguments(self):
        box = FakeMailbox(inventory_result())
        result = McpStdioServer(box)._call_get_inventory({})
        self.assertFalse(result.get("isError", False))
        self.assertEqual(box.calls, [("get_inventory", {})])
        self.assertEqual(result["structuredContent"], inventory_result())
        self.assertIsNone(_get_inventory_problem(inventory_result()))
        box2 = FakeMailbox()
        self.assertTrue(McpStdioServer(box2)._call_get_inventory({"x": 1}).get("isError"))
        self.assertEqual(box2.calls, [])
        outside = McpStdioServer(FakeMailbox({"in_run": False}))._call_get_inventory({})
        self.assertEqual(outside["structuredContent"], {"in_run": False})
        self.assertFalse(outside.get("isError", False))

    def test_get_inventory_accepts_empty_components_and_null_quantities_but_rejects_bad_shape(self):
        empt = {
            "in_run": True, "player_id": 1, "entity_id": 1,
            "inventory": [], "inventory_total": 0, "equipment": [], "equipment_total": 0,
            "slots": [], "slot_count": 0,
            "truncated": {"inventory": False, "equipment": False, "slots": False},
        }
        self.assertIsNone(_get_inventory_problem(empt))
        for mutate in (
            lambda d: d.__setitem__("inventory_total", 2),
            lambda d: d["inventory"][0].__setitem__("quantity", "3"),
            lambda d: d["slots"].reverse(),
            lambda d: d["slots"][0].__setitem__("count", 99),
            lambda d: d["truncated"].__setitem__("slots", 0),
            lambda d: d.__setitem__("extra", 1),
            lambda d: d["inventory"][0].__setitem__("equipped", 1),
        ):
            bad = inventory_result()
            mutate(bad)
            self.assertIsNotNone(_get_inventory_problem(bad))

    def test_second_volume_and_boolean_setting_roundtrip_use_mailbox_and_validate_readback(self):
        self.assertEqual(SETTINGS_WRITABLE, ("music_volume", "sound_volume", "vsync"))
        for name, value, expected_previous, key in (
            ("sound_volume", 0.55, 0.4, "audio.sound.volume"),
            ("vsync", True, False, "display.vsync"),
        ):
            outcome = {"name": name, "key": key, "previous": expected_previous, "value": value, "saved": True}
            box = FakeMailbox(outcome)
            result = McpStdioServer(box)._call_set_setting({"name": name, "value": value})
            self.assertFalse(result.get("isError", False))
            self.assertEqual(box.calls, [("set_setting", {"name": name, "value": value})])
            self.assertEqual(result["structuredContent"], outcome)
        bad = {"name": "vsync", "key": "display.vsync", "previous": False, "value": False, "saved": True}
        result = McpStdioServer(FakeMailbox(bad))._call_set_setting({"name": "vsync", "value": True})
        self.assertTrue(result.get("isError"))

    def test_new_writable_settings_reject_bad_values_and_formats_before_mailbox(self):
        bad_args = [
            {"name": "sound_volume", "value": 0.33}, {"name": "sound_volume", "value": 1.05},
            {"name": "sound_volume", "value": -0.05}, {"name": "sound_volume", "value": True},
            {"name": "vsync", "value": 1}, {"name": "vsync", "value": "true"},
            {"name": "vsync", "value": None}, {"name": "framerate_limit", "value": 60},
            {"name": "audio.sound.volume", "value": 0.5},
        ]
        for arguments in bad_args:
            with self.subTest(arguments=arguments):
                box = FakeMailbox()
                result = McpStdioServer(box)._call_set_setting(arguments)
                self.assertTrue(result.get("isError"))
                self.assertEqual(box.calls, [])
    def test_get_settings_accepts_the_expanded_writable_allowlist_but_not_wrong_types(self):
        good = valid_settings()
        result = McpStdioServer(FakeMailbox(good))._call_get_settings({})
        self.assertFalse(result.get("isError", False))
        for mutate in (
            lambda d: d.__setitem__("writable", ["music_volume", "sound_volume"]),
            lambda d: d["settings"][2].__setitem__("value", "120"),
            lambda d: d["settings"][3].__setitem__("value", 1),
            lambda d: d["settings"][1].__setitem__("value", 0.33),
        ):
            bad = copy.deepcopy(good)
            mutate(bad)
            self.assertTrue(McpStdioServer(FakeMailbox(bad))._call_get_settings({}).get("isError"))

    def test_use_bomb_is_the_named_special_action_and_validates_shape_and_arguments(self):
        for outcome in ({"accepted": True, "paused": True},
                        {"accepted": False, "reason": "input_rejected", "paused": True}):
            box = FakeMailbox(outcome)
            result = McpStdioServer(box)._call_use_bomb({})
            self.assertFalse(result.get("isError", False))
            self.assertEqual(box.calls, [("bomb", {})])
            self.assertEqual(result["structuredContent"], outcome)
        box = FakeMailbox()
        self.assertTrue(McpStdioServer(box)._call_use_bomb({"action": 11}).get("isError"))
        self.assertEqual(box.calls, [])
        for outcome in ({"accepted": True}, {"accepted": True, "paused": False},
                        {"accepted": "yes", "paused": True},
                        {"accepted": False, "reason": "input_blocked", "paused": True}):
            self.assertTrue(McpStdioServer(FakeMailbox(outcome))._call_use_bomb({}).get("isError"))

    def test_known_map_is_local_only_accumulates_from_get_view_and_resets_on_out_of_run_state(self):
        box = FakeMailbox(valid_view(), {"in_run": False})
        srv = McpStdioServer(box)
        srv._call_get_view({})
        seen = srv._call_get_known_map({})
        self.assertFalse(seen.get("isError", False))
        self.assertEqual(box.calls, [("get_view", {})])
        self.assertEqual(seen["structuredContent"]["tile_count"], 81)
        self.assertIs(seen["structuredContent"]["authoritative"], False)
        self.assertEqual(seen["structuredContent"]["observations"], 1)
        self.assertIn("not an authoritative map", seen["structuredContent"]["note"])
        srv._call_get_state({})
        self.assertFalse(srv._call_get_known_map({})["structuredContent"]["in_run"])
        self.assertEqual(len(box.calls), 2)
        invalid = srv._call_get_known_map({"unexpected": True})
        self.assertTrue(invalid.get("isError"))
        self.assertEqual(len(box.calls), 2)


if __name__ == "__main__":
    unittest.main()
