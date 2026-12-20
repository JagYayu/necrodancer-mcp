from __future__ import annotations

import json
import math
import unittest
from pathlib import Path

from necrodancer_mcp import v07_tools
from necrodancer_mcp.server import _tool_definitions

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "mods" / "NecroMCP" / "scripts" / "necromcp"

V07_NAMES = [
    "nd_scenario_spawn", "nd_scenario_goto_level", "nd_scenario_select_character",
    "nd_scenario_set_time_scale", "nd_reload_mod", "nd_get_mod_load_report",
    "nd_trace_events",
]


class V07ContractTests(unittest.TestCase):
    def test_81_tools_add_seven_v07_definitions(self):
        definitions = _tool_definitions()
        names = [d["name"] for d in definitions]
        self.assertEqual(len(names), 81)
        self.assertEqual(len(set(names)), 81)
        self.assertEqual(tuple(v07_tools.NEW_TOOL_NAMES), tuple(V07_NAMES))
        self.assertEqual(names[names.index(V07_NAMES[0]):names.index(V07_NAMES[0]) + 7], V07_NAMES)
        by_name = {d["name"]: d for d in definitions}
        for name in V07_NAMES:
            self.assertIs(by_name[name]["inputSchema"]["additionalProperties"], False, name)
            self.assertTrue(by_name[name]["description"], name)
            self.assertIs(by_name[name]["annotations"]["openWorldHint"], False, name)

    def test_annotations_and_warnings_match_behavior(self):
        by_name = {d["name"]: d for d in _tool_definitions()}
        read_only = {"nd_get_mod_load_report"}
        for name in V07_NAMES:
            self.assertIs(by_name[name]["annotations"]["readOnlyHint"], name in read_only, name)
        danger = {name for name in V07_NAMES if name != "nd_get_mod_load_report" and name != "nd_trace_events"}
        for name in danger:
            self.assertTrue(by_name[name]["annotations"]["destructiveHint"], name)
            self.assertIn("⚠", by_name[name]["description"], name)
        trace = by_name["nd_trace_events"]
        self.assertFalse(trace["annotations"]["readOnlyHint"])
        self.assertFalse(trace["annotations"]["destructiveHint"])
        self.assertIn("stop", trace["description"].lower())
        for name in ("nd_list_enums", "nd_get_enum"):
            self.assertIn("accepted_names", by_name[name]["description"])
        self.assertIn("preview_values", by_name["nd_list_enums"]["description"])
        self.assertIn("mod", by_name["nd_get_event_handlers"]["inputSchema"]["properties"])

    def test_validation_defaults_bounds_and_strict_arguments(self):
        v = v07_tools.validate_v07_arguments
        self.assertEqual(v("nd_scenario_spawn", {"entity_type": "Bat"}), {"entity_type": "Bat"})
        self.assertEqual(v("nd_scenario_spawn", {"entity_type": "Bat", "dx": -1, "dy": 2, "attributes": {"a": 1}}), {"entity_type": "Bat", "dx": -1, "dy": 2, "attributes": {"a": 1}})
        self.assertEqual(v("nd_scenario_goto_level", {"level_number": 1}), {"level_number": 1})
        self.assertEqual(v("nd_scenario_select_character", {"character": "Cadence"}), {"character": "Cadence"})
        self.assertEqual(v("nd_scenario_set_time_scale", {"factor": 0.5}), {"factor": 0.5})
        self.assertEqual(v("nd_reload_mod", {"name": "NecroMCP"}), {"name": "NecroMCP"})
        self.assertEqual(v("nd_get_mod_load_report", {"name": "NecroMCP"}), {"name": "NecroMCP"})
        self.assertEqual(v("nd_trace_events", {"action": "start"}), {"action": "start"})
        self.assertEqual(v("nd_trace_events", {"action": "start", "events": ["tick"], "max_events": 1000}), {"action": "start", "events": ["tick"], "max_events": 1000})
        self.assertEqual(v("nd_trace_events", {"action": "read", "since_seq": 0, "limit": 1000}), {"action": "read", "since_seq": 0, "limit": 1000})
        self.assertEqual(v("nd_trace_events", {"action": "stop"}), {"action": "stop"})
        self.assertEqual(v("nd_trace_events", {"action": "clear"}), {"action": "clear"})
        bad = [
            ("nd_scenario_spawn", {}), ("nd_scenario_spawn", {"entity_type": ""}),
            ("nd_scenario_spawn", {"entity_type": "Bat", "dx": 65}),
            ("nd_scenario_spawn", {"entity_type": "Bat", "dx": True}),
            ("nd_scenario_spawn", {"entity_type": "Bat", "attributes": []}),
            ("nd_scenario_goto_level", {"level_number": 0}),
            ("nd_scenario_goto_level", {"level_number": 1000}),
            ("nd_scenario_goto_level", {"level_number": 1.5}),
            ("nd_scenario_select_character", {"character": ""}),
            ("nd_scenario_set_time_scale", {"factor": 0}),
            ("nd_scenario_set_time_scale", {"factor": 21}),
            ("nd_scenario_set_time_scale", {"factor": float("nan")}),
            ("nd_reload_mod", {"name": ""}), ("nd_reload_mod", {}),
            ("nd_get_mod_load_report", {"name": "x" * 201}),
            ("nd_trace_events", {}), ("nd_trace_events", {"action": "nope"}),
            ("nd_trace_events", {"action": "start", "events": []}),
            ("nd_trace_events", {"action": "start", "events": ["tick"] * 65}),
            ("nd_trace_events", {"action": "start", "events": [1]}),
            ("nd_trace_events", {"action": "start", "events": ["tick", "tick"]}),
            ("nd_trace_events", {"action": "start", "max_events": 0}),
            ("nd_trace_events", {"action": "start", "max_events": 1001}),
            ("nd_trace_events", {"action": "read", "events": ["tick"]}),
            ("nd_trace_events", {"action": "stop", "limit": 1}),
            ("nd_trace_events", {"action": "read", "since_seq": -1}),
            ("nd_trace_events", {"action": "read", "limit": 1001}),
            ("nd_scenario_spawn", {"entity_type": "Bat", "extra": 1}),
        ]
        for name, args in bad:
            with self.subTest(name=name, args=args):
                with self.assertRaises(ValueError):
                    v(name, args)

    def test_all_seven_tools_dispatch_to_the_expected_mailbox_method(self):
        sample = {
            "nd_scenario_spawn": {"entity_type": "Bat"},
            "nd_scenario_goto_level": {"level_number": 2},
            "nd_scenario_select_character": {"character": "Cadence"},
            "nd_scenario_set_time_scale": {"factor": 1.5},
            "nd_reload_mod": {"name": "NecroMCP"},
            "nd_get_mod_load_report": {"name": "NecroMCP"},
            "nd_trace_events": {"action": "start"},
        }
        for name in V07_NAMES:
            class Stub:
                def __init__(self): self.calls = []
                def _bridge_call(self, method, params):
                    self.calls.append((method, params))
                    return {"value": 7}, None
            stub = Stub()
            result = v07_tools.call_v07_tool(stub, name, sample[name])
            with self.subTest(name=name):
                self.assertFalse(result.get("isError", False), result)
                self.assertEqual(stub.calls, [(name[3:], sample[name])])
                self.assertEqual(result["structuredContent"], {"value": 7})
                self.assertEqual(json.loads(result["content"][0]["text"]), {"value": 7})
        class ErrStub:
            def _bridge_call(self, method, params):
                return None, {"content": [{"type": "text", "text": "bridge error"}], "isError": True}
        self.assertTrue(v07_tools.call_v07_tool(ErrStub(), "nd_get_mod_load_report", {"name": "x"}).get("isError"))
        class BadStub:
            def _bridge_call(self, method, params): return "not a dict", None
        self.assertTrue(v07_tools.call_v07_tool(BadStub(), "nd_get_mod_load_report", {"name": "x"}).get("isError"))
        class NoCall:
            calls = 0
            def _bridge_call(self, method, params):
                self.calls += 1; return {}, None
        no = NoCall()
        self.assertTrue(v07_tools.call_v07_tool(no, "nd_trace_events", {"action": "nope"}).get("isError"))
        self.assertEqual(no.calls, 0)

    def test_v07_lua_modules_are_present_inert_and_main_wires_them(self):
        main = (ROOT / "mods" / "NecroMCP" / "scripts" / "main.lua").read_text(encoding="utf-8")
        self.assertEqual(main.count("event.tick.add"), 1)
        for name in ("v07_scenario.lua", "v07_reload.lua", "v07_trace.lua"):
            text = (SCRIPTS / name).read_text(encoding="utf-8")
            self.assertNotIn("event.tick.add", text, name)
            self.assertGreater(len(text), 1000, name)
        for module in ("v07_scenario", "v07_reload", "v07_trace"):
            self.assertIn("necromcp." + module, main)
        scenario = (SCRIPTS / "v07_scenario.lua").read_text(encoding="utf-8")
        for word in ("scenario_spawn", "scenario_goto_level", "scenario_select_character", "scenario_set_time_scale", "runDebugCommand", "leaderboard"):
            self.assertIn(word, scenario)
        reload = (SCRIPTS / "v07_reload.lua").read_text(encoding="utf-8")
        for word in ("reloadPending", "loadMods", "isLoadedAsPackage", "not_paused", "get_mod_load_report", "loaded_script_count", "getfenv"):
            self.assertIn(word, reload)
        trace = (SCRIPTS / "v07_trace.lua").read_text(encoding="utf-8")
        for word in ("getSelector", "__index", "duration_ms", "dropped", "restoreAll", 'key ~= "action"'):
            self.assertIn(word, trace)
        schema = (SCRIPTS / "v06_schema.lua").read_text(encoding="utf-8")
        for word in ("enumAcceptedNames", "accepted_names", "preview_values"):
            self.assertIn(word, schema)
        self.assertIn("run = runDebugCommand", (SCRIPTS / "v05_debug.lua").read_text(encoding="utf-8"))
        world = (SCRIPTS / "v06_world.lua").read_text(encoding="utf-8")
        for word in ("modFilter", "handlerModName", "total_handler_count"):
            self.assertIn(word, world)


if __name__ == "__main__":
    unittest.main()
