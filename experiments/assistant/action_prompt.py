"""Assistant request assembly aligned with the App, from a frozen prompt snapshot.

The snapshot (action-tree-snapshot.json) holds the production static prompt text and the rendered tree
sections. This module recomposes them for any set of loaded nodes and simulates the caller-local mount,
including the bounded dynamic loads and the usage-window eviction. No App code runs here.
"""
import json
from pathlib import Path
import re

SNAPSHOT = Path(__file__).with_name('action-tree-snapshot.json')
USAGE_WINDOW = 8
DEFAULT_MAX_LOADS = 8
STATE_VALUE = '  - Value: {}'
OBSERVATIONS_HEADING = {'en': '## Observations', 'zh-Hans': '## 执行观察'}


def load_snapshot(path=SNAPSHOT):
    return json.loads(Path(path).read_text())


def json_text(value):
    """Serialize like Foundation JSONSerialization with sortedKeys, which escapes forward slashes."""
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':')).replace('/', '\\/')


class MountError(Exception):
    def __init__(self, description):
        super().__init__(description)
        self.description = description


class Mount:
    """Caller-local capability mount: resident startup apps plus a bounded set of dynamic selections."""

    def __init__(self, language_snapshot, max_loads=DEFAULT_MAX_LOADS, window=USAGE_WINDOW, seed=()):
        self.snapshot = language_snapshot
        self.max_loads = max_loads
        self.window = window
        self.epoch = 10
        self.apps = {app['name']: app for app in language_snapshot['apps']}
        self.nodes = {node: app['name'] for app in language_snapshot['apps'] for node in app['nodes']}
        self.resident = {app['name'] for app in language_snapshot['apps'] if app['startup']}
        # Exact members (Actions and States) that the tree really shows; only these can be loaded as members.
        self.members = {}
        for app in language_snapshot['apps']:
            for render in app['renders'].values():
                for name in re.findall(r'^- `<?([A-Za-z_][\w.\-]*)', render, re.M):
                    owner = max((n for n in app['nodes'] if name.startswith(n + '.')), key=len, default=None)
                    if owner:
                        self.members[name] = owner
        self.selections = {}
        self.globals = {}
        self.events = []
        for item in seed:
            # idle = requests since the last use, counting the first request of the scenario.
            self.selections[item['path']] = dict(lastUsed=self.epoch - (item.get('idle', 1) - 1),
                                                  hits={self.epoch - (item.get('idle', 1) - 1): item.get('hits', 1)})

    # Visibility ---------------------------------------------------------------------------------------
    def loaded_nodes(self):
        return set(self.selections)

    def render_tree(self):
        sections = []
        for app in self.snapshot['apps']:
            chosen = [n for n in app['nodes'] if n in self.selections]
            sections.append(app['renders']['|'.join(chosen)])
        system = self.snapshot['system']
        if self.globals:
            system = system.replace(STATE_VALUE, '  - Value: ' + json_text(self.globals), 1)
        return system + '\n' + '\n'.join(sections)

    def expanded_apps(self):
        return {name for name in self.apps if name in self.resident or any(n in self.selections for n in self.apps[name]['nodes'])}

    # Operations -----------------------------------------------------------------------------------------
    def publish(self):
        """One context publication per model request: age the usage window and evict idle selections."""
        self.epoch += 1
        for path, selection in self.selections.items():
            selection['hits'] = {e: n for e, n in selection['hits'].items() if self.epoch - e < self.window}
        for path in [p for p, s in self.selections.items() if self.epoch - s['lastUsed'] >= self.window]:
            self.events.append(('evictedIdle', path))
            del self.selections[path]

    def _resolve(self, path):
        if path in self.nodes:
            return path, False
        if path in self.members:
            return self.members[path], True  # an exact member: approximated by its owning node
        raise MountError('unknownNode("%s")' % path)

    def load(self, path):
        node, member = self._resolve(path)
        if member:
            self.events.append(('memberLoad', path))
        app = self.nodes[node]
        if node == app and app in self.resident:
            return  # resident navigation app: not a selection
        if node in self.selections:
            selection = self.selections[node]
            selection['lastUsed'] = self.epoch
            selection['hits'][self.epoch] = selection['hits'].get(self.epoch, 0) + 1
            return
        self.selections[node] = dict(lastUsed=self.epoch, hits={})
        while len(self.selections) > self.max_loads:
            eligible = {p: s for p, s in self.selections.items() if p != node}
            coldest = min(sum(s['hits'].values()) for s in eligible.values())
            tied = {p: s for p, s in eligible.items() if sum(s['hits'].values()) == coldest}
            victim = min(tied, key=lambda p: (tied[p]['lastUsed'], p))
            self.events.append(('evictedPressure', victim))
            del self.selections[victim]

    def unload(self, path, recursive=False):
        node, _ = self._resolve(path)
        if node not in self.selections:
            if node in self.resident:
                raise MountError('requiredNode("%s")' % path)
            return
        prefix = node + '.'
        for p in [p for p in self.selections if p == node or (recursive and p.startswith(prefix))]:
            del self.selections[p]

    def record_hit(self, action_path):
        """Executing an Action of a visible dynamic node counts as a use of its selections."""
        for node, selection in self.selections.items():
            if action_path == node or action_path.startswith(node + '.'):
                selection['lastUsed'] = self.epoch
                selection['hits'][self.epoch] = selection['hits'].get(self.epoch, 0) + 1

    def set_value(self, key, value):
        if len(value.encode()) > 1024 or (key not in self.globals and len(self.globals) >= 32):
            raise MountError('stateCapacity')
        self.globals[key] = value

    def unset_value(self, key):
        self.globals.pop(key, None)


# Request assembly ----------------------------------------------------------------------------------------
def system_message(language_snapshot, mount, name=None, question=None, peer_facts=None, state_media=''):
    head = language_snapshot['head']
    if name:
        # The App quotes the display name as JSON data inside the role section.
        head = language_snapshot['headNamed'].replace('"@@NAME@@"', json.dumps(name, ensure_ascii=False))
    text = head + mount.render_tree() + language_snapshot['peers']
    block = state_media
    templates = language_snapshot['templates']
    if question:
        block += templates['question'].replace('@@AGENT@@', question['agent']).replace(
            '@@QUESTION@@', json.dumps(question['text'], ensure_ascii=False))
    if peer_facts:
        block += templates['eventsHeading']
        for fact in peer_facts:
            header = json.dumps(dict(agent=fact['agent'], artifactID=fact.get('artifactID', ''), goal=fact['goal'][:120]),
                                ensure_ascii=False, separators=(',', ':'), sort_keys=True)
            block += templates['event'].replace('@@TASK@@', header).replace(
                '@@EVENTS@@', json.dumps(fact['events'], ensure_ascii=False, separators=(',', ':')))
    return dict(role='system', content=text + '\n' + block if block else text)


def user_message(text, source='User', time='10:00:00'):
    return dict(role='user', content=f'{text}\n{source} ｜ {time}')


def observations_message(language, entries):
    return dict(role='system', content=OBSERVATIONS_HEADING[language] + '\n' + json_text(entries))


def interrupted_marker():
    return dict(role='system', content='{"replyInterrupted":true}')


# Observation entries ---------------------------------------------------------------------------------------
REJECTION_TEXT = {
    'en': dict(
        rejection="{reason}: rejected {kind} alias '{alias}' before execution. ",
        notExecuted='No function was executed for this rejected call. ',
        unknownAlias="This alias is absent from this request's catalog. Use only current aliases; "
                     'historical calls do not grant capabilities.',
        invalidArguments="Use the parameter names and required values declared in this request's catalog.",
        mountedActionInsideGroup='Move this call outside all paired groups and use its self-closing form.',
        missing="Missing required argument '{key}'. ",
        loadNode='Load the node using its exact path and wait for the next request to see its actions.'),
    'zh-Hans': dict(
        rejection="{reason}：已在执行前拒绝 {kind} 别名“{alias}”。",
        notExecuted='该被拒绝的调用没有执行任何函数。',
        unknownAlias='该别名不在本次请求的目录中。只使用当前别名；历史调用不授予能力。',
        invalidArguments='使用本次请求目录中声明的参数名和必需值。',
        mountedActionInsideGroup='把该调用移到所有成对调用之外，并使用自闭形式。',
        missing='缺少必需参数“{key}”。',
        loadNode='使用准确路径加载该节点，并等待下一次请求再查看其 Action。'),
}


def rejection_message(language, reason, alias, missing=None):
    t = REJECTION_TEXT[language]
    correction = t['unknownAlias'] if reason == 'unknownCapability' else t[
        'mountedActionInsideGroup' if reason == 'mountedActionInsideGroup' else 'invalidArguments']
    detail = t['missing'].format(key=missing) if missing else ''
    return (t['rejection'].format(reason=reason, kind='action', alias=alias) + t['notExecuted'] + detail
            + correction + t['loadNode'])


def entry_value(name, value):
    return {'action': name, 'status': 'succeeded', 'value': value}


def entry_rejected(language, name, reason, missing=None):
    return {'action': name, 'status': 'rejected', 'executed': False,
            'error': {'code': reason, 'message': rejection_message(language, reason, name, missing)}}


def entry_failed(name, code, message, effect=None, status='failed'):
    entry = {'action': name, 'status': status, 'error': {'code': code, 'message': message}}
    if effect:
        entry['effect'] = effect
    return entry


def entry_partial(name, steps, effect='unknown'):
    return {'action': name, 'status': 'partialFailure', 'effect': effect,
            'report': {'entries': [dict(path=p, status=s, **({'code': c} if c else {})) for p, s, c in steps]}}


def build_entry(language, name, spec):
    """spec: {'value': ...} | {'failed': [code, message, effect]} | {'partial': [[path, status, code], ...]} |
    {'rejected': reason} | {'cancelled': true}."""
    if 'value' in spec:
        return entry_value(name, spec['value'])
    if 'failed' in spec:
        code, message, *effect = spec['failed']
        return entry_failed(name, code, message, effect[0] if effect else None)
    if 'partial' in spec:
        return entry_partial(name, spec['partial'], spec.get('effect', 'unknown'))
    if 'rejected' in spec:
        return entry_rejected(language, name, spec['rejected'], spec.get('missing'))
    raise ValueError('Unknown observation spec: ' + json.dumps(spec))


def sentence_count(text):
    return len([s for s in re.split(r'[.!?。！？]+', text) if s.strip()])
