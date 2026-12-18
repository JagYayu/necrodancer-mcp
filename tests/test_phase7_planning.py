from __future__ import annotations

import copy
import unittest

from necrodancer_mcp.planning import (
    DIRECTION_DELTAS, ExplorationLedger, MAX_KNOWN_TILES, MAX_PLAN_STEPS, plan_path,
)
from test_phase6_server import STATE, valid_view


def set_kind(snapshot, x, y, kind):
    for tile in snapshot["view"]["tiles"]:
        if tile["x"] == x and tile["y"] == y:
            tile["kind"] = kind
            return
    raise KeyError((x, y))


def only_floor(snapshot, coords):
    for tile in snapshot["view"]["tiles"]:
        tile["kind"] = "wall_or_obstacle"
    for x, y in coords:
        set_kind(snapshot, x, y, "floor")
    return snapshot


class PlanPathTests(unittest.TestCase):
    def test_all_floor_shortest_path_is_deterministic_and_fresh_snapshot_based(self):
        snap = valid_view()
        first = plan_path(snap, 2, -2)
        second = plan_path(copy.deepcopy(snap), 2, -2)
        self.assertEqual(first, second)
        self.assertEqual(first["in_run"], True)
        self.assertEqual(first["reachable"], True)
        self.assertEqual(first["start"], {"x": 0, "y": 0})
        self.assertEqual(first["target"], {"x": 2, "y": -2})
        self.assertEqual(first["observed_turn_id"], 100)
        self.assertEqual(first["directions"], ["up", "up", "right", "right"])
        self.assertEqual(first["steps"], 4)
        self.assertEqual(len(first["path"]), 4)
        self.assertLessEqual(first["steps"], MAX_PLAN_STEPS)
        prior = (0, 0)
        for rec in first["path"]:
            self.assertEqual(set(rec), {"x", "y", "direction"})
            self.assertEqual((rec["x"] - prior[0], rec["y"] - prior[1]), DIRECTION_DELTAS[rec["direction"]])
            prior = (rec["x"], rec["y"])
        self.assertEqual(prior, (2, -2))
        self.assertEqual(first["directions"], [r["direction"] for r in first["path"]])
        self.assertEqual(plan_path(snap, 4, -3)["steps"], 7)

    def test_empty_path_for_current_tile_is_valid(self):
        result = plan_path(valid_view(), 0, 0)
        self.assertTrue(result["reachable"])
        self.assertEqual(result["steps"], 0)
        self.assertEqual(result["path"], [])
        self.assertEqual(result["directions"], [])

    def test_only_exact_floor_is_traversable(self):
        for kind in ("unknown", "wall_or_obstacle", "hazard", "item", "out_of_bounds"):
            with self.subTest(kind=kind):
                snap = valid_view()
                set_kind(snap, 2, 0, kind)
                result = plan_path(snap, 2, 0)
                self.assertFalse(result["reachable"])
                self.assertEqual(result["reason"], "target_not_floor")
                self.assertEqual(result["target_kind"], kind)
                self.assertEqual(result["path"], [])
                self.assertEqual(result["steps"], 0)

    def test_unknown_or_hazard_never_shortcut_unreachable_floor(self):
        for kind in ("unknown", "hazard"):
            with self.subTest(kind=kind):
                snap = only_floor(valid_view(), [(0, 0), (1, 0), (2, 0)])
                set_kind(snap, 1, 0, kind)
                result = plan_path(snap, 2, 0)
                self.assertFalse(result["reachable"])
                self.assertEqual(result["reason"], "no_floor_path")
                self.assertEqual(result["path"], [])

    def test_outside_view_and_nonfloor_start_are_structured(self):
        result = plan_path(valid_view(), 5, 0)
        self.assertFalse(result["reachable"])
        self.assertEqual(result["reason"], "target_outside_view")
        snap = valid_view()
        set_kind(snap, 0, 0, "hazard")
        result = plan_path(snap, 1, 0)
        self.assertFalse(result["reachable"])
        self.assertEqual(result["reason"], "start_not_floor")
        self.assertEqual(result["start_kind"], "hazard")

    def test_not_in_run_and_bad_target_types(self):
        result = plan_path(None, 1, 2)
        self.assertEqual(result["in_run"], False)
        self.assertFalse(result["reachable"])
        self.assertEqual(result["reason"], "not_in_run")
        self.assertEqual(result["steps"], 0)
        for x, y in ((True, 0), (0, False), (1.0, 0), ("1", 2), (None, 0)):
            with self.subTest(x=x, y=y):
                with self.assertRaises(ValueError):
                    plan_path(valid_view(), x, y)

    def test_detour_corridor_can_be_more_than_move_cap(self):
        coords = [(0, 0), (0, -1), (0, -2), (0, -3), (1, -3), (2, -3), (3, -3),
                  (3, -2), (3, -1), (3, 0), (4, 0), (4, 1), (4, 2), (4, 3), (4, 4)]
        snap = only_floor(valid_view(), coords)
        result = plan_path(snap, 4, 4)
        self.assertTrue(result["reachable"])
        self.assertGreater(result["steps"], 8)
        self.assertEqual(result["steps"], len(coords) - 1)


class ExplorationLedgerTests(unittest.TestCase):
    def test_unknown_tiles_not_stored_and_observations_merge(self):
        ledger = ExplorationLedger()
        snap = valid_view()
        set_kind(snap, 4, 4, "unknown")
        ledger.observe(snap)
        d = ledger.as_dict()
        self.assertTrue(d["in_run"])
        self.assertIs(d["authoritative"], False)
        self.assertEqual(d["tile_count"], 80)
        self.assertNotIn({"x": 4, "y": 4, "kind": "unknown"}, d["tiles"])
        self.assertNotIn(4, [t["x"] for t in d["tiles"] if t["y"] == 4])
        snap2 = valid_view()
        snap2["current_turn_id"] = 105
        set_kind(snap2, 4, 4, "floor")
        set_kind(snap2, 0, 0, "wall_or_obstacle")
        ledger.observe(snap2)
        d2 = ledger.as_dict()
        self.assertEqual(d2["observations"], 2)
        self.assertEqual(d2["tile_count"], 81)
        self.assertIn({"x": 4, "y": 4, "kind": "floor"}, d2["tiles"])
        self.assertIn({"x": 0, "y": 0, "kind": "wall_or_obstacle"}, d2["tiles"])

    def test_out_of_run_and_identity_or_turn_reset(self):
        ledger = ExplorationLedger()
        ledger.observe(valid_view())
        ledger.observe({"in_run": False})
        d = ledger.as_dict()
        self.assertFalse(d["in_run"])
        self.assertEqual(d["tiles"], [])
        self.assertEqual(d["observations"], 0)
        self.assertEqual(d["last_reset_reason"], "not_in_run")
        self.assertEqual(d["reset_count"], 1)
        ledger.observe(valid_view())
        changed = valid_view()
        changed["level_number"] = 2
        changed["current_turn_id"] = 101
        ledger.observe(changed)
        self.assertEqual(ledger.as_dict()["last_reset_reason"], "turn_rewound_or_level_changed")
        self.assertEqual(ledger.as_dict()["observations"], 1)
        rewound = valid_view()
        rewound["current_turn_id"] = 50
        ledger.observe(rewound)
        self.assertEqual(ledger.as_dict()["last_reset_reason"], "turn_rewound_or_level_changed")

    def test_bounded_size_capacity_and_frontier_hints(self):
        ledger = ExplorationLedger(capacity=3, max_frontier_hints=2)
        ledger.observe(valid_view())
        d = ledger.as_dict()
        self.assertEqual(d["tile_count"], 3)
        self.assertEqual(d["capacity"], 3)
        self.assertTrue(d["truncated"])
        self.assertEqual(sum(d["counts"].values()), 3)
        self.assertLessEqual(len(d["frontier_hints"]), 2)
        self.assertTrue(d["frontier_truncated"])
        single = valid_view()
        for tile in single["view"]["tiles"]:
            tile["kind"] = "unknown"
        set_kind(single, 0, 0, "floor")
        ledger2 = ExplorationLedger()
        ledger2.observe(single)
        d2 = ledger2.as_dict()
        self.assertEqual(d2["tile_count"], 1)
        self.assertEqual(d2["frontier_count"], 4)
        self.assertEqual([(h["x"], h["y"]) for h in d2["frontier_hints"]], [(0, -1), (-1, 0), (1, 0), (0, 1)])
        self.assertEqual(d2["observations"], 1)
        self.assertEqual(d2["last_observed_turn_id"], 100)

    def test_plan_path_is_not_fed_by_ledger(self):
        ledger = ExplorationLedger()
        ledger.observe(valid_view())
        limited = valid_view()
        for tile in limited["view"]["tiles"]:
            tile["kind"] = "unknown"
        set_kind(limited, 0, 0, "floor")
        result = plan_path(limited, 1, 0)
        self.assertFalse(result["reachable"])
        self.assertNotIn("directions", [])
        self.assertGreater(ledger.as_dict()["tile_count"], 0)


if __name__ == "__main__":
    unittest.main()
