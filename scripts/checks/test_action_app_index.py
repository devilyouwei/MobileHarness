"""Source-index checks that run without compiling the Actions target."""
import json
from pathlib import Path
import re
import runpy
from tempfile import TemporaryDirectory
import unittest


generate = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'resources/index-action-apps.py'))['generate']


class ActionAppIndexTests(unittest.TestCase):
    def test_qualified_node_namespaces_are_stable_and_unique(self):
        root = self.put('Speech.swift', '@Node(path: "Speech", doc: "Speech")\npublic final class SpeechRoot {}')
        child = self.put('Playback.swift', '@Node(path: "Speech.Playback", doc: "Speech.Playback")\npublic final class Player {}')
        code = generate(self.tree, [root, child])
        self.assertEqual(code, generate(self.tree, [child, root]))
        self.assertIn('extension SpeechRoot.Requests { public typealias Playback = Player.Requests }', code)
        self.assertIn('SpeechRoot.Requests.path: SpeechRoot.Requests.self', code)
        self.assertIn('Player.Requests.path: Player.Requests.self', code)
        with self.assertRaisesRegex(ValueError, 'Missing Node parent'):
            generate(self.tree, [child])
        self.put('Duplicate.swift', child.read_text())
        with self.assertRaisesRegex(ValueError, 'duplicate Node'):
            generate(self.tree)

    def test_system_root_and_shortcuts_share_the_original_namespaces(self):
        self.put('System.swift', '@Node(path: "", doc: "System")\npublic final class Root {}')
        self.put('Speech.swift', '@Node(path: "Speech", doc: "Speech")\npublic final class Voice {}')
        self.put('Editor.swift', '@Node(path: "Editor", doc: "Editor")\npublic final class EditorRoot {}')
        self.put('Files.swift', '@Node(path: "Editor.Files", doc: "Editor.Files")\npublic final class FilesNode {}')
        self.put('AgentTask.swift', '@Node(path: "AgentTask", doc: "AgentTask")\npublic final class Tasks {}')
        code = generate(self.tree)
        self.assertIn('public typealias System = Root.Requests', code)
        self.assertIn('extension System { public typealias AgentTask = Tasks.Requests }', code)
        self.assertIn('extension System { public typealias Speech = Voice.Requests }', code)
        self.assertIn('public typealias Speech = System.Speech', code)
        self.assertIn('public typealias Editor = System.Editor', code)
        self.assertIn('public typealias AgentTask = System.AgentTask', code)
        self.assertIn('extension EditorRoot.Requests { public typealias Files = FilesNode.Requests }', code)
        self.assertNotRegex(code, r'(?m)^public typealias (Task|Files) =')
        self.assertNotIn('enum Nodes', code)
        self.assertNotIn('System.System', code)
        self.put('Task.swift', '@Node(path: "Task", doc: "Task")\npublic final class UnsafeName {}')
        with self.assertRaisesRegex(ValueError, 'Reserved Swift Task'):
            generate(self.tree)

    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tree = Path(temp.name) / 'Tree'
        self.tree.mkdir()

    def put(self, name, body):
        file = self.tree / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(body, encoding='utf-8')
        return file

    def test_moving_sources_and_guides_preserves_the_index(self):
        entry = self.put('Album/AlbumActionApp.swift', '')
        guide = self.put('Album/Window/Instructions.en.md', '<!-- path: Album.Window -->\nOpen the window.\n')
        before = generate(self.tree)
        entry.rename(self.tree / entry.name)
        guide.rename(self.put('Shared guides/en/Instructions.en.md', ''))
        self.put('Assets/Album.bundle/IgnoredActionApp.swift', '')
        self.assertEqual(generate(self.tree), before)
        self.assertIn('[AlbumActionApp.self]', before)
        self.assertIn('"Album.Window": ["en": "Open the window.\\n"]', before)
        self.assertNotIn('<!--', before)

    def test_duplicate_scopes_and_entry_types_report_errors(self):
        self.put('One/Instructions.en.md', '<!-- path: Album.Window -->\nFirst')
        self.put('Two/Resources/Instructions.en.md', '<!-- path: Album.Window -->\nSecond')
        with self.assertRaisesRegex(ValueError, 'Duplicate instructions'):
            generate(self.tree)
        (self.tree / 'Two/Resources/Instructions.en.md').unlink()
        for name in ['One', 'Two']:
            self.put(name + '/AlbumActionApp.swift', '')
        with self.assertRaisesRegex(ValueError, 'duplicate app entry'):
            generate(self.tree)

    def test_unknown_or_malformed_workflow_references_fail_indexing(self):
        guide = self.put('Notes/Resources/Instructions.en.md', '<!-- path: Notes -->\n# Read\n[[Notes.missing]]')
        with self.assertRaisesRegex(ValueError, 'Notes.missing'):
            generate(self.tree)
        guide.write_text('<!-- path: Notes -->\n# Read\n[[Notes.read')
        with self.assertRaisesRegex(ValueError, 'Invalid workflow references'):
            generate(self.tree)

    def test_only_system_can_supply_the_root_guide(self):
        guide = self.put('Notes/Instructions.en.md', '<!-- path:  -->\nGuide')
        with self.assertRaisesRegex(ValueError, 'root workflow'):
            generate(self.tree)
        guide.unlink()
        self.put('Resources/Instructions.en.md', '<!-- path:  -->\nRoot guide')
        self.assertIn('"": ["en": "Root guide"]', generate(self.tree))

    def test_system_entry_is_bound_separately_from_child_apps(self):
        root = self.put('SystemActionApp.swift', '')
        child = self.put('Album/AlbumActionApp.swift', '')
        index = generate(self.tree, [root, child])
        self.assertEqual(index, generate(self.tree))
        self.assertIn('[AlbumActionApp.self]', index)
        self.put('Album/SystemActionApp.swift', '')
        with self.assertRaisesRegex(ValueError, 'duplicate app entry'):
            generate(self.tree)

    def test_self_contained_document_app_add_edit_and_remove(self):
        fixture = Path(__file__).resolve().parents[2] / 'Tests/Actions/Contracts/NotesActionApp.swift'
        original = generate(self.tree)
        app = self.put('Notes/NotesActionApp.swift', fixture.read_text())
        guides = [self.put(f'Notes/Resources/Instructions.{language}.md',
                           '<!-- path: Notes.Document -->\n' + body)
                  for language, body in [('en', 'Append.'), ('zh-Hans', '添加。')]]
        indexed = generate(self.tree)
        self.assertEqual(indexed.count('NotesActionApp.self'), 1)
        self.assertIn('"Notes.Document": ["en": "Append.", "zh-Hans": "添加。"]', indexed)
        guides[0].write_text('<!-- path: Notes.Document -->\nRead the current length.')
        self.assertIn('Read the current length.', generate(self.tree))
        for source in [app, *guides]:
            source.unlink()
        self.assertEqual(generate(self.tree), original)

    def test_malformed_scope_reports_the_source(self):
        self.put('Notes/Instructions.en.md', '<!-- path: Album..Window -->\nGuide')
        with self.assertRaisesRegex(ValueError, 'Notes/Instructions.en.md'):
            generate(self.tree)

    def test_language_variants_are_indexed_without_a_required_guide(self):
        self.put('Notes/NotesActionApp.swift', '')
        self.assertNotIn('"Notes":', generate(self.tree))
        for language, body in [('en', 'Read a note.'), ('zh-Hans', '读取笔记。')]:
            self.put(f'Notes/Resources/Instructions.{language}.md', '<!-- path: Notes -->\n' + body)
        index = generate(self.tree)
        self.assertIn('"en": "Read a note."', index)
        self.assertIn('"zh-Hans": "读取笔记。"', index)

    def test_shell_prompts_are_indexed_by_name_and_language(self):
        prompt = self.put('Shell/ShellPrompt.en.md', '# Scheduling\n')
        translated = self.put('Shell/ShellPrompt.zh-Hans.md', '# 调度\n')
        index = generate(self.tree, [], [prompt, translated])
        self.assertIn('"Shell": ["en": "# Scheduling\\n", "zh-Hans": "# 调度\\n"]', index)
        with self.assertRaisesRegex(ValueError, 'Duplicate prompt'):
            generate(self.tree, [], [prompt, prompt])
        with self.assertRaisesRegex(ValueError, 'Empty prompt'):
            generate(self.tree, [], [self.put('Shell/EmptyPrompt.en.md', ' \n')])

    def test_unsuffixed_and_empty_guides_are_rejected(self):
        self.put('Notes/Resources/Instructions.md', '<!-- path: Notes -->\nGuide')
        with self.assertRaisesRegex(ValueError, 'Invalid instruction filename'):
            generate(self.tree)
        (self.tree / 'Notes/Resources/Instructions.md').unlink()
        self.put('Notes/Resources/Instructions.en.md', '<!-- path: Notes -->\n  \n')
        with self.assertRaisesRegex(ValueError, 'Empty instructions'):
            generate(self.tree)


class ActionDocumentationTests(unittest.TestCase):
    def test_shipped_nodes_have_unique_addresses_and_localized_discovery_docs(self):
        actions = Path(__file__).resolve().parents[2] / 'MobileHarness/Actions'
        catalogs = {p.stem: json.loads(p.read_text()) for p in actions.rglob('*.xcstrings')}
        paths = set()
        for source in (actions / 'Tree').rglob('*.swift'):
            for args in re.findall(r'@Node\(([^)]*)\)', source.read_text()):
                with self.subTest(source=source, args=args):
                    match = re.fullmatch(r'\s*path:\s*"([\w.-]*)",\s*doc:\s*"([\w.-]+)"\s*', args)
                    self.assertIsNotNone(match)
                    path, table = match.groups()
                    self.assertNotIn(path, paths)
                    paths.add(path)
                    localized = catalogs[table]['strings']['summary' if not path else path + '.summary']['localizations']
                    for language in ('en', 'zh-Hans'):
                        self.assertTrue(localized[language]['stringUnit']['value'].strip())
        self.assertIn('', paths)
        for path in paths:
            if '.' in path:
                self.assertIn(path.rsplit('.', 1)[0], paths)

    def test_bilingual_catalog_and_missing_translation(self):
        package = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'resources/package-action-docs.py'))
        with TemporaryDirectory() as temporary:
            file = Path(temporary) / 'System.xcstrings'
            variants = {lang: {'stringUnit': {'value': value}} for lang, value in [('en', 'Wait'), ('zh-Hans', '等待')]}
            catalog = {'sourceLanguage': 'en', 'version': '1.0', 'strings': {'wait.doc': {'localizations': variants}}}
            file.write_text(json.dumps(catalog))
            result = package['tables']([file])
            self.assertEqual(result[Path('zh-Hans.lproj/System.strings')], {'wait.doc': '等待'})
            with self.assertRaisesRegex(ValueError, 'duplicate localization table'):
                package['tables']([file, file])
            del variants['zh-Hans']
            file.write_text(json.dumps(catalog))
            with self.assertRaisesRegex(ValueError, 'missing zh-Hans for wait.doc'):
                package['tables']([file])


class AppInterfaceTests(unittest.TestCase):
    def test_nodes_document_members_at_their_declared_paths(self):
        actions = Path(__file__).resolve().parents[2] / 'MobileHarness/Actions'
        catalogs = {p.stem: json.loads(p.read_text())['strings'] for p in actions.rglob('*.xcstrings')}
        addresses = set()
        for source in (actions / 'Tree').rglob('*.swift'):
            text = source.read_text()
            match = re.search(r'@Node\(path: "([^"]*)", doc: "([^"]+)"', text)
            members = re.findall(r'@(?:Action|State)\(\s*name: "([^"]+)"', text)
            if not match:
                self.assertFalse(members, source)
                continue
            node, table = match.groups()
            module = node.partition('.')[2]
            for member in members:
                with self.subTest(node=node, member=member):
                    self.assertNotIn('.', member)
                    address = '.'.join(filter(None, (node, member)))
                    self.assertNotIn(address, addresses)
                    addresses.add(address)
                    key = '.'.join(filter(None, (module, member, 'doc')))
                    self.assertIn(key, catalogs[table])

    def test_workspace_settings_and_album_keep_business_entry_points(self):
        root = Path(__file__).resolve().parents[2] / 'MobileHarness/Actions/Tree'
        index = generate(root)
        for scope in ('Editor.Files', 'Settings.Bluetooth'):
            self.assertIn('"' + scope + '":', index)
        self.assertNotIn('"Album.Window":', index)
        self.assertNotIn('BluetoothActionApp.self', index)

    def test_settings_children_keep_model_resources_in_one_node(self):
        settings = Path(__file__).resolve().parents[2] / 'MobileHarness/Actions/Tree/Settings'
        sources = [source.read_text() for source in settings.rglob('*.swift')]
        nodes = dict(re.findall(r'@Node\(path: "([^"]+)", doc: "([^"]+)"', '\n'.join(sources)))
        for child in ('Bluetooth', 'Models', 'Provider'):
            self.assertIn('Settings.' + child, nodes)
        self.assertFalse(any(path.startswith('Settings.Models.') for path in nodes))
        for name in ('Models.inventory.doc', 'Provider.confirmed.doc'):
            table = settings / name.split('.')[0] / 'Resources' / ('Settings.' + name.split('.')[0] + '.xcstrings')
            self.assertIn(name, json.loads(table.read_text())['strings'])


def swift_arguments(text, opening):
    """Read one annotation/initializer argument list without compiling Swift."""
    depth, quoted, escaped = 0, False, False
    for index in range(opening, len(text)):
        char = text[index]
        if quoted:
            if escaped:
                escaped = False
            elif char == '\\':
                escaped = True
            elif char == '"':
                quoted = False
        elif char == '"':
            quoted = True
        elif char == '(':
            depth += 1
        elif char == ')':
            depth -= 1
            if depth == 0:
                return text[opening + 1:index]
    raise ValueError('Unclosed Swift argument list')


class NodeResourceAndGuideTests(unittest.TestCase):
    actions = Path(__file__).resolve().parents[2] / 'MobileHarness/Actions'

    def nodes(self):
        for source in (self.actions / 'Tree').rglob('*.swift'):
            text = source.read_text()
            match = re.search(r'@Node\(path: "([^"]*)", doc: "([^"]+)"', text)
            if match:
                yield source, match[1], match[2], text

    def test_each_node_owns_its_catalog_and_optional_bilingual_guides(self):
        catalogs = {p.stem: p for p in self.actions.rglob('*.xcstrings')}
        used_catalogs, used_guides = set(), set()
        for source, path, table, text in self.nodes():
            catalog = catalogs[table]
            resources = catalog.parent
            owner = (self.actions / 'Tree').joinpath(*path.split('.'))
            # The enrollment editor has a private host directory outside the installed System tree.
            if path == 'Speech.WakeName':
                owner = self.actions / 'Tree/Speech/Detection'
                self.assertEqual(source, owner / 'WakeNameProfile.swift')
                self.assertEqual(table, path)
                actions = [swift_arguments(text, m.end() - 1) for m in re.finditer(r'@Action\(', text)]
                self.assertTrue(actions)
                for declaration in actions:
                    self.assertIn('native: true', declaration)
                entries = json.loads(catalog.read_text())['strings']
                for name in re.findall(r'@(?:Action|State)\(name: "([^"]+)"', text):
                    translations = entries[f'WakeName.{name}.doc']['localizations']
                    for language in ('en', 'zh-Hans'):
                        self.assertTrue(translations[language]['stringUnit']['value'].strip())
            self.assertEqual(source.parent, owner)
            self.assertEqual(resources, owner / 'Resources')
            self.assertTrue(catalog.is_file(), catalog)
            self.assertNotIn(catalog, used_catalogs)
            used_catalogs.add(catalog)
            keys = json.loads(catalog.read_text())['strings']
            # A parent's table must not retain another Node's atomic member documentation.
            if path in ('Editor', 'Settings'):
                prefix = 'Files.' if path == 'Editor' else 'Bluetooth.'
                self.assertFalse(any(key.startswith(prefix) for key in keys), catalog)
            guides = [guide for guide in resources.glob('Instructions*.md')
                      if guide.read_text().splitlines()[0] == '<!-- path: ' + path + ' -->']
            if guides:
                self.assertEqual({p.name for p in guides}, {'Instructions.en.md', 'Instructions.zh-Hans.md'})
                for guide in guides:
                    self.assertEqual(guide.read_text().splitlines()[0], '<!-- path: ' + path + ' -->')
                    used_guides.add(guide)
        self.assertEqual(used_catalogs, set(self.actions.rglob('*.xcstrings')))
        self.assertEqual(used_guides, set(self.actions.rglob('Instructions*.md')))

    def test_workflow_scenarios_match_exposed_actions_and_parameter_contracts(self):
        declarations = {}
        nodes = list(self.nodes())
        paths = {path for _, path, _, _ in nodes}
        for source, path, table, text in nodes:
            for match in re.finditer(r'@Action\(', text):
                args = swift_arguments(text, match.end() - 1)
                name = re.search(r'name: "([^"]+)"', args)[1]
                canonical = (path + '.' if path else '') + name
                parameters = {}
                if 'parameters:' in args:
                    for parameter in re.finditer(r'\.init\(\s*"([^"]+)"', args.split('parameters:', 1)[1]):
                        entry = swift_arguments(args.split('parameters:', 1)[1], parameter.start() + 5)
                        parameters[parameter[1]] = {
                            'required': not re.search(r'required:\s*false', entry),
                            'type': kind[1] if (kind := re.search(r'type:\s*\.(\w+)', entry)) else None,
                            'values': re.search(r'values:\s*\[([^]]*)\]', entry),
                        }
                else:
                    signature = text.index('(', text.index('func ', match.end() + len(args)))
                    types = {'String': 'string', 'Int': 'integer', 'Double': 'number', 'Bool': 'boolean'}
                    for field in swift_arguments(text, signature).split(','):
                        scalar = re.fullmatch(r'\s*(\w+)(?:\s+(\w+))?\s*:\s*(String|Int|Double|Bool)(\??)\s*', field)
                        if scalar:
                            label, local, kind, optional = scalar.groups()
                            key = local if label == '_' else label
                            parameters[key] = {'required': not optional, 'type': types[kind], 'values': None}
                declarations[canonical] = (parameters, 'start:' in args and 'end:' in args)
        guide_shapes = {}
        for guide in self.actions.rglob('Instructions*.md'):
            header, body = guide.read_text().split('\n', 1)
            sections = re.split(r'^# .+?$', body, flags=re.M)[1:]
            self.assertTrue(sections, guide)
            shape = []
            for section in sections:
                self.assertNotIn('```xml', section)
                tags = re.findall(r'</?([\w.-]+)(?:\s|/?>)', section)
                self.assertFalse(set(tags) & declarations.keys(), (guide, tags))
                refs = re.findall(r'\[\[([\w.]+)\]\](?:\(([^()\n]*)\))?', section)
                self.assertTrue(refs, guide)
                calls = []
                for path, example in refs:
                    self.assertIn(path, declarations, guide)
                    keys = re.findall(r'(\w+)\s*=', example)
                    self.assertLessEqual(set(keys), set(declarations[path][0]), (guide, path))
                    calls.append((path, tuple(keys)))
                shape.append(calls)
            guide_shapes.setdefault(header, []).append(shape)
        for scope, variants in guide_shapes.items():
            self.assertEqual(len(variants), 2, scope)
            self.assertEqual(variants[0], variants[1], scope)


class PublicStateOwnershipTests(unittest.TestCase):
    def test_only_actions_declares_public_state_metadata(self):
        root = Path(__file__).resolve().parents[2] / 'MobileHarness'
        retired = (
            'ActionsStateSnapshot', 'AgentStateSnapshot', 'GatewayStateSnapshot', 'ModelStateSnapshot',
            'PlatformStateSnapshot', 'StorageStateSnapshot', 'UIStateSnapshot', 'ApplicationStateInspection',
            'AgentStateBindings', 'PlatformStateReading', 'PlatformStateSource', 'NativeStateCollection',
            'NexArmBluetoothState',
        )
        for source in root.rglob('*.swift'):
            with self.subTest(source=source.relative_to(root)):
                text = source.read_text()
                for name in retired:
                    self.assertNotRegex(text, r'\b' + name + r'\b')
                if not source.is_relative_to(root / 'Actions'):
                    self.assertNotRegex(text, r'@(?:Node|Action|State)\s*\(\s*(?:name|path|fields):')
                    self.assertNotRegex(text, r'func stateReaders\s*\(')


if __name__ == '__main__':
    unittest.main()
