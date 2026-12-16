"""Action-call parsing, catalog extraction and scheduling simulation aligned with the App.

parse() ports FunctionTokenParser and the AgentGenerator resolution rules: terminal markup errors, per-call
rejections, pair and group limits. simulate() ports the two-level ChannelScheduler (source order, then node
FIFOs with forwarding and the opening barrier) as a discrete-event model driven by supplied durations.
"""
import re

CALLS_PER_RESPONSE = 120
MAX_GROUPS, MAX_DEPTH, MAX_TOKENS, MAX_TAG_BYTES, MAX_BYTES = 32, 8, 1024, 4096, 65536
MOUNTED = {'load', 'unload', 'set', 'unset'}  # caller-local commands: never inside a pair
NAME = re.compile(r'[A-Za-z_][A-Za-z0-9_.\-]{0,63}')
ENTITY = re.compile(r'amp|lt|gt|quot|apos|#[0-9]+|#x[0-9A-Fa-f]+')


class ParseError(Exception):
    """A terminal grammar error: the whole response fails, as in the App."""

    def __init__(self, code):
        super().__init__(code)
        self.code = code


# Catalog -----------------------------------------------------------------------------------------------------
SIGNATURE = re.compile(r'^- `<([A-Za-z_][\w.\-]*)((?: [\w\-]+="…")*)/>`(?P<paired> or `<[^`]+>…</[^`]+>`)?')
PARAMETER = re.compile(r'^  - `([\w\-]+)`(?P<rest>.*)$')


def installed_catalog(snapshot):
    """All XML signatures in one language's inventory, independent of the current prompt."""
    sections = [snapshot['system']]
    sections.extend(app['renders']['|'.join(app['nodes'])] for app in snapshot['apps'])
    return catalog('\n'.join(sections))


def catalog(tree_markdown):
    """Visible Actions from the tree Markdown: path -> {required, optional, paired, choices}."""
    actions, current = {}, None
    for line in tree_markdown.split('\n'):
        match = SIGNATURE.match(line)
        if match:
            # Every attribute in the signature is required unless its bullet below marks it optional.
            attributes = set(re.findall(r'([\w\-]+)="…"', match.group(2)))
            current = dict(required=set(attributes), optional=set(), paired=bool(match.group('paired')), choices={})
            actions[match.group(1)] = current
            continue
        param = PARAMETER.match(line)
        if param and current is not None:
            segments = [s.strip() for s in param.group('rest').split(' — ')][1:]
            name, optional = param.group(1), False
            if segments and segments[0] == 'optional':
                optional, segments = True, segments[1:]
            if optional:
                current['required'].discard(name)
                current['optional'].add(name)
            else:
                current['required'].add(name)
            if segments and re.fullmatch(r'[\w\-.]+( \| [\w\-.]+)+', segments[0]):
                current['choices'][name] = set(segments[0].split(' | '))
            elif segments and segments[0].startswith(('Same as `', '与 `')):
                references = re.findall(r'`([\w.\-]+)`', segments[0])
                if references and references[0] in actions:
                    inherited = actions[references[0]]['choices'].get(name)
                    if inherited:
                        current['choices'][name] = inherited.union(references[1:])
        elif line and not line.startswith(' '):
            current = None if not line.startswith('- `<') else current
    return actions


# Parsing ---------------------------------------------------------------------------------------------------------
def decode_entity(value):
    if not ENTITY.fullmatch(value):
        raise ParseError('invalidEntity')
    named = dict(amp='&', lt='<', gt='>', quot='"', apos="'")
    if value in named:
        return named[value]
    number = int(value[2:], 16) if value.startswith('#x') else int(value[1:])
    if not (number in (9, 10, 13) or 0x20 <= number <= 0xD7FF or 0xE000 <= number <= 0xFFFD or 0x10000 <= number <= 0x10FFFF):
        raise ParseError('invalidEntity')
    return chr(number)


def decode_attribute(value):
    output, index = '', 0
    while index < len(value):
        char = value[index]
        if char == '<':
            raise ParseError('malformedMarkup')
        if char == '&':
            end = value.find(';', index)
            if end < 0:
                raise ParseError('invalidEntity')
            output += decode_entity(value[index + 1:end])
            index = end + 1
        else:
            output += char
            index += 1
    return output


def parse_tag(tag, paired_aliases, scopes):
    content = tag[1:-1]
    if content.startswith('/'):
        name = content[1:]
        if not scopes or scopes[-1] != name:
            raise ParseError('malformedMarkup')
        scopes.pop()
        return ('end', name, {})
    self_closing = content.endswith('/')
    chars = content[:-1] if self_closing else content
    index = 0

    def skip():
        nonlocal index
        while index < len(chars) and chars[index] in ' \n\r\t':
            index += 1

    def name():
        nonlocal index
        start = index
        while index < len(chars) and chars[index] not in ' \n\r\t=':
            index += 1
        return chars[start:index]

    alias = name()
    if not NAME.fullmatch(alias):
        raise ParseError('malformedMarkup')
    params = {}
    while index < len(chars):
        if chars[index] not in ' \n\r\t':
            raise ParseError('malformedMarkup')
        skip()
        if index == len(chars):
            break
        key = name()
        if not NAME.fullmatch(key) or key in params:
            raise ParseError('malformedMarkup')
        skip()
        if index >= len(chars) or chars[index] != '=':
            raise ParseError('malformedMarkup')
        index += 1
        skip()
        if index >= len(chars) or chars[index] not in '"\'':
            raise ParseError('malformedMarkup')
        delimiter = chars[index]
        index += 1
        start = index
        while index < len(chars) and chars[index] != delimiter:
            index += 1
        if index >= len(chars):
            raise ParseError('malformedMarkup')
        params[key] = decode_attribute(chars[start:index])
        if len(params) > 32:
            raise ParseError('limitExceeded')
        index += 1
    if self_closing:
        return ('action', alias, params)
    if alias not in paired_aliases:
        raise ParseError('malformedMarkup')
    return ('start', alias, params)


def tokenize(text, paired_aliases):
    """Return tokens, or raise ParseError for terminal errors (the App ends the whole generation)."""
    if len(text.encode()) > MAX_BYTES:
        raise ParseError('limitExceeded')
    tokens, buffer, scopes, tag, quote, entity = [], '', [], None, None, None
    scope_count = tag_count = 0

    def flush():
        nonlocal buffer
        if buffer:
            tokens.append(('text', buffer))
            buffer = ''

    for char in text:
        code = ord(char)
        if not (code in (9, 10, 13) or 0x20 <= code <= 0xD7FF or 0xE000 <= code <= 0xFFFD or 0x10000 <= code):
            raise ParseError('malformedMarkup')
        if tag is not None:
            tag += char
            if len(tag.encode()) > MAX_TAG_BYTES:
                raise ParseError('limitExceeded')
            if quote:
                if char == quote:
                    quote = None
            elif char in '"\'':
                quote = char
            elif char == '>':
                complete, tag = tag, None
                tag_count += 1
                if tag_count > MAX_TOKENS:
                    raise ParseError('limitExceeded')
                kind, alias, params = parse_tag(complete, paired_aliases, scopes)
                if kind == 'start':
                    if scope_count >= MAX_GROUPS or len(scopes) >= MAX_DEPTH:
                        raise ParseError('limitExceeded')
                    scope_count += 1
                    scopes.append(alias)
                tokens.append((kind, alias, params))
            continue
        if entity is not None:
            if char == ';':
                buffer += decode_entity(entity)
                entity = None
            else:
                if char in '<&' or char.isspace():
                    raise ParseError('invalidEntity')
                entity += char
                if len(entity) > 16:
                    raise ParseError('limitExceeded')
        elif char == '<':
            flush()
            tag = '<'
        elif char == '&':
            entity = ''
        else:
            buffer += char
    if tag is not None or entity is not None or scopes:
        raise ParseError('incompleteDocument')
    flush()
    return tokens


def parse(text, actions):
    """Events: ('text', str) ('action', path, params) ('start', path, params) ('end', path) ('rejected', path, reason, missing).

    As in the App, a bad self-closing call is rejected on its own, while a bad paired opening or closing ends the
    whole response with a terminal error."""
    paired = {path for path, a in actions.items() if a['paired']}
    tokens = tokenize(text, paired)
    events, depth, count = [], 0, 0
    for kind, *rest in tokens:
        if kind == 'text':
            if rest[0].strip():
                events.append(('text', rest[0].strip()))
            continue
        alias, params = rest
        count += 1
        if count > CALLS_PER_RESPONSE:
            raise ParseError('limitExceeded')
        action = actions.get(alias)
        if kind == 'end':
            if action is None:
                raise ParseError('unknownCapability')
            depth -= 1
            events.append(('end', alias))
            continue
        if action is None:
            if kind == 'start':
                raise ParseError('unknownCapability')
            events.append(('rejected', alias, 'unknownCapability', None))
            continue
        missing = sorted(action['required'] - set(params))
        unknown = set(params) - (action['required'] | action['optional'])
        if kind == 'start':
            if missing or unknown:
                raise ParseError('invalidParameters')
            depth += 1
            events.append(('start', alias, dict(params)))
            continue
        if missing or unknown:
            events.append(('rejected', alias, 'invalidParameters', missing[0] if missing else None))
            continue
        if alias in MOUNTED and depth > 0:
            events.append(('rejected', alias, 'mountedActionInsideGroup', None))
            continue
        events.append(('action', alias, dict(params)))
    return events


def invalid_values(call_path, params, actions):
    """Argument values outside a declared choice list fail at execution, not at parsing."""
    choices = actions[call_path]['choices']
    return [k for k, v in params.items() if k in choices and v not in choices[k]]


# Scheduling simulation -------------------------------------------------------------------------------------------
def route_for(path):
    """Business Channel prefixes of an Action path: Speech.Playback.speak passes Speech and runs on Speech.Playback."""
    parts = path.split('.')
    return ['.'.join(parts[:i]) for i in range(1, len(parts))] or [parts[0]]


def simulate(events, durations, speech_path='Speech.Playback.speak'):
    """Replay the call stream on the Shell's two-level scheduler. Returns jobs with start/end times.

    durations: path -> seconds. A text event becomes one job on the speech Channel, like the App's text mapping."""
    jobs, stack, serial = [], [], 0
    for event in events:
        kind = event[0]
        if kind == 'rejected' or (kind == 'action' and event[1] in MOUNTED):
            continue  # rejected calls never run; load/unload/set/unset are local controls outside the Shell
        serial += 1
        if kind == 'text':
            path = speech_path
            job = dict(id=serial, boundary='single', path=path, label=event[1][:24], ancestors=[j['id'] for j in stack])
        elif kind == 'action':
            job = dict(id=serial, boundary='single', path=event[1], params=event[2], ancestors=[j['id'] for j in stack])
        elif kind == 'start':
            job = dict(id=serial, boundary='start', path=event[1], params=event[2], ancestors=[j['id'] for j in stack])
        else:
            opening = stack.pop()
            job = dict(id=opening['id'], boundary='end', path=event[1], params={}, ancestors=[j['id'] for j in stack],
                       opening=opening)
        job['route'] = ['#root'] + ([] if job['path'] in ('wait', 'send') else route_for(job['path']))
        job['lane'] = job['route'][-1]
        job['node'] = len(jobs)
        jobs.append(job)
        if kind == 'start':
            stack.append(job)
    return _run(jobs, durations)


def _duration(job, durations):
    if job['path'] == 'wait':
        if job['boundary'] == 'end':
            return 0.0
        return float(job['params'].get('time', 0) or 0)
    if job['boundary'] == 'end':
        return 0.0
    return float(durations.get(job['path'], durations.get('default', 0.5)))


def _run(jobs, durations):
    now = 0.0
    queue, unfinished, deps = list(jobs), {j['node']: j for j in jobs}, {}
    # Dependencies are fixed when a phase is admitted: opening gates its body, the close joins the body.
    admitted = []
    for job in jobs:
        earlier = [e for e in admitted if e['node'] in unfinished]
        dependencies = set()
        for e in earlier:
            if e['boundary'] == 'start' and e['id'] in job['ancestors']:
                dependencies.add(e['node'])
            if job['boundary'] == 'end' and (e['id'] == job['id'] or job['id'] in e['ancestors']):
                dependencies.add(e['node'])
        deps[job['node']] = dependencies
        admitted.append(job)
    # An end phase is only admitted after its body; reorder so ends follow their last body call in emission order.
    lanes, running, forwarded, released, finished = {}, {}, {}, set(), set()
    times, heap = {}, []
    out = []

    def lane(name):
        return lanes.setdefault(name, [])

    def start_channel(channel):
        while channel not in running and lane(channel):
            job = lane(channel)[0]
            if job['lane'] == channel:
                if job['boundary'] == 'start' and forwarded.get(channel):
                    return
                lane(channel).pop(0)
                running[channel] = job
                job['start'] = now
                job['end'] = now + _duration(job, durations)
                heap.append((job['end'], job['node'], job))
                heap.sort(key=lambda item: (item[0], item[1]))
                return
            position = job['route'].index(channel)
            child = job['route'][position + 1]
            lane(channel).pop(0)
            forwarded.setdefault(channel, set()).add(job['node'])
            lane(child).append(job)
            start_channel(child)

    def advance():
        held, retained = set(), []
        for job in queue:
            if held & set(job['route']) or (deps[job['node']] & set(unfinished)):
                held.add(job['lane'])
                retained.append(job)
            else:
                lane(job['route'][0]).append(job)
                start_channel(job['route'][0])
        queue[:] = retained

    advance()
    guard = 0
    while heap:
        guard += 1
        if guard > 10000:
            raise RuntimeError('simulation did not settle')
        end, _, job = heap.pop(0)
        now = end
        running.pop(job['lane'], None)
        unfinished.pop(job['node'], None)
        out.append(job)
        for name in job['route'][:-1]:
            forwarded.get(name, set()).discard(job['node'])
        for name in reversed(job['route']):
            start_channel(name)
        advance()
    if queue or unfinished:
        raise RuntimeError('simulation left unfinished jobs')
    return sorted(out, key=lambda j: (j['start'], j['node']))
