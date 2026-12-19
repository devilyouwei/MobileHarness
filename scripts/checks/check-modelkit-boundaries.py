#!/usr/bin/env python3
"""Validate the project's ModelKit source and target dependency boundary."""
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
KIT = ROOT / 'MobileHarness/ModelKit'
FORBIDDEN = {'Storage', 'StorageFiles', 'StorageCore', 'StorageDatabase', 'AppStorage', 'FactoryKit', 'StorageTasks', 'StorageMedia', 'StorageDevices', 'StorageSQLite', 'AgentCore', 'Agents', 'Gateway', 'StorageCore', 'StorageChat', 'Actions', 'Tools', 'PlatformKit', 'SwiftUI', 'UIKit', 'HarnessKit', 'UI', 'AppWorkflows', 'BehaviorAssembly', 'Types'}
SYSTEM_MODULES = {
    'Foundation', 'Synchronization', 'CoreFoundation', 'Darwin', 'os', 'OSLog',
    'FoundationModels', 'AVFAudio', 'Speech', 'CoreVideo', 'CoreML', 'CoreAI', 'Metal',
    'Accelerate', 'Vision', 'ImageIO', 'Compression', 'CryptoKit',
}
THIRD_PARTY_PRODUCTS = {
    'ModelKitD3': {'Tokenizers': 'swift-transformers'},
    'ModelKitGemma4': {'CoreAILM': 'coreai-models', 'Tokenizers': 'swift-transformers'},
    'ModelKitNemotron': {'FluidAudio': 'fluidaudio'},
    'ModelKitKokoro': {'FluidAudio': 'fluidaudio'},
    'ModelKitHub': {'HuggingFace': 'swift-huggingface'},
}
THIRD_PARTY_IMPORTS = {
    'ModelKitD3': {'Tokenizers'},
    'ModelKitGemma4': {'CoreAILanguageModels', 'Tokenizers'},
    'ModelKitNemotron': {'FluidAudio'}, 'ModelKitKokoro': {'FluidAudio'},
    'ModelKitHub': {'HuggingFace'},
}


def imported_modules(content):
    return set(re.findall(r'^\s*(?:@\w+\s+)?import\s+(?:(?:class|struct|enum|protocol|func|var|let|typealias)\s+)?(\w+)', content, re.M))


errors = []
source_root = ROOT / 'MobileHarness'
for module in ('Actions', 'Agents', 'App', 'Gateway', 'ModelKit', 'PlatformKit', 'Storage', 'UI'):
    module_root = source_root / module
    for folder, directories, files in os.walk(module_root):
        directories[:] = [name for name in directories if not name.startswith('.')]
        path = Path(folder)
        if 'README.md' in files:
            continue
        # Static resource trees are documented by their owning App or role.
        if module == 'Actions' and (module_root / 'Resources') in (path, *path.parents):
            continue
        if module == 'Agents' and any(
                folder.name == 'Resources' and folder.parent.parent == module_root
                for folder in (path, *path.parents)):
            continue
        if module == 'Actions' and any(
                (module_root / 'Tree' in folder.parents)
                and folder.name == 'Resources' for folder in (path, *path.parents)):
            continue
        parent_readme = path.parent / 'README.md'
        if path != module_root and not directories and parent_readme.is_file():
            directory_link = rf'\]\((?:\./)?{re.escape(path.name)}/\)'
            if re.search(directory_link, parent_readme.read_text()):
                continue
        errors.append(f'Missing directory documentation: {path.relative_to(ROOT)}')

for folder, directories, files in os.walk(KIT):
    directories[:] = [d for d in directories if not d.startswith('.')]
    path = Path(folder)
    for name in files:
        if not name.endswith('.swift'):
            continue
        source = path / name
        for module in re.findall(r'\bimport\s+(?:(?:class|struct|enum|protocol|func|var|let|typealias)\s+)?(\w+)', source.read_text()):
            if module in FORBIDDEN:
                errors.append(f'Business import {module}: {source.relative_to(ROOT)}')
if (KIT / 'Package.swift').exists() or (KIT / 'Tests').exists():
    errors.append('ModelKit must use the root project package and root Tests directory')
# Manifest inspection needs no dependency resolution or the application's active build cache.
with tempfile.TemporaryDirectory(prefix='modelkit-boundary-') as scratch:
    package = json.loads(subprocess.check_output(
        ['swift', 'package', '--scratch-path', scratch, 'dump-package'], cwd=ROOT))
for target in package['targets']:
    if not target['name'].startswith('ModelKit') or target['type'] != 'regular':
        continue
    dependencies = target.get('dependencies', [])
    if target['name'] == 'ModelKit' and dependencies:
        errors.append('The base ModelKit target must have no project/product dependencies')
    for dependency in dependencies:
        kind, values = next(iter(dependency.items()))
        name = values[0]
        if kind in ('byName', 'target') and not name.startswith('ModelKit'):
            errors.append(f"{target['name']} depends on external project target {name}")
        if kind == 'product':
            expected_package = THIRD_PARTY_PRODUCTS.get(target['name'], {}).get(name)
            actual_package = values[1].lower() if values[1] else None
            if expected_package is None or actual_package != expected_package:
                errors.append(f"Third-party dependency outside its owner/package: {target['name']} -> {name} ({actual_package})")
        elif kind not in {'byName', 'target'}:
            errors.append(f"Unsupported ModelKit dependency kind: {target['name']} -> {kind}")
        if name in FORBIDDEN:
            errors.append(f"Forbidden target dependency: {target['name']} -> {name}")
    if target['name'] == 'ModelKitRuntime':
        names = [next(iter(d.values()))[0] for d in dependencies]
        if names != ['ModelKit']:
            errors.append('ModelKitRuntime must depend only on ModelKit')
hub_target = next(t for t in package['targets'] if t['name'] == 'ModelKitHub')
if {next(iter(d.values()))[0] for d in hub_target['dependencies']} != {'ModelKitRuntime', 'HuggingFace'}:
    errors.append('ModelKitHub must depend only on Management contracts and the concrete Hub SDK')
# Shared directory grouping must not erase compilation or domain ownership.
model_targets = {t['name']: t for t in package['targets'] if t['name'].startswith('ModelKit') and t['type'] == 'regular'}
all_targets = {t['name']: t for t in package['targets']}

external_project_targets = set(all_targets) - set(model_targets)
remote_packages = {
    dependency['sourceControl'][0]['identity'].lower()
    for dependency in package['dependencies'] if 'sourceControl' in dependency
}
for name, target in model_targets.items():
    if not (ROOT / target['path']).resolve().is_relative_to(KIT.resolve()):
        errors.append(f'ModelKit target sources outside SDK: {name}')
    for dependency in target.get('dependencies', []):
        kind, values = next(iter(dependency.items()))
        if kind == 'product' and (not values[1] or values[1].lower() not in remote_packages):
            errors.append(f'ModelKit product must come from a declared remote package: {name} -> {values[0]}')

# Check every production target and SDK product, even if a future intermediate target
# has a ModelKit-looking name. Host product bundling creates no reverse SDK dependency.
def audit_sdk_closure(root_name, roots):
    pending = list(roots)
    visited = set()
    while pending:
        name = pending.pop()
        if name in visited:
            continue
        visited.add(name)
        if name not in model_targets:
            errors.append(f'SDK dependency reaches non-ModelKit target: {root_name} -> {name}')
            continue
        for dependency in model_targets[name].get('dependencies', []):
            kind, values = next(iter(dependency.items()))
            if kind in {'byName', 'target'}:
                pending.append(values[0])


for name in model_targets:
    audit_sdk_closure(name, [name])
for product in package['products']:
    if product['name'].startswith('ModelKit'):
        audit_sdk_closure(product['name'], product['targets'])
# Every implementation target has an explicit layer; providers must never import each other.
expected_model_dependencies = {
    'ModelKit': set(), 'ModelKitRuntime': {'ModelKit'},
    'ModelKitDefaults': {'ModelKit', 'ModelKitRuntime', 'ModelKitHub', 'ModelKitNemotron', 'ModelKitSilero', 'ModelKitDeepFilterNet3', 'ModelKitZipformer', 'ModelKitSmartTurn',
        'ModelKitMossNano', 'ModelKitKokoro', 'ModelKitGemma4', 'ModelKitYOLOPose', 'ModelKitOpenAI', 'ModelKitAppleSpeech', 'ModelKitEnergy', 'ModelKitD3', 'ModelKitAppleLLM', 'ModelKitRetinaFace', 'ModelKitMediaPipeHand'},
    'ModelKitHub': {'ModelKitRuntime'},
    'ModelKitCoreAI': set(), 'ModelKitCoreML': set(),
    'ModelKitD3': {'ModelKit', 'ModelKitCoreAI'},
    'ModelKitAppleSpeech': {'ModelKit'}, 'ModelKitEnergy': {'ModelKit'},
    'ModelKitNemotron': {'ModelKit'}, 'ModelKitKokoro': {'ModelKit'}, 'ModelKitMossNano': {'ModelKit'},
    'ModelKitGemma4': {'ModelKit'}, 'ModelKitOpenAI': {'ModelKit'}, 'ModelKitAppleLLM': {'ModelKit'},
    'ModelKitDeepFilterNet3': {'ModelKit', 'ModelKitCoreML'},
    'ModelKitZipformer': {'ModelKit', 'ModelKitCoreML'},
    'ModelKitSmartTurn': {'ModelKit', 'ModelKitCoreML'},
    'ModelKitRetinaFace': {'ModelKit', 'ModelKitCoreML'}, 'ModelKitMediaPipeHand': {'ModelKit', 'ModelKitCoreML'},
    'ModelKitSilero': {'ModelKit', 'ModelKitCoreML'}, 'ModelKitYOLOPose': {'ModelKit', 'ModelKitCoreML'},
}
if set(model_targets) != set(expected_model_dependencies):
    errors.append('Every ModelKit target requires an explicit foundation/shared/assembly/provider classification')
for name, target in model_targets.items():
    project_dependencies = {
        next(iter(d.values()))[0] for d in target.get('dependencies', [])
        if next(iter(d)) in {'byName', 'target'}
    }
    if project_dependencies != expected_model_dependencies.get(name):
        errors.append(f'ModelKit layer dependency mismatch: {name} -> {project_dependencies}')
owners = {}
for name, target in model_targets.items():
    base = ROOT / target['path']
    excluded = [base / path for path in target.get('exclude', [])]
    sources = target.get('sources') or ['.']
    for relative in sources:
        path = base / relative
        candidates = [path] if path.is_file() else path.rglob('*.swift')
        for source in candidates:
            if source.suffix != '.swift' or any(source == path or path in source.parents for path in excluded):
                continue
            if not source.resolve().is_relative_to(KIT.resolve()):
                errors.append(f'ModelKit source outside SDK: {source}')
            previous = owners.setdefault(source, name)
            if previous != name:
                errors.append(f'Duplicate ModelKit source ownership: {source.relative_to(ROOT)} ({previous}, {name})')
for source in KIT.rglob('*.swift'):
    if source not in owners:
        errors.append(f'Unowned ModelKit source: {source.relative_to(ROOT)}')
for name, path in (('ModelKitRuntime', 'MobileHarness/ModelKit/Support'), ('ModelKitDefaults', 'MobileHarness/ModelKit')):
    if model_targets[name]['path'] != path or not model_targets[name].get('sources'):
        errors.append(f'{name} requires an explicit source list at {path}')
for source, name in owners.items():
    imports = imported_modules(source.read_text())
    permitted = expected_model_dependencies.get(name, set()) | {name}
    for module in imports & external_project_targets:
        errors.append(f'External project import {module}: {source.relative_to(ROOT)}')
    for module in imports - permitted - SYSTEM_MODULES - THIRD_PARTY_IMPORTS.get(name, set()):
        errors.append(f'Unapproved SDK import {module}: {source.relative_to(ROOT)}')
    if {i for i in imports if i.startswith('ModelKit')} - permitted:
        errors.append(f'ModelKit source imports outside its layer: {source.relative_to(ROOT)}')
    if name == 'ModelKitRuntime' and any(i.startswith('ModelKit') and i != 'ModelKit' for i in imports):
        errors.append(f'Concrete/default dependency in Runtime: {source.relative_to(ROOT)}')
    if KIT / 'Support/Core' in source.parents and imports - {'Foundation', 'Synchronization', 'CoreVideo'}:
        errors.append(f'Non-neutral Core dependency: {source.relative_to(ROOT)}')
for source in (KIT / 'Support/Core').glob('*.swift'):
    content = source.read_text()
    if re.search(r'\b(?:conversationID|ModelState|ProvidedCapability|ModelManager|ModelID)\b', content):
        errors.append(f'Business/management identity in Core: {source.relative_to(ROOT)}')
    if re.search(r'guard (?:active|waiters) < \d+', content):
        errors.append(f'Hardcoded runtime loading policy in Core: {source.relative_to(ROOT)}')
# Typecheck Core alone: same-target capability declarations must not hide a reverse dependency.
core_sources = sorted(str(source) for source in (KIT / 'Support/Core').glob('*.swift'))
core_sources.append(str(KIT / 'ModelFailure.swift'))
try:
    subprocess.run(['swiftc', '-swift-version', '6', '-parse-as-library', '-typecheck',
        '-module-name', 'ModelKitCoreBoundary', *core_sources], cwd=ROOT, check=True)
except subprocess.CalledProcessError:
    errors.append('Core must typecheck without domain contracts, Management or provider sources')

for source in (KIT / 'Support/Backends').rglob('*.swift'):
    if re.search(r'\b(?:Gemma|GemmaResponseText|LocalNemotronEngine|LocalKokoroEngine|LocalMossEngine|PoseTensorReader|YOLOImageGraph)\b|gemma4_|YOLO26|\[1, 300, 57\]', source.read_text()):
        errors.append(f'Model-specific implementation in generic backend: {source.relative_to(ROOT)}')
for name in ('ModelKitFluidAudio', 'ModelKitMossCoreML'):
    if name in model_targets:
        errors.append(f'Retired mixed-model target: {name}')
for relative in ('Core', 'Backends', 'Management', 'Defaults', 'Speech/Shared'):
    if (KIT / relative).exists():
        errors.append(f'Retired ModelKit directory: {relative}')
for source in KIT.rglob('*.swift'):
    if re.search(r'\b(?:GenerationControl|MossCancellation|KokoroCancellation)\b', source.read_text()):
        errors.append(f'Duplicate worker cancellation implementation: {source.relative_to(ROOT)}')

# Consolidated source ownership must retain an acyclic, non-overlapping build map.
targets = {t['name']: t for t in package['targets']}

def target_sources(target):
    root = ROOT / target['path']
    excluded = {(root / name).resolve() for name in target.get('exclude', [])}
    candidates = []
    for item in target.get('sources') or ['.']:
        path = root / item
        candidates.extend([path] if path.is_file() else path.rglob('*.swift'))
    resolved = {path.resolve() for path in candidates if path.suffix == '.swift'}
    return {path for path in resolved if path not in excluded and not excluded.intersection(path.parents)}


module_sources = {name: target_sources(targets[name]) for name in ('Agents', 'Actions')}
# Integration is a responsibility inside its owning module, not a separate target.
integration_sources = {source for values in module_sources.values() for source in values
    if imported_modules(source.read_text()) & {'UI', 'Gateway', 'CallRuntime', 'ExecutionRuntime', 'ModelKitDefaults'}}


for target_name, path, dependencies in (
    ('FunctionContracts', 'MobileHarness/Actions', set()),
    ('ExecutionRuntime', 'MobileHarness/Actions/Support', {'FunctionContracts'}),
    ('CallRuntime', 'MobileHarness/Actions/Support', {'FunctionContracts', 'ExecutionRuntime'}),
):
    target = targets.get(target_name, {})
    actual = {next(iter(d.values()))[0] for d in target.get('dependencies', [])}
    if target.get('path') != path or actual != dependencies:
        errors.append(f'Invalid isolated execution target {target_name}: {actual}')
    for source in target_sources(target):
        imports = imported_modules(source.read_text())
        if imports - dependencies - {'Foundation', 'Synchronization'}:
            errors.append(f'Forbidden isolated execution import: {source.relative_to(ROOT)}')
if {next(iter(d.values()))[0] for d in targets['FunctionContractTests'].get('dependencies', [])} != {'FunctionContracts'}:
    errors.append('FunctionContractTests must prove contracts without execution/call dependencies')
if targets['Gateway'].get('dependencies'):
    errors.append('Gateway must not depend on application or native input modules')
for source in target_sources(targets['Gateway']):
    if imported_modules(source.read_text()) - {'Foundation', 'Synchronization'}:
        errors.append(f'Gateway contains a non-transport import: {source.relative_to(ROOT)}')
if 'Support/Contracts' not in targets['Actions'].get('exclude', []):
    errors.append('Actions must exclude its independent FunctionContracts source target')
if target_sources(targets['Gateway']) & (target_sources(targets['ExecutionRuntime']) | target_sources(targets['CallRuntime'])):
    errors.append('Gateway must not own concrete execution or call implementation sources')
if 'ActionRuntime' in targets or (ROOT / 'MobileHarness/Actions/Runtime').exists():
    errors.append('Retired Actions/Runtime target/source tree must not return')
for retired in ('Tools', 'ToolRuntime'):
    if retired in targets:
        errors.append(f'Retired compatibility target recreated: {retired}')
for retired in ('Tools', 'Actions/Compatibility'):
    if (ROOT / 'MobileHarness' / retired).exists():
        errors.append(f'Retired compatibility sources recreated: {retired}')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if re.search(r'\bimport\s+(?:Tools|ToolRuntime)\b', source.read_text()):
        errors.append(f'Retired compatibility import: {source.relative_to(ROOT)}')
for path in ('Actions/Support/Function/ActionDeadline.swift', 'Actions/ActionsContainer.swift'):
    content = (ROOT / 'MobileHarness' / path).read_text()
    if ('CooperativeExecution.run' not in content and 'FunctionExecutor.perform' not in content) or 'withThrowingTaskGroup' in content:
        errors.append(f'Execution lifetime must use the shared ActionRuntime mechanism: {path}')
if targets['AgentCore'].get('path') != 'MobileHarness/Agents/Support/Core':
    errors.append('AgentCore must compile Agents/Support/Core')
if 'Support/Core' not in targets['Agents'].get('exclude', []):
    errors.append('Agents must exclude the separately compiled Core directory')
if not (ROOT / 'MobileHarness/Actions/Support/README.md').is_file():
    errors.append('Missing consolidated execution Runtime')
# Gateway is transport-only; AgentCore remains independent of models/platform/business.
for module, forbidden in {
    'PlatformKit': {'StorageTasks', 'StorageMedia', 'StorageDevices', 'StorageSQLite', 'Types', 'StorageCore', 'StorageChat', 'Actions', 'Tools', 'Agents', 'AgentCore', 'Gateway', 'UI', 'AppWorkflows', 'BehaviorAssembly'},
    'Gateway': {'AgentCore', 'CallRuntime', 'ExecutionRuntime', 'ModelKit', 'ModelKitRuntime', 'ModelKitDefaults', 'Agents', 'Actions', 'Tools', 'PlatformKit', 'UI'},
    'AgentCore': {'ModelKit', 'ModelKitRuntime', 'ModelKitDefaults', 'Gateway', 'Agents', 'PlatformKit', 'UI', 'Actions', 'SwiftUI', 'UIKit', 'CoreVideo'},
}.items():
    source_root = ROOT / 'MobileHarness' / ('Agents/Support/Core' if module == 'AgentCore' else module)
    if not source_root.is_dir():
        errors.append(f'Missing checked source root: {source_root}')
    for source in source_root.rglob('*.swift'):
        for imported in re.findall(r'\bimport\s+(\w+)', source.read_text()):
            if imported in forbidden or imported.startswith('ModelKit'):
                errors.append(f'Forbidden {module} import {imported}: {source.relative_to(ROOT)}')
        if module == 'Gateway' and 'PlatformKit' in imported_modules(source.read_text()) :
            errors.append(f'Native SDK import outside Gateway input adapter: {source.relative_to(ROOT)}')
    target = next(t for t in package['targets'] if t['name'] == module)
    for dependency in target.get('dependencies', []):
        name = next(iter(dependency.values()))[0]
        if name in forbidden or name.startswith('ModelKit'):
            errors.append(f'Forbidden {module} dependency: {name}')
if [next(iter(d.values()))[0] for d in targets['PlatformKit'].get('dependencies', [])] != []:
    errors.append('PlatformKit must have no project/product dependencies')
# Device SDK must not regain choreography or Action completion policy.
for source in (ROOT / 'MobileHarness/PlatformKit/Connectivity/NexArm').glob('*.swift'):
    if re.search(r'\b(?:NexArmGesture|NexArmArmPlan|NexArmActionController|NexArmMotionPlan|NexArmSegmentTracker|NexArmMotorCompletion|NexArmMotorResult|NexArmActionError|NexArmJogPlanner|NexArmMotorReset)\b', source.read_text()):
        errors.append(f'Action policy in device SDK: {source.relative_to(ROOT)}')
# Foundation SDKs expose data/capabilities; app presentation and action policy stay above them.
for source in (ROOT / 'MobileHarness/PlatformKit').rglob('*.swift'):
    content = source.read_text()
    if re.search(r'"[^"\n]*[\u4e00-\u9fff][^"\n]*"', content):
        errors.append(f'Localized presentation string in PlatformKit: {source.relative_to(ROOT)}')
    if re.search(r'\b(?:func|var)\s+(?:discoveryOrder|displayName|performGesture|resetMotor|resetPosition)\b', content):
        errors.append(f'Business/presentation API in PlatformKit: {source.relative_to(ROOT)}')
    if 'videoGravity =' in content:
        errors.append(f'Preview layout policy in PlatformKit: {source.relative_to(ROOT)}')
# The unified behavior libraries expose runtime APIs to Gateway, not direct behavior calls.
for source in (ROOT / 'MobileHarness/Gateway').rglob('*.swift'):
    if re.search(r'\b(?:UIActions|SpeechPlayback|UITools|SystemTools|CameraTools)\b', source.read_text()):
        errors.append(f'Gateway directly uses a concrete behavior: {source.relative_to(ROOT)}')
# Database root is core/assembly; shared business and table owners are explicit.
database_root = ROOT / 'MobileHarness/Storage/Database'
allowed_database_core = {'DatabaseStorage.swift', 'SQLiteDatabase.swift', 'SQLiteDatabaseStorage.swift', 'SQLiteRepositories.swift', 'SQLiteSchema.swift'}
for source in database_root.glob('*.swift'):
    if source.name not in allowed_database_core:
        errors.append(f'Database business implementation at core root: {source.name}')
if (database_root / 'SQLite').exists():
    errors.append('Database core belongs at the root, not a nested SQLite directory.')
core_connection = (database_root / 'SQLiteDatabase.swift').read_text()
if re.search(r'\b(?:SQLiteSchema|AssistantTaskRow|WriterWorkspaceRow|AgentMessageRow|SQLiteRecordKey)\b', core_connection):
    errors.append('SQLite connection core must receive initialization without business schema/identity dependencies.')
communication_gateway = (ROOT / 'MobileHarness/Agents/Support/AgentOutputRouter.swift').read_text()
if 'any TaskRepository' in communication_gateway:
    errors.append('Agent AgentOutputRouter must use the narrow communication repository.')

# Shared mechanisms must not reintroduce Agent business routing or unified repositories.
for source in (database_root / 'Shared').glob('*.swift'):
    if re.search(r'Conversation|Dialog|TaskRepository|assistant_messages|writer_messages', source.read_text()):
        errors.append(f'Agent business leaked into Database/Shared: {source.name}')
for source in database_root.rglob('*.swift'):
    if re.search(r'\b(?:ChatRepository|TaskRepository|SQLiteChatRepository|SQLiteTaskRepository)\b', source.read_text()):
        errors.append(f'Retired aggregate database interface: {source.name}')
for role, other in [('Assistant', 'Writer'), ('Writer', 'Assistant')]:
    for source in (database_root / (role + 'Messages')).glob('*.swift'):
        if re.search(r'\b(?:SQLite)?' + other + r'(?:MessageRepository|RecordStore|HistoryStore|TaskRepository)\b', source.read_text()):
            errors.append(f'Cross-Agent private repository dependency: {source.name}')

# Storage graph: independent mechanisms, narrow domain ports and one concrete SQL target.
expected_storage = {
    'StorageCore': set(),
    'StorageFiles': {'StorageCore'},
    'StorageTasks': {'StorageCore'},
    'StorageChat': {'StorageCore', 'StorageTasks'},
    'StorageMedia': {'StorageCore', 'StorageFiles'},
    'StorageDevices': {'StorageCore'},
    'StorageDatabase': {'StorageCore', 'StorageFiles', 'StorageChat', 'StorageTasks', 'StorageMedia', 'StorageDevices'},
    'StorageSQLite': {'StorageCore', 'StorageFiles', 'StorageDatabase', 'StorageChat', 'StorageTasks', 'StorageMedia', 'StorageDevices', 'GRDB'},
    'Storage': {'StorageCore', 'StorageFiles', 'StorageDatabase'},
}
for name, expected in expected_storage.items():
    target = targets.get(name, {})
    deps = {next(iter(d.values()))[0] for d in target.get('dependencies', [])}
    if deps != expected:
        errors.append(f'Unexpected {name} dependencies: {deps}')
    allowed = expected | {'Foundation', 'Synchronization', 'CryptoKit'}
    for source in target_sources(target):
        imported = imported_modules(source.read_text())
        if imported - allowed:
            errors.append(f'Unexpected {name} imports {imported - allowed}: {source.relative_to(ROOT)}')
        if name == 'StorageCore' and re.search(r'CREATE TABLE|dialog_id|media_files|task_messages', source.read_text()):
            errors.append(f'Generic storage contains domain schema: {source.relative_to(ROOT)}')
for target in package['targets']:
    deps = {next(iter(d.values()))[0] for d in target.get('dependencies', [])}
    name = target.get('name')
    if name not in {'StorageSQLite', 'IntegrationTests'} and 'GRDB' in deps:
        errors.append(f'GRDB leaked into {name}')
    # VimTests is a separately runnable integration target with its own temporary SQLite stores.
    if name not in {'AppStorage', 'IntegrationTests', 'VimTests'} and 'StorageSQLite' in deps:
        errors.append(f'Backend dependency outside application construction: {name}')
    if name != 'AppStorage' and 'FactoryKit' in deps:
        errors.append(f'FactoryKit leaked outside App registration: {name}')
for parent in ['Agents', 'Actions']:
    for source in (ROOT / 'MobileHarness' / parent).rglob('*.swift'):
        text = source.read_text()
        if re.search(r'\bimport\s+(?:GRDB|StorageSQLite|AppStorage|FactoryKit|Storage)\b|\b(?:SQLiteRepositories|SQLiteChatRepository|SQLiteTaskRepository|SQLiteMediaRepository|SQLiteDeviceRepository)\b', text):
            errors.append(f'Concrete backend or root container leaked to consumer: {source.relative_to(ROOT)}')
        if re.search(r'\b(?:DiskFileStore|FileDocumentStore)\s*(?:<[^>]+>)?\(', text):
            errors.append(f'Consumer constructs file backend: {source.relative_to(ROOT)}')
for source in (ROOT / 'MobileHarness/Storage').rglob('*.swift'):
    text = source.read_text()
    if re.search(r'\b(?:LocalizedError|errorDescription|synthesisTimedOut)\b', text):
        errors.append(f'Storage contains presentation or synthesis policy: {source.relative_to(ROOT)}')
    if any(word in text for word in ('新对话', '待生成标题')):
        errors.append(f'Storage contains localized title fallback: {source.relative_to(ROOT)}')
chat_source = (ROOT / 'MobileHarness/Storage/Database/AssistantMessages/AssistantHistoryStore.swift').read_text()
if re.search(r'\.suffix\(10\)|public var title:', chat_source):
    errors.append('StorageChat must not select model context or presentation titles')
# Verify every storage source has one and only one compiler owner.
owners = {}
for name in expected_storage:
    for source in target_sources(targets[name]):
        owners.setdefault(source, []).append(name)
for source in (ROOT / 'MobileHarness/Storage').rglob('*.swift'):
    if len(owners.get(source, [])) != 1:
        errors.append(f'Storage source must have exactly one owner: {source}: {owners.get(source)}')
for retired in ('StorageAudio', 'StorageCache'):
    if retired in targets:
        errors.append(f'Retired {retired} target returned')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if re.search(r'\bimport\s+FactoryKit\b', source.read_text()) and source not in target_sources(targets['AppStorage']):
        errors.append(f'IoC import outside AppStorage: {source}')
# Speech signal observation is runtime admission/logging, never a UI-command side channel.
coordinator = (ROOT / 'MobileHarness/Actions/Tree/Speech/VoiceSessionCoordinator.swift').read_text()
observer = coordinator.split('func observeTranscript(', 1)[1].split('private func resumeListening(', 1)[0]
for field in ('voicePhase', 'presentationPhase', 'voiceStatus', 'audioLevel', 'expression', 'expressionID', 'assistantReply', 'liveTranscript'):
    if re.search(r'\b' + field + r'\s*=', observer):
        errors.append(f'Signal observer modifies UI field: {field}')
# UI is independently compiled and can consume shared values, never App services.
ui = targets.get('UI', {})
if ui.get('path') != 'MobileHarness/UI':
    errors.append('UI must compile MobileHarness/UI')
if ui.get('dependencies'):
    errors.append('UI must have no project or third-party dependencies')
allowed_ui = {'Foundation', 'CoreGraphics', 'Observation', 'SwiftUI', 'UIKit'}
# Public rendering frameworks are confined to the native rendering implementations.
native_ui_imports = {
    'Shared/SignalListener.swift': {'Synchronization'},
    'Components/Window/WindowAppearance.swift': {'AppKit', 'ImageIO'},
    'Components/Web/WebPageContainer.swift': {'WebKit', 'AppKit'},
    'Components/Web/WebPageView.swift': {'WebKit'},
    'Components/Island/IslandActivityAttributes.swift': {'ActivityKit'},
    'Components/Island/IslandSystemPresentation.swift': {'ActivityKit'},
    'Components/Island/IslandActivityWidget.swift': {'ActivityKit', 'WidgetKit'},
    'Components/LocalVideoPlayer.swift': {'AVKit'},
    'Components/Island/IslandState.swift': {'ImageIO'},
    'Camera/CameraVideoFrame.swift': {'CoreVideo'},
    'Camera/CameraFrameView.swift': {'CoreVideo', 'Metal', 'QuartzCore', 'Synchronization'},
    'Conversation/NativeCompanionSurface.swift': {'QuartzCore'},
    'Conversation/MetalHaloRenderer.swift': {'Metal', 'QuartzCore', 'Synchronization'},
}
if 'Canvas {' in (ROOT / 'MobileHarness/UI/Components/VoiceFeedback.swift').read_text():
    errors.append('Voice feedback must use the native Metal shader, not Canvas')
for source in (ROOT / 'MobileHarness/UI').rglob('*.swift'):
    content = source.read_text()
    for imported in re.findall(r'^\s*(?:@\w+(?:\([^\n]*\))?\s+)*import\s+(\w+)', content, re.MULTILINE):
        if imported not in allowed_ui | native_ui_imports.get(str(source.relative_to(ROOT / 'MobileHarness/UI')), set()):
            errors.append(f'Forbidden UI import {imported}: {source.relative_to(ROOT)}')
    if re.search(r'\b(?:VoiceSessionCoordinator|CameraCoordinator|ApplicationRuntime|AppContainer|AppAssembly|AssistantHistoryStore|FileDocumentStore|AudioCache)\b', content):
        errors.append(f'UI uses a runtime/service implementation: {source.relative_to(ROOT)}')
for source in (ROOT / 'MobileHarness/App').rglob('*.swift'):
    if 'ApplicationRuntime.shared(' in source.read_text():
        errors.append(f'Hidden application runtime lookup: {source.relative_to(ROOT)}')
# Integration owns registration; executable App only installs complete module declarations.
for source in (ROOT / 'MobileHarness/App').rglob('*.swift'):
    content = source.read_text()
    if re.search(r'\b(?:ActionFunction|ToolDefinition)\s*\(|\.registerCompletion\s*\(', content):
        errors.append(f'App contains per-function behavior registration: {source.relative_to(ROOT)}')
    if 'Composition/Behaviors' not in str(source) and re.search(r'\bActionBinding\s*\(', content):
        errors.append(f'App protocol bindings must stay in behavior composition: {source.relative_to(ROOT)}')
    if re.search(r'\b(?:UIActions|UITools|SystemTools|CameraTools)\.[a-z]\w*\s*\(', content):
        errors.append(f'App invokes a domain behavior helper: {source.relative_to(ROOT)}')
    if re.search(r'\bActionPath\s*\(|\.register\s*\(\s*"', content):
        errors.append(f'App contains a concrete behavior path: {source.relative_to(ROOT)}')
# Actions exclusively owns model-facing State metadata and context.
retired_state_contracts = {
    'ActionsStateSnapshot', 'AgentStateSnapshot', 'GatewayStateSnapshot', 'ModelStateSnapshot',
    'PlatformStateSnapshot', 'StorageStateSnapshot', 'UIStateSnapshot', 'ApplicationStateInspection',
    'AgentStateBindings', 'PlatformStateReading', 'PlatformStateSource', 'NativeStateCollection',
}
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    content = source.read_text()
    if any(re.search(r'\b' + name + r'\b', content) for name in retired_state_contracts):
        errors.append(f'Retired cross-module State protocol: {source.relative_to(ROOT)}')
    if not source.is_relative_to(ROOT / 'MobileHarness/Actions'):
        if re.search(r'@(?:Node|Action|State)\s*\(\s*(?:name|path|fields):', content):
            errors.append(f'Model-facing metadata outside Actions: {source.relative_to(ROOT)}')
        if re.search(r'func stateReaders\s*\(', content):
            errors.append(f'Independent State registry outside Actions: {source.relative_to(ROOT)}')
# Historical polling controllers must not re-enter production Action sources.
controller = (ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmActionController.swift').read_text()
if re.search(r'public func (?:nudgeWrist|shakeBase)\(', controller):
    errors.append('Retired NexArm polling diagnostics belong in root Tests')
for source in (ROOT / 'MobileHarness/Actions').rglob('*.swift'):
    if 'NexArmLegacy' in source.read_text():
        errors.append(f'Production Action imports a historical test algorithm: {source.relative_to(ROOT)}')
# Canonical business domains own both protocols; source names do not classify by Tool versus Action.
actions_root = ROOT / 'MobileHarness/Actions'
tree_root = actions_root / 'Tree'
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    content = source.read_text()
    if any(re.search(r'\b' + retired + r'\b', content) for retired in ('ToolInvocation', 'ToolExecutionContext', 'ToolHandler', 'ToolCompletionHandler')):
        errors.append(f'Retired protocol-specific implementation contract: {source.relative_to(ROOT)}')
for source in tree_root.rglob('*.swift'):
    if source.resolve() in integration_sources:
        continue
    if re.search(r'\b(?:Tool\w*|ActionInvocation|ActionRequest|ActionBinding|CallProtocol|executionPolicy|directResultPolicy|protocols)\b', source.read_text()):
        errors.append(f'Business implementation consumes native wire request: {source.relative_to(ROOT)}')
macro_source = (actions_root / 'ActionMacros.swift').read_text()
if re.search(r'\b(?:protocols|executionPolicy|directResultPolicy|ActionBinding|Tool\w*)\b', macro_source):
    errors.append('@Action must describe callable functions without registration policies')
if macro_source.count('public macro Action(') != 1:
    errors.append('@Action must have one protocol-independent metadata signature')
function_contract = (actions_root / 'Support/Contracts/ActionFunction.swift').read_text()
if re.search(r'\b(?:Tool\w*|ActionBinding|CallProtocol|protocols|executionPolicy|directResultPolicy)\b', function_contract):
    errors.append('Callable ActionFunction must remain independent of registration/runtime protocols')
macro_implementation = (ROOT / 'Macros/BehaviorDefinitions/BehaviorDefinitionMacro.swift').read_text()
if 'ToolHandler' in macro_implementation or 'ToolCompletionHandler' in macro_implementation or 'ActionBinding' in macro_implementation:
    errors.append('@Action factories must bind canonical handlers only')
if (actions_root / 'ToolMacro.swift').exists():
    errors.append('Retired @Tool macro must not be recreated')
# The empty System root and each compiled App have distinct declared identities.
entries = [tree_root / 'SystemActions.swift', *(p for p in tree_root.rglob('*ActionApp.swift') if p != tree_root / 'SystemActionApp.swift')]
app_paths = set()
for entry in entries:
    match = re.search(r'@Node\(\s*path:\s*"([^"]*)"', entry.read_text())
    is_root = entry == entries[0]
    if not match or (is_root and match[1]) or (
            not is_root and not re.fullmatch(r'[A-Za-z_][A-Za-z_0-9-]*', match[1])):
        errors.append(f'Invalid root Node identity: {entry.relative_to(ROOT)}')
    elif match[1] in app_paths:
        errors.append(f'Duplicate root Node identity: {match[1]}')
    else:
        app_paths.add(match[1])
for source in tree_root.rglob('*.swift'):
    content = source.read_text()
    if re.search(r'@(?:Action|State)\(\s*(?:domain|module|path):', content):
        errors.append(f'Declare a local member name under its Node: {source.relative_to(ROOT)}')
    if '@Tool(' in content:
        errors.append(f'Capability entries must use unified @Action: {source.relative_to(ROOT)}')
# Swift resolves generated factory references and rejects duplicate declarations in their namespace.
for retired in ('ActionModules.swift', 'ToolModules.swift'):
    if (actions_root / retired).exists():
        errors.append(f'Production catalogs must use CapabilityModules instead of {retired}')
assembly = (actions_root / 'Composition/BehaviorAssembly.swift').read_text()
host_assembly = (actions_root / 'Composition/ActionsBusinessAssembly.swift').read_text()
catalog_source = (actions_root / 'Composition/CapabilityModules.swift').read_text()
if 'CapabilityModules.install(bindings)' not in host_assembly or 'func builtIn(' in catalog_source:
    errors.append('Install compiled App bindings through the validated catalog')
if 'CapabilityCatalog(modules:' not in assembly or 'FunctionRegistry(definitions: catalog.definitions)' not in assembly or 'exposed(as: [.tool])' not in assembly or 'BehaviorProtocolBindings.bind' not in assembly:
    errors.append('BehaviorAssembly must project both routes from one business-domain catalog')
if any(re.search(rf'\b{re.escape(entry.stem)}\b', assembly) for entry in tree_root.rglob('*ActionApp.swift')):
    errors.append('Tool result policies must be discovered without naming concrete Apps in the binder')
navigation_observer = (tree_root / 'UI/Navigation/UINavigationObservation.swift').read_text()
if re.search(r'\bUIContainer\b', navigation_observer):
    errors.append('The navigation State reader must receive only read access to approved facts')
for relative in ('Composition/CapabilityModules.swift', 'Tree/Speech/SpeechActionApp.swift', 'Tree/UI/UIActionApp.swift'):
    if re.search(r'as\? any \w+Capability', (actions_root / relative).read_text()):
        errors.append(f'Catalog must inject capabilities explicitly: {relative}')
for relative, forbidden in {
    'Composition/RuntimePresentation.swift': ('CameraControlCapability', 'SpeechPlaybackCapability', 'AudioDetectionCapability'),
    'Tree/Camera/CameraExecutionEndpoint.swift': ('JSONEncoder', 'JSONDecoder'),
}.items():
    if any(marker in (actions_root / relative).read_text() for marker in forbidden):
        errors.append(f'Cross-domain endpoint responsibility: {relative}')

if any((actions_root / 'Contracts' / name).exists() for name in ('FunctionMetadata.swift', 'FunctionMetadata.json')):
    errors.append('Retired centralized function metadata must not return')

# Compile-time generation must never acquire business/runtime dependencies.
macro = targets.get('BehaviorDefinitions')
if macro is None or macro['type'] != 'macro' or macro.get('path') != 'Macros/BehaviorDefinitions':
    errors.append('BehaviorDefinitions must remain a compile-time macro target')
elif any(next(iter(d.values()))[0] not in {'SwiftCompilerPlugin', 'SwiftSyntax', 'SwiftSyntaxBuilder', 'SwiftSyntaxMacros'} for d in macro.get('dependencies', [])):
    errors.append('BehaviorDefinitions may depend only on SwiftSyntax compiler libraries')

for module in ('Actions',):
    dependency_names = {next(iter(d.values()))[0] for d in targets[module].get('dependencies', [])}
    forbidden = {'Agents', 'Gateway', 'AppWorkflows', 'BehaviorAssembly', 'Tools'}
    if dependency_names & forbidden:
        errors.append(f'{module} has reverse execution dependencies: {dependency_names & forbidden}')

# Retired shared-value module must not return through targets or imports.
if 'Types' in targets or 'AudioTypes' in targets or (ROOT / 'MobileHarness/Types').exists():
    errors.append('Types is retired; contracts belong to their owning modules')
for source in (source for tree in ('MobileHarness', 'Tests')
               for source in (ROOT / tree).rglob('*.swift')
               if not any(part.startswith('.') for part in source.relative_to(ROOT).parts)):
    if re.search(r'\bimport\s+Types\b', source.read_text()):
        errors.append(f'Retired Types import: {source.relative_to(ROOT)}')
# Business modules consume foundational public capabilities directly; foundations remain independent.
expected_business = {
    'Actions': {'BehaviorDefinitions', 'CallRuntime', 'ExecutionRuntime', 'FunctionContracts',
        'ModelKit', 'ModelKitDefaults', 'ModelKitOpenAI', 'ModelKitRuntime', 'PlatformKit',
        'StorageCore', 'StorageFiles', 'StorageDatabase', 'StorageChat', 'StorageTasks', 'StorageMedia', 'StorageDevices', 'UI'},
    'Agents': {'Actions', 'AgentCore', 'Gateway', 'FunctionContracts',
        'ModelKit', 'ModelKitDefaults', 'ModelKitRuntime', 'PlatformKit', 'UI',
        'StorageCore', 'StorageFiles', 'StorageChat', 'StorageMedia', 'StorageTasks', 'StorageDevices'},
}
system_imports = {'Foundation', 'Observation', 'Synchronization', 'Security', 'UIKit', 'SwiftUI',
                  'CoreGraphics', 'AVFoundation', 'AVFAudio', 'OSLog'}
for name, allowed in expected_business.items():
    deps = {next(iter(d.values()))[0] for d in targets[name].get('dependencies', [])}
    if deps != allowed:
        errors.append(f'Unexpected {name} dependencies: {deps}')
    for source in module_sources[name]:
        # Only the workspace renderer parses local HTML and checks classic JavaScript syntax.
        native = {'JavaScriptCore', 'libxml2'} if source == ROOT / 'MobileHarness/Actions/Tree/Web/WorkspaceRenderCommands.swift' else set()
        album_views = ROOT / 'MobileHarness/Actions/Tree/Album/Presentation'
        if source == album_views / 'AlbumView.swift':
            native = {'PhotosUI', 'CoreTransferable', 'UniformTypeIdentifiers', 'ImageIO'}
        elif source == album_views / 'AlbumBrowser.swift':
            native = {'ImageIO'}
        elif source == album_views / 'AlbumWindowView.swift':
            native = {'AVKit'}
        contents = source.read_text()
        imports = imported_modules(contents)
        if name == 'Actions' and 'StorageTasks' in imports:
            paths = ('Composition', 'Tree/AgentTask', 'Tree/History')
            if not any(source.is_relative_to(actions_root / path) for path in paths):
                errors.append(f'Task storage outside its Actions owners: {source.relative_to(ROOT)}')
        if name == 'Agents' and re.search(
                r'\b(?:AgentTaskRepository|MemoryAgentTaskRepository|AgentTaskOutcome|AgentTaskWriting|'
                r'AgentTaskPublication|TaskCommit|TaskMutation|taskWriter|directTask|agentTasks)\b', contents):
            errors.append(f'Task storage or mutation port in Agents: {source.relative_to(ROOT)}')
        unexpected = imports - allowed - system_imports - native
        if unexpected:
            errors.append(f'Forbidden {name} imports {unexpected}: {source.relative_to(ROOT)}')
for retired in ('AgentBindings', 'ActionBindings'):
    if retired in targets:
        errors.append(f'Retired intermediary target: {retired}')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if imported_modules(source.read_text()) & {'AgentBindings', 'ActionBindings'}:
        errors.append(f'Retired intermediary import: {source.relative_to(ROOT)}')
for retired in ('AppWorkflows', 'AppSettingsWorkflow', 'AppHistoryWorkflow', 'AppBluetoothWorkflow',
                'AppPresentationWorkflow', 'AppSpeechPlayback', 'AppDiagnosticWorkflow', 'BehaviorAssembly'):
    if retired in targets:
        errors.append(f'Retired target remains: {retired}')
for retired in ('Adapters', 'Workflows', 'Composition/Behaviors'):
    if (ROOT / 'MobileHarness/App' / retired).exists():
        errors.append(f'Business directory remains in App: {retired}')
if targets['AppLifecycle'].get('dependencies'):
    errors.append('AppLifecycle must have no project dependencies')
for source in target_sources(targets['AppLifecycle']):
    if imported_modules(source.read_text()) - {'Foundation'}:
        errors.append(f'AppLifecycle acquired a domain dependency: {source.relative_to(ROOT)}')
for source in (ROOT / 'MobileHarness/App').rglob('*.swift'):
    if re.search(r'JSON(?:Encoder|Decoder)', source.read_text()) or re.search(r'\b(?:AgentInput|AgentTurn|FunctionInput|UIActions|ModelResourceIntent|CameraCaptureIntent)\b|\b(?:switch destination|finishProviderSettings|resourcePreference|presentTranscript)\b', source.read_text()):
        errors.append(f'App contains business adaptation: {source.relative_to(ROOT)}')
# Execution integration submits UI-owned values through explicit public rendering methods.
for relative in (
    'Actions/Tree/Camera/CameraCoordinator.swift',
    'Actions/Tree/Avatar/Presentation/ConversationPresentationController.swift',
    'Actions/Tree/Speech/VoiceNativeEffects.swift',
    'Actions/Tree/Speech/SpeechDiagnosticWorkflow.swift',
    'Actions/Tree/Settings/Provider/SettingsProviderAdapter.swift',
    'Actions/Tree/Settings/Models/SettingsModelResourcesAdapter.swift',
    'Actions/Tree/History/HistoryPresentationAdapter.swift',
):
    source = ROOT / 'MobileHarness' / relative
    if re.search(r'\bstate\.\w+\s*(?:=(?!=)|\+=)', source.read_text()):
        errors.append(f'Execution adapter writes UI internals: {relative}')
# Every production source has one package owner or is an executable-only App host source.
source_owners = {}
for name, target in targets.items():
    if target.get('type') != 'regular' or not target.get('path'):
        continue
    for source in target_sources(target):
        source_owners.setdefault(source, []).append(name)
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    owners = source_owners.get(source.resolve(), [])
    host_source = source.is_relative_to(ROOT / 'MobileHarness/App') and source.name not in {'ApplicationLifecycle.swift', 'ApplicationContainer.swift', 'MemoryPressureRelay.swift'}
    widget_entry = source == ROOT / 'MobileHarness/UI/Components/Island/IslandActivityWidget.swift'
    if len(owners) != (0 if host_source or widget_entry else 1):
        errors.append(f'Unexpected source owners {owners}: {source.relative_to(ROOT)}')
# The Node catalog and Shell guide readers need the Actions target and its generated resources.
support_root = actions_root / 'Support'
support_targets = {
    'ActionLocalization.swift': 'Actions',
    'ActionShellPrompt.swift': 'Actions',
    'Injection': 'Actions',
    'Call': 'CallRuntime',
    'Contracts': 'FunctionContracts',
    'Function': 'ExecutionRuntime',
    'Execution': 'ExecutionRuntime',
    'Shell': 'ExecutionRuntime',
}
for source in support_root.rglob('*.swift'):
    expected = support_targets.get(source.relative_to(support_root).parts[0])
    actual = source_owners.get(source.resolve(), [])
    if not expected or actual != [expected]:
        errors.append(f'Unexpected Actions Support target for {source.relative_to(ROOT)}: {actual}, expected {expected}')
for root in ('UI', 'PlatformKit', 'ModelKit', 'Storage'):
    for source in (ROOT / 'MobileHarness' / root).rglob('*.swift'):
        if imported_modules(source.read_text()) & {'AgentBindings', 'ActionBindings', 'AppLifecycle'}:
            errors.append(f'Foundation depends on host integration: {source.relative_to(ROOT)}')
resource_assembly = (ROOT / 'MobileHarness/Agents/AgentContainer.swift').read_text()
if re.search(r'\.(?:downloadArtifact|cancelArtifact|removeArtifact)\(', resource_assembly):
    errors.append('Settings resource mutations must cross Agent/Gateway commands')
# Preference application must enter Agent routing; native lifecycle binding stays injected.
ui_control = '\n'.join((ROOT / 'MobileHarness/Agents/ApplicationControl' / path).read_text() for path in (
    'Input/ApplicationControlUI.swift', 'Workflow/ApplicationSettingsRequests.swift', 'Workflow/ApplicationCommandExecution.swift'))
if not re.search(r'executeUI\(\s*intent.input\(sessionID: sessionID\)', ui_control):
    errors.append('Preference restore/save must cross ApplicationControl')
preferences_facade = (ROOT / 'MobileHarness/UI/Settings/ModelResourcesClient.swift').read_text()
provider_facade = (ROOT / 'MobileHarness/UI/Settings/ProviderSettingsClient.swift').read_text()
if (ROOT / 'MobileHarness/App/Workflows/Settings/CloudSettingsStore.swift').exists():
    errors.append('Provider settings persistence belongs to Actions, not App workflows')
if re.search(r'provider\.prepare|store\.(?:load|save)\(|FileDocumentStore', provider_facade):
    errors.append('Provider settings facade cannot own preparation or persistence transactions')
if re.search(r'FileDocumentStore|\b(?:store|document|repository)\.(?:save|load)\(|\bnormalized\b', preferences_facade):
    errors.append('Settings preference facade cannot own persistence/normalization')
if '.refreshResources' not in ui_control:
    errors.append('Resource refresh must cross ApplicationControl')
for source in module_sources['Agents']:
    if 'ModelResourcePolicy' in source.read_text():
        errors.append('Installed resource eligibility belongs to Actions inventory')
# UI event consumers are part of the actual role, never application/root/session routing.
if re.search(r'listenToContainers|containerInputs|handleSettings|handleResources|handleHistory|\.consumeUI\(', resource_assembly):
    errors.append('AgentContainer must not consume or dispatch UI requests')
for role, capability in [('ApplicationControl', 'uiSettings'), ('VisionPerception', 'uiCamera'), ('ApplicationControl', 'uiHistory'), ('ApplicationControl', 'uiHome')]:
    source = (ROOT / f'MobileHarness/Agents/{role}/{role}Agent.swift').read_text()
    ui_directory = ROOT / 'MobileHarness/Agents' / role / 'Input'
    ui_source = (ui_directory / f'{role}UI.swift').read_text()
    if capability not in source or 'try await startUIInputs()' not in source or 'await stopUIInputs()' not in source:
        errors.append(f'{role} must inject UI and own subscriptions in its lifecycle')
    if 'consumeUI(' not in ui_source or 'ExecutionSession' in ui_source or 'AgentPeerTransport' in ui_source:
        errors.append(f'{role} UI inputs must go directly to role handlers')
resource_interaction = (ROOT / 'MobileHarness/UI/Settings/ModelResourceInteractionWorkflow.swift').read_text()
if re.search(r'state\.(?:items|installedGroups)\s*=', resource_interaction):
    errors.append('Resource refresh must apply a generation-checked UI state update')
resource_agent = '\n'.join(source.read_text() for source in (ROOT / 'MobileHarness/Agents/ApplicationControl').rglob('*.swift') if source.resolve() not in integration_sources)
if 'Camera.Capture.' in resource_agent:
    errors.append('Camera decisions/grants belong to VisionPerception, not ApplicationControl')
if set(re.findall(r'\bimport\s+(\w+)', resource_agent)) - {'AgentCore', 'Foundation', 'ModelKit', 'StorageChat', 'StorageCore', 'Actions', 'PlatformKit'}:
    errors.append('ApplicationControl actor must remain independent of implementations')
# History transport is a narrow staged exception, not blanket feature policy access.
for source in (ROOT / 'MobileHarness/Agents/Memory').rglob('*.swift'):
    if source.resolve() in integration_sources:
        continue
    imports = set(re.findall(r'\bimport\s+(\w+)', source.read_text()))
    allowed = {'Foundation', 'AgentCore', 'ModelKit', 'StorageChat', 'StorageCore'}
    if source.name == 'MemoryHistoryWorkflow.swift':
        allowed.add('Actions')
    if imports - allowed:
        errors.append(f'Unexpected memory computation/coordination imports: {source.relative_to(ROOT)}')
    if source.name == 'ConversationTitleGenerator.swift' and re.search(r'\.(?:setTitle|startNew|deleteArchived)\(|\b(?:Gateway|ActionCall|NodeInvocation)\b', source.read_text()):
        errors.append('Title computation cannot execute mutations or calls')
# Typed history content belongs to business Agents; framework input stays domain-neutral.
history_agent = '\n'.join(p.read_text() for p in (ROOT / 'MobileHarness/Agents/Memory').rglob('*.swift'))
core_input = (ROOT / 'MobileHarness/Agents/Support/Core/AgentInput.swift').read_text()
if 'MemoryHistoryIntent(rawValue:' in history_agent or 'MemoryHistoryIntent' in core_input:
    errors.append('History intent must use typed domain content outside Core payloads')
result_ledger = (ROOT / 'MobileHarness/Actions/Support/Shell/Results/ActionResultLedger.swift').read_text()
projection = (ROOT / 'MobileHarness/Agents/Support/Execution/ExecutionProjections.swift').read_text()
if ('envelope: invocation.envelope' not in result_ledger
        or 'AgentExecutionCorrelation(causality: ExecutionCausality(envelope: self), roundID: roundID)' not in projection
        or 'agentCorrelation?.causality' not in projection):
    errors.append('Scheduled feedback must retain original envelope causality')
# Resource UI state must remain passive; asynchronous effects belong to the feature.
resource_state = (ROOT / 'MobileHarness/UI/Settings/ModelResourcesState.swift').read_text()
# Exclude only neutral declarations co-located with the state; keep checking all implementations/extensions.
resource_implementation = re.sub(
    r'(?ms)^@MainActor\s+public protocol ModelResources(?:Operating|Controlling)\b.*?^}\n?', '', resource_state)
resource_implementation = re.sub(
    r'(?ms)^public struct ModelResourceSelectionError\b.*?^}\n?', '', resource_implementation)
state_body = resource_implementation.split('class ModelResourcesState', 1)[1].split('\n}', 1)[0]
if re.search(r'\bTask\b|\basync\b|\bModelResourcesOperating\b', state_body):
    errors.append('ModelResourcesState owns resource operation effects')
if 'ModelResourceSelectionError' in resource_implementation or 'func isInstalled(in:' in resource_implementation:
    errors.append('Resource installation policy belongs to AppSettingsWorkflow')
# Tests holds Swift sources and small fixtures only; artifacts and local build state live in Models or experiments.
test_artifact_suffixes = ('.aimodel', '.aimodelc', '.mlmodel', '.mlmodelc', '.mlpackage', '.safetensors', '.gguf')
for path in (ROOT / 'Tests').rglob('*'):
    if path.name in {'.build', '.local', '__pycache__'} or path.name.endswith(test_artifact_suffixes) or path.name == 'Package.swift':
        errors.append(f'Tests must not hold model artifacts, local state or packages: {path.relative_to(ROOT)}')
if list((ROOT / 'Tests/UI').rglob('ModelResourcesStateTests.swift')):
    errors.append('Resource operation tests belong to AppWorkflowTests')
# History deletion must be selected by Agents/Tools, never the legacy host workflow.
history_page = (ROOT / 'MobileHarness/UI/Settings/ConversationHistoryWorkflow.swift').read_text()
if 'store.deleteArchived(' in history_page:
    errors.append('History mutation/inference bypasses the Agent capability path')
# Discovery/connection presentation must not consume device Action diagnostics.
bluetooth_view = (ROOT / 'MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothSettingsView.swift').read_text()
discovery_view = bluetooth_view.split('private struct BluetoothArmDetailView', 1)[0]
if re.search(r'\bstate\.(?:error|notice|incidents|motionStatus|executing|controlReady|controlValidated)\b', discovery_view):
    errors.append('Bluetooth discovery/connection UI consumes Action diagnostics or execution state')
# Device recovery must not acquire voice/session or scheduler cleanup.
bluetooth_sources = [ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmControlService.swift', ROOT / 'MobileHarness/Actions/Tree/NexArm/Connection/BluetoothRecovery.swift']
for source in bluetooth_sources:
    if re.search(r'\b(?:quiesce|stopVoice|beginSettingsChange|synchronizeAgentControl|ChannelScheduler)\b', source.read_text()):
        errors.append(f'Bluetooth recovery depends on session/scheduler policy: {source.relative_to(ROOT)}')
bluetooth_workflow = (ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmControlService.swift').read_text()
disconnect_body = bluetooth_workflow.split('private func disconnect(', 1)[1].split('public func forget(', 1)[0]
if 'motion?.cancel()' in disconnect_body or 'movement.value' in disconnect_body:
    errors.append('Native disconnect must not cancel or join finite Agent Actions')
runtime = (ROOT / 'MobileHarness/Agents/AgentRuntime.swift').read_text()
if 'synchronizeAgentControl' in runtime or 'initiallyUnavailableResources' in runtime:
    errors.append('Bluetooth recovery must not bind scheduler admission or queue cleanup')
# Resource takeover is generic execution policy; concrete tracking priority stays in composition.
resource_coordinator = (ROOT / 'MobileHarness/Actions/Support/Execution/ResourceCoordinator.swift').read_text()
if re.search(r'\.(?:assistant|photographer)\b|nexarm\.', resource_coordinator):
    errors.append('ResourceCoordinator contains concrete Agent/device takeover policy')
if re.search(r'\bfaulted\b|func recover\(', resource_coordinator):
    errors.append('Resource ownership must not retain device-health fault/recover states')
if 'case unlocked' not in resource_coordinator or 'case locked(ExecutionOwner?)' not in resource_coordinator:
    errors.append('Resource snapshots must expose unlocked/locked ownership')
if 'ResourceExecutionPermit' not in resource_coordinator or 'validateUse' not in resource_coordinator:
    errors.append('Resource execution must bind revocable per-use validation')
if 'validateAgentWriter' not in bluetooth_workflow or 'ResourceExecutionContext.permit' not in bluetooth_workflow:
    errors.append('Agent motor effects must validate inherited resource execution authority')
camera_ownership = (ROOT / 'MobileHarness/Actions/Tree/Camera/CameraCoordinator.swift').read_text()
if '.faulted' in camera_ownership or 'resources.recover' in camera_ownership or 'recoverRequested' in camera_ownership:
    errors.append('Camera retry must acquire actual ownership without resource-fault recovery')
nexarm_registration = (ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmRegistration.swift').read_text()
if 'motorPolicies' not in nexarm_registration or 'preempts:' not in nexarm_registration or 'nexarm.motor.' in runtime:
    errors.append('NexArm must own motor resource definitions and takeover policy')
if 'bindTracking' in runtime or 'hasFreshPose()' in runtime:
    errors.append('VisionPerception must publish model observations independently of motor control')
assembly = (ROOT / 'MobileHarness/Agents/AgentContainer.swift').read_text()
if re.search(r'\b(?:stopVoice|beginSettingsChange|endSettingsChange)\b', history_page):
    errors.append('Read-only Assistant history preparation must not stop the root listening session')
camera_admission = (ROOT / 'MobileHarness/Actions/Composition/ActionsBusinessAssembly.swift').read_text()
camera_factory = (ROOT / 'MobileHarness/Actions/Tree/Camera/CameraAssembly.swift').read_text()
if 'windows: ui.windows' not in camera_factory or 'camera.setForeground(sceneActive && visible)' in camera_admission:
    errors.append('Camera window lifecycle must be independent of home navigation visibility')
if 'camera.shutdown()' in assembly or 'bluetooth.setForeground(' in assembly:
    errors.append('Agents must not own Actions native lifecycle')
app_scene = (ROOT / 'MobileHarness/App/Composition/AppComposition.swift').read_text()
if 'actions.setCameraVisible(' in app_scene:
    errors.append('Home navigation must not control camera window capture')
agent_runtime_assembly = (ROOT / 'MobileHarness/Agents/Support/AgentRuntimeAssembly.swift').read_text()
if 'GatewayContainer' in agent_runtime_assembly or '.configureExecution(' in agent_runtime_assembly:
    errors.append('Agents must not configure Gateway roots')
bluetooth_binding = (ROOT / 'MobileHarness/App/Composition/ServiceFactories.swift').read_text()
# Composition supplies concrete camera/UI instances; consumers only use injected ports.
for source in module_sources['Agents']:
    if re.search(r'\b(?:CameraState|CameraCoordinator)\s*\(', source.read_text()):
        errors.append(f'Agents must not construct camera display state or Coordinator: {source.relative_to(ROOT)}')
if not all(marker in camera_ownership for marker in ('any CameraCapturing', 'any CameraPresenting')):
    errors.append('Camera execution must receive native and presentation interfaces')
if re.search(r'\b(?:AppleCamera|CameraCaptureOrientation|CameraState)\b', camera_ownership):
    errors.append('Camera execution acquired a concrete device or UI state dependency')
if 'CameraCoordinator(' not in camera_factory or 'CameraAssembly.make(' not in camera_admission or not re.search(
        r'extension ActionsContainer\s*\{[\s\S]*?static func makeBusiness\([\s\S]*?let assembly = ActionsBusinessAssembly\(',
        camera_admission):
    errors.append('ActionsContainer.makeBusiness must construct its own assembly')
for source in module_sources['Agents']:
    code = source.read_text()
    if re.search(r'(?m)^\s*@(Node|Action|State)\b|\b(?:AgentSkillLoader|AgentTaskSkillState)\b|\bskills\s*:', code):
        errors.append(f'Agents must consume the Actions tree without local capability or Skill declarations: {source.relative_to(ROOT)}')
for source in (ROOT / 'MobileHarness/App').rglob('*.swift'):
    if re.search(r'\b(?:ActionsBusinessAssembly|BluetoothWorkflow|CameraStorageFactory)\b', source.read_text()):
        errors.append(f'App must consume Actions host capabilities rather than internal assembly/services: {source.relative_to(ROOT)}')
ui_registration = (ROOT / 'MobileHarness/App/Composition/ApplicationContainer.swift').read_text()
if not all(marker in ui_registration for marker in ('Factory<UIContainer>', 'Factory<UICameraContainer>')):
    errors.append('App must register the UI root and its camera capability')
for source in (ROOT / 'MobileHarness/UI').rglob('*.swift'):
    if imported_modules(source.read_text()) & {'PlatformKit', 'Gateway', 'Agents', 'Actions', 'FactoryKit'}:
        errors.append(f'UI acquired a foundation/business dependency: {source.relative_to(ROOT)}')

if 'stopVoice' in bluetooth_binding or 'beginSettingsChange' in bluetooth_binding:
    errors.append('Bluetooth construction cannot bind whole voice/session cleanup')
for source in (ROOT / 'MobileHarness/App').rglob('*.swift'):
    if re.search(r'\b(?:SQLiteRepositories|SQLiteDatabase|recoverInFlight|DatabasePool)\b|\bimport\s+GRDB\b', source.read_text()):
        errors.append(f'App must call Storage runtime ports, not backend lifecycle details: {source.relative_to(ROOT)}')
storage_registration = (ROOT / 'MobileHarness/App/Composition/ModuleRegistration.swift').read_text()
if not all(value in storage_registration for value in (
    'id: "storage"', 'id: "platform"', 'id: "ui"', 'services.uiContainer.start()', 'services.uiContainer.invalidate', 'services.uiContainer.setSceneActive($0)', 'services.uiContainer.stop()', 'dependencies: ["storage", "platform", "ui", "model"]', 'services.storage.start()', 'services.storage.stop()',
)):
    errors.append('App must register the actual Storage runtime before its consumers')
for source in (ROOT / 'MobileHarness/App/Lifecycle').glob('*.swift'):
    if 'ApplicationRuntime' in source.read_text():
        errors.append(f'Lifecycle depends on whole application runtime: {source.relative_to(ROOT)}')
    if re.search(r'\bVisionPerceptionAgent\s*\(', source.read_text()):
        errors.append(f'Lifecycle constructs VisionPerception instead of an injected factory: {source.relative_to(ROOT)}')
# Tracking rest/angle and speed policy must stay with Action-side motion ownership.
for source in (ROOT / 'MobileHarness/PlatformKit').rglob('*.swift'):
    if re.search(r'\bNexArmJointCommand\b|\bfunc\s+aim\s*\(', source.read_text()):
        errors.append(f'Tracking aim business policy in PlatformKit: {source.relative_to(ROOT)}')
if not (ROOT / 'MobileHarness/Actions/Tree/NexArm/Motion/NexArmJointCommand.swift').is_file():
    errors.append('Tracking aim mapping must remain in Actions/Tree/NexArm/Support')
# Check the full declared project graph, not only selected architectural edges.
visiting, visited = set(), set()
def visit(name):
    if name in visiting:
        errors.append(f'Cyclic target dependency at {name}')
        return
    if name in visited:
        return
    visiting.add(name)
    for dependency in targets[name].get('dependencies', []):
        kind, values = next(iter(dependency.items()))
        if kind in {'byName', 'target'} and values[0] in targets:
            visit(values[0])
    visiting.remove(name)
    visited.add(name)
for name in targets:
    visit(name)
# History uses only a foundational journal; runtime/assembly remain independent.
tool_dependencies = {next(iter(d.values()))[0] for d in targets['Actions'].get('dependencies', [])}
if 'StorageChat' not in tool_dependencies:
    errors.append('History Tools require the explicit StorageChat dependency')
for source in (ROOT / 'MobileHarness/Actions/Tree/History').rglob('*.swift'):
    if source.resolve() in integration_sources:
        continue
    imports = set(re.findall(r'\bimport\s+(\w+)', source.read_text()))
    if imports - {'Foundation', 'FunctionContracts', 'StorageChat', 'StorageCore'}:
        errors.append(f'History Tools have non-foundational imports: {source.relative_to(ROOT)}')
# Feature-specific presentation contracts must not return to Agent infrastructure.
if (ROOT / "MobileHarness/Agents/Support/Core/Output/PoseOverlay.swift").exists():
    errors.append("PoseOverlay belongs to UI/Camera, not AgentCore")

# Execution-layer Xcode navigation mirrors physical ownership without duplicate references.
project = json.loads(subprocess.check_output([
    'plutil', '-convert', 'json', '-o', '-', str(ROOT / 'MobileHarness.xcodeproj/project.pbxproj')
], text=True))
project_objects = project['objects']
# The extension is a separate process: only its entry and neutral attributes are compiled there.
widget_targets = [(key, value) for key, value in project_objects.items()
                  if value.get('isa') == 'PBXNativeTarget' and value.get('name') == 'MobileHarnessLiveActivity']
if len(widget_targets) != 1:
    errors.append('Expected exactly one native Live Activity extension target')
else:
    widget_id, widget = widget_targets[0]
    if widget.get('productType') != 'com.apple.product-type.app-extension' or widget.get('dependencies') or widget.get('packageProductDependencies'):
        errors.append('Widget extension must not depend on project runtime or package products')
    compiled = []
    for phase_id in widget.get('buildPhases', []):
        phase = project_objects[phase_id]
        if phase.get('isa') == 'PBXSourcesBuildPhase':
            compiled.extend(project_objects[project_objects[item]['fileRef']]['path'] for item in phase.get('files', []))
    if set(compiled) != {'MobileHarness/UI/Components/Island/IslandActivityWidget.swift', 'MobileHarness/UI/Components/Island/IslandActivityAttributes.swift', 'MobileHarness/UI/Components/Island/IslandIndicators.swift'} or len(compiled) != 3:
        errors.append('Widget extension may compile only its view entry, shared content and shared indicators')
    for item in project_objects.values():
        if item.get('isa') != 'PBXNativeTarget' or item.get('name') not in {'MobileHarness', 'MobileHarnessSimulator'}:
            continue
        dependencies = [project_objects[key].get('target') for key in item.get('dependencies', [])]
        embeds = [project_objects[file].get('fileRef') for key in item.get('buildPhases', [])
                  if project_objects[key].get('isa') == 'PBXCopyFilesBuildPhase'
                  and str(project_objects[key].get('dstSubfolderSpec')) == '13'
                  for file in project_objects[key].get('files', [])]
        if widget_id not in dependencies or widget.get('productReference') not in embeds:
            errors.append(f"App must build and embed the Live Activity: {item.get('name')}")

execution_roots = {f'MobileHarness/{module}' for module in ('Agents', 'Gateway', 'Actions')}
app_folders = ['MobileHarness/Actions/Tree']
for folder in app_folders:
    refs = [key for key, obj in project_objects.items() if obj.get('path') == folder
            and obj.get('isa') == 'PBXFileReference' and obj.get('lastKnownFileType') == 'folder'
            and obj.get('sourceTree') == 'SOURCE_ROOT']
    if len(refs) != 1 or any(obj.get('fileRef') in refs for obj in project_objects.values()):
        errors.append(f'{folder} must have one navigator folder reference and SwiftPM-only target membership')
execution_references = {}
for identifier, item in project_objects.items():
    path = item.get('path', '')
    if item.get('isa') != 'PBXFileReference' or not any(path.startswith(root + '/') for root in execution_roots):
        continue
    if path in app_folders:
        execution_references[path] = identifier
        continue
    if any(path.startswith(folder + '/') for folder in app_folders):
        errors.append(f'Duplicate Xcode file within the app folder reference: {path}')
    if not (ROOT / path).is_file():
        errors.append(f'Stale Xcode execution-layer reference: {path}')
    if path in execution_references:
        errors.append(f'Duplicate Xcode execution-layer reference: {path}')
    execution_references[path] = identifier
for root in execution_roots:
    for source in (ROOT / root).rglob('*'):
        if any(source.is_relative_to(ROOT / folder) for folder in app_folders):
            continue
        if source.is_file() and source.suffix in {'.swift', '.md', '.json'}:
            if str(source.relative_to(ROOT)) not in execution_references:
                errors.append(f'Missing Xcode execution-layer reference: {source.relative_to(ROOT)}')

execution_group_members = set()
def check_execution_group(identifier, path):
    group = project_objects[identifier]
    if not (ROOT / path).is_dir():
        errors.append(f'Stale Xcode execution-layer group: {path}')
    for child in group.get('children', []):
        item = project_objects[child]
        if item.get('isa') == 'PBXGroup':
            check_execution_group(child, path + '/' + item.get('name', item.get('path', '')))
        elif item.get('isa') == 'PBXFileReference':
            if str(Path(item.get('path', '')).parent) != path:
                errors.append(f'Misplaced Xcode execution-layer file: {item.get("path")} in {path}')
            if child in execution_group_members:
                errors.append(f'Duplicate Xcode execution-layer group membership: {item.get("path")}')
            execution_group_members.add(child)

main_group = project_objects[project['rootObject']]['mainGroup']
application_groups = [project_objects[child] for child in project_objects[main_group]['children']
                      if project_objects[child].get('name') == 'MobileHarness']
if len(application_groups) != 1:
    errors.append('Xcode must have one MobileHarness source group')
else:
    for root in execution_roots:
        groups = [child for child in application_groups[0]['children']
                  if project_objects[child].get('name') == Path(root).name]
        if len(groups) != 1:
            errors.append(f'Xcode must have one source group: {root}')
        else:
            check_execution_group(groups[0], root)
for path, identifier in execution_references.items():
    if identifier not in execution_group_members:
        errors.append(f'Ungrouped Xcode execution-layer file: {path}')

# Source naming and shared-component ownership are architectural contracts.
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if not re.fullmatch(r'[A-Z][A-Za-z0-9]*\.swift', source.name):
        errors.append(f'Swift source must use UpperCamelCase: {source.relative_to(ROOT)}')
support = ROOT / 'MobileHarness/Agents/Support'
if not (support / 'AgentConfigurations.swift').is_file():
    errors.append('Missing Support configuration helper: AgentConfigurations.swift')
for filename in ('AgentPromptRegistry.swift', 'AgentFixedTaskCoordinator.swift'):
    if not (support / 'Context' / filename).is_file():
        errors.append(f'Task context/lifecycle must belong to Context: {filename}')
for filename in ('AgentSkillLoader.swift', 'AgentTaskSkillState.swift'):
    if any(support.rglob(filename)):
        errors.append(f'Retired Agent Skill implementation remains: {filename}')
for source in (support / 'Communication').glob('*.swift'):
    if source.resolve() in integration_sources:
        continue
    if re.search(r'\b(?:AgentContextRepository|AgentPromptRegistry|AgentFixedTaskCoordinator|AgentConfigurations)\b', source.read_text()):
        errors.append(f'Communication content cannot own resources or context lifecycle: {source.name}')

# Physical consolidation preserves distinct framework/contracts/capability/persistence layers.
for layer, allowed in {
    'Core': {'Foundation', 'FunctionContracts', 'StorageCore'},
    'Communication': {'Foundation', 'AgentCore', 'FunctionContracts', 'StorageCore'},
    'Context': {'Foundation', 'AgentCore', 'StorageCore'},
    'Execution': {'Foundation', 'AgentCore', 'FunctionContracts', 'StorageCore'},
    'Chat': {'Foundation', 'AgentCore', 'FunctionContracts', 'ModelKit', 'StorageChat', 'StorageTasks', 'StorageCore', 'Synchronization'},
}.items():
    for source in (ROOT / 'MobileHarness/Agents/Support' / layer).rglob('*.swift'):
        if layer != 'Execution' and source.resolve() in integration_sources:
            continue
        imports = set(re.findall(r'\bimport\s+(\w+)', source.read_text()))
        # The Actions adapter and the selection state over FunctionContracts directory types.
        context_extras = {
            'AgentPromptRegistry.swift': {'Actions', 'FunctionContracts', 'Synchronization'},
        }
        source_allowed = allowed | (context_extras.get(source.name, set()) if layer == 'Context' else set())
        if imports - source_allowed:
            errors.append(f'Forbidden Support/{layer} imports {sorted(imports - source_allowed)}: {source.relative_to(ROOT)}')

# Shared Chat consumes neutral model/communication values, never a role's conversation schema.
for source in (support / 'Chat').glob('*.swift'):
    if re.search(r'\b(?:Assistant\w*|Writer\w*|InputDecision\w*|InputDisposition|VisionPerceptionAgent|MemoryAgent|ApplicationControlAgent|CameraStateObservation)\b', source.read_text()):
        errors.append(f'Shared Chat must not interpret a concrete role schema: {source.name}')
for name in ('AgentConfigurations.swift', 'CapabilityCoverage.swift', 'RuntimeLogProjection.swift'):
    if re.search(r'\b(?:WriterLocalTools|InputDecision\w*|InputDisposition)\b', (support / name).read_text()):
        errors.append(f'Shared mechanism must receive role declarations/presentation externally: {name}')
for name in ('AgentHostBindings.swift', 'AgentRuntimePorts.swift'):
    if not (ROOT / 'MobileHarness/Agents' / name).is_file() or (support / name).exists():
        errors.append(f'Module composition contract must belong to Agents root: {name}')

# Core owns generic contracts, never built-in application Agents or speech policy.
core_dependencies = [next(iter(d.values()))[0] for d in targets['AgentCore'].get('dependencies', [])]
if core_dependencies != ['FunctionContracts']:
    errors.append('AgentCore may consume neutral function values only, without execution or business implementations')
core_identity = (ROOT / 'MobileHarness/Agents/Support/Core/AgentDescriptor.swift').read_text()
if 'public static let' in core_identity:
    errors.append('Concrete application Agent identities belong to Agents')
core_capabilities = ROOT / 'MobileHarness/Agents/Support/Core/Capability'
for source in core_capabilities.rglob('*.swift'):
    if any(marker in source.read_text() for marker in ('speechChannel', 'audio playback', 'Speak-then-act')):
        errors.append(f'Assistant speech policy must not enter AgentCore: {source.name}')
for source in (ROOT / 'MobileHarness/Agents/Support/Core').rglob('*.swift'):
    if re.search(r'public (?:struct|enum) (?:PoseObservation|SpeechPhase)\b', source.read_text()):
        errors.append('Agent communication domain values belong to Agents/Support/Communication')

# Generic communication infrastructure must not regain application domain schemas or camera samples.
failure_channel = (ROOT / 'MobileHarness/Agents/Support/ContainerFailureChannel.swift').read_text()
if imported_modules(failure_channel) & {'UI', 'Storage', 'Agents', 'AppStorage'}:
    errors.append('Container failure transport must remain independent of capability and role implementations')
failure_registry = (ROOT / 'MobileHarness/App/Composition/ApplicationContainer.swift').read_text()
for marker in ('Factory<ContainerFailureChannel>', 'sink(module: "storage", details: Self.failureDetails)', 'sink(module: "platform", details: Self.failureDetails)', 'sink(module: "ui", details: Self.failureDetails)'):
    if marker not in failure_registry:
        errors.append(f'App must install same-scope container failure reporting: {marker}')
failure_lifecycle = (ROOT / 'MobileHarness/App/Composition/ModuleRegistration.swift').read_text()
for marker in ('id: "diagnostics"', 'dependencies: ["diagnostics"]', 'phase: .startup', 'phase: .foreground', 'phase: .shutdown'):
    if marker not in failure_lifecycle:
        errors.append(f'Container failure lifecycle ownership missing: {marker}')
local_schema_files = (
    'ApplicationControl/Input/ApplicationControlInputs.swift', 'ApplicationControl/Input/ProviderInputs.swift',
    'ApplicationControl/Input/ModelResourceInputs.swift', 'VisionPerception/Input/CameraCaptureInputs.swift',
    'Memory/Input/MemoryHistoryIntent.swift',
    'SpeechPerception/Input/SpeechListeningInputs.swift', 'AgentContracts.swift',
)
for name in local_schema_files:
    source = ROOT / 'MobileHarness/Agents' / name
    if re.search(r'\b(?:AgentInput|InputMetadata)\s*\(', source.read_text()):
        errors.append(f'Local domain input must use ProcessingContext without fabricated transport metadata: {name}')
task_values = (ROOT / 'MobileHarness/Agents/Support/Communication/AgentTasks.swift').read_text()
local_task_values = task_values.split('public struct AgentTaskInputIntent:', 1)[-1]
if re.search(r'\b(?:AgentInput|InputMetadata)\s*\(', local_task_values):
    errors.append('Local task input must use ProcessingContext without fabricated transport metadata')
host_interaction = (ROOT / 'MobileHarness/Agents/Assistant/AssistantExecutionSession.swift').read_text()
if re.search(r'\b(?:ExternalInputAdapter|ExternalInputDraft|AgentPeerTransport)\b', host_interaction):
    errors.append('Local interaction must not route through external transport')
for directory in ('MobileHarness/Agents/Support/Core', 'MobileHarness/Gateway'):
    for source in (ROOT / directory).rglob('*.swift'):
        content = source.read_text()
        if any(marker in content for marker in ('"speech.', '"vision.', '"sound.', '"phone.', 'gray64', 'PerceptionMessage')):
            errors.append(f'Domain communication policy in generic infrastructure: {source.relative_to(ROOT)}')
if (ROOT / 'MobileHarness/Agents/Support/Core/Communication/PerceptionInput.swift').exists() or (ROOT / 'MobileHarness/Agents/Support/Core/ImageInput.swift').exists():
    errors.append('Domain/media input definitions must not return to Core')
if re.search(r'public enum AgentMessage\b', (ROOT / 'MobileHarness/Agents/Support/Core/Communication/AgentMessaging.swift').read_text()):
    errors.append('Core AgentMessage must remain generic, not a closed business enum')

# Core resources/results and lexical parsing must remain business-neutral.
for source in [*(ROOT / 'MobileHarness/Agents/Support/Core').rglob('*.swift'), *(ROOT / 'MobileHarness/Gateway').rglob('*.swift')]:
    content = source.read_text()
    if any(marker in content for marker in ('"camera.capture"', 'cameraCapture', 'public let motor: Int', 'public let target: Int', 'public let observed: Int', 'case targetNotReached', 'case invalidPose', 'controlNotReady', 'feedbackTimeout')):
        errors.append(f'Concrete resource/result policy in generic infrastructure: {source.relative_to(ROOT)}')
sentence_source = (ROOT / 'MobileHarness/Agents/Support/Core/Generation/SentenceFunctionBuffer.swift').read_text()
if re.search(r'containsHanzi\s*\?\s*60\s*:\s*120', sentence_source):
    errors.append('Assistant soft text limits must not be fixed in Core')

# Speech helpers own perception only, independently of Agent transport/presentation.
speech_root = ROOT / 'MobileHarness/Agents/SpeechPerception'
for name, filename in (
    ('VoiceActivitySegmenter', 'VoiceActivitySegmenter.swift'),
    ('SpeechBoundaryPolicy', 'SpeechBoundaryPolicy.swift'),
    ('SpeechRecognitionTurn', 'SpeechRecognitionTurn.swift'),
    ('TranscriptAccumulator', 'SpeechRecognitionTurn.swift'),
):
    source = ROOT / 'MobileHarness/Actions/Tree/Speech/Detection' / filename
    if not source.is_file():
        errors.append(f'Missing speech helper: {name}')
        continue
    content = source.read_text()
    if not re.search(rf'\b(?:struct|actor|class|enum)\s+{name}\b', content):
        errors.append(f'Missing speech helper declaration: {name}')
    imports = re.findall(r'^import (\w+)', content, re.MULTILINE)
    if set(imports) - {'Foundation', 'ModelKit', 'OSLog'}:
        errors.append(f'{name} must not import transport, UI or device modules')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    # Generated request factories only build typed arguments. Provider methods remain forbidden.
    code = re.sub(r'\bSpeech\.(?:Synthesis\.synthesize|Recognition\.transcribe)\s*\(', 'node_request(', source.read_text())
    if re.search(r'\.(?:synthesize|transcribe|detectVoiceActivity|openAcousticStream|openKeywords)\s*\(', code):
        errors.append(f'Speech provider sessions belong to Actions/Tree/Speech: {source.relative_to(ROOT)}')
if (speech_root / 'LiveSpeechInput.swift').exists():
    errors.append('Obsolete LiveSpeechInput must not duplicate SpeechRecognitionTurn')

sound_estimator = ROOT / 'MobileHarness/Actions/Tree/Speech/Detection/SoundSourceEstimator.swift'
if not sound_estimator.exists() or set(re.findall(r'^import (\w+)', sound_estimator.read_text(), re.MULTILINE)) - {'Foundation', 'FunctionContracts'}:
    errors.append('SoundSourceEstimator must remain independent of device and provider APIs')

# Settings diagnostics delegates whole session work to Lifecycle; never duplicate capture or DSP here.
audio_workflow = ROOT / 'MobileHarness/UI/Diagnostics/AudioDetectionWorkflow.swift'
if audio_workflow.exists() and re.search(
    r'\b(?:SpeechPerceptionAgent|SoundSourceEstimator|StreamingMonoPCMResampler|AppleAudioIO|AgentPeerTransport|AgentOutputRouter)\s*\(',
    audio_workflow.read_text(),
):
    errors.append('AudioDetectionWorkflow must use an injected whole endpoint, not construct capture/Agent/DSP services')
audio_context = ROOT / 'MobileHarness/PlatformKit/Audio/AudioCaptureContext.swift'
if audio_context.exists() and re.findall(r'^import (\w+)', audio_context.read_text(), re.MULTILINE):
    errors.append('AudioCaptureContext must remain an independent native SDK fact value')

# A domain owns one executable catalog; protocol adapters share definition/result types.
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if re.search(r'\b(?:ToolDefinition|ToolResource)\b', source.read_text()):
        errors.append(f'Retired protocol naming alias: {source.relative_to(ROOT)}')
input_contract = (actions_root / 'Support/Contracts/FunctionInput.swift').read_text()
request_contract = (actions_root / 'Support/Contracts/FunctionRequest.swift').read_text()
if 'public protocol FunctionInput: Sendable' not in input_contract or re.search(r'\b(?:channel|protocols|ActionRequest|ToolRequest)\b', request_contract):
    errors.append('Function contracts must expose standard input without call protocol or Channel')
for source in tree_root.glob('*/Support/*Module.swift'):
    if ': CapabilityModule' in source.read_text() and 'public var definitions:' not in source.read_text():
        errors.append(f'Domain lacks canonical executable catalog: {source.relative_to(ROOT)}')

for retired in ('ActionRegistry', 'ToolRegistry', 'ActionExecutor', 'ToolExecutor', 'ActionInvocation',
                'ActionRequest', 'ToolRequest', 'ActionBindingModule', 'ToolModule', 'ActionDispatcher'):
    if any((ROOT / 'MobileHarness').rglob(retired + '.swift')):
        errors.append(f'Retired call adapter recreated: {retired}')
if 'function.validate()' not in (ROOT / 'MobileHarness/Actions/Support/Function/FunctionRegistry.swift').read_text():
    errors.append('Function registration must validate executable metadata')
if targets['Agents'].get('path') != 'MobileHarness/Agents':
    errors.append('Agents must own its sources and packaged assets under MobileHarness/Agents')
agent_root = ROOT / 'MobileHarness/Agents'
declared_resources = {Path(item['path']) for item in targets['Agents'].get('resources', [])}
expected_resources = set()
installed_configurations = set()
if (agent_root / 'Resources').exists():
    errors.append('Role-specific resources must live under the owning Agent')
for source in agent_root.glob('*/Resources/*.bundle/Agent.json'):
    name = source.parent.parent.parent.name
    package = Path(name) / 'Resources' / f'{name}.bundle'
    if (not re.fullmatch(r'[A-Z][A-Za-z0-9]*', name) or source.parent != agent_root / package
            or not source.resolve().is_relative_to((agent_root / name).resolve())):
        errors.append(f'Invalid or unconfined role configuration: {source}')
        continue
    expected_resources.add(package)
    installed_configurations.add(source)
    configuration = json.loads(source.read_text())
    if configuration.get('version') != 17 or configuration.get('id') != name[0].lower() + name[1:]:
        errors.append(f'Invalid role identity or schema version: {source}')
    if configuration.get('category') not in ('perception', 'cognition'):
        errors.append(f'Invalid Agent category: {source}')
    if not (agent_root / name / f'{name}Agent.swift').is_file():
        errors.append(f'Missing canonical Agent: {name}')
    actions = configuration.get('actions')
    if (not isinstance(actions, dict) or not set(actions) <= {'startup', 'maximumDynamicLoads'}
            or not isinstance(actions.get('startup'), list)):
        errors.append(f'Agent.json must declare startup paths: {source}')
    elif 'maximumDynamicLoads' in actions:
        limit = actions['maximumDynamicLoads']
        if type(limit) is not int or not 1 <= limit <= 128:
            errors.append(f'Invalid maximumDynamicLoads: {source}')
    if any(key in configuration for key in ('skills', 'baseSkills', 'permissions', 'functions', 'tools', 'states')):
        errors.append(f'Retired role configuration fields: {source}')
if (not expected_resources or declared_resources != expected_resources
        or installed_configurations != set(agent_root.rglob('Agent.json'))):
    errors.append('Agents must package every role resource directory exactly once')
if any(file for package in expected_resources for file in (agent_root / package).rglob('*.swift')):
    errors.append('Agent resource packages must not contain compiled code')
if any(agent_root.rglob('*.agent.json')):
    errors.append('Retired Agent configuration remains outside Resources')
for source in (ROOT / 'MobileHarness').rglob('*'):
    if source.is_file() and source.suffix in {'.swift', '.json'} and re.search(r'\b(?:ConversationMemoryAgent|conversationMemory|ConversationMemoryIntent|ResourceManagementAgent|resourceManagement|ResourceIntentRuntime|ResourceIntentFailure)\b', source.read_text()):
        errors.append(f'Retired Memory role alias: {source.relative_to(ROOT)}')
if errors:
    raise SystemExit('\n'.join(errors))
print('ModelKit boundaries: source imports, target dependencies, test location and directory documentation passed.')
# Runtime model catalog is the only model payload staged into either App variant.
# Model acquisition is self-contained; hosts cannot reintroduce the old file adapters.
for retired in ('ArtifactServices.swift', 'ModelArtifactStorageAdapter.swift', 'ModelDownloadBackgroundService.swift'):
    if (ROOT / 'MobileHarness/Actions/Tree/UI/Resources' / retired).exists():
        errors.append(f'Model acquisition implementation outside ModelKit: {retired}')
app_container = (ROOT / 'MobileHarness/App/Composition/ApplicationContainer.swift').read_text()
if 'prepareArtifacts:' in app_container or 'Models/installed' in app_container:
    errors.append('App must not inject model filesystem space or adapters')
if 'public let models:' in (ROOT / 'MobileHarness/Storage/Files/FilesContainer.swift').read_text():
    errors.append('Storage must not own a model file namespace')
model_catalog = ROOT / 'MobileHarness/ModelKit/Support/Config/model-catalog.json'
if not model_catalog.is_file():
    raise SystemExit('Missing runtime model catalog')
catalog = json.loads(model_catalog.read_text())
production_artifact_ids = {
    'moss-tts-nano', 'silero', 'gemma4-e2b', 'yolo26n-pose', 'retinaface', 'mediapipe-hand',
    'nemotron', 'd3-edge', 'vela3-fast', 'vela3.1-fast', 'laya-multilingual', 'deepfilternet3',
    'kokoro-82m', 'smart-turn', 'zipformer-kws',
}
if catalog.get('schemaVersion') != 2 or {entry.get('id') for entry in catalog.get('packages', [])} != production_artifact_ids:
    raise SystemExit('Invalid production model catalog')
for entry in catalog['packages']:
    source = entry['source']
    if 'files' in entry or not entry.get('requiredFiles'):
        raise SystemExit('Catalog must declare sources and required files, not resolved file manifests')
    if source['kind'] == 'huggingface':
        if not source.get('repoId') or not source.get('allowPatterns') or 'url' in source or 'sha256' in source:
            raise SystemExit('Invalid declarative Hub source')
    elif source['kind'] != 'urlArchive' or not source.get('url'):
        raise SystemExit('Invalid archive source')
for platform in ('iphoneos', 'iphonesimulator'):
    content = (ROOT / f'Config/Voice-Models-{platform}-Inputs.xcfilelist').read_text()
    model_inputs = [line for line in content.splitlines() if '/ModelKit/Support/Config/' in line]
    if model_inputs != ['$(SRCROOT)/MobileHarness/ModelKit/Support/Config/model-catalog.json']:
        raise SystemExit('App staging must not depend on model weights')
print('Model resources: declarative catalog and metadata-only App staging passed.')

# SDK contracts must be owned by the SDK, never aliases or re-exported application values.
for directory in ('ModelKit', 'PlatformKit'):
    for source in (ROOT / 'MobileHarness' / directory).rglob('*.swift'):
        if re.search(r'@_exported\s+import\s+Types|\bTypes\.', source.read_text()):
            raise SystemExit(f'SDK exports application values: {source.relative_to(ROOT)}')
if (ROOT / 'MobileHarness/Types/Audio/MicrophoneFrame.swift').exists():
    raise SystemExit('MicrophoneFrame must be owned by PlatformKit')
for source in integration_sources:
    if source == ROOT / 'MobileHarness/Actions/Tree/Vision/Pose/PoseInferenceSession.swift' or source == ROOT / 'MobileHarness/Actions/Tree/Speech/Detection/SpeechInputSession.swift':
        continue
    if re.search(r'\bImageFrame\s*\(|\bStreamingMonoPCMResampler\s*\(', source.read_text()):
        raise SystemExit(f'Model input preparation belongs to Vision.Pose or Speech.Detection: {source.relative_to(ROOT)}')
if 'resolveImage:' in (ROOT / 'MobileHarness/Agents/AgentContainer.swift').read_text():
    raise SystemExit('App must not inject model image conversion into VisionPerception')
print('SDK-owned values and caller-owned model input adaptation passed.')

# Generic input contracts cannot own business Agent messages.
domain_names = {'SpeechPhase', 'SpeechValidationError', 'PoseObservation', 'VisionValidationError'}
for source in (ROOT / 'MobileHarness/Agents/Support/Core/Input').rglob('*.swift'):
    declared = set(re.findall(r'\b(?:struct|enum|protocol|typealias)\s+(\w+)', source.read_text()))
    if declared & domain_names:
        raise SystemExit(f'Agent-domain value in generic input contracts: {source.relative_to(ROOT)}')
for name, path in [
    ('SpeechPhase', 'Actions/Tree/Speech/Detection/SpeechInput.swift'),
    ('PoseObservation', 'Actions/Tree/Vision/Pose/PoseObservation.swift'),
]:
    source = ROOT / 'MobileHarness' / path
    if not source.is_file() or not re.search(r'\b(?:struct|enum) ' + name + r'\b', source.read_text()):
        raise SystemExit(f'Missing domain value at its owning boundary: {name}')
if re.search(r'\b(?:outOfOrder|wrongSession)\b', (ROOT / 'MobileHarness/Agents/Support/Core/Input/ImageInput.swift').read_text()):
    raise SystemExit('Image transport values must not own receiver ordering/session policy')
print('Agent-domain values and transport/presentation ownership passed.')

if not (ROOT / "MobileHarness/UI/Camera/PoseOverlay.swift").is_file():
    raise SystemExit("Missing UI-owned PoseOverlay")

for filename, names in [('AudioInput.swift', {'AudioInput', 'AudioValidationError'}), ('ImageInput.swift', {'ImageInput', 'ImageInputError'})]:
    source = ROOT / 'MobileHarness/Agents/Support/Core/Input' / filename
    declarations = set(re.findall(r'public (?:struct|enum|protocol) (\w+)', source.read_text()))
    if not names <= declarations:
        raise SystemExit(f'Missing generic input contracts in {filename}')
    if set(re.findall(r'\bimport\s+(\w+)', source.read_text())) - {'Foundation'}:
        raise SystemExit(f'Input contracts must import Foundation only: {filename}')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    if re.search(r'\b(?:struct|enum|typealias)\s+PoseOverlay\b', source.read_text()):
        raise SystemExit(f'Presentation value belongs to UI: {source.relative_to(ROOT)}')
print('Retired Types and module-owned input/presentation contracts passed.')

# SDK failures carry diagnostics; localized presentation belongs to consumers.
for source in KIT.rglob('*.swift'):
    content = source.read_text()
    if re.search(r'(?:reason:\s*|CapabilityError\.(?:unavailable|invalidRequest)\(\s*)"[^"\n]*[\u4e00-\u9fff]', content):
        raise SystemExit(f'Localized capability diagnostic in ModelKit: {source.relative_to(ROOT)}')
print('ModelKit diagnostics remain independent of localized presentation.')

# Execution Runtime must not regain concrete resources or device classification.
for source in target_sources(targets['ExecutionRuntime']) | target_sources(targets['CallRuntime']):
    content = source.read_text()
    if any(marker in content for marker in ('cameraCapture', '"camera.capture"', 'invalidPose', 'controlNotReady', 'feedbackTimeout', 'completionTimeout', 'feedbackLost', 'targetNotReached', 'sendingFailed')):
        raise SystemExit(f'Domain vocabulary in execution Runtime: {source.relative_to(ROOT)}')
print('Execution Runtime uses generic resources and producer-owned failure classification.')

# Manual submission is asynchronous App ownership, not an alternate timer-based Action executor.
manual_workflow = (ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmControlService.swift').read_text()
manual_section = manual_workflow.split('public func tryAction', 1)[1].split('private func joinCancelledControl', 1)[0]
if 'controller.performPlan' not in manual_section or 'plan.submit' in manual_section or 'link.sendLive' in manual_section:
    raise SystemExit('Settings presets must reuse Actions segment-feedback execution.')
plan_source = (ROOT / 'MobileHarness/Actions/Tree/NexArm/Motion/NexArmMotionPlan.swift').read_text()
if 'Task.sleep' in plan_source:
    raise SystemExit('Motion recipes must not implement nominal-frame playback sleeps.')
print('Settings presets reuse Actions segment feedback under cancellable module ownership.')

connect_source = manual_workflow.split('public func connect', 1)[1].split('public func disconnect', 1)[0]
if any(probe in connect_source for probe in ('verifyCompatibility(', 'prepareArmControl(', 'indicateConnection(', 'readState(')):
    raise SystemExit('App BLE connection must use passive feedback without active probes.')
print('NexArm connection uses native subscription and passive feedback.')

# Native diagnostics and execution results have independent owners and effects.
execution_section = manual_workflow.split('public func tryAction', 1)[1]
if any(marker in execution_section for marker in ('recordIncident(', 'appendIncident(', 'recordConnectionEvent(', 'recordLifecycleEvent(', 'recordRecoveryEvent(', 'requestRecovery(', 'state.error =', 'state.transportIssue =', 'state.notice =', 'handleControlFailure', 'stalledSince')):
    raise SystemExit('Execution/manual control must not write Bluetooth diagnostics or initiate recovery.')
recovery_source = (ROOT / 'MobileHarness/Actions/Tree/NexArm/Connection/BluetoothRecovery.swift').read_text()
if re.search(r'\b(?:import Actions|NexArmActionError|NexArmExecutionError|case resources)\b', recovery_source):
    raise SystemExit('Bluetooth recovery must not depend on Action failures/resources.')
if 'BluetoothSettingsState' in (ROOT / 'MobileHarness/UI/Conversation/ConversationView.swift').read_text():
    raise SystemExit('Home conversation must not observe Bluetooth state.')
for filename in ('Actions/Composition/RuntimePresentation.swift', 'Actions/Tree/Camera/CameraCoordinator.swift', 'UI/Camera/CameraState.swift'):
    source = (ROOT / 'MobileHarness' / filename).read_text()
    if 'trackingMessage' in source or 'trackingStatus' in source:
        raise SystemExit('Tracking execution failures belong only in home scheduling issues.')
native_source = (ROOT / 'MobileHarness/PlatformKit/Connectivity/NexArm/NexArmBluetooth.swift').read_text()
if not all(marker in native_source for marker in ('public var failure:', 'feedbackHealthy', 'isSendBlocked', 'cancelBlockedWrite')):
    raise SystemExit('SDK must own latest native status and blocked-write detection.')
if re.search(r'\b(?:ActionReport|ActionFailure|NexArmExecutionError|ToolResponse|ResourceID|AgentID)\b', native_source):
    raise SystemExit('Bluetooth SDK diagnostics must not know execution context.')
print('Bluetooth current status and execution results remain independent.')

# Keep invocation outcomes and recovery context scoped to their actual owner.
adapter_source = (ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmBehaviorAdapter.swift').read_text()
if 'lastActionReport' in manual_workflow or 'lastActionReport' in adapter_source:
    raise SystemExit('Motor reports must return to invocation-scoped sinks, not a shared last-result field.')
settings_source = (ROOT / 'MobileHarness/UI/Settings/BluetoothSettingsState.swift').read_text()
if re.search(r'public var (?:motionStatus|executing|testing|resetting|refreshing|controlValidated)\b', settings_source):
    raise SystemExit('Retired Bluetooth execution/verification presentation state must not return.')
controller_source = (ROOT / 'MobileHarness/Actions/Tree/NexArm/NexArmActionController.swift').read_text()
if 'indicateConnection' in controller_source or 'connectionIndicationUsed' in controller_source:
    raise SystemExit('Retired connection-indication motion must not return.')
protocol_source = (ROOT / 'MobileHarness/PlatformKit/Connectivity/NexArm/NexArmProtocol.swift').read_text()
if 'feedbackLost' in protocol_source:
    raise SystemExit('Action completion feedback timeout must remain outside native protocol errors.')
print('Invocation report ownership, independent native categories and retired implementation checks pass.')

# Error semantics must stay in their owning layer after admission and replacement.
if 'unsupportedFirmware' in protocol_source or 'firmwareUnavailable' in protocol_source:
    raise SystemExit('Firmware policy errors belong to Actions, not the native protocol SDK.')
if 'guard liveControlID == nil, observationID == nil else { throw CancellationError() }' in native_source:
    raise SystemExit('Channel admission must not impersonate task cancellation.')
settings_view = (ROOT / 'MobileHarness/Actions/Tree/Settings/Bluetooth/BluetoothSettingsView.swift').read_text()
for source in (manual_workflow, native_source, settings_source, settings_view):
    if any(marker in source for marker in ('BluetoothIncident', 'NexArmBluetoothDiagnostics', 'clearIncidents', 'consumeNativeIncidents', 'appendIncident', 'recordRecoveryEvent', 'incidentDevices')):
        raise SystemExit('Retired Bluetooth incident history must not return; retain current state only.')
if 'state.rowIntent(for: device.id)' not in settings_view or 'case .connect: controls.connect(device.id)' not in settings_view or 'case .openDetail: deviceForDetail = device' not in settings_view:
    raise SystemExit('Bluetooth row taps must connect disconnected devices and open only connected details.')
if 'navigationDestination(item: $deviceForDetail)' not in settings_view or 'connectionButton(' in settings_view:
    raise SystemExit('Bluetooth details require one tap-owned local destination, without duplicate connect rows.')
if any(marker in settings_source + settings_view for marker in ('detailDevice', 'pendingDetailDevice', 'resolveDeviceNavigation', 'selectDevice(', '.onAppear', '.onChange(of: state.phase)')):
    raise SystemExit('Bluetooth connection snapshots and page appearance must not mutate navigation or auto-open details.')
if 'LabeledContent("通信"' in settings_view:
    raise SystemExit('Bluetooth communication issues belong to the combined connection status and current error.')
tool_contract = (ROOT / 'MobileHarness/Actions/Support/Contracts/ToolResponse.swift').read_text()
if 'typealias FailureCode = ActionExecutionFailureCode' not in tool_contract or 'ActionExecutionFailureProviding' not in (actions_root / 'Support/Contracts/ActionExecutionFailure.swift').read_text():
    raise SystemExit('Tools require independent bounded producer failure codes.')
print('Latest Bluetooth status and independent Tool failure codes pass.')

for retired in (actions_root / 'Support/Contracts/ActionSession.swift',
                actions_root / 'Support/Contracts/ActionContext.swift',
                ROOT / 'MobileHarness/Agents/Support/Context/AgentPromptSelection.swift'):
    if retired.exists():
        raise SystemExit(f'{retired.name} duplicates shared Actions ownership.')
if 'func session(' in (actions_root / 'ActionsContainer.swift').read_text():
    raise SystemExit('ActionsContainer exposes a shared root and Shell. Bind prompt context on the root Channel.')

# Returning Tool feedback must not use the public external Signal entry point.
tool_dispatch_source = (ROOT / 'MobileHarness/Agents/Support/Execution/ToolDispatcher.swift').read_text()
if 'node.call(request)' not in tool_dispatch_source:
    raise SystemExit('Authorized model and Swift requests must enter NodeClient.call.')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    if re.search(r'\b(?:CapabilityTree|ActionShell)\s*\(', source.read_text()):
        raise SystemExit(f'{source.name} must use the installed Actions tree and Shell.')
    if re.search(r'\b(?:ActionContext|ActionSession|AgentActionSessions|runsInSession|sessionCommands)\b', source.read_text()):
        raise SystemExit(f'{source.name} uses an obsolete Actions context or dispatch route.')
    if re.search(r'\b(?:ToolCall|callTool|callInternalTool)\b|\bexecutor\.execute\s*\(|\bFunctionInvocation\s*\(', source.read_text()):
        raise SystemExit(f'{source.name} bypasses scoped Node calls or uses a retired Tool interface.')
if 'feedback.deliverToolResult(' not in tool_dispatch_source:
    raise SystemExit('Returning Tool feedback must use captured-owner runtime admission.')
output_envelope_source = (ROOT / 'MobileHarness/Agents/Support/Core/Output/OutputEnvelope.swift').read_text()
if 'context.provenance' not in output_envelope_source:
    raise SystemExit('Output envelopes must retain original Signal context for feedback.')

# Resource progress belongs to root input adaptation, never a page-owned polling loop.
resource_view = (ROOT / 'MobileHarness/Actions/Tree/Settings/Models/ModelResourcesView.swift').read_text()
if 'controls.refresh()' in resource_view or 'Task.sleep(for: .seconds(1))' in resource_view:
    raise SystemExit('Resource page cannot own status polling.')
observer_source = (ROOT / 'MobileHarness/Agents/ApplicationControl/Input/ResourceObservationSession.swift').read_text()
if set(re.findall(r'\bimport\s+(\w+)', observer_source)) - {'Foundation', 'ModelKit'}:
    raise SystemExit('Resource observation must remain independent of business mutations.')
if 'Task.sleep' in observer_source or 'JSONEncoder' in observer_source:
    raise SystemExit('Resource changes must not use periodic sampling or JSON fingerprints.')


# Runtime business state is memory-owned; only normalized record repositories are durable.
for owner in ('App', 'Agents'):
    for source in (ROOT / 'MobileHarness' / owner).rglob('*.swift'):
        text = source.read_text()
        if 'FileDocumentStore<AgentContext' in text or '.runtime-context.json' in text:
            raise SystemExit(f'{source}: Agent runtime state must not use JSON files.')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if re.search(r'\b(?:StateKey|StateWriter)\s*<\s*AgentContext\b', source.read_text()):
        raise SystemExit(f'{source}: Private AgentContext cannot be a public State value.')
context_repository = (ROOT / 'MobileHarness/Agents/Support/Context/AgentContextRepository.swift').read_text()
if 'installPublicProjection' in context_repository:
    raise SystemExit('Private AgentContext must not be registered in public State.')
for source in [ROOT / 'MobileHarness/Agents/Assistant/AssistantContextState.swift', *sorted((ROOT / 'MobileHarness/Agents/Assistant').rglob('AssistantChat*.swift'))]:
    relative = source.relative_to(ROOT / 'MobileHarness')
    text = source.read_text()
    if any(label in text for label in ('Task transition result (data)', 'Runtime camera facts (data', 'Current task and Skill state (data')):
        raise SystemExit(f'{relative}: Retired synthetic state-user injection must not return.')
if 'ContextDocumentAdapter' in context_repository or 'AssistantConversationRecovery' in (ROOT / 'MobileHarness/Agents/Assistant/AssistantContextState.swift').read_text():
    raise SystemExit('Retired Context JSON adapters and duplicate Task recovery blobs must stay removed.')
print('Runtime memory-state and database record lifecycle boundaries pass.')

# Technical logs are a direct presentation path.
application_control_config = json.loads((ROOT / 'MobileHarness/Agents/ApplicationControl/Resources/ApplicationControl.bundle/Agent.json').read_text())
if any('runtime' in value.get('sources', []) for value in application_control_config['channels'].values()):
    raise SystemExit('Native diagnostics must be observed directly, not subscribed through Gateway.')
application_control = (ROOT / 'MobileHarness/Agents/ApplicationControl/Workflow/ApplicationDiagnosticPresentation.swift').read_text()
if 'publishIssue(issue, showsToast)' not in application_control:
    raise SystemExit('ApplicationControl must publish classified runtime issues directly.')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if 'UI.RuntimeDiagnostics.recordFailure' in source.read_text():
        raise SystemExit(f'Retired runtime diagnostics call remains: {source.relative_to(ROOT)}')
runtime_presentation = (ROOT / 'MobileHarness/Actions/Composition/RuntimePresentation.swift').read_text()
if 'invocation.context.source == "applicationControl"' in runtime_presentation:
    raise SystemExit('Actions must not duplicate Agent role authorization.')
print('ApplicationControl owns diagnostic policy and directly publishes runtime issues.')

# UI presentation models are owned by the UI root; consumers receive read-only capability protocols.
ui_model_names = ('ConversationState', 'RuntimeLogState', 'SettingsState', 'ModelResourcesState', 'NavigationState', 'ConversationHistoryState', 'BluetoothSettingsState', 'SpeechDiagnosticState', 'AudioDetectionState', 'ConversationExpressionPresentation', 'HomeEffectsWorkflow', 'CapturedPhotoPresentation')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if ROOT / 'MobileHarness/UI' in source.parents:
        continue
    if re.search(r'\b(?:' + '|'.join(ui_model_names) + r')\s*\(', source.read_text()):
        raise SystemExit(f'UI root must own presentation construction: {source.relative_to(ROOT)}')
ui_root_source = (ROOT / 'MobileHarness/UI/UIContainer.swift').read_text()
ui_registry_source = (ROOT / 'MobileHarness/App/Composition/ApplicationContainer.swift').read_text()
for property_name in ('home', 'camera', 'settings', 'modelResources', 'navigation', 'history', 'album', 'devices', 'diagnostics', 'windows', 'island'):
    if f'public let {property_name}:' not in ui_root_source or f'self.ui().{property_name}' not in ui_registry_source:
        raise SystemExit(f'UI root and App must share the {property_name} capability.')
conversation_view_source = (ROOT / 'MobileHarness/UI/Conversation/ConversationView.swift').read_text()
if '.task(id: issue.id)' in conversation_view_source:
    raise SystemExit('Toast expiry belongs to the UI root, never the page.')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    if source.name in {'AgentContainer.swift', 'AssistantContainer.swift', 'ApplicationControlContainer.swift', 'MemoryContainer.swift', 'SpeechPerceptionContainer.swift', 'VisionPerceptionContainer.swift', 'VoiceInteractionSession.swift'}:
        continue  # Read-only view-provider fields, not business mutation handles.
    if re.search(r':\s*(?:' + '|'.join(ui_model_names[:9]) + r')\b', source.read_text()):
        raise SystemExit(f'Agent business consumers require narrow presentation interfaces: {source.relative_to(ROOT)}')
print('UI root owns eleven capabilities and presentation construction; App shares them through explicit registration.')

native_audio_source = (ROOT / 'MobileHarness/PlatformKit/Audio/AppleAudioIO.swift').read_text()
if re.search(r'\.report\(\s*"audio"\s*,\s*"routeChanged"', native_audio_source):
    raise SystemExit('Audio route facts must not be reported as container execution failures.')
if re.search(r'NativeAudioEvent\s*:[^{]*\bError\b', audio_context.read_text()):
    raise SystemExit('NativeAudioEvent must remain a device fact rather than an Error type.')
print('Audio route facts are separate from container execution failures.')

# Native output graph mutation must remain outside the MainActor controller.
audio_io = (ROOT / 'MobileHarness/PlatformKit/Audio/AppleAudioIO.swift').read_text()
audio_controller = audio_io.split('public final class AppleAudioIO', 1)[1]
if 'private actor NativePlaybackGraph' not in audio_io or 'AVAudioPlayerNode()' in audio_controller:
    raise SystemExit('Native playback graph must have its own actor owner')

# UI organization: keep one owner per feature and retire comparison-only paths.
ui_root = ROOT / 'MobileHarness/UI'
for name in ('UIContainer.swift', 'UIFailure.swift'):
    source = ui_root / name
    if not source.is_file() or list(ui_root.rglob(name)) != [source]:
        raise SystemExit(f'UI module entry/contracts require a unique root owner: {name}')
for declaration in ('typealias UIFailureReporting', 'enum UIContainerError'):
    if declaration not in (ui_root / 'UIFailure.swift').read_text():
        raise SystemExit(f'UI failure contract must own {declaration}')
for source in (ui_root / 'Shared').glob('*.swift'):
    sdk_imports = {
        'SignalListener.swift': {'Foundation', 'Synchronization'},
        'PresentationCapture.swift': {'Foundation', 'SwiftUI', 'UIKit'},
    }
    if imported_modules(source.read_text()) != sdk_imports.get(source.name, {'Foundation'}):
        raise SystemExit(f'Unexpected shared UI SDK imports: {source.name}')
    if re.search(r'\b(?:HomeInput|CameraInput|CameraSettings|SettingsInput|SettingsReply|ResourcesInput|ResourcesReply|HistoryInput|HistoryReply|DeviceInput|NavigationState|CloudSettingsDraft)\b', source.read_text()):
        raise SystemExit(f'Feature types leaked into shared UI mechanisms: {source.name}')
retired_ui_files = (
    'Components/CompanionEyes.swift', 'Camera/PoseOverlayProjection.swift',
    'Conversation/ExecutionLogState.swift', 'Conversation/PresentationPorts.swift',
    'Settings/SettingsProviderOperations.swift', 'Settings/ModelResourceRequests.swift',
    'Settings/UISettingsContainers.swift', 'Settings/AudioDetectionState.swift',
    'Settings/AudioDetectionSection.swift',
)
for relative in retired_ui_files:
    if (ui_root / relative).exists():
        raise SystemExit(f'Retired UI implementation must not return: {relative}')
ui_sources = '\n'.join(source.read_text() for source in ui_root.rglob('*.swift'))
if re.search(r'\b(?:ConversationVisualPreview|ActionActivityVisualPreview|OSSignposter|sensorPoint)\b', ui_sources):
    raise SystemExit('UI must not retain synthetic preview routes, comparison probes or legacy projection')
for relative, declarations in {
    'Root/NavigationState.swift': ('class UINavigationContainer', 'class NavigationState'),
    'Conversation/UIHomeContainer.swift': ('enum HomeInput',),
    'Camera/UICameraContainer.swift': ('struct CameraInput',),
    'Settings/SettingsState.swift': ('class UISettingsContainer', 'struct SettingsProviderOperations', 'enum SettingsInput', 'enum SettingsReply'),
    'Settings/ModelResourcesState.swift': ('class UIModelResourcesContainer', 'protocol ModelResourcesOperating', 'enum ResourcesInput', 'enum ResourcesReply'),
    'Settings/ConversationHistoryState.swift': ('class UIHistoryContainer', 'enum HistoryInput', 'enum HistoryReply'),
    'Settings/BluetoothSettingsState.swift': ('class UIDeviceSettingsContainer', 'struct DeviceInput'),
    'Diagnostics/AudioDetectionWorkflow.swift': ('class AudioDetectionState',),
    'Conversation/NativeCompanionSurface.swift': ('struct CompanionEyes',),
}.items():
    content = (ui_root / relative).read_text()
    if any(declaration not in content for declaration in declarations):
        raise SystemExit(f'UI feature ownership drift: {relative}')
for relative, declaration in {
    'Speech/Detection/AudioDetectionSection.swift': 'struct AudioDetectionSection',
    'Album/Presentation/AlbumView.swift': 'struct AlbumView',
    'Camera/Preview/CameraWindowContent.swift': 'struct CameraWindowContent',
    'History/Presentation/ConversationHistoryView.swift': 'struct ConversationHistoryView',
    'History/Presentation/WriterRecordsView.swift': 'struct WriterRecordsView',
    'Settings/SettingsMenuView.swift': 'struct SettingsMenuView',
}.items():
    if declaration in ui_sources or declaration not in (ROOT / 'MobileHarness/Actions/Tree' / relative).read_text():
        raise SystemExit(f'App presentation ownership drift: {relative}')
print('UI feature ownership and retired comparison-code checks pass.')

# Foundational modules expose native contracts only; Signal adaptation stays in Gateway.
for module in ('PlatformKit', 'Storage', 'ModelKit'):
    for source in (ROOT / 'MobileHarness' / module).rglob('*.swift'):
        code = re.sub(r'//[^\n]*|/\*.*?\*/', '', source.read_text(), flags=re.S)
        if re.search(r'\b(?:AgentInput|ActionInvocation|AgentPeerTransport|AgentOutputRouter|ExecutionCausality|SignalMetadata)\b', code):
            raise SystemExit(f'Communication/business contract in foundational SDK: {source.relative_to(ROOT)}')
vision_container = (ROOT / 'MobileHarness/PlatformKit/Vision/VisionContainer.swift').read_text()
audio_container = (ROOT / 'MobileHarness/PlatformKit/Audio/AudioContainer.swift').read_text()
if not re.search(r'var camera:\s*any CameraCapturing', vision_container):
    raise SystemExit('Vision root must expose its camera protocol')
if not re.search(r'func io\([^)]*\)\s*->\s*any AudioInputOutput', audio_container):
    raise SystemExit('Audio root must expose its I/O protocol')
camera_contract = (ROOT / 'MobileHarness/PlatformKit/Vision/CameraCapturing.swift').read_text()
if re.search(r'CameraEvent\s*:[^{]*\bError\b', camera_contract):
    raise SystemExit('CameraEvent is a device fact, not an execution Error')
if re.search(r'\b(?:prepareClip|discardPreparedClip|playbackSampleOffset|preparedClipRate)\b', audio_io):
    raise SystemExit('Unused native output warmup/cursor API must remain retired')
for folder in ('Agents', 'Actions'):
    for source in (ROOT / 'MobileHarness' / folder).rglob('*.swift'):
        if re.search(r':\s*AppleAudioIO\b', source.read_text()):
            raise SystemExit(f'Business consumers require AudioInputOutput: {source.relative_to(ROOT)}')
for retired in ('DocumentStorageError.swift', 'RecordStorageError.swift'):
    if (ROOT / 'MobileHarness/Storage/Support/Contracts' / retired).exists():
        raise SystemExit('Shared storage errors must have one source owner')
print('Foundation capability ports, native facts and Gateway conversion boundaries pass.')

for method, port in (('cue', 'CuePlaying'), ('haptic', 'HapticFeedbackProviding')):
    if not re.search(r'func ' + method + r'\([^)]*\)\s*->\s*any ' + port, audio_container):
        raise SystemExit(f'Audio root must expose {port}')
for folder in ('Agents', 'Actions'):
    for source in (ROOT / 'MobileHarness' / folder).rglob('*.swift'):
        if re.search(r':\s*(?:NativeCuePlayback|NativeHapticFeedback)\s*[,\n)]', source.read_text()):
            raise SystemExit(f'Business feedback consumers require protocol ports: {source.relative_to(ROOT)}')

# App-owned model roots; production consumers receive ports, never process singletons.
model_root = (ROOT / 'MobileHarness/ModelKit/ModelContainer.swift').read_text()
if 'ProcessModels' in model_root or 'static let speechSelection' in model_root:
    raise SystemExit('Model selection and manager ownership must be instance-local')
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if 'ModelKit' in source.parts:
        continue
    if re.search(r'\bModelKitDefaults\s*\.', source.read_text()) or re.search(r'\bModelManager\s*\(', source.read_text()):
        raise SystemExit(f'Production consumer bypasses injected model ports: {source}')
for marker in ('Factory<ModelContainer>', 'Factory<ModelLanguageContainer>', 'Factory<ModelSpeechContainer>', 'Factory<ModelVisionContainer>', 'Factory<ModelArtifactsContainer>'):
    if marker not in ui_registration:
        raise SystemExit(f'Missing App model registration: {marker}')
for marker in ('id: "model"', 'services.model.start()', 'services.model.invalidate', 'foreground: { if $0 { try await services.model.setForeground(true) } }', 'services.model.stop()'):
    if marker not in storage_registration:
        raise SystemExit(f'Missing model lifecycle connection: {marker}')
print('Instance-local model root, injected ports and lifecycle ownership checks pass.')

for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if 'GemmaContextBudget' in source.read_text() and 'Gemma4' not in source.parts:
        raise SystemExit(f'Local context fitting escaped its ModelKit provider: {source}')
print('Local context fitting remains confined to ModelKitGemma4.')

# Startup cleanup must not retire a replacement capture after an older attempt fails.
# Executor placement is under a documented hardware baseline comparison; do not
# freeze the experimental implementation in a source-shape assertion.
audio_start_source = (ROOT / 'MobileHarness/PlatformKit/Audio/AppleAudioIO.swift').read_text()
if 'guard captureToken == token else { throw primary }' not in audio_start_source:
    raise SystemExit('Capture failure cleanup must remain token fenced')
print('Native capture failure ownership checks pass.')

# Home preparation is host lifecycle orchestration; no Foundation SDK locates models or IoC.
home_preparation_composition = (ROOT / 'MobileHarness/App/Composition/ServiceFactories.swift').read_text()
if 'ForegroundPreparation(' not in home_preparation_composition:
    raise SystemExit('App must own the home readiness coordinator')
home_preparation_registration = (ROOT / 'MobileHarness/App/Composition/ModuleRegistration.swift').read_text()
for contract in ('id: "homePreparation"', 'await services.homePreparation.stop()'):
    if contract not in home_preparation_registration:
        raise SystemExit('Home preparation must join the lifecycle graph: ' + contract)
print('Home readiness remains App-owned with explicit lifecycle cleanup.')

# Independent foundation envelopes share a schema, never a cross-SDK dependency.
foundation_errors = [
    ROOT / 'MobileHarness/Storage/StorageFailure.swift',
    ROOT / 'MobileHarness/PlatformKit/PlatformFailure.swift',
    ROOT / 'MobileHarness/ModelKit/ModelFailure.swift',
    ROOT / 'MobileHarness/UI/UIFailure.swift',
]
canonical_schema = None
for source in foundation_errors:
    content = source.read_text()
    schema = content.split('    private static func classify(', 1)[0]
    schema = schema.replace(source.stem, 'FoundationFailure')
    if canonical_schema is None:
        canonical_schema = schema
    elif schema != canonical_schema:
        raise SystemExit(f'Foundation failure schema drift: {source.relative_to(ROOT)}')
    if set(re.findall(r'\bimport\s+(\w+)', content)) != {'Foundation'}:
        raise SystemExit(f'Foundation failure must remain independent: {source.relative_to(ROOT)}')
for directory in ('Storage', 'PlatformKit', 'ModelKit', 'UI'):
    for source in (ROOT / 'MobileHarness' / directory).rglob('*.swift'):
        if re.search(r'\b(?:StorageLifecycleFailure|StoragePreparationFailure|PlatformCleanupFailure|ModelCleanupFailure|ModelArtifactCleanupFailure)\b', source.read_text()):
            raise SystemExit(f'Retired cleanup envelope: {source.relative_to(ROOT)}')
print('Four independent foundation error schemas and retired cleanup types pass.')

# Physical entry points do not merge the independent compiled capability layers.
for directory, prefix, container_target, failure_target in (
    ('Storage', 'Storage', 'Storage', 'StorageCore'),
    ('PlatformKit', 'Platform', 'PlatformKit', 'PlatformKit'),
    ('ModelKit', 'Model', 'ModelKitDefaults', 'ModelKit'),
    ('UI', 'UI', 'UI', 'UI'),
):
    root = ROOT / 'MobileHarness' / directory
    for suffix, owner in (('Container', container_target), ('Failure', failure_target)):
        source = root / (prefix + suffix + '.swift')
        if not source.is_file():
            raise SystemExit(f'Missing foundation root entry: {source.relative_to(ROOT)}')
        actual = {name for name, target in targets.items() if target.get('path') and source.resolve() in target_sources(target)}
        if actual != {owner}:
            raise SystemExit(f'Foundation root source owner mismatch: {source.relative_to(ROOT)} -> {actual}')
        if list(root.rglob(source.name)) != [source]:
            raise SystemExit(f'Duplicate foundation root entry: {source.name}')
print('Foundation Container/Failure root layout and unique compiled owners pass.')

for directory in ('Agents', 'Gateway'):
    for source in (ROOT / 'MobileHarness' / directory).rglob('*.swift'):
        if re.search(r'\b(?:ExternalInputAdapter|ExternalInputDraft|DeviceInputAdapter|DeviceInputConnection)\b', source.read_text()):
            raise SystemExit(f'Retired external adapter: {source}')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    text = source.read_text()
    if re.search(r'\b(?:input|requests|runtime\.input)\.(?:publish|send)\(', text):
        raise SystemExit(f'Local input routed through Gateway: {source}')
for path in (ROOT / 'MobileHarness/Agents').glob('*/Resources/*.bundle/Agent.json'):
    data = json.loads(path.read_text())
    for subscription in data['channels'].values():
        if set(subscription.get('sources', [])) & {'user', 'runtime', 'phone.camera', 'phone.microphone', 'model.resources', 'app.resources', 'app.environment'}:
            raise SystemExit(f'External Signal subscription remains: {path}')
# Native input is consumed by Speech.Detection, never by a host forwarding PCM.
for filename in ('VoiceSessionCoordinator.swift', 'Detection/AudioDetectionExecution.swift'):
    path = ROOT / 'MobileHarness/Actions/Tree/Speech' / filename
    source = path.read_text()
    if re.search(r'for\s+try\s+await\s+frame\b|MicrophoneFrame|\.listenCapture\(', source):
        errors.append(f'Native PCM forwarding returned in {filename}')
    if 'startInput(sessionID:' not in source or 'waitForInput()' not in source:
        errors.append(f'Native execution owner must wait for the Speech-owned input in {filename}')
    if (support / filename).exists():
        errors.append(f'Native execution returned to Agents: {filename}')
for filename in ('VoiceInteractionBindings.swift', 'AudioDetectionAgentSession.swift'):
    source = (ROOT / 'MobileHarness/Agents/SpeechPerception' / filename).read_text()
    if re.search(r'AudioInputOutput|\.(?:startCapture|stopCapture|requestPermissions|playStream|stopPlayback)\(|\.present\(', source):
        errors.append(f'Role session contains execution side effects: {filename}')
for path in (ROOT / 'MobileHarness/Agents/SpeechPerception').rglob('*.swift'):
    if re.search(r'import (?:ModelKit|PlatformKit)|\.listenCapture\(|SpeechRecognitionPipeline|MicrophoneFrame', path.read_text()):
        errors.append(f'Speech processing returned to the perception role: {path}')
perception = (ROOT / 'MobileHarness/Actions/Tree/Speech/Detection/SpeechCapture.swift').read_text()
if '.listenCapture(' not in perception:
    errors.append('Speech.Detection must own native capture observation')
if re.search(r'\.present\(|uiHome\.conversation', perception):
    # The injected Actions presentation service is the only allowed telemetry effect.
    if re.search(r'(?:state|uiHome|conversation)\.present\(|uiHome\.conversation', perception):
        errors.append('SpeechPerception must present microphone measurements through Actions')
if (support / 'NativePerceptionInputs.swift').exists():
    errors.append('Native perception processing must belong to the owning role directory')
pose_session = ROOT / 'MobileHarness/Actions/Tree/Vision/Pose/PoseInferenceSession.swift'
if 'CameraFrameObserving' not in pose_session.read_text():
    errors.append('Vision.Pose must consume the read-only frame source')
for source in (ROOT / 'MobileHarness/Agents/VisionPerception').rglob('*.swift'):
    if re.search(r'\b(?:import (?:PlatformKit|ModelKit)|CameraFrameObserving|estimatePose|CVPixelBuffer)\b', source.read_text()):
        errors.append(f'Native vision processing belongs to Actions: {source.relative_to(ROOT)}')
# Direct input and execution ownership, including the previously exceptional entry points.
if re.search(r'homeInputs|submitControl|startRoles|stopRoles|runtime\.startInteraction|func toggleVoice', coordinator):
    errors.append('Voice execution must not create roles or publish UI requests')
diagnostic_ui = audio_workflow.read_text()
if re.search(r'endpoint\.run|class AudioDetectionWorkflow|captureStart|completed =', diagnostic_ui):
    errors.append('Diagnostic UI must submit requests, not own a capture workflow')
detection_execution = (tree_root / 'Speech/Detection/AudioDetectionExecution.swift').read_text()
if 'makePerception' in detection_execution:
    errors.append('Actions must not create diagnostic Agent graphs')
if 'detectionRequests' not in ui_control:
    errors.append('Diagnostic requests must be consumed by their owning Agent')
vision_ui = (ROOT / 'MobileHarness/Agents/VisionPerception/Input/VisionPerceptionUI.swift').read_text()
if 'uiCamera.requests' not in vision_ui or 'listenFacts()' in vision_ui:
    errors.append('VisionPerception consumes camera user requests; Actions owns camera activity')
assembly = (ROOT / 'MobileHarness/Agents/AgentRuntime.swift').read_text()
features = (ROOT / 'MobileHarness/Agents/AgentContainer.swift').read_text()
if re.search(r'connectionObservation|resourceObservation =|startCameraFacts|historyStore\.(?:page|message|archivePage)\(', assembly + features):
    errors.append('Root assembly must not consume or forward local device/resource/history inputs')
for retired in (
    'Memory/MemoryHistoryReadRequests.swift', 'Memory/ConversationHistoryWorkflow.swift',
    'VisionPerception/CameraInteractionWorkflow.swift', 'ApplicationControl/SettingsFormController.swift',
    'ApplicationControl/ModelResourceInteractionWorkflow.swift', 'ApplicationControl/BluetoothInteractionWorkflow.swift',
):
    if (ROOT / 'MobileHarness/Agents' / retired).exists():
        errors.append(f'Retired presentation/input staging owner remains: {retired}')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    if re.search(r'(?:state|presentation|historyState|activity\.state)\.present\(', source.read_text()):
        errors.append(f'Agent directly commits business UI presentation: {source}')
if 'executionAttachment' not in (ROOT / 'MobileHarness/Agents/Support/Core/Output/OutputEnvelope.swift').read_text():
    errors.append('Protected typed executions require an opaque per-request attachment')
# Role hosts own lifecycle/output only; typed UI/native inputs must not regain a second request protocol.
for role in ('Assistant', 'ApplicationControl', 'Memory', 'VisionPerception'):
    filename = role + 'ExecutionSession.swift'
    role_host = ROOT / 'MobileHarness/Agents' / role / filename
    source = role_host.read_text()
    if (support / 'Communication' / filename).exists():
        errors.append(f'Role execution host belongs to its role directory: {filename}')
    if re.search(r'func\s+(?:submitText|cancelConversation|configureProvider|discoverProvider|interact|perform|inventory|presentInventory|preferences|query|startNew|summarize|refresh|deleteArchived|rejectInput|cancelPendingRequests)\s*\(', source):
        errors.append(f'Obsolete host business request API: {filename}')
    if re.search(r'CheckedContinuation|struct Request\b|fixedOutputs|currentRequestID|textOrdinal', source):
        errors.append(f'Obsolete host request/result staging: {filename}')
for retired in ('RuntimeDependencies.swift', 'NativeFailureClassification.swift', 'ResourceObservationSession.swift', 'HistoryAgentAdapter.swift', 'VoiceAgentSession.swift', 'VoiceInteractionBindings.swift', 'AudioDetectionAgentSession.swift', 'AudioDetectionWorkflow.swift'):
    if (support / retired).exists():
        errors.append(f'Role-specific or merged support implementation returned: {retired}')
# Perception media enters through typed native capabilities only.
for role in ('SpeechPerception', 'VisionPerception'):
    source = (ROOT / 'MobileHarness/Agents' / role / (role + 'Agent.swift')).read_text()
    generic_receive = source.split('public func receive(_ input: AgentInput)', 1)[1].split('\n    private func', 1)[0].split('\n    func ', 1)[0]
    if re.search(r'case \.(?:audio|image)\b|queue\.append|pending = input', generic_receive):
        errors.append(f'Generic media compatibility ingress returned: {role}')
speech_source = '\n'.join(text for p in (ROOT / 'MobileHarness/Agents/SpeechPerception').rglob('*.swift')
                        if re.search(r'^(?:public actor|extension) SpeechPerceptionAgent\b', text := p.read_text(), re.M))
if re.search(r'queuedSamples|queuedDuration|clearPendingAudio|private var queue:|private var worker:', speech_source):
    errors.append('SpeechPerception must not buffer PCM behind the native FIFO')
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    if re.search(r'\b(?:SampledImageAttachment|ImageValueAttachment|ImageAttachment)\b', source.read_text()):
        errors.append(f'Retired sampled-image wrapper: {source}')
origin = (ROOT / 'MobileHarness/Agents/Support/Core/AgentInput.swift').read_text()
if re.search(r'case[^\n]*\bexternal\b', origin):
    errors.append('Retired external Signal origin returned')
media_root = ROOT / 'MobileHarness/Agents/Support/Core/Input'
if re.search(r'case bytes|samples: Data|floatSamples', (media_root / 'AudioInput.swift').read_text()):
    errors.append('Retired byte PCM compatibility representation returned')
if re.search(r'case rgb|rgb: Data|enum Content', (media_root / 'ImageInput.swift').read_text()):
    errors.append('Retired RGB compatibility representation returned')
if errors:
    raise SystemExit('\n'.join(errors))
print('Direct container inputs, independent foundations and authorized execution boundaries pass.')

# Support owns shared mechanisms; role policy and App view composition stay with their owners.
for source in (ROOT / 'MobileHarness/Agents').rglob('*.swift'):
    content = source.read_text()
    if re.search(r'\b(?:historyProjection|requiresParentCommit|awaitingParentCommit|AgentCommunicationAdapter|modelCommunication|deferredCommunications)\b', content):
        raise SystemExit(f'Obsolete Chat compatibility policy: {source.relative_to(ROOT)}')
    if re.search(r'\b(?:ConversationHistoryView|MossValidationView|ChatValidationView)\s*\(', content):
        raise SystemExit(f'App must compose UI pages: {source.relative_to(ROOT)}')
for marker in ('environmentSequence', 'pendingEnvironment', 'recordEnvironmentFailure', 'runtimeLogWorkflow.recordFailure'):
    if marker in assembly:
        raise SystemExit(f'AgentContainer must only wire environment policy: {marker}')
for owner, names in {
    'ApplicationControl/Input': ('ApplicationControlInputs.swift', 'ApplicationEnvironmentInputs.swift', 'ProviderInputs.swift', 'ModelResourceInputs.swift'),
    'ApplicationControl/Workflow': ('ApplicationControlRequests.swift', 'ApplicationDeviceWorkflow.swift', 'ApplicationDiagnosticPresentation.swift', 'ApplicationSettingsSignals.swift'),
    'Assistant/Input': ('AssistantSpeakingPolicy.swift', 'AssistantSpeechInterruption.swift'),
    'Assistant/Workflow': ('AssistantSessionControl.swift',),
    'Memory/Input': ('MemoryHistoryIntent.swift', 'HistoryInputAdmission.swift'),
    'Memory/Output': ('HistoryOutputDispatch.swift',),
    'VisionPerception/Input': ('CameraCaptureInputs.swift',),
    'VisionPerception/Workflow': ('CameraRequestContext.swift',),
    'SpeechPerception/Input': ('SpeechListeningInputs.swift',),
    'SpeechPerception': ('VoiceInteractionSession.swift', 'VoiceInteractionBindings.swift'),
    'Writer/Workflow': ('WriterToolProjection.swift', 'WriterToolRouting.swift'),
    'Writer/Workflow/ControlLoop': ('WriterControlLoop.swift', 'WriterLayer.swift'),
    'Writer/Workflow/Editing': ('WriterContentGeneration.swift', 'WriterEditingOperations.swift'),
    'Writer/Workflow/WorkspaceEntry': ('WriterWorkspaceTransitions.swift',),
    'Support/Context': ('AgentPromptRegistry.swift',),
    'Support/Communication': ('AgentPeerOutput.swift', 'AgentPeerTransport.swift'),
    'Support/Execution': (
        'AgentExecutionFeedbackDelivery.swift', 'AgentExecutionPort.swift',
        'ExecutionProjections.swift', 'ExecutionRouter.swift', 'OutputExecutionResult.swift', 'ToolDispatcher.swift',
    ),
}.items():
    for name in names:
        expected = ROOT / 'MobileHarness/Agents' / owner / name
        actual = list((ROOT / 'MobileHarness/Agents').rglob(name))
        if actual != [expected]:
            raise SystemExit(f'Agent source must have one owning directory: {name} -> {owner}')
for retired in ('AgentApplicationUI.swift', 'InteractionServices.swift', 'ApplicationSignals.swift'):
    if list((ROOT / 'MobileHarness/Agents').rglob(retired)):
        raise SystemExit(f'Retired Support implementation remains: {retired}')
chat_worker = ''.join(
    source.read_text() for source in sorted((ROOT / 'MobileHarness/Agents/Assistant').rglob('AssistantChat*.swift'))
)
assistant_state = (ROOT / 'MobileHarness/Agents/Assistant/AssistantContextState.swift').read_text()
memory_agent = '\n'.join(p.read_text() for p in (ROOT / 'MobileHarness/Agents/Memory').rglob('*.swift'))
if not all((
    'State.commitDependentTargets.contains(view.scope.executor)' in chat_worker,
    'businessContract: "agent.parentCommitted"' in chat_worker,
    'commitDependentTargets: Set<AgentID> = [.memory]' in assistant_state,
    'signal.businessContract == "agent.parentCommitted"' in memory_agent,
)):
    raise SystemExit('Fixed Memory parent-commit confirmation must remain intact.')
print('Support ownership, retired policies and fixed Memory commit confirmation pass.')

# Shared mechanisms never decode concrete role business schemas or construct the application graph.
for source in support.glob('*.swift'):
    if source.name not in {'AgentIslandPublication.swift', 'AgentConfigurations.swift', 'AgentUIRequests.swift', 'ContainerInputMetrics.swift', 'AgentModelImage.swift', 'ContainerFailureChannel.swift', 'AgentContainerLifecycle.swift', 'RuntimeLogProjection.swift', 'AgentRuntimeLogWorkflow.swift', 'AgentRuntimeAssembly.swift', 'AgentOutputRouter.swift', 'AgentTriggerRuntime.swift', 'CapabilityCoverage.swift', 'IndependentOutputWorkflow.swift'}:
        raise SystemExit(f'Concrete assembly in Agent Support: {source.relative_to(ROOT)}')
for source in list((support / 'Chat').glob('*.swift')) + [(support / 'Communication/AgentTasks.swift')]:
    if re.search(r'\b(?:AssistantSessionControl|CameraCaptureIntent|MemoryHistoryIntent|AppInteractionIntent|ModelResourceIntent|ProviderSettingsIntent|ProviderDiscoveryIntent)\b', source.read_text()):
        raise SystemExit(f'Role-specific schema routing in shared mechanism: {source.relative_to(ROOT)}')
if 'decode: (AgentTaskSignal) throws -> AgentMessage' not in (support / 'Communication/AgentTasks.swift').read_text():
    raise SystemExit('Fixed task payload interpretation must be injected by the executor role')
if 'sessionControl(' in chat_worker or 'sessionControl(' in assistant_state:
    raise SystemExit('Assistant lifecycle control must bypass message decoding')
print('Agent role schemas, concrete assembly and shared mechanism boundaries pass.')

# Retired shared business-state storage must not be reintroduced.
for source in (ROOT / 'MobileHarness').rglob('*.swift'):
    if 'import StorageState' in source.read_text():
        raise SystemExit(f'{source}: Container context must not depend on retired StorageState.')
if (ROOT / 'MobileHarness/Storage/State').exists():
    raise SystemExit('Storage must not own the Container state registry.')

# App owns the three roots; cognitive adapters and generic mechanisms have distinct owners.
for module, forbidden in {
    'Gateway': {'AgentCore', 'Agents', 'Actions', 'ExecutionRuntime', 'CallRuntime'},
    'Actions': {'AgentCore', 'Agents', 'Gateway'},
    'Agents': {'ExecutionRuntime', 'CallRuntime'},
}.items():
    dependencies = {next(iter(d.values()))[0] for d in targets[module].get('dependencies', [])}
    if dependencies & forbidden:
        raise SystemExit(f'Invalid one-way target dependencies: {module} -> {dependencies & forbidden}')
    for source in target_sources(targets[module]):
        if imported_modules(source.read_text()) & forbidden:
            raise SystemExit(f'Invalid one-way source dependency: {source.relative_to(ROOT)}')
for source in target_sources(targets['Gateway']):
    if re.search(r'\b(?:AgentManager|AgentContainer|CapabilityRegistry|AgentTaskScope|OutputEnvelope|SkillSpec)\b', source.read_text()):
        raise SystemExit(f'Agent semantics in neutral Gateway: {source.relative_to(ROOT)}')
for source in target_sources(targets['Agents']):
    if re.search(r'\b(?:ChannelScheduler|ResourceCoordinator|BehaviorAssembly|ActionRegistry|ToolRegistry)\s*\(', source.read_text()):
        raise SystemExit(f'Execution implementation constructed by Agents: {source.relative_to(ROOT)}')
registration = (ROOT / 'MobileHarness/App/Composition/ModuleRegistration.swift').read_text()
for required in ('id: "executionBindings"', 'id: "actions", dependencies: ["executionBindings"]',
                 'id: "gateway", dependencies: ["actions"]', 'id: "agents", dependencies: ["gateway"]',
                 'services.gateway.stop', 'services.actions.stop'):
    if required not in registration:
        raise SystemExit(f'Missing three-root lifecycle ordering: {required}')
for module in ('Actions', 'Gateway'):
    if module not in {next(iter(d.values()))[0] for d in targets['AppStorage']['dependencies']}:
        raise SystemExit(f'AppStorage must register the {module} root through its public target')
for source in (ROOT / 'MobileHarness/Actions').rglob('*.swift'):
    content = source.read_text()
    if imported_modules(content) & {'Agents', 'AgentCore', 'Gateway'}:
        raise SystemExit(f'Actions source imports caller implementation: {source.relative_to(ROOT)}')
    if source.name != 'ActionsContainer.swift' and re.search(r'\b(?:class|struct|actor)\s+\w*Container\b', content):
        raise SystemExit(f'Only the Actions module may have a container: {source.relative_to(ROOT)}')
    roles = r'"(?:assistant|writer|applicationControl|memory|photographer|speechPerception|visionPerception)"'
    if re.search(rf'\bsource\s*[!=]=\s*{roles}|\[[^\]]*{roles}[^\]]*\]\.contains\([^)]*source', content):
        raise SystemExit(f'Role-name authorization in Actions: {source.relative_to(ROOT)}')
print('App-owned Actions/Gateway/Agents roots and one-way capability boundaries pass.')

# Agent activity is passive cognitive observation, never a callable/native execution service.
activity_observer = (ROOT / 'MobileHarness/Agents/Support/AgentRuntimeLogWorkflow.swift').read_text()
if re.search(r'\bFunctionInput\b|\.(?:startCapture|playStream|sendLive|performPlan)\(', activity_observer):
    raise SystemExit('Cognitive activity observation must not execute actions or native work.')

# App adapters delegate mechanisms and module readiness to their owning roots.
app_presentation = (ROOT / 'MobileHarness/App/Composition/ApplicationPresentation.swift').read_text()
if 'features.start()' in app_presentation or 'bootstrap?()' in app_presentation:
    raise SystemExit('UI preparation must require the application bootstrap without starting Agents separately')
app_actions = (ROOT / 'MobileHarness/App/Composition/ApplicationActionAssembly.swift').read_text()
if 'ResourceExecutionContext' in app_actions or 'ResourceCoordinator' in app_actions:
    raise SystemExit('App must delegate resource context and holding interpretation to Actions')
app_factories = (ROOT / 'MobileHarness/App/Composition/ServiceFactories.swift').read_text()
if 'ProvidedCapability' in app_factories or '.warmup(' in app_factories:
    raise SystemExit('App must delegate model readiness/preparation details to ModelKit')
