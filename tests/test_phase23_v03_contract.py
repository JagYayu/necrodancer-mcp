from __future__ import annotations

import re
import unittest
from pathlib import Path

from necrodancer_mcp import v03_tools
from necrodancer_mcp.server import _tool_definitions

ROOT = Path(__file__).resolve().parents[1]
READERS = ROOT / 'mods' / 'NecroMCP' / 'scripts' / 'necromcp' / 'v03_readers.lua'

V03_NAMES = [
    'nd_get_music', 'nd_get_beat', 'nd_get_time_scale', 'nd_get_autosave', 'nd_get_cutscene',
    'nd_skip_cutscene', 'nd_get_character_select', 'nd_get_chat', 'nd_get_blocklist', 'nd_get_session',
    'nd_list_players', 'nd_get_instance', 'nd_set_local_coop_count', 'nd_get_leaderboard_summary',
    'nd_get_personal_stats', 'nd_list_replays', 'nd_list_dungeons', 'nd_get_win_streak',
    'nd_list_languages', 'nd_translate', 'nd_get_menu', 'nd_list_mods', 'nd_get_mod',
    'nd_get_content_availability', 'nd_get_level_info', 'nd_get_level_plan', 'nd_get_run_summary',
]


class V03RegistryContract(unittest.TestCase):
    def test_total_surface_is_81_nd_tools_with_27_v03_9_v04_2_v05_21_v06_and_7_v07(self):
        definitions = _tool_definitions()
        names = [item['name'] for item in definitions]
        self.assertEqual(len(names), 81)
        self.assertEqual(len(set(names)), 81)
        self.assertTrue(all(name.startswith('nd_') for name in names))
        self.assertFalse([name for name in names if name.startswith('necrodancer_')])
        self.assertEqual(set(v03_tools.NEW_TOOL_NAMES), set(V03_NAMES))
        self.assertEqual(len(V03_NAMES), 27)

    def test_only_two_new_tools_are_marked_writable(self):
        definitions = {item['name']: item for item in _tool_definitions()}
        writable = [name for name in V03_NAMES if not definitions[name]['annotations']['readOnlyHint']]
        self.assertEqual(set(writable), {'nd_skip_cutscene', 'nd_set_local_coop_count'})
        for name in V03_NAMES:
            self.assertFalse(definitions[name]['annotations'].get('destructiveHint', True), name)
            self.assertFalse(definitions[name]['annotations'].get('openWorldHint', True), name)

    def test_validators_bound_values_and_normalize_defaults(self):
        v = v03_tools.validate_v03_arguments
        self.assertEqual(v('nd_get_chat', {}), {'limit': 20})
        self.assertEqual(v('nd_get_chat', {'limit': 50}), {'limit': 50})
        self.assertEqual(v('nd_get_blocklist', {}), {'limit': 50})
        self.assertEqual(v('nd_get_menu', {}), {'offset': 0, 'limit': 20})
        self.assertEqual(v('nd_list_mods', {}), {'scope': 'loaded', 'query': '', 'offset': 0, 'limit': 20})
        self.assertEqual(v('nd_list_players', {}), {'include_disconnected': False})
        self.assertEqual(v('nd_list_languages', {}), {'include_metadata': True})
        self.assertEqual(v('nd_translate', {'keys': ['a']}), {'keys': ['a']})
        self.assertEqual(v('nd_set_local_coop_count', {'count': 4}), {'count': 4})
        for name, args in [
            ('nd_get_chat', {'limit': 51}), ('nd_get_chat', {'limit': True}),
            ('nd_get_blocklist', {'limit': 0}), ('nd_get_menu', {'limit': 21}),
            ('nd_get_menu', {'offset': -1}), ('nd_list_mods', {'scope': 'everything'}),
            ('nd_get_mod', {}), ('nd_get_mod', {'name': ''}),
            ('nd_set_local_coop_count', {'count': 0}), ('nd_set_local_coop_count', {'count': 5}),
            ('nd_translate', {'keys': []}), ('nd_translate', {'keys': ['a'] * 21}),
            ('nd_get_run_summary', {'scope': 'other'}), ('nd_get_music', {'x': 1}),
        ]:
            with self.subTest(name=name, args=args):
                with self.assertRaises(ValueError):
                    v(name, args)

    def test_call_v03_tool_strips_the_prefix_and_wraps_only_dict_results(self):
        class Stub:
            def __init__(self): self.calls = []
            def _bridge_call(self, method, params):
                self.calls.append((method, params))
                return {'value': 7}, None

        stub = Stub()
        result = v03_tools.call_v03_tool(stub, 'nd_get_chat', {'limit': 5})
        self.assertEqual(stub.calls, [('get_chat', {'limit': 5})])
        self.assertEqual(result['structuredContent'], {'value': 7})
        self.assertFalse(result.get('isError', False))
        bad = v03_tools.call_v03_tool(stub, 'nd_get_chat', {'limit': 999})
        self.assertTrue(bad.get('isError'))
        self.assertIn('invalid_arguments', bad['content'][0]['text'])
        self.assertEqual(len(stub.calls), 1)

    def test_every_new_tool_dispatches_through_bridge_with_valid_arguments(self):
        class Stub:
            def __init__(self): self.calls = []
            def _bridge_call(self, method, params):
                self.calls.append(method)
                return {'ok': True}, None

        special = {'nd_translate': {'keys': ['key']}, 'nd_get_mod': {'name': 'x'},
                   'nd_set_local_coop_count': {'count': 1}}
        for name in V03_NAMES:
            with self.subTest(name=name):
                stub = Stub()
                result = v03_tools.call_v03_tool(stub, name, special.get(name, {}))
                self.assertFalse(result.get('isError', False), result)
                self.assertEqual(stub.calls, [name[3:]])

    def test_lua_has_exactly_the_27_reader_handlers(self):
        source = READERS.read_text(encoding='utf-8')
        block = source.split('local functions = {', 1)[1].split('}', 1)[0]
        names = set(re.findall(r'(?m)^\s*([a-z0-9_]+)\s*=\s*[A-Za-z0-9_]+,\s*$', block))
        self.assertEqual(names, {name[3:] for name in V03_NAMES})
        self.assertIn('return { handlers = handlers }', source)
        self.assertNotIn('event.tick.add', source)

    def test_lua_has_guards_and_bounds_documented_for_control_and_lists(self):
        source = READERS.read_text(encoding='utf-8')
        for needle in ('singlePlayer.isActive() ~= true', 'cutscene.isFinished() == true',
                       'gameState.isInLobby() ~= true', 'gameState.hasPendingTransition() == true',
                       'pcall(localCoop.setPlayerCount, count, nil)', 'math.min(#targets, 32)',
                       'math.min(#ids, 16)', 'math.min(#history, limit)', 'math.min(#entries, limit)',
                       'math.min(#playable, 64)', 'math.min(#dependees, 100)', 'type(modeTable) == "table"'):
            self.assertIn(needle, source)
        # Mutating APIs explicitly rejected by the source review must not appear.
        for needle in ('Replay.load', 'replay.load(', 'replay.save(', 'replay.favorite(', 'replay.delete(',
                       'cutscene.skip(true', 'setPlaybackTime', 'LeaderboardSubmission', 'DungeonWorkshop.write',
                       'BlockList.add', 'BlockList.remove', 'localCoop.setPlayerCount, count, nil, nil'):
            self.assertNotIn(needle, source)


if __name__ == '__main__':
    unittest.main()