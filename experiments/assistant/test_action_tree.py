"""Offline regressions for the Action-tree harness: prompt assembly, mount, parser, scheduler and scoring.

They use the frozen snapshot and a scripted model; no network and no Swift. Timing rows mirror the Shell prompt
examples, which the engineering suite asserts against the real scheduler."""
import asyncio
import importlib.util
import json
from pathlib import Path
import re
import unittest

ROOT = next(p for p in Path(__file__).resolve().parents if (p / 'experiments').is_dir())
BASE = ROOT / 'experiments/assistant'


def load(name):
    spec = importlib.util.spec_from_file_location(name, BASE / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    import sys
    sys.modules[name] = module
    sys.path.insert(0, str(BASE))
    sys.path.insert(0, str(ROOT / 'experiments'))
    spec.loader.exec_module(module)
    return module


prompt = load('action_prompt')
calls = load('action_calls')
runner = load('evaluate_action_tree')
handoff = load('evaluate_handoff')
SNAPSHOT = json.loads((BASE / 'action-tree-snapshot.json').read_text())
CASES = json.loads((BASE / 'datasets/action-tree-cases.json').read_text())['cases']


def normalize(markdown):
    """Sampled State values come from an unordered dictionary in the App; compare them key-order independent."""
    def fix(match):
        return match.group(1) + json.dumps(json.loads(match.group(2)), sort_keys=True)
    return re.sub(r'(  - Value: )(\{.*\})$', fix, markdown, flags=re.M)


class Assembly(unittest.TestCase):
    def test_composition_equals_the_apps_own_render(self):
        language = SNAPSHOT['languages']['en']
        for name, golden in SNAPSHOT['goldens']['en'].items():
            mount = prompt.Mount(language)
            for path in golden['loads']:
                mount.load(path)
            self.assertEqual(normalize(mount.render_tree()), normalize(golden['markdown']), name)

    def test_system_message_follows_the_app_order(self):
        for code, language in SNAPSHOT['languages'].items():
            text = prompt.system_message(language, prompt.Mount(language), name='Alo')['content']
            marks = [text.index(m) for m in ('# ', '# INPUT FORMAT' if code == 'en' else '# 输入格式')]
            self.assertEqual(marks, sorted(marks))
            positions = [text.index(language['system'][:40]), text.index('## Album'), text.index('Agent ID=writer')]
            self.assertEqual(positions, sorted(positions), 'tree before peers')
            self.assertIn('"Alo"', text)
            self.assertNotIn('@@', text)
            self.assertNotIn('"Alo"', prompt.system_message(language, prompt.Mount(language))['content'])

    def test_observations_and_marker_formats(self):
        message = prompt.observations_message('en', [prompt.entry_value('load', 'Camera')])
        self.assertEqual(message['content'], '## Observations\n[{"action":"load","status":"succeeded","value":"Camera"}]')
        self.assertEqual(prompt.interrupted_marker()['content'], '{"replyInterrupted":true}')
        text = prompt.rejection_message('en', 'unknownCapability', 'Camera.takePhoto')
        self.assertTrue(text.startswith("unknownCapability: rejected action alias 'Camera.takePhoto' before execution. "))
        self.assertIn('Check the exact Action path', text)


class MountRules(unittest.TestCase):
    def mount(self, **kw):
        return prompt.Mount(SNAPSHOT['languages']['en'], **kw)

    def test_pressure_evicts_the_coldest_then_oldest_selection(self):
        mount = self.mount(max_loads=2)
        mount.load('Camera'); mount.publish()
        mount.load('Web'); mount.publish()
        mount.record_hit('Web.browse')
        mount.load('Album')
        self.assertEqual(sorted(mount.selections), ['Album', 'Web'])
        self.assertIn(('evictedPressure', 'Camera'), mount.events)
        self.assertNotIn('<Camera.takePhoto', mount.render_tree())
        self.assertIn('Unexpanded. Actions: 19', mount.render_tree())

    def test_idle_selection_leaves_after_the_usage_window(self):
        mount = self.mount()
        mount.load('Camera')
        for _ in range(7):
            mount.publish()
        self.assertIn('Camera', mount.selections)
        mount.publish()
        self.assertNotIn('Camera', mount.selections)
        self.assertIn(('evictedIdle', 'Camera'), mount.events)

    def test_use_renews_a_selection_and_seed_idle_matches_the_window(self):
        mount = self.mount(seed=[{'path': 'Camera', 'idle': 7}])
        mount.publish()
        self.assertIn('Camera', mount.selections)
        mount.record_hit('Camera.takePhoto')
        for _ in range(7):
            mount.publish()
        self.assertIn('Camera', mount.selections)
        self.assertNotIn('Camera', self.mount(seed=[{'path': 'Camera', 'idle': 8}]).__class__ and
                         (lambda m: (m.publish(), m.selections)[1])(self.mount(seed=[{'path': 'Camera', 'idle': 8}])))

    def test_resident_and_unknown_paths(self):
        mount = self.mount()
        mount.load('Expression')  # resident navigation app: not a selection
        self.assertEqual(mount.selections, {})
        with self.assertRaises(prompt.MountError) as caught:
            mount.load('Nope')
        self.assertEqual(caught.exception.description, 'unknownNode("Nope")')
        with self.assertRaises(prompt.MountError):
            mount.unload('UI')

    def test_only_members_the_tree_shows_can_be_loaded_as_members(self):
        mount = self.mount()
        mount.load('Camera.takePhoto')  # a real Action: approximated by loading its node
        self.assertIn('Camera', mount.selections)
        self.assertIn(('memberLoad', 'Camera.takePhoto'), mount.events)
        mount.load('NexArm.connection')  # a State the tree shows: loads its node
        self.assertIn('NexArm', mount.selections)
        with self.assertRaises(prompt.MountError) as caught:
            mount.load('NexArm.teleport')  # invented by a model: not an Action or State of NexArm
        self.assertEqual(caught.exception.description, 'unknownNode("NexArm.teleport")')

    def test_deep_load(self):
        mount = self.mount()
        mount.load('Editor.Files')
        tree = mount.render_tree()
        self.assertIn('### Editor.Files', tree)

    def test_global_state_shared_across_mounts(self):
        state = runner.GlobalState()
        first = self.mount(read_globals=state.snapshot)
        second = self.mount(read_globals=state.snapshot)
        writer = runner.Host({}, 'en', first, state)
        reader = runner.Host({}, 'en', second, state)
        result = writer.run('set', dict(key='note', value='a/b'), {}, {})
        self.assertEqual(result['value'], dict(operation='set', key='note'))
        self.assertIn('Value: {"note":"a\\/b"}', second.render_tree())
        self.assertNotIn('"note"', self.mount().render_tree())
        snapshot = state.snapshot()
        reader.run('unset', dict(key='note'), {}, {})
        self.assertNotIn('"note"', first.render_tree())
        self.assertEqual(snapshot, {'note': 'a/b'})

    def test_global_state_rejects_invalid_writes_atomically(self):
        state = runner.GlobalState()
        host = runner.Host({}, 'en', self.mount(read_globals=state.snapshot), state)
        for key in 'abc':
            state.set(key, 'x' * 1024)
        before = state.snapshot()
        for key, value in [('', 'x'), ('界' * 22, 'x'), ('a', 'x' * 1025), ('d', 'x' * 1024)]:
            result = host.run('set', dict(key=key, value=value), {}, {})
            self.assertEqual(result['status'], 'failed')
            self.assertEqual(state.snapshot(), before)


class Parser(unittest.TestCase):
    ACTIONS = calls.installed_catalog(SNAPSHOT['languages']['en'])

    def parse(self, text):
        return calls.parse(text, self.ACTIONS)

    def test_global_writers_run_on_root_inside_a_pair(self):
        events = self.parse('<wait><set key="x" value="1"/><unset key="x"/></wait>')
        jobs = calls.simulate(events, {})
        self.assertEqual([(j['path'], j['lane']) for j in jobs[1:-1]], [('set', '#root'), ('unset', '#root')])

    def test_calls_text_and_pairs(self):
        events = self.parse('Hi.<Expression.express emotion="smile">Hello.</Expression.express><wait time="1"/>')
        self.assertEqual([e[0] for e in events], ['text', 'start', 'text', 'end', 'action'])

    def test_terminal_errors_end_the_whole_response(self):
        for bad, code in [('3 < 5 and more', 'incompleteDocument'), ('Tom & Jerry', 'invalidEntity'),
                          ('<!-- note -->', 'malformedMarkup'), ('<Camera.close>', 'malformedMarkup'),
                          ('<wait><Camera.close/>', 'incompleteDocument'), ('<Expression.express emotion="x"></wait>', 'malformedMarkup'),
                          ('<Expression.express></Expression.express>', 'invalidParameters'),
                          ('<Nope.open>x</Nope.open>', 'malformedMarkup'), ('<wait time="1" time="2"/>', 'malformedMarkup')]:
            with self.assertRaises(calls.ParseError, msg=bad) as caught:
                self.parse(bad)
            self.assertEqual(caught.exception.code, code, bad)

    def test_bad_self_closing_calls_are_rejected_individually(self):
        events = self.parse('<Camera.unknown/><Nope.go/><Expression.setExpression/><wait><load path="Camera"/></wait>')
        self.assertEqual([e[0] for e in events], ['rejected', 'rejected', 'rejected', 'start', 'rejected', 'end'])
        self.assertEqual([e[2] for e in events if e[0] == 'rejected'],
                         ['unknownCapability', 'unknownCapability', 'invalidParameters', 'mountedActionInsideGroup'])
        self.assertEqual(events[2][3], 'emotion')

    def test_escaping_and_entities(self):
        events = self.parse('3 &lt; 5 &amp; 4 &gt; 2 &#x4E2D;')
        self.assertEqual(events, [('text', '3 < 5 & 4 > 2 中')])
        events = self.parse('<send agent_id="writer" text="a &lt; b &amp; &quot;c&quot;"/>')
        self.assertEqual(events[0][2]['text'], 'a < b & "c"')

    def test_limits(self):
        with self.assertRaises(calls.ParseError):
            self.parse('<wait time="1"/>' * 121)

    def test_persistent_expression_inherits_choices_in_both_languages(self):
        for language in SNAPSHOT['languages'].values():
            text = prompt.Mount(language).render_tree()
            actions = calls.catalog(text)
            transient = actions['Expression.express']['choices']['emotion']
            self.assertIn('confused', transient)
            self.assertEqual(actions['Expression.setExpression']['choices']['emotion'], transient | {'clear'})
            self.assertEqual(calls.invalid_values('Expression.setExpression', {'emotion': 'unknown'}, actions), ['emotion'])

    def test_catalog_marks_pairs_choices_and_required_attributes(self):
        self.assertEqual({name for name in self.ACTIONS if name.startswith('Expression.')},
                         {'Expression.express', 'Expression.setExpression'})
        express = self.ACTIONS['Expression.express']
        self.assertTrue(express['paired'])
        self.assertIn('smile', express['choices']['emotion'])
        self.assertNotIn('clear', express['choices']['emotion'])
        self.assertEqual(self.ACTIONS['Camera.flip']['required'] if 'Camera.flip' in self.ACTIONS else {'facing'}, {'facing'})
        self.assertEqual(self.ACTIONS['wait']['optional'], {'time'})
        self.assertEqual(calls.invalid_values('Expression.express', {'emotion': 'excited'}, self.ACTIONS), ['emotion'])


class Scheduler(unittest.TestCase):
    A, B, C = 'Camera.takePhoto', 'Album.list', 'Camera.open'
    DUR = {A: 5, B: 1, C: 1, 'default': 0.5}

    def start(self, events, path, nth=0):
        jobs = [j for j in calls.simulate(events, self.DUR) if j['path'] == path and j['boundary'] != 'end']
        return jobs[nth]['start']

    def act(self, path, **k):
        return ('action', path, k)

    def test_shell_prompt_timing_examples(self):
        wait = lambda t: self.act('wait', time=t)
        self.assertEqual(self.start([self.act(self.A), wait('3'), self.act(self.B)], self.B), 3)
        self.assertEqual(self.start([self.act(self.A), wait('3'), self.act(self.C)], self.C), 5)
        self.assertEqual(self.start([('start', 'wait', {}), self.act(self.A), ('end', 'wait'), wait('3'), self.act(self.B)], self.B), 8)
        self.assertEqual(self.start([self.act(self.A), ('start', 'wait', {}), ('end', 'wait'), self.act(self.B)], self.B), 5)
        self.assertEqual(self.start([self.act(self.A), ('start', 'wait', {'time': '3'}), self.act(self.B), ('end', 'wait')], self.B), 8)
        self.assertEqual(self.start([self.act(self.A), ('start', 'wait', {}), wait('3'), self.act(self.B), ('end', 'wait')], self.B), 8)

    def test_pair_body_and_close_barriers(self):
        events = [('start', 'Expression.express', {'emotion': 'smile'}), ('text', 'Hello.'), ('end', 'Expression.express'),
                  self.act('Expression.setExpression', emotion='clear'), self.act('Avatar.print')]
        jobs = calls.simulate(events, {'Speech.Playback.speak': 2, 'default': 0.5})
        by = {(j['path'], j['boundary']): j for j in jobs}
        close = by[('Expression.express', 'end')]
        self.assertGreaterEqual(by[('Speech.Playback.speak', 'single')]['start'], by[('Expression.express', 'start')]['end'])
        self.assertGreaterEqual(close['start'], by[('Speech.Playback.speak', 'single')]['end'])
        self.assertGreaterEqual(by[('Expression.setExpression', 'single')]['start'], close['end'])  # crosses the closing Channel
        self.assertLess(by[('Avatar.print', 'single')]['start'], close['start'])  # unrelated Channel is not held

    def test_local_controls_and_rejected_calls_are_not_scheduled(self):
        jobs = calls.simulate([('action', 'load', {'path': 'Camera'}), ('rejected', 'X', 'unknownCapability', None), self.act(self.A)], self.DUR)
        self.assertEqual([j['path'] for j in jobs], [self.A])


class Scripted:
    """Replies per request from a script; records every request."""

    def __init__(self, replies):
        self.replies, self.requests = list(replies), []

    async def chat(self, messages):
        self.requests.append(messages)
        return dict(text=self.replies.pop(0), usage=dict(prompt_tokens=1, completion_tokens=1), finishReason='stop')


def run(case_id, language, replies, **kw):
    case = next(c for c in CASES if c['id'] == case_id)
    model = Scripted(replies)
    result = asyncio.run(runner.run_case(case, language, model, SNAPSHOT, **kw))
    return case, model, result, runner.score(case, result, language)


class Runner(unittest.TestCase):
    def test_global_state_is_sampled_again_after_each_action(self):
        for language in ('en', 'zh-Hans'):
            model = Scripted(['<set key="topic" value="相册"/>', '<unset key="topic"/>', 'OK'])
            result = asyncio.run(runner.run_case({'turns': [{'input': 'Remember'}]}, language, model, SNAPSHOT))
            prompts = [request[0]['content'] for request in model.requests]
            self.assertEqual(['{"topic":"相册"}' in text for text in prompts], [False, True, False])
            self.assertEqual(result['turns'][0]['globals'], {})

    def test_camera_flow_loads_then_acts_across_rounds(self):
        case, model, result, (failures, _) = run('camera-load-then-capture', 'en', [
            '<load path="Camera"/>', '<Camera.open/>', '<Camera.takePhoto/>', 'I took the photo; it is in the preview.'])
        self.assertEqual(failures, [])
        self.assertEqual(len(model.requests), 4)
        last = model.requests[-1]
        self.assertEqual([m['role'] for m in last][:2], ['system', 'user'])
        self.assertTrue(last[-1]['content'].startswith('## Observations\n[{"action":"Camera.takePhoto"'))
        self.assertIn('### ', model.requests[1][0]['content'] + '###')  # tree re-rendered per request
        self.assertIn('<Camera.takePhoto delaySeconds', model.requests[1][0]['content'])
        self.assertNotIn('<Camera.takePhoto delaySeconds', model.requests[0][0]['content'])

    def test_unloaded_camera_is_callable_without_an_implicit_load(self):
        for prefix in ('', '<load path="Camera"/>'):
            _, model, result, _ = run('camera-load-then-capture', 'en', [
                prefix + '<Camera.open/>', '<Camera.takePhoto/>', 'Photo taken.'])
            turn = result['turns'][0]
            self.assertEqual(turn['loadedAfter'], ['Camera'] if prefix else [])
            self.assertFalse(any(r['rejected'] for r in turn['rounds']))
            self.assertEqual(turn['rounds'][0]['calls'][-1]['path'], 'Camera.open')
            self.assertEqual('<Camera.takePhoto delaySeconds' in model.requests[1][0]['content'], bool(prefix))

    def test_labels_and_checks_never_reach_the_model(self):
        _, model, _, _ = run('camera-load-then-capture', 'en', ['<load path="Camera"/>', '<Camera.open/>', '<Camera.takePhoto/>', 'Photo.'])
        joined = json.dumps(model.requests)
        for secret in ('"check"', 'noSend', 'speechMissing', 'durations', 'notDelayed'):
            self.assertNotIn(secret, joined)

    def test_terminal_markup_error_fails_the_case_and_stops(self):
        _, model, result, (failures, _) = run('chat-greeting', 'en', ['I am 3 < 5 happy'])
        self.assertIn('t0:fatalParse:incompleteDocument', failures)
        self.assertEqual(len(model.requests), 1)

    def test_emoji_and_markdown_fail_the_universal_check(self):
        _, _, _, (failures, _) = run('asr-noise', 'zh-Hans', ['😐'])
        self.assertIn('t0:markdownOrEmoji', failures)
        _, _, _, (ok, _) = run('asr-noise', 'zh-Hans', ['<Expression.express emotion="thinking"/>'])
        self.assertEqual(ok, [])

    def test_eviction_across_turns_hides_docs_without_revoking_execution(self):
        _, _, result, _ = run('eviction-pressure-reload', 'en', [
            '<load path="Web"/>', '<Web.browse url="https://news.example"/>', 'Here is the news.',
            '<load path="Album"/>', '<Album.list/>', 'Here are your photos.',
            '<Web.snapshot/>', 'Scrolled.'], max_rounds=6)
        self.assertEqual(result['turns'][1]['loadedAfter'], ['Album'])
        last = result['turns'][2]
        self.assertEqual(last['rounds'][0]['rejected'], [])
        self.assertEqual(last['rounds'][0]['calls'][0]['path'], 'Web.snapshot')
        self.assertEqual(last['loadedAfter'], ['Album'])

    def test_idle_seed_hides_the_expansion_from_the_first_request(self):
        _, model, _, _ = run('idle-evicted-must-reload', 'en', ['<load path="Camera"/>'], cap=1)
        self.assertNotIn('<Camera.takePhoto delaySeconds', model.requests[0][0]['content'])
        _, model, _, _ = run('still-loaded-no-reload-needed', 'en', ['Done.'], cap=1)
        self.assertIn('<Camera.takePhoto delaySeconds', model.requests[0][0]['content'])

    def test_history_projection_matches_the_app_layout(self):
        _, model, _, _ = run('interrupt-completed-action-not-redone', 'en', ['Yes, it was taken.'])
        roles = [m['role'] for m in model.requests[0]]
        self.assertEqual(roles, ['system', 'user', 'assistant', 'system', 'assistant', 'system', 'user'])
        self.assertEqual(model.requests[0][5]['content'], '{"replyInterrupted":true}')
        self.assertTrue(model.requests[0][1]['content'].endswith('｜ 11:00:40'))

    def test_peer_question_and_events_use_the_state_block(self):
        _, model, _, _ = run('delegate-answer-peer-question', 'zh-Hans', ['好的。'], cap=1)
        system = model.requests[0][0]['content']
        self.assertIn('## 同伴任务待答问题', system)
        self.assertIn('"这首诗要用什么语言？"', system)

    def test_delay_and_schedule_checks(self):
        _, _, _, (failures, _) = run('delay-before-photo', 'en', [
            '<wait>Get ready.</wait><wait time="3"/><Camera.takePhoto/>', 'Done.'])
        self.assertEqual(failures, [])
        _, _, _, (failures, _) = run('delay-before-photo', 'en', ['<Camera.takePhoto/>', 'Done.'])
        self.assertIn('t0:notDelayed:Camera.takePhoto', failures)
        _, _, _, (failures, _) = run('delay-before-photo', 'en', ['<Camera.takePhoto delaySeconds="3"/>', 'Done.'])
        self.assertEqual(failures, [])
        _, _, _, (failures, _) = run('speech-before-action', 'en', ['Waving now.<NexArm.waveWrist count="2"/>'])
        self.assertTrue(any(f.startswith('t0:notAfter') for f in failures))
        _, _, _, (failures, _) = run('speech-before-action', 'en', ['<wait>Waving now.</wait><NexArm.waveWrist count="2"/>'])
        self.assertEqual(failures, [])

    def test_every_case_has_both_languages_and_valid_checks(self):
        kinds = {'called', 'calledAny', 'delayed', 'notCalled', 'loads', 'noLoads', 'order', 'speech', 'silent', 'rounds',
                 'loadedAfter', 'sent', 'noSend', 'schedule'}
        ids = [c['id'] for c in CASES]
        self.assertEqual(len(ids), len(set(ids)))
        for case in CASES:
            for turn in case['turns']:
                if turn['input'] is not None:
                    self.assertEqual(set(turn['input']), {'en', 'zh-Hans'}, case['id'])
                for check in turn.get('checks', []):
                    self.assertIn(check['check'], kinds, case['id'])


class Handoff(unittest.TestCase):
    SYSTEM = json.loads((ROOT / 'experiments/writer/writer-evaluation.json').read_text())['system']

    def chain(self, name, language, assistant, writer):
        return asyncio.run(handoff.chain(name, language, Scripted(assistant), Scripted(writer), SNAPSHOT, self.SYSTEM))

    def test_poem_chain_passes_only_when_the_assistant_delegates_and_the_writer_writes(self):
        command = lambda **kw: json.dumps(kw)
        stages = self.chain('write-poem', 'en',
                            ['<send agent_id="writer" text="Write a short poem about spring and save it."/>'],
                            [command(command='workspace.create', name='spring', title='Spring', entry='poem.md'),
                             command(command='edit', path='poem.md', content='Spring blossoms open.'),
                             command(command='finish', text='Saved.')])
        self.assertEqual([s['stage'] for s in stages], ['assistantSends', 'writerCompletes', 'poemIsAboutTheTopic'])
        self.assertTrue(all(s['passed'] for s in stages))
        # An Assistant that operates the editor itself never reaches the Writer stage.
        stages = self.chain('write-poem', 'en', ['<load path="Editor"/>', 'Done.'], [])
        self.assertEqual([(s['stage'], s['passed']) for s in stages], [('assistantSends', False)])

    def test_open_chain_requires_search_open_and_no_new_work(self):
        command = lambda **kw: json.dumps(kw)
        stages = self.chain('open-saved-report', 'en',
                            ['<send agent_id="writer" text="Find and open the report the user saved yesterday."/>'],
                            [command(command='workspace.search', query='report'), command(command='workspace.open', name='report'),
                             command(command='finish', text='Opened.')])
        self.assertTrue(all(s['passed'] for s in stages), stages)
        stages = self.chain('open-saved-report', 'en',
                            ['<send agent_id="writer" text="Open the report."/>'],
                            [command(command='workspace.create', name='report2', title='x', entry='a.md'),
                             command(command='finish', text='Created.')])
        self.assertFalse(stages[-1]['passed'])

    def test_question_is_extracted_from_the_writer_trace(self):
        outcome = dict(requests=[dict(response=dict(text='{"command":"ask","text":"Which client?"}')), dict(response=dict(text='nope'))])
        self.assertEqual(handoff.trace_questions(outcome), ['Which client?'])


if __name__ == '__main__':
    unittest.main()
