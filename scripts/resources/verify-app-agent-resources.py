#!/usr/bin/env python3
"""Verify packaged Agent resources and domain-owned Action translations against source."""
import pathlib
import json
import re
import sys
import subprocess

root = pathlib.Path(__file__).resolve().parents[2]
app = pathlib.Path(sys.argv[1])


source = root / 'MobileHarness/Agents'
bundle = app / 'HarnessKit_Agents.bundle'
# Use Foundation's actual resource root on both flat and Contents/Resources bundles.
lookup = subprocess.check_output([
    'swift', '-e',
    'import Foundation; '
    'guard let bundle = Bundle(url: URL(fileURLWithPath: CommandLine.arguments.last!)), '
    'let root = bundle.resourceURL else { fatalError("Agent bundle resource root is missing") }; '
    'print(root.standardizedFileURL.path)',
    str(bundle.resolve()),
], text=True).strip()
payload = pathlib.Path(lookup).resolve()
if not payload.is_relative_to(bundle.resolve()):
    raise SystemExit(f'Unexpected Agent bundle resource root: {lookup}')
if (source / 'Resources').exists():
    raise SystemExit('Retired module-level Agent resource directory')
expected = {}
roles = set()
for directory in sorted(source.glob('*/Resources/*.bundle')):
    role = directory.parent.parent.name
    package = f'{role}.bundle'
    if role in roles or directory.name != package or not (directory / 'Agent.json').is_file():
        raise SystemExit(f'Invalid role package: {directory}')
    roles.add(role)
    expected.update({pathlib.Path(package) / p.relative_to(directory): p for p in directory.rglob('*') if p.is_file()})
if not roles or set(payload.glob('*.bundle')) != {payload / f'{role}.bundle' for role in roles}:
    raise SystemExit('Packaged role directories differ from their sources')
signature_metadata = {
    pathlib.Path('_CodeSignature') / name
    for name in ('CodeResources', 'CodeRequirements', 'CodeDirectory', 'CodeSignature')
}
actual = {
    p.relative_to(payload): p for p in payload.rglob('*')
    if p.is_file() and p.name != 'Info.plist' and p.relative_to(payload) not in signature_metadata
}
if set(expected) != set(actual):
    raise SystemExit(f'Agent asset mismatch: missing={set(expected)-set(actual)}, stale={set(actual)-set(expected)}')
for path, original in expected.items():
    if original.read_bytes() != actual[path].read_bytes():
        raise SystemExit(f'Stale Agent asset: {path}')
keyword_assets = {
    pathlib.Path('SpeechPerception.bundle/ZipformerKeywords.json'),
    pathlib.Path('Assistant.bundle/Input/InterruptionKeywords.json'),
}
if not keyword_assets.issubset(expected):
    raise SystemExit(f'Missing speech keyword assets: {keyword_assets - expected.keys()}')
for path, original in expected.items():
    if '.zh-Hans.' in path.name or path in keyword_assets:
        continue
    if path.suffix not in ('.json', '.md') or path.name in ('Agent.json',):
        continue
    translated = path.with_name(f'{path.stem}.zh-Hans{path.suffix}')
    if translated not in expected:
        raise SystemExit(f'Missing Simplified Chinese prompt: {path}')
    if path.suffix == '.md':
        continue
    source_templates = json.loads(original.read_text()).get('templates')
    if source_templates is None:  # Some JSON assets hold structured data rather than prompt templates.
        continue
    translated_templates = json.loads(expected[translated].read_text())['templates']
    if source_templates.keys() != translated_templates.keys():
        raise SystemExit(f'Template key mismatch: {path}')
    for key, template in source_templates.items():
        placeholders = r'\{\{([A-Za-z0-9_.]+)\}\}'
        if set(re.findall(placeholders, template)) != set(re.findall(placeholders, translated_templates[key])):
            raise SystemExit(f'Template placeholder mismatch: {path}:{key}')
for role in sorted(roles):
    config = payload / f'{role}.bundle/Agent.json'
    metadata = json.loads(config.read_text())
    if metadata.get('id') != role[0].lower() + role[1:]:
        raise SystemExit(f'Unexpected role identity: {config}')
    if set(metadata) != {'version', 'id', 'category', 'channels', 'actions'} or metadata['version'] != 17:
        raise SystemExit(f'Unexpected role configuration fields or version: {config}')
    for name in ('Description.md', 'Description.zh-Hans.md'):
        description = config.with_name(name)
        text = description.read_text(encoding='utf-8').strip()
        if not text or len(text.encode('utf-8')) > 2048:
            raise SystemExit(f'Invalid public description: {description}')
for name in ('Input/InputProtocol.json', 'Input/InputDecision.json', 'Prompts.json', 'Instructions.md',
             'OutputProtocol.md', 'CommunicationContext.json', 'ExecutionFeedback.json', 'Delegation.json', 'StateMedia.json'):
    if not (payload / 'Assistant.bundle' / name).is_file():
        raise SystemExit(f'Missing Assistant prompt resource: {name}')
writer = payload / 'Writer.bundle'
for name in ('Instructions.md', 'Prompts.json', 'ContentPrompts.json', 'Recovery.json', 'WorkspaceFeedback.json'):
    if not (writer / name).is_file():
        raise SystemExit(f'Missing Writer prompt resource: {name}')
for name in ('ControlContext.json', 'ContentContext.json', 'ContentInstructions.md'):
    if (writer / name).exists():
        raise SystemExit(f'Retired Writer prompt remains packaged: {name}')
# Action translations are owned and packaged by the Actions target.
action_source = root / 'MobileHarness/Actions/Apps'
action_bundle = app / 'HarnessKit_Actions.bundle'
import plistlib
import runpy
catalogs = [*action_source.rglob('Resources/*.xcstrings'), *(action_source.parent / 'System/Resources').glob('*.xcstrings')]
expected_tables = runpy.run_path(str(root / 'scripts/resources/package-action-docs.py'))['tables'](catalogs)
documentation = action_bundle / 'ActionDocumentation.bundle'
actual_tables = {file.relative_to(documentation): plistlib.loads(file.read_bytes())
                 for file in documentation.glob('*.lproj/*.strings')}
if not expected_tables or actual_tables != expected_tables:
    raise SystemExit('Packaged Action documentation differs from its source catalogs')
print(f'Verified {len(actual_tables)} localized Action documentation tables.')
for owner in ('ModelKit',):
    if (app / f'HarnessKit_{owner}.bundle').exists():
        raise SystemExit(f'Retired {owner} prompt bundle remains packaged')
if list(app.rglob('FunctionTokenPrompts.json')):
    raise SystemExit('Retired Core protocol resource remains packaged')
if list(app.rglob('FunctionMetadata.json')):
    raise SystemExit('Retired centralized function metadata remains packaged')
print(f'Final app Agent resources verified: {len(expected)} assets across {len(roles)} role packages.')
