"""Emit Swift references to source-built Action apps, their exact-scope workflow text and Actions prompts."""
from pathlib import Path
import re
import sys


def literal(text):
    escapes = {'"': r'\"', '\\': r'\\', '\n': r'\n', '\r': r'\r', '\t': r'\t'}
    return '"' + ''.join(escapes.get(c, c if c.isprintable() else f'\\u{{{ord(c):x}}}') for c in text) + '"'


def register_guide(guides, guide, *, system):
    match = re.fullmatch(r'Instructions\.([a-zA-Z0-9-]+)\.md', guide.name)
    if not match:
        raise ValueError(f'Invalid instruction filename: {guide}')
    language = match[1]
    header, _, body = guide.read_text(encoding='utf-8').partition('\n')
    path = re.fullmatch(r'<!-- path: ([A-Za-z_][A-Za-z_0-9-]{0,63}(?:\.[A-Za-z_][A-Za-z_0-9-]{0,63})*)? -->', header)
    if not path:
        raise ValueError(f'Missing or invalid workflow path header: {guide}')
    scope = path[1] or ''
    if (scope == '') != system or scope == 'System':
        raise ValueError(f'Only the System package can publish the root workflow: {guide}')
    if not body.strip():
        raise ValueError(f'Empty instructions: {guide}')
    variants = guides.setdefault(scope, {})
    if language in variants:
        raise ValueError(f'Duplicate instructions for {scope} ({language}): {guide}')
    variants[language] = body


def register_prompt(prompts, source):
    match = re.fullmatch(r'([A-Z][A-Za-z]*)Prompt\.([a-zA-Z0-9-]+)\.md', source.name)
    if not match:
        raise ValueError(f'Invalid prompt filename: {source}')
    name, language = match[1], match[2]
    body = source.read_text(encoding='utf-8')
    if not body.strip():
        raise ValueError(f'Empty prompt: {source}')
    variants = prompts.setdefault(name, {})
    if language in variants:
        raise ValueError(f'Duplicate prompt for {name} ({language}): {source}')
    variants[language] = body


def table(values):
    rows = []
    for key, variants in sorted(values.items()):
        items = ', '.join(f'{literal(k)}: {literal(v)}' for k, v in sorted(variants.items()))
        rows.append(f'        {literal(key)}: [{items}]')
    return '[\n' + ',\n'.join(rows) + '\n    ]' if rows else '[:]'


def generate(tree, sources=None, prompt_sources=()):
    owners = {}
    entries = set()
    declared = set()
    guides = {}
    prompts = {}
    for source in sorted(prompt_sources):
        register_prompt(prompts, source)
    if sources is None:
        sources = tree.rglob('*')
    for source in sorted(sources):
        if any(part.startswith('.') or part.endswith('.bundle') for part in source.relative_to(tree).parts):
            continue
        if not source.is_file():
            continue
        if source.suffix == '.swift':
            text = source.read_text(encoding='utf-8')
            for path, owner in re.findall(r'@Node\(\s*path:\s*"([^"]*)"[^)]*\)\s*public final class (\w+)', text):
                if path == 'Task':
                    raise ValueError('Reserved Swift Task namespace. Use AgentTask instead.')
                path = path or 'System'
                if path in owners or not re.fullmatch(r'[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*', path):
                    raise ValueError(f'Invalid or duplicate Node namespace: {path}')
                owners[path] = owner
            chunks = re.split(r'@Node\(\s*path:\s*"([^"]*)"', text)
            for node, members in zip(chunks[1::2], chunks[2::2]):
                for name in re.findall(r'@Action\(\s*name:\s*"([^"]+)"', members):
                    declared.add(node + '.' + name if node else name)
        if source.match('Instructions*.md'):
            register_guide(guides, source, system=source.parent == tree / 'Resources')
        elif source.match('*ActionApp.swift') and source != tree / 'SystemActionApp.swift':
            entry = source.stem
            if (not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', entry)
                    or entry == 'SystemActionApp' or entry in entries):
                raise ValueError(f'Invalid or duplicate app entry: {source}')
            entries.add(entry)
    for scope, variants in guides.items():
        for language, body in variants.items():
            refs = re.findall(r'\[\[([\w.]+)\]\]', body)
            rest = re.sub(r'\[\[([\w.]+)\]\]', '', body)
            unknown = set(refs) - declared
            if unknown or '[[' in rest or ']]' in rest:
                raise ValueError(f'Invalid workflow references in {scope} ({language}): {sorted(unknown)}')
    factories = ', '.join(f'{owner}.Requests.path: {owner}.Requests.self' for _, owner in sorted(owners.items()))
    aliases = []
    if 'System' in owners:
        aliases.append(f'public typealias System = {owners["System"]}.Requests')
    for path, owner in sorted(owners.items()):
        if path == 'System':
            continue
        parent, _, leaf = path.rpartition('.')
        if parent and parent not in owners:
            raise ValueError(f'Missing Node parent: {parent}')
        namespace = owners[parent] + '.Requests' if parent else 'System'
        aliases.append(f'extension {namespace} {{ public typealias {leaf} = {owner}.Requests }}')
        if not parent:
            aliases.append(f'public typealias {leaf} = System.{leaf}')
    return ('// Generated from Actions/Tree and Actions/Support/Shell prompts.\nimport FunctionContracts\n'
            'enum CompiledAppIndex {\n'
            f'    static let namespaces: [String: any NodeNamespace.Type] = [{factories or ":"}]\n'
            f'    static let apps: [any CompiledActionApp.Type] = [{", ".join(entry + ".self" for entry in sorted(entries))}]\n'
            f'    static let instructions: [String: [String: String]] = {table(guides)}\n'
            f'    static let prompts: [String: [String: String]] = {table(prompts)}\n'
            '}\n' + '\n'.join(aliases) + '\n')


if __name__ == '__main__':
    output, root, *inputs = sys.argv[1:]
    paths = list(map(Path, inputs))
    tree = Path(root)
    prompts = [path for path in paths if path.name.endswith('.md') and 'Prompt.' in path.name]
    sources = [path for path in paths if path not in prompts]
    Path(output).write_text(generate(tree, sources, prompts), encoding='utf-8')
