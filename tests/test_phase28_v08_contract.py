from __future__ import annotations

import json
import unittest
from pathlib import Path

from necrodancer_mcp import v08_tools
from necrodancer_mcp.server import _tool_definitions

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "mods" / "NecroMCP" / "scripts" / "necromcp"
V08_NAMES = ["nd_get_animation_contract", "nd_validate_sprite_atlas"]


class V08ContractTests(unittest.TestCase):
    def test_84_tools_add_two_v08_read_only_diagnostics(self):
        definitions = _tool_definitions()
        names = [d["name"] for d in definitions]
        self.assertEqual(len(names), 84)
        self.assertEqual(len(set(names)), 84)
        self.assertEqual(tuple(v08_tools.NEW_TOOL_NAMES), tuple(V08_NAMES))
        start = names.index(V08_NAMES[0])
        self.assertEqual(names[start:start + 2], V08_NAMES)
        for name in V08_NAMES:
            d = definitions[names.index(name)]
            self.assertTrue(d["annotations"]["readOnlyHint"], name)
            self.assertTrue(d["annotations"]["idempotentHint"], name)
            self.assertFalse(d["annotations"]["destructiveHint"], name)
            self.assertFalse(d["annotations"]["openWorldHint"], name)
            self.assertIs(d["inputSchema"]["additionalProperties"], False)
            self.assertIn("conservative", d["description"].lower())

    def test_validation_and_scope_choice(self):
        v = v08_tools.validate_v08_arguments
        self.assertEqual(v("nd_get_animation_contract", {"entity_type": "Skeleton"}), {"entity_type": "Skeleton"})
        self.assertEqual(v("nd_get_animation_contract", {"entity_type": "Skeleton", "include_clips": False}), {"entity_type": "Skeleton", "include_clips": False})
        self.assertEqual(v("nd_validate_sprite_atlas", {"entity_type": "Skeleton"}), {"entity_type": "Skeleton"})
        self.assertEqual(v("nd_validate_sprite_atlas", {"query": "MyMod"}), {"query": "MyMod"})
        self.assertEqual(v("nd_validate_sprite_atlas", {"query": "MyMod", "limit": 100}), {"query": "MyMod", "limit": 100})
        for bad in [
            ("nd_get_animation_contract", {}),
            ("nd_get_animation_contract", {"entity_type": ""}),
            ("nd_get_animation_contract", {"entity_type": "Skeleton", "include_clips": "yes"}),
            ("nd_get_animation_contract", {"entity_type": "Skeleton", "extra": 1}),
            ("nd_validate_sprite_atlas", {}),
            ("nd_validate_sprite_atlas", {"entity_type": "Skeleton", "query": "MyMod"}),
            ("nd_validate_sprite_atlas", {"entity_type": "Skeleton", "limit": 2}),
            ("nd_validate_sprite_atlas", {"query": "MyMod", "limit": 0}),
            ("nd_validate_sprite_atlas", {"query": "MyMod", "limit": 101}),
            ("nd_validate_sprite_atlas", {"query": "MyMod", "limit": True}),
        ]:
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    v(*bad)

    def test_dispatch_strips_prefix_and_returns_structured_content(self):
        class Stub:
            def __init__(self):
                self.calls = []

            def _bridge_call(self, method, params):
                self.calls.append((method, params))
                return {"type_name": "Skeleton", "valid": False}, None

        stub = Stub()
        result = v08_tools.call_v08_tool(stub, "nd_validate_sprite_atlas", {"query": "Skeleton"})
        self.assertEqual(stub.calls, [("validate_sprite_atlas", {"query": "Skeleton"})])
        self.assertEqual(result["structuredContent"]["valid"], False)
        self.assertEqual(json.loads(result["content"][0]["text"])["type_name"], "Skeleton")
        bad = v08_tools.call_v08_tool(stub, "nd_validate_sprite_atlas", {"query": "Skeleton", "limit": 999})
        self.assertTrue(bad.get("isError"))

    def test_lua_module_is_inert_and_reports_stale_errors(self):
        source = (SCRIPTS / "v08_animation.lua").read_text(encoding="utf-8")
        self.assertIn("get_animation_contract = getAnimationContract", source)
        self.assertIn("validate_sprite_atlas = validateSpriteAtlas", source)
        self.assertNotIn("event.tick.add", source)
        self.assertEqual(source.count("event."), 0)
        main = (ROOT / "mods" / "NecroMCP" / "scripts" / "main.lua").read_text(encoding="utf-8")
        self.assertEqual(main.count("event.tick.add"), 1)
        self.assertIn("v08_animation", main)
        world = (SCRIPTS / "v06_world.lua").read_text(encoding="utf-8")
        self.assertIn("stale_error_lines", world)
        self.assertIn("error_lines_stale", world)


if __name__ == "__main__":
    unittest.main()
