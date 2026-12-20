from __future__ import annotations

import re
import unittest
from pathlib import Path

from necrodancer_mcp import v04_tools
from necrodancer_mcp.server import _tool_definitions
from necrodancer_mcp.v03_tools import NEW_TOOL_NAMES as V03_NAMES
from necrodancer_mcp.v05_tools import NEW_TOOL_NAMES as V05_NAMES
from necrodancer_mcp.v06_tools import NEW_TOOL_NAMES as V06_NAMES
from necrodancer_mcp.v07_tools import NEW_TOOL_NAMES as V07_NAMES
from necrodancer_mcp.v08_tools import NEW_TOOL_NAMES as V08_NAMES
from necrodancer_mcp.v09_tools import NEW_TOOL_NAMES as V09_NAMES

ROOT = Path(__file__).resolve().parents[1]
READERS = ROOT / 'mods' / 'NecroMCP' / 'scripts' / 'necromcp' / 'v04_readers.lua'
MAIN = ROOT / 'mods' / 'NecroMCP' / 'scripts' / 'main.lua'

V04_NAMES = [
    'nd_get_debug_state', 'nd_get_performance', 'nd_get_profiler',
    'nd_get_state_control', 'nd_get_window_state', 'nd_get_input_state',
    'nd_get_sync_state', 'nd_get_replay_state', 'nd_read_log_tail',
]


class V04RegistryContract(unittest.TestCase):
    def test_84_tools_retain_the_nine_v04_read_only_diagnostics(self):
        definitions = _tool_definitions()
        names = [item['name'] for item in definitions]
        self.assertEqual(len(names), 84)
        self.assertEqual(len(set(names)), 84)
        self.assertEqual(tuple(v04_tools.NEW_TOOL_NAMES), tuple(V04_NAMES))
        self.assertEqual(set(names) - set(V03_NAMES) - set(names[:13]) - set(V05_NAMES) - set(V06_NAMES) - set(V07_NAMES) - set(V08_NAMES) - set(V09_NAMES), set(V04_NAMES))
        self.assertEqual(len(set(names) - set(V03_NAMES) - set(names[:13]) - set(V05_NAMES) - set(V06_NAMES) - set(V07_NAMES) - set(V08_NAMES) - set(V09_NAMES)), 9)
        for name in V04_NAMES:
            annotations = definitions[names.index(name)]['annotations']
            for key in ('readOnlyHint', 'idempotentHint'):
                self.assertIs(annotations[key], True, (name, key))
            for key in ('destructiveHint', 'openWorldHint'):
                self.assertIs(annotations[key], False, (name, key))

    def test_schema_defaults_bounds_and_strict_arguments(self):
        definitions = {item['name']: item for item in _tool_definitions()}
        for name in V04_NAMES:
            self.assertIs(definitions[name]['inputSchema']['additionalProperties'], False)
            self.assertTrue(definitions[name]['description'])
        self.assertIn('limit', definitions['nd_get_profiler']['inputSchema']['properties'])
        self.assertIn('limit', definitions['nd_read_log_tail']['inputSchema']['properties'])
        v = v04_tools.validate_v04_arguments
        self.assertEqual(v('nd_get_profiler', {}), {'limit': 5})
        self.assertEqual(v('nd_get_profiler', {'limit': 20}), {'limit': 20})
        self.assertEqual(v('nd_read_log_tail', {}), {'limit': 20})
        self.assertEqual(v('nd_read_log_tail', {'limit': 100}), {'limit': 100})
        for name in V04_NAMES:
            if name not in {'nd_get_profiler', 'nd_read_log_tail'}:
                self.assertEqual(v(name, {}), {})
        bad_calls = [
            ('nd_get_profiler', {'limit': 0}), ('nd_get_profiler', {'limit': 21}),
            ('nd_get_profiler', {'limit': True}), ('nd_get_profiler', {'limit': 1.0}),
            ('nd_get_profiler', {'limit': '5'}), ('nd_get_profiler', {'limit': 5, 'extra': 1}),
            ('nd_read_log_tail', {'limit': 0}), ('nd_read_log_tail', {'limit': 101}),
            ('nd_read_log_tail', {'limit': False}), ('nd_read_log_tail', {'limit': 20, 'x': 1}),
        ] + [(name, {'limit': 1}) for name in V04_NAMES if name not in {'nd_get_profiler', 'nd_read_log_tail'}]
        for name, args in bad_calls:
            with self.subTest(name=name, args=args):
                with self.assertRaises(ValueError):
                    v(name, args)

    def test_dispatch_strips_prefix_and_wraps_only_object_results(self):
        class Stub:
            def __init__(self):
                self.calls = []
            def _bridge_call(self, method, params):
                self.calls.append((method, params))
                return {'value': 7}, None

        for name in V04_NAMES:
            stub = Stub()
            args = {'limit': 3} if name in {'nd_get_profiler', 'nd_read_log_tail'} else {}
            result = v04_tools.call_v04_tool(stub, name, args)
            with self.subTest(name=name):
                self.assertFalse(result.get('isError', False), result)
                self.assertEqual(stub.calls, [(name[3:], args)])
                self.assertEqual(result['structuredContent'], {'value': 7})
        stub = Stub()
        bad = v04_tools.call_v04_tool(stub, 'nd_get_performance', {'x': 1})
        self.assertTrue(bad.get('isError'))
        self.assertIn('invalid_arguments', bad['content'][0]['text'])
        self.assertEqual(stub.calls, [])
        stub = Stub()
        stub._bridge_call = lambda method, params: ('not-a-dict', None)
        wrapped = v04_tools.call_v04_tool(stub, 'nd_get_window_state', {})
        self.assertTrue(wrapped.get('isError'))

    def test_lua_has_exactly_nine_v04_handlers_and_no_tick_registration(self):
        source = READERS.read_text(encoding='utf-8')
        block = source.split('local functions = {', 1)[1].split('}', 1)[0]
        names = set(re.findall(r'(?m)^\s*([a-z0-9_]+)\s*=\s*[A-Za-z0-9_]+,\s*$', block))
        self.assertEqual(names, {name[3:] for name in V04_NAMES})
        self.assertIn('return { handlers = handlers }', source)
        self.assertNotIn('event.tick.add', source)
        for forbidden in ('runScriptInChat', 'collectErrors', 'setOverlayEnabled',
                          'startLuaJITProfiler', 'setWindowState', 'requestRollback',
                          'resynchronize'):
            self.assertNotIn(forbidden, source)
        main = MAIN.read_text(encoding='utf-8')
        self.assertIn('require("NecroMCP.necromcp.v04_readers")', main)
        self.assertIn('diagnosticHandlers', main)
        self.assertEqual(main.count('event.tick.add('), 1)

        self.assertIn("out.returned = #out.lines", source)
        self.assertIn("elseif all[#all] == \"\" then all[#all] = nil end", source)
        self.assertIn("for i = 1, #rawRender, 2 do", source)
        self.assertIn("out.any_key_pressed = #pressed > 0", source)


if __name__ == '__main__':
    unittest.main()
