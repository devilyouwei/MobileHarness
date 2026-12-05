"""Emit Swift references to source-built Action apps and their exact-scope workflow text."""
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


def generate(apps, sources=None):
    entries = set()
    guides = {}
    system = apps.parent / 'System'
    if sources is None:
        sources = (source for root in [system, apps] for source in root.rglob('*'))
    for source in sorted(sources):
        root = system if system in source.parents else apps
        if any(part.startswith('.') or part.endswith('.bundle') for part in source.relative_to(root).parts):
            continue
        if not source.is_file():
            continue
        if source.match('Instructions*.md'):
            register_guide(guides, source, system=root == system)
        elif root == apps and source.match('*ActionApp.swift'):
            entry = source.stem
            if (not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*', entry)
                    or entry == 'SystemActionApp' or entry in entries):
                raise ValueError(f'Invalid or duplicate app entry: {source}')
            entries.add(entry)
    rows = []
    for scope, variants in sorted(guides.items()):
        values = ', '.join(f'{literal(k)}: {literal(v)}' for k, v in sorted(variants.items()))
        rows.append(f'        {literal(scope)}: [{values}]')
    table = '[\n' + ',\n'.join(rows) + '\n    ]' if rows else '[:]'
    return ('// Generated from Actions/System and Actions/Apps.\n'
            'enum CompiledAppIndex {\n'
            f'    static let apps: [any CompiledActionApp.Type] = [{", ".join(entry + ".self" for entry in sorted(entries))}]\n'
            f'    static let instructions: [String: [String: String]] = {table}\n'
            '}\n')


if __name__ == '__main__':
    output, root, *inputs = sys.argv[1:]
    Path(output).write_text(generate(Path(root), map(Path, inputs)), encoding='utf-8')
