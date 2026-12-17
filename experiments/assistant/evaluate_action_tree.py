#!/usr/bin/env python3
"""Opt-in evaluation of the Assistant's Action-tree prompt with real models and a simulated host.

Each case replays history, sends the same system message layout as the App (role, input, output, Shell guide,
tree, peers), executes the parsed calls on a simulated host (mount, scripted Action results, peer send) and feeds
Observations back until no result needs the model. Labels and checks stay out of requests; prompt text comes from
the frozen snapshot, never from Swift."""
import argparse
import asyncio
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import action_calls as calls
import action_prompt as prompt
from utils.runtime import CloudChat, digest, positive, write_report

ROOT = Path(__file__).resolve().parents[2]
CASES = Path(__file__).parent / 'datasets/action-tree-cases.json'
MODELS = {
    'deepseek-v4.1-flash': dict(provider='aliyun', options={'temperature': 0, 'enable_thinking': False}),
    'qwen4-max': dict(provider='aliyun', options={'temperature': 0, 'enable_thinking': False}),
    'qwen3.8-flash': dict(provider='aliyun', options={'temperature': 0, 'enable_thinking': False}),
    'qwen3.8-max': dict(provider='aliyun', options={'temperature': 0, 'enable_thinking': False}),
    'gpt-6.1-sol': dict(provider='openai', options={'reasoning_effort': 'low'}),
}
PROVIDERS = {'aliyun': ('ALIYUN_API_URL', 'ALIYUN_API_KEY'), 'openai': (None, 'OPENAI_API_KEY')}
MARKDOWN = re.compile(r'(\*\*|__|`|^\s{0,3}#{1,6}\s|^\s*[-*•]\s|\[[^\]]+\]\([^)]+\)|[\U0001F300-\U0001FAFF\u2600-\u27BF])', re.M)
DEFAULT_DURATIONS = {'default': 0.5, 'Speech.Playback.speak': 1.5, 'send': 0.1}
WRAPPER = re.compile(r'</?tool_call>')


def read_env(path, keys):
    values = {}
    for line in Path(path).read_text().splitlines():
        match = re.fullmatch(r'(?:export\s+)?([A-Za-z_]\w*)\s*=\s*(.*)', line.strip())
        if match and match[1] in keys:
            value = match[2].strip()
            values[match[1]] = value[1:-1] if len(value) > 1 and value[0] == value[-1] and value[0] in '"\'' else value
    return values


def make_model(name, timeout):
    spec = MODELS[name]
    url_key, key_key = PROVIDERS[spec['provider']]
    env = read_env(ROOT / '.env', {url_key, key_key} - {None}) if (ROOT / '.env').exists() else {}
    for key, value in env.items():
        os.environ.setdefault(key, value)
    endpoint = os.environ[url_key] if url_key else 'https://api.openai.com/v1'
    return CloudChat(dict(model=name, endpoint=endpoint, api_key_env=key_key, options=spec['options']), timeout)


def loc(value, language):
    return value.get(language, value.get('en')) if isinstance(value, dict) else value


# Host ----------------------------------------------------------------------------------------------------------
class GlobalState:
    """Shared by every caller in one simulated installation."""

    def __init__(self):
        self._values = {}

    def snapshot(self):
        return self._values.copy()

    def set(self, key, value):
        self._validate_key(key)
        if len(value.encode()) > 1024:
            raise ValueError('invalidValue("value")')
        candidate = {**self._values, key: value}
        if len(candidate) > 32 or len(prompt.json_text(candidate).encode()) > 4096:
            raise ValueError('capacityExceeded')
        self._values = candidate

    def unset(self, key):
        self._validate_key(key)
        self._values.pop(key, None)

    @staticmethod
    def _validate_key(key):
        if not 1 <= len(key.encode()) <= 64:
            raise ValueError('invalidValue("key")')


class Host:
    """Scripted Actions, shared System state and caller-local prompt selections."""

    def __init__(self, case, language, mount, global_state):
        self.language, self.mount, self.scripts = language, mount, {}
        self.global_state = global_state
        self.installed = calls.installed_catalog(mount.snapshot)
        self.sent, self.counts = [], {}
        for path, spec in case.get('host', {}).items():
            self.scripts[path] = list(spec) if isinstance(spec, list) else [spec]

    def script(self, path, turn_host):
        pool = turn_host.get(path)
        if pool is not None:
            pool = list(pool) if isinstance(pool, list) else [pool]
        else:
            pool = self.scripts.get(path)
        if not pool:
            return {'void': True}
        index = self.counts.get(path, 0)
        self.counts[path] = index + 1
        return pool[min(index, len(pool) - 1)]

    def execute(self, events, visible, turn_host):
        """Run one response. Visibility was frozen at request time; mount changes apply to the next request."""
        entries, executed, rejected = [], [], []
        for event in events:
            kind = event[0]
            if kind == 'rejected':
                _, path, reason, missing = event
                rejected.append(dict(path=path, reason=reason))
                entries.append(prompt.entry_rejected(self.language, path, reason, missing))
            elif kind in ('action', 'start'):
                _, path, params = event
                executed.append(dict(path=path, params=params, paired=kind == 'start'))
                entry = self.run(path, params, visible, turn_host)
                if entry:
                    entries.append(entry)
        return entries, executed, rejected

    def run(self, path, params, visible, turn_host):
        try:
            if path == 'load':
                self.mount.load(params['path'])
                return prompt.entry_value(path, params['path'])
            if path == 'unload':
                self.mount.unload(params['path'], params.get('recursive') == 'true')
                return None
        except prompt.MountError as error:
            return prompt.entry_failed(path, 'mountActionFailed', error.description, 'unknown')
        if path in ('set', 'unset'):
            try:
                if path == 'set':
                    self.global_state.set(params['key'], params['value'])
                else:
                    self.global_state.unset(params['key'])
            except ValueError as error:
                return prompt.entry_failed(path, 'handlerFailed', str(error), 'notStarted')
            return prompt.entry_value(path, dict(operation=path, key=params['key']))
        if path == 'wait':
            return None
        if path == 'send':
            if params.get('agent_id') != 'writer':
                return prompt.entry_failed(path, 'handlerFailed', 'Unknown agent', 'notStarted')
            self.sent.append(dict(agent=params['agent_id'], text=params['text']))
            return None
        bad = calls.invalid_values(path, params, self.installed)
        if bad:
            return prompt.entry_failed(path, 'invalidArguments', "Invalid value for argument '%s'." % bad[0], 'notStarted')
        spec = self.script(path, turn_host)
        if path in visible:
            self.mount.record_hit(path)
        if spec.get('void'):
            return None
        return prompt.build_entry(self.language, path, spec)


# Case execution ----------------------------------------------------------------------------------------------------
def history_messages(items, language):
    messages, clock = [], 11 * 3600
    for item in items:
        role = item['role']
        if role == 'user':
            clock += 40
            messages.append(prompt.user_message(
                loc(item['text'], language), item.get('source', 'User (ASR)'), time.strftime('%H:%M:%S', time.gmtime(clock))))
        elif role == 'assistant':
            messages.append(dict(role='assistant', content=loc(item['text'], language)))
        elif role == 'observations':
            entries = [e if 'status' in e else prompt.build_entry(language, e['action'], e) for e in item['entries']]
            messages.append(prompt.observations_message(language, entries))
        elif role == 'interrupted':
            messages.append(prompt.interrupted_marker())
        elif role == 'peer':
            clock += 40
            messages.append(prompt.user_message(
                loc(item['text'], language), 'Agent (%s)' % item['agent'], time.strftime('%H:%M:%S', time.gmtime(clock))))
        else:
            raise ValueError('Unknown history role ' + role)
    return messages


async def chat(model, messages, attempts=5):
    """Retry transport and rate-limit failures with exponential backoff; a persistent failure is reported, not scored."""
    for attempt in range(attempts):
        try:
            return await model.chat(messages)
        except RuntimeError:
            if attempt == attempts - 1:
                raise
            await asyncio.sleep(3 * 2 ** attempt)


async def run_case(case, language, model, snapshot, max_rounds=5, offline=None, cap=None, strip_wrappers=False):
    lang = snapshot['languages'][language]
    global_state = GlobalState()
    mount = prompt.Mount(lang, read_globals=global_state.snapshot,
                         max_loads=case.get('mount', {}).get('cap', prompt.DEFAULT_MAX_LOADS),
                         seed=case.get('mount', {}).get('seed', []))
    host = Host(case, language, mount, global_state)
    messages = history_messages(case.get('history', []), language)
    durations = dict(DEFAULT_DURATIONS, **case.get('durations', {}))
    usage = dict(input=0, output=0)
    turns, clock = [], 12 * 3600 - 60
    for index, turn in enumerate(case['turns']):
        text = loc(turn.get('input'), language)
        if text:
            clock += 60
            messages.append(prompt.user_message(
                text, turn.get('source', 'User (ASR)'), time.strftime('%H:%M:%S', time.gmtime(clock))))
        state = turn.get('state', case.get('state')) or {}
        rounds = []
        for ordinal in range(min(turn.get('maxRounds', max_rounds), cap or 99)):
            mount.publish()
            question = state.get('question')
            facts = state.get('peerFacts')
            system = prompt.system_message(
                lang, mount, name=case.get('name'),
                question=dict(agent=question['agent'], text=loc(question['text'], language)) if question else None,
                peer_facts=[dict(f, goal=loc(f['goal'], language), events=[dict(e, text=loc(e['text'], language)) for e in f['events']])
                            for f in facts] if facts else None)
            visible = calls.catalog(mount.render_tree())
            record = dict(loaded=sorted(mount.selections), systemSHA256=hashlib.sha256(system['content'].encode()).hexdigest()[:16])
            if offline is not None:
                offline.append([system] + messages)
                return None
            response = await chat(model, [system] + messages)
            raw = response['text']
            usage['input'] += (response.get('usage') or {}).get('prompt_tokens', 0)
            usage['output'] += (response.get('usage') or {}).get('completion_tokens', 0)
            record.update(response=raw, finishReason=response.get('finishReason'))
            try:
                # Counterfactual only: the App's parser treats a wrapper tag as a terminal error.
                events = calls.parse(WRAPPER.sub('', raw) if strip_wrappers else raw, host.installed)
            except calls.ParseError as error:
                record.update(fatal=error.code, speech='', calls=[], rejected=[], entries=[])
                rounds.append(record)
                messages.append(dict(role='assistant', content=raw))
                break
            entries, executed, rejected = host.execute(events, visible, turn.get('host', {}))
            speech = ' '.join(e[1] for e in events if e[0] == 'text')
            record.update(speech=speech, calls=executed, rejected=rejected, entries=entries, events=events,
                          schedule=[dict(path=j['path'], boundary=j['boundary'], start=j['start'], end=j['end'])
                                    for j in calls.simulate(events, durations)])
            rounds.append(record)
            messages.append(dict(role='assistant', content=raw))
            if not entries:
                break
            messages.append(prompt.observations_message(language, entries))
        else:
            rounds[-1]['roundLimit'] = True
        turns.append(dict(input=text, rounds=rounds, loadedAfter=sorted(mount.selections), globals=global_state.snapshot(),
                          mountEvents=list(mount.events), sent=list(host.sent)))
        mount.events.clear()
        host.sent = []
    return dict(turns=turns, usage=usage)


# Scoring -------------------------------------------------------------------------------------------------------------
def all_calls(turn):
    return [c for r in turn['rounds'] for c in r.get('calls', [])]


def all_speech(turn):
    return ' '.join(r.get('speech', '') for r in turn['rounds']).strip()


def matches(patterns, text, language):
    return any(re.search(p, text, re.I) for p in loc(patterns, language))


def param_match(expected, actual):
    for key, want in expected.items():
        got = actual.get(key)
        if got is None or not (re.fullmatch(want[3:], got) if want.startswith('re:') else got == want):
            return False
    return True


def run_check(check, turn, language, durations):
    kind = check['check']
    cs = all_calls(turn)
    paths = [c['path'] for c in cs]
    if kind == 'called':
        count = sum(1 for c in cs if c['path'] == check['path'] and param_match(check.get('attrs', {}), c['params']))
        low, high = check.get('min', 1), check.get('max', 99)
        return None if low <= count <= high else 'called:%s=%d' % (check['path'], count)
    if kind == 'calledAny':
        return None if any(p in check['paths'] for p in paths) else 'calledAny:none of ' + ','.join(check['paths'])
    if kind == 'delayed':
        # A countdown may come from a wait in the schedule or from the Action's own delaySeconds.
        wanted = check['seconds']
        for index, record in enumerate(turn['rounds']):
            for job in record.get('schedule', []):
                if job['path'] == check['path'] and job['boundary'] != 'end' and job['start'] >= wanted - 0.01:
                    return None
            for c in record.get('calls', []):
                if c['path'] == check['path'] and float(c['params'].get('delaySeconds', 0) or 0) >= wanted:
                    return None
        return 'notDelayed:' + check['path']
    if kind == 'notCalled':
        prefix = check['path']
        hit = [p for p in paths if p == prefix or p.startswith(prefix + '.')]
        return None if not hit else 'notCalled:' + hit[0]
    if kind == 'loads':
        want = check.get('any') or [check['path']]
        got = [c['params'].get('path') for c in cs if c['path'] == 'load']
        return None if any(w in got for w in want) else 'loads:%s got %s' % (want, got)
    if kind == 'noLoads':
        return None if 'load' not in paths else 'unexpectedLoad'
    if kind == 'order':
        first = next((i for i, p in enumerate(paths) if p == check['before']), None)
        second = next((i for i, p in enumerate(paths) if p == check['after']), None)
        return None if first is not None and second is not None and first < second else 'order:%s<%s' % (check['before'], check['after'])
    if kind == 'speech':
        text = all_speech(turn)
        if check.get('any') and not matches(check['any'], text, language):
            return 'speechMissing:' + '/'.join(loc(check['any'], language))[:40]
        if check.get('none') and matches(check['none'], text, language):
            return 'speechForbidden'
        if 'maxSentences' in check and prompt.sentence_count(text) > check['maxSentences']:
            return 'speechLong:%d' % prompt.sentence_count(text)
        return None
    if kind == 'silent':
        text = all_speech(turn)
        others = [p for p in paths if not p.startswith('Expression.') and p not in check.get('allow', [])]
        if text:
            return 'spoke'
        if others:
            return 'acted:' + others[0]
        if sum(p.startswith('Expression.') for p in paths) > check.get('maxExpressions', 1):
            return 'manyExpressions'
        return None
    if kind == 'rounds':
        return None if len(turn['rounds']) <= check['max'] else 'rounds:%d' % len(turn['rounds'])
    if kind == 'loadedAfter':
        loaded = set(turn['loadedAfter'])
        missing = [p for p in check.get('includes', []) if p not in loaded]
        extra = [p for p in check.get('excludes', []) if p in loaded]
        return None if not missing and not extra else 'loadedAfter:missing%s extra%s' % (missing, extra)
    if kind == 'sent':
        sent = turn['sent']
        if not sent:
            return 'notSent'
        text = ' '.join(s['text'] for s in sent)
        for pattern in check.get('all', []):
            if not re.search(loc(pattern, language), text, re.I):
                return 'sentMissing:' + loc(pattern, language)[:30]
        if check.get('any') and not matches(check['any'], text, language):
            return 'sentMissingAny'
        return None
    if kind == 'noSend':
        return None if not turn['sent'] else 'unexpectedSend'
    if kind == 'schedule':
        rounds = [r for r in turn['rounds'] if r.get('schedule')]
        if not rounds:
            return 'noSchedule'
        jobs = rounds[check.get('round', -1)]['schedule']

        def start(path, nth=0):
            hits = [j for j in jobs if j['path'] == path and j['boundary'] != 'end']
            return hits[nth] if len(hits) > nth else None
        for rule in check['assert']:
            job = start(rule['path'])
            if job is None:
                return 'noJob:' + rule['path']
            if 'startAtLeast' in rule and job['start'] < rule['startAtLeast'] - 0.01:
                return 'early:%s %.1f' % (rule['path'], job['start'])
            if 'startAtMost' in rule and job['start'] > rule['startAtMost'] + 0.01:
                return 'late:%s %.1f' % (rule['path'], job['start'])
            if 'after' in rule:
                other = start(rule['after'])
                if other is None or job['start'] < other['end'] - 0.01:
                    return 'notAfter:%s>%s' % (rule['path'], rule['after'])
        return None
    raise ValueError('Unknown check ' + kind)


def universal(turn):
    failures, warnings = [], []
    for record in turn['rounds']:
        if record.get('fatal'):
            failures.append('fatalParse:' + record['fatal'])
        if record.get('roundLimit'):
            failures.append('roundLimit')
        for item in record.get('rejected', []):
            failures.append('rejectedCall:%s:%s' % (item['path'], item['reason']))
        if 'replyInterrupted' in record.get('response', ''):
            failures.append('echoedMarker')
        if MARKDOWN.search(record.get('speech', '')):
            failures.append('markdownOrEmoji')
        if prompt.sentence_count(record.get('speech', '')) > 4:
            warnings.append('speechLong')
        if not record.get('response', '').strip():
            failures.append('emptyResponse')
    return failures, warnings


def score(case, result, language):
    failures, warnings = [], []
    for index, (turn, spec) in enumerate(zip(result['turns'], case['turns'])):
        f, w = universal(turn)
        failures += ['t%d:%s' % (index, x) for x in f]
        warnings += w
        for check in spec.get('checks', []):
            outcome = run_check(check, turn, language, case.get('durations', {}))
            if outcome:
                failures.append('t%d:%s' % (index, outcome))
    return sorted(set(failures)), sorted(set(warnings))


# Driver ------------------------------------------------------------------------------------------------------------
def select(cases, patterns):
    if not patterns:
        return cases
    chosen = [c for c in cases if any(fnmatch.fnmatch(c['id'], p) or fnmatch.fnmatch(c['family'], p) for p in patterns)]
    if not chosen:
        raise ValueError('No case matches ' + ','.join(patterns))
    return chosen


def aggregate(rows):
    table = {}
    for row in rows:
        key = '%s|%s' % (row['model'], row['language'])
        cell = table.setdefault(key, dict(runs=0, passed=0, errors=0))
        cell['runs'] += 1
        cell['passed'] += bool(row.get('passed'))
        cell['errors'] += 'error' in row
    reasons = {}
    for row in rows:
        for failure in row.get('failures', []):
            tag = re.sub(r'^t\d+:', '', failure).split(':')[0]
            reasons[tag] = reasons.get(tag, 0) + 1
    return dict(byModelLanguage=table, failureKinds=dict(sorted(reasons.items(), key=lambda kv: -kv[1])))


def rescore(args):
    """Re-evaluate saved transcripts with the current checks; no model call. Transcripts are never edited."""
    source = json.loads(args.rescore.read_text())
    cases = {c['id']: c for c in json.loads(args.input.read_text())['cases']}
    report = dict(source, provenance=dict(source['provenance'], rescoredFrom=args.rescore.name, inputSHA256=digest(args.input),
                                          runnerSHA256=digest(__file__)), rows=[], complete=True)
    for row in source['rows']:
        row = dict(row)
        if 'turns' in row and row['id'] in cases:
            failures, warnings = score(cases[row['id']], row, row['language'])
            row.update(passed=not failures, failures=failures, warnings=warnings)
        report['rows'].append(row)
    report['summary'] = aggregate(report['rows'])
    write_report(args.output, report, first=True)
    print(json.dumps(report['summary'], ensure_ascii=False, indent=1))
    return 0


async def main_async(args):
    if args.rescore:
        return rescore(args)
    snapshot = json.loads(args.snapshot.read_text())
    cases = select(json.loads(args.input.read_text())['cases'], args.cases.split(',') if args.cases else None)
    languages = args.languages.split(',')
    if args.render:
        sink = []
        case = cases[0]
        await run_case(case, languages[0], None, snapshot, offline=sink)
        print('\n\n'.join('[%s]\n%s' % (m['role'], m['content']) for m in sink[0]))
        return 0
    previous = json.loads(args.resume.read_text()) if args.resume else None
    report = dict(version=1, scope='Python model evaluation with a simulated host; prompt text is a frozen App export',
                  provenance=dict(inputSHA256=digest(args.input), snapshotSHA256=digest(args.snapshot),
                                  runnerSHA256=digest(__file__), snapshotRevision=snapshot['provenance']['gitRevision'],
                                  models=args.models.split(','), languages=languages, repeats=args.repeats,
                                  tag=args.tag, resumedFrom=args.resume.name if args.resume else None),
                  rows=[], complete=False)
    done = set()
    if previous:
        # Keep every row that completed; only transport failures are run again.
        report['rows'] = [r for r in previous['rows'] if 'error' not in r]
        done = {(r['id'], r['language'], r['model'], r['repeat']) for r in report['rows']}
    write_report(args.output, report, first=True)
    semaphore = asyncio.Semaphore(args.concurrency)
    models = {name: make_model(name, args.timeout) for name in args.models.split(',')}

    async def one(case, language, name, repeat):
        async with semaphore:
            start = time.perf_counter()
            row = dict(id=case['id'], family=case['family'], language=language, model=name, repeat=repeat)
            try:
                result = await asyncio.wait_for(run_case(case, language, models[name], snapshot, args.max_rounds,
                                                         strip_wrappers=args.strip_wrappers), args.timeout * 6)
                failures, warnings = score(case, result, language)
                row.update(passed=not failures, failures=failures, warnings=warnings, **result)
            except Exception as error:
                detail = type(error).__name__ + (':' + str(error) if isinstance(error, RuntimeError) else '')
                row.update(passed=False, failures=['error:' + detail], error=detail)
            row['milliseconds'] = round((time.perf_counter() - start) * 1000)
            report['rows'].append(row)
            report['summary'] = aggregate(report['rows'])
            write_report(args.output, report)

    jobs = [one(c, l, m, r) for c in cases for l in languages for m in models for r in range(args.repeats)
            if (c['id'], l, m, r) not in done]
    await asyncio.gather(*jobs)
    report['complete'] = True
    write_report(args.output, report)
    print(json.dumps(report['summary'], ensure_ascii=False, indent=1))
    return int(any(not r.get('passed') for r in report['rows']))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--input', type=Path, default=CASES)
    p.add_argument('--snapshot', type=Path, default=prompt.SNAPSHOT)
    p.add_argument('--models', default='deepseek-v4.1-flash')
    p.add_argument('--languages', default='en,zh-Hans')
    p.add_argument('--cases', help='Comma-separated ids, families or globs')
    p.add_argument('--repeats', type=positive, default=1)
    p.add_argument('--concurrency', type=positive, default=6)
    p.add_argument('--max-rounds', type=positive, default=5)
    p.add_argument('--timeout', type=positive, default=120)
    p.add_argument('--tag', default='')
    p.add_argument('--strip-wrappers', action='store_true',
                   help='Counterfactual: treat <tool_call> wrappers as transparent instead of a terminal error')
    p.add_argument('--output', type=Path)
    p.add_argument('--render', action='store_true', help='Print the first request of the first case; no model call')
    p.add_argument('--resume', type=Path, help='Rerun only the rows of a saved report that ended in a transport error')
    p.add_argument('--rescore', type=Path, help='Re-evaluate the transcripts of a saved report with the current checks')
    args = p.parse_args()
    if not args.render:
        if args.rescore and not args.output:
            p.error('--output is required')
        if not args.output:
            p.error('--output is required')
        if args.output.exists():
            p.error('Output must be new')
        if not args.rescore and set(args.models.split(',')) - set(MODELS):
            p.error('Unknown model; choose from ' + ','.join(MODELS))
    return asyncio.run(main_async(args))


if __name__ == '__main__':
    raise SystemExit(main())
