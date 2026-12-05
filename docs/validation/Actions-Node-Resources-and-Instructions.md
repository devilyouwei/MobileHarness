# Node-owned resources and localized workflow instructions

Date: 2026-12-04

## Interface and ownership

All 16 System/App/child Nodes now own their documentation catalogs in their own Resources directory. Artifacts.Files and Settings.Bluetooth select distinct catalogs through their existing @Node.doc fields. Their parent catalogs no longer contain child documentation. Canonical member paths and App-relative localization keys are unchanged; no macro feature or localization lookup API was added.

Thirteen Nodes provide paired Instructions.en.md and Instructions.zh-Hans.md under Resources: System, Album, Artifacts, Artifacts.Files, Avatar, Camera, Expression, History, NexArm, Speech, UI, Web and Settings.Bluetooth. The guides teach task sequences with XML examples, actual returned identities, State interpretation, completion evidence and recovery. English and Chinese examples preserve the same operation/attribute structure. Source filenames declare language and explicit headers declare Node identity independently of directory placement.

Device, Diagnostics and Settings root omit workflow guides. Relevant observation caveats remain in their localized Node/State documentation. The source index rejects unsuffixed filenames, empty guide bodies and duplicate scope/language entries. Reflection omits missing or whitespace-only Instructions, chooses the requested language with English fallback, and follows the existing parent/child mounting rules. The optional-guide behavior adds no default text or compatibility alias.

The development guide defines when to omit a manual and how to write one: task goals and prerequisites, ordered XML calls, receipt-dependent separate steps, real IDs, supported tag forms, relevant States, completion/failure evidence and cleanup. Atomic parameter tables stay in catalogs; media bytes stay in State. The structure draws on task-oriented software manuals, while all concrete instructions follow the implemented Actions protocol.

## Automated evidence

| Check | Result |
| --- | --- |
| Python source-index, resource ownership, capability inventory, State boundary and XML-guide regressions | Passed: 14 tests |
| Shipped model capability inventory | Preserved: 13 Apps, 110 Actions, 37 App States |
| Swift syntax-only parsing in Actions and Tests/Actions | Passed: 297 files |
| In-memory catalog packaging | Passed: 16 catalogs, 32 language tables |
| Localized guide inventory | Passed: 26 files across 13 scopes |
| Explicit build-plugin source selection versus recursive source index | Passed: identical generated index |
| Technical documentation links | Passed: 562 links |
| Whitespace check | Passed after removing an extra trailing blank line |

XML checks read current macro declarations, then parse actual fenced guide examples. They check published Action names, required/unknown attributes, scalar types, literal enum values, load destinations, paired-tag availability and equivalent bilingual call structure. They do not simulate business execution or prove model compliance.

Authored Swift regressions cover per-Node documentation tables, real guide language lookup, missing-guide Nodes, requested-language selection, English fallback independently at parent and child, child guide isolation/unload, whitespace omission and the Instructions presentation option. These sources were syntax-parsed, not executed or macro-expanded.

Full repository checks, Swift unit execution, iOS builds, cross-module integration, native UI, real-model experiments and physical-device acceptance were not run, following the staged validation instruction. Agent request assembly remains unchanged.

## References

- [Resource layout](../../MobileHarness/Actions/Apps/README.md#node-owned-resources)
- [Writing workflow instructions](../../MobileHarness/Actions/AGENTS.md#writing-workflow-instructions)
- [Independent reflection regressions](../../Tests/Actions/Contracts/Functions/ActionCapabilityTreeTests.swift)
- [Real metadata and guide regressions](../../Tests/Actions/Contracts/ActionDeclarationTests.swift)
- [Static guide and catalog regressions](../../scripts/checks/test_action_app_index.py)
