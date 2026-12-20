from __future__ import annotations

import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class Phase5StateMachineSourceContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Synchrony autoloads every .lua file under scripts/. Phase 21 split the
        # bridge into factories, so contract checks must cover all of them.
        scripts = ROOT / 'mods' / 'NecroMCP' / 'scripts'
        cls.source = '\n'.join(
            path.read_text(encoding='utf-8') for path in sorted(scripts.rglob('*.lua')) if path.name != 'v09_live.lua'
        )

    def test_only_the_existing_act_and_new_step_call_gameinput_add(self):
        self.assertEqual(self.source.count('pcall(gameInput.add, '), 2)
        self.assertIn('pcall(gameInput.add, actionID, playerID)', self.source)
        self.assertIn('pcall(gameInput.add, p.direction, p.playerID)', self.source)

    def test_phase5_does_not_directly_assign_entities_health_or_turn(self):
        for token in ('position.x =', 'position.y =', 'health.health =', 'health.maxHealth =', '.currentTurnID =', '.currentTurnID='):
            self.assertNotIn(token, self.source)
        self.assertNotIn('stateControl.pauseWithoutMenu', self.source)

    def test_step_waits_for_a_valid_beat_window_and_sets_final_after_repause(self):
        self.assertIn('if playerBeatmap.isRhythmEffectivelyIgnored() then', self.source)
        self.assertIn('return not playerBeatmap.isBeatTooEarly()', self.source)
        self.assertIn('event=beat_window_ready', self.source)
        self.assertIn('p.final = { ok = true, result = { accepted = true, paused = true, outcome = outcome }, outcome = "accepted" }', self.source)
        self.assertIn('p.phase = "step_wait_repause_cooldown"', self.source)
        self.assertIn('if p.final == nil then', self.source)
        self.assertIn('return respondError(p.id, "internal_error", "control state machine had no final result"), "internal_error"', self.source)


class Phase5EvidenceContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        base = ROOT / 'tests' / 'fixtures' / 'phase5-pause-safe-step'
        cls.stability = json.loads((base / '15-pause-stability.json').read_text(encoding='utf-8'))
        cls.sequence = json.loads((base / '16-step-sequence.json').read_text(encoding='utf-8'))
        cls.invalid = json.loads((base / '14-invalid-direction.json').read_text(encoding='utf-8'))
        cls.timeout = json.loads((base / '19-no-game-timeout.json').read_text(encoding='utf-8'))

    def test_two_paused_get_state_reads_five_to_ten_seconds_apart_are_identical(self):
        d = self.stability
        self.assertTrue(d['identical_all_fields_including_current_turn_id'])
        self.assertEqual(d['get_state_paused_read_1'], d['get_state_paused_read_2'])
        self.assertEqual(d['get_state_paused_read_1']['current_turn_id'], 16)
        self.assertGreaterEqual(d['gap_ms'], 5000)
        self.assertLessEqual(d['gap_ms'], 10000)

    def test_four_dsh_hosted_steps_move_one_tile_and_each_end_paused_and_stable(self):
        entries = self.sequence['entries']
        by_label = {e['label']: e for e in entries}
        previous = by_label['after_reload_before_first_step']['state']
        self.assertEqual((previous['x'], previous['y'], previous['current_turn_id']), (0, 0, 157))
        steps = [('step_1_up', 'up', 0, -1), ('step_2_down', 'down', 0, 0), ('step_3_left', 'left', -1, 0), ('step_4_right', 'right', 0, 0)]
        for label, direction, ex, ey in steps:
            e = by_label[label]
            self.assertEqual(e['arguments'], {'direction': direction})
            self.assertEqual(e['result'], {'accepted': True, 'paused': True})
            after = e['state_after']
            self.assertEqual((after['x'], after['y']), (ex, ey))
            self.assertEqual((after['hp'], after['max_hp']), (previous['hp'], previous['max_hp']))
            self.assertEqual(after['in_run'], True)
            self.assertGreater(after['current_turn_id'], previous['current_turn_id'])
            self.assertEqual(after, e['stable_after_6s'])
            self.assertTrue(e['stable_identical'])
            previous = after
        self.assertEqual(by_label['final_paused_wait']['wait_ms'], 6036)
        self.assertEqual(by_label['final_paused_wait']['state'], previous)
        for label in ('paused_wait_before_step_2',):
            self.assertGreaterEqual(by_label[label]['wait_ms'], 5000)
            self.assertTrue(by_label[label]['identical_to_after_repause'])

    def test_invalid_direction_is_rejected_before_mailbox_and_timeout_is_clean(self):
        self.assertEqual(self.invalid['outcome'], 'passed')
        last = self.invalid['messages'][-1]['message']['result']
        self.assertIs(last['isError'], True)
        self.assertIn('invalid_direction:', last['content'][0]['text'])
        self.assertEqual(self.timeout['outcome'], 'passed')
        timeout = self.timeout['messages'][-1]['message']['result']
        self.assertIs(timeout['isError'], True)
        self.assertIn('no game response within 300 ms for get_state', timeout['content'][0]['text'])
        list_response = next(m['message']['result'] for m in self.invalid['messages'] if m.get('message', {}).get('id') == 2 and 'result' in m['message'])
        tools = list_response['tools']
        self.assertEqual([t['name'] for t in tools], ['nd_get_state', 'nd_act', 'nd_pause', 'nd_resume', 'nd_step'])


if __name__ == '__main__':
    unittest.main()
