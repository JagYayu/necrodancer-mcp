from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / 'deliverable' / 'NecroMCP' / 'scripts'
MAIN = SCRIPTS / 'main.lua'

CORE_FACTORY_MODULES = (
    'protocol', 'context', 'readers', 'settings',
    'actions', 'control', 'requests', 'mailbox', 'v03_readers',
)

# Synchrony autoloads every .lua below scripts/ at startup, twice in current
# builds. These are static source-contract checks, not a game run: they keep the
# split from reintroducing top-level registration, I/O, or game-state reads.
LONG_COMMENT = re.compile(r'--\[(=*)\[.*?\]\1\]', re.DOTALL)
_STRING_DQ = r'"(?:\\.|[^"\\])*"'
_STRING_SQ = r"'(?:\\.|[^'\\])*'"
LUA_STRING = re.compile(_STRING_DQ + '|' + _STRING_SQ)
FUNCTION_DECL = re.compile(r'\bfunction\s+(?:[\w.]+:)?[\w.]+\s*\(')
ANY_FUNCTION = re.compile(r'\bfunction\s*\(')
CALL = re.compile(r'[\w.:]+\s*\(')


def _lua_files() -> list[Path]:
    return sorted(SCRIPTS.rglob('*.lua'))


def _top_level_code(text: str):
    """Yield (line number, stripped line) for unindented, non-comment Lua lines."""
    text = LONG_COMMENT.sub(lambda m: '\n' * m.group(0).count('\n'), text)
    for number, raw in enumerate(text.splitlines(), 1):
        if not raw.strip() or raw[0] in ' \t' or raw.startswith('--'):
            continue
        yield number, raw.strip()


class Phase21LuaModuleContract(unittest.TestCase):
    """All .lua files are autoloaded; only main.lua may run registration code."""

    @classmethod
    def setUpClass(cls):
        cls.files = _lua_files()
        cls.sources = {path: path.read_text(encoding='utf-8') for path in cls.files}

    def test_expected_split_modules_exist_and_names_are_autoload_safe(self):
        self.assertTrue(MAIN.is_file())
        self.assertTrue(self.files)
        for name in CORE_FACTORY_MODULES:
            self.assertTrue((SCRIPTS / 'necromcp' / (name + '.lua')).is_file(), name)
        for path in self.files:
            self.assertRegex(path.stem, r'^[A-Za-z0-9_]+$', path.name)
            self.assertNotIn(' ', path.name)

    def test_only_main_registers_a_tick_handler(self):
        main = self.sources[MAIN]
        self.assertEqual(len(re.findall(r'event\.tick\.add\s*\(', main)), 1)
        self.assertIn('mailbox.poll', main)
        for path, source in self.sources.items():
            if path == MAIN:
                continue
            self.assertNotRegex(source, r'event\.tick\.add\s*\(', path.name)

    def test_main_loads_context_before_registering_the_poll(self):
        main = self.sources[MAIN]
        self.assertLess(main.index('contextModule.load()'), main.index('event.tick.add('))
        for name in CORE_FACTORY_MODULES:
            self.assertIn('NecroMCP.necromcp.' + name, main, name)

    def test_submodules_are_inert_factories_until_called(self):
        for path, source in self.sources.items():
            if path == MAIN:
                continue
            with self.subTest(module=path.name):
                self.assertTrue(source.rstrip().endswith('return M'), 'no module export')
                has_factory = (
                    re.search(r'(?m)^function M\.(?:new|load)\s*\(', source)
                    or re.search(r'(?m)^M\.(?:new|load)\s*=\s*(?:function\s*\(|\w+)', source)
                )
                self.assertIsNotNone(has_factory, 'expected M.new or M.load factory')
                for number, code in _top_level_code(source):
                    self.assertTrue(
                        code.startswith(('local ', 'function ', 'M.', 'return '))
                        or code in ('end', '}', ')'),
                        f'{path.name}:{number}: executable top-level statement: {code}',
                    )
                    probe = LUA_STRING.sub('""', code)
                    probe = probe.split('--', 1)[0]
                    self.assertNotIn('require', probe, f'{path.name}:{number}: top-level require')
                    probe = FUNCTION_DECL.sub('function ', probe)
                    probe = ANY_FUNCTION.sub('function ', probe)
                    call = CALL.search(probe)
                    self.assertIsNone(
                        call,
                        f'{path.name}:{number}: load-time call: {code}',
                    )


class Phase21HotPathContract(unittest.TestCase):
    """Source guards for the behaviour-preserving allocation trims."""

    @classmethod
    def setUpClass(cls):
        cls.control = (SCRIPTS / 'necromcp' / 'control.lua').read_text(encoding='utf-8')
        cls.readers = (SCRIPTS / 'necromcp' / 'readers.lua').read_text(encoding='utf-8')

    def test_beat_window_predicate_is_hoisted_and_checked_without_a_closure(self):
        self.assertIn('local function beatWindowReady(playerBeatmap)', self.control)
        self.assertIn('pcall(beatWindowReady, playerBeatmap)', self.control)
        self.assertNotIn('pcall(function()', self.control)

    def test_run_steps_uses_structured_child_results_with_a_json_decode_fallback(self):
        self.assertIn('local function controlFinalResponse(p, structured)', self.control)
        self.assertIn('return p.final, p.final.outcome', self.control)
        self.assertEqual(self.control.count('advanceControlRequest(child, true)'), 1)
        self.assertIn('if type(stepResponse) == "table" then', self.control)
        self.assertIn('decoded = stepResponse', self.control)
        self.assertIn('pcall(json.decode, stepResponse)', self.control)

    def test_readview_returns_the_snapshot_and_reuses_the_sorted_records(self):
        self.assertIn('snapshot.view = {', self.readers)
        self.assertIn('\n\t\treturn snapshot\n', self.readers)
        self.assertIn('s._distance2 = nil', self.readers)
        self.assertIn('entities[i] = s', self.readers)
        self.assertIn('local itemsAtEx = itemAt[ex]', self.readers)
        self.assertIn('itemsAtGx[gy]', self.readers)
        self.assertNotIn('tostring(ex) .. ","', self.readers)


class Phase21ExtraHandlerSeamContract(unittest.TestCase):
    """The additive hook must stay dormant until a caller supplies handlers."""

    @classmethod
    def setUpClass(cls):
        cls.requests = (SCRIPTS / 'necromcp' / 'requests.lua').read_text(encoding='utf-8')

    def test_optional_handler_map_is_consulted_after_core_dispatch(self):
        src = self.requests
        self.assertIn('function M.new(ctx, protocol, readers, settings, actions, control, extraHandlers)', src)
        self.assertEqual(src.count('extraHandlers and extraHandlers[req.method]'), 1)
        self.assertIn('local extraHandler = extraHandlers and extraHandlers[req.method]', src)
        self.assertIn('pcall(extraHandler, id, req.params, state)', src)
        self.assertIn('return response, id, methodLabel, code', src)
        self.assertIn('return response, id, methodLabel, "ok"', src)
        self.assertLess(src.index('if req.method == "run_steps" then'), src.index('extraHandlers and extraHandlers[req.method]'))
        self.assertLess(src.index('extraHandlers and extraHandlers[req.method]'), src.index('return respondError(id, "unknown_method"'))


if __name__ == '__main__':
    unittest.main()
