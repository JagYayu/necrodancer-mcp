from __future__ import annotations

import json
import unittest
from pathlib import Path

from necrodancer_mcp import v09_tools
from necrodancer_mcp.server import McpStdioServer, _tool_definitions

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / 'mods' / 'NecroMCP' / 'scripts' / 'necromcp'
V09_NAMES = ['nd_get_snapshot', 'nd_scenario_apply', 'nd_scenario_reset_run']


class V09ContractTests(unittest.TestCase):
    def test_84_tools_add_three_v09_tools_with_expected_annotations(self):
        definitions = _tool_definitions()
        names = [d['name'] for d in definitions]
        self.assertEqual(len(names), 84)
        self.assertEqual(len(set(names)), 84)
        self.assertEqual(tuple(v09_tools.NEW_TOOL_NAMES), tuple(V09_NAMES))
        self.assertEqual(names[-3:], V09_NAMES)
        self.assertEqual(sum(bool(d['annotations']['readOnlyHint']) for d in definitions), 63)
        by_name = {d['name']: d for d in definitions}
        self.assertTrue(by_name['nd_get_snapshot']['annotations']['readOnlyHint'])
        for name in V09_NAMES[1:]:
            self.assertFalse(by_name[name]['annotations']['readOnlyHint'])
            self.assertTrue(by_name[name]['annotations']['destructiveHint'])
        for name in V09_NAMES:
            self.assertIs(by_name[name]['inputSchema']['additionalProperties'], False)
            self.assertFalse(by_name[name]['annotations']['openWorldHint'])

    def test_validation_accepts_and_rejects_expected_shapes(self):
        v = v09_tools.validate_v09_arguments
        okay = {'include': ['run'], 'actor_offset': 0, 'actor_limit': 10, 'tile_limit': 3, 'actor_components': ['health'], 'actor_query': 'Bat'}
        self.assertEqual(v('nd_get_snapshot', okay), okay)
        self.assertEqual(v('nd_scenario_apply', {'operations': [{'op': 'clear_ai'}], 'dry_run': True}), {'operations': [{'op': 'clear_ai'}], 'dry_run': True})
        self.assertEqual(v('nd_scenario_reset_run', {}), {})
        for name, bad in [
            ('nd_get_snapshot', {'include': []}),
            ('nd_get_snapshot', {'include': ['nope']}),
            ('nd_get_snapshot', {'actor_components': ['health', 'health']}),
            ('nd_get_snapshot', {'actor_limit': True}),
            ('nd_get_snapshot', {'bogus': 1}),
            ('nd_scenario_apply', {'operations': []}),
            ('nd_scenario_apply', {'operations': [3]}),
            ('nd_scenario_apply', {'operations': [{'op': 'x'}], 'dry_run': 1}),
            ('nd_scenario_apply', {'operations': [{'op': 'x'}], 'extra': 1}),
            ('nd_scenario_reset_run', {'x': 1}),
        ]:
            with self.subTest(name=name, bad=bad):
                with self.assertRaises(ValueError):
                    v(name, bad)

    def test_dispatch_strips_prefix_and_returns_structured_content(self):
        class Stub:
            def __init__(self):
                self.calls = []
            def _bridge_call(self, method, params):
                self.calls.append((method, params))
                return {'ok': True}, None
        stub = Stub()
        result = v09_tools.call_v09_tool(stub, 'nd_get_snapshot', {'include': ['run']})
        self.assertEqual(stub.calls, [('get_snapshot', {'include': ['run']})])
        self.assertEqual(result['structuredContent'], {'ok': True})
        self.assertTrue(v09_tools.call_v09_tool(stub, 'nd_get_snapshot', {'include': []}).get('isError'))

    def test_step_accepts_action_and_optional_outcome_but_rejects_bad_shape(self):
        class Box:
            def __init__(self, outcome):
                self.outcome = outcome
                self.calls = []
            def request(self, method, params):
                self.calls.append((method, params))
                return self.outcome
        outcome = {'accepted': True, 'paused': True, 'outcome': {'action': 'right', 'x': 1}}
        box = Box(outcome)
        result = McpStdioServer(box)._call_step({'action': 'up_right'})
        self.assertFalse(result.get('isError', False))
        self.assertEqual(box.calls, [('step', {'action': 'up_right'})])
        self.assertEqual(result['structuredContent'], outcome)
        box2 = Box({'accepted': True, 'paused': True, 'outcome': 'bad'})
        self.assertTrue(McpStdioServer(box2)._call_step({'action_id': 1}).get('isError'))
        box3 = Box(outcome)
        self.assertTrue(McpStdioServer(box3)._call_step({'direction': 'up', 'action': 'up'}).get('isError'))
        self.assertEqual(box3.calls, [])

    def test_new_lua_modules_are_inert_and_wired(self):
        v9 = (SCRIPTS / 'v09_live.lua').read_text(encoding='utf-8')
        self.assertIn('get_snapshot = snapshot', v9)
        self.assertIn('scenario_apply = scenarioApply', v9)
        self.assertIn('scenario_reset_run = scenarioResetRun', v9)
        self.assertNotIn('event.tick.add', v9)
        self.assertIn('v09_live', (ROOT / 'mods' / 'NecroMCP' / 'scripts' / 'main.lua').read_text(encoding='utf-8').splitlines()[-18:] and (ROOT / 'mods' / 'NecroMCP' / 'scripts' / 'main.lua').read_text(encoding='utf-8'))
        script = (SCRIPTS / 'v06_script.lua').read_text(encoding='utf-8')
        self.assertIn('max_output_chars', script)
        self.assertIn('output_truncated', script)
        self.assertIn('get_module', script)


if __name__ == '__main__':
    unittest.main()