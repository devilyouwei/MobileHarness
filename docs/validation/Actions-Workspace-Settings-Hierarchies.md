# Workspace and settings capability hierarchies

Date: 2026-12-04

## Implemented interface

Artifacts and Settings replace Album as the shipped hierarchical examples. Album returns to seven direct Actions and two direct States. No old aliases are registered.

| Node | Model Actions | Public States |
| --- | ---: | ---: |
| Artifacts | 13 workspace operations | 0 |
| Artifacts.Files | 8 file operations | 0 |
| Settings | 0 | 3 |
| Settings.Bluetooth | 3 | 1 |

Artifacts root owns workspace discovery/open/delete, draft start/resume/rename/describe, savepoints/restoration/diff, rendering/preview/publication. Files owns list/read/search/edit/replace/remove/move/removeTree. Both bind the same workspace adapter, retaining editor identity, validation, mutation gating, references and cleanup. Artifacts exposes no fabricated State.

Settings aggregates the former Bluetooth entry as a child Node. Its 15 root configuration handlers and the child's showBluetoothSettings handler remain native-only. Device connection, presentation and State sources retain their injected owners and availability checks. The independent Bluetooth App directory, entry and resource catalog are removed. Settings owns one merged bilingual catalog and the child's scoped Instructions. The source index finds 13 Apps, with 110 model Actions and 37 public States in total.

The root-variable Markdown behavior remains unchanged: key/value bullets without a GlobalState wrapper, with retained granular dictionary access. No macro or generic tree feature extension was needed; the obsolete standalone Bluetooth result-policy branch was removed because Settings already supplies the same policy.

## Verification

| Check | Result |
| --- | --- |
| Python source-index, hierarchy ownership, capability inventory, localization and State-boundary checks | Passed: 10 tests |
| Swift syntax-only parsing across Actions and Tests/Actions | Passed: 297 files |
| Resource validation and in-memory localization packaging | Passed: 14 catalogs / 28 language tables |
| Instruction index | Passed: Artifacts.Files and Settings.Bluetooth; no Bluetooth or Album.Window guide |
| Documentation links and whitespace | Passed: 560 links; no broken targets or diff whitespace errors |

Real macro metadata regressions now cover both hierarchies: parent/child discovery, scoped guides, exact member loading, repeated loading, child and subtree unloading, count pruning and native handler exclusion. The independent FunctionContracts suite covers representative workspace/file Actions, root settings observations, the Bluetooth child State and readable State-only branches after Action pruning. Root dictionary regressions are retained.

Swift tests were authored and syntax-parsed, not executed. Full repository checks, builds, cross-module integration, native UI, physical-device acceptance and real-model experiments were not run under the staged validation instruction. Agents configuration/Skill cleanup remains separate.

## References

- [Artifacts implementation](../../MobileHarness/Actions/Tree/Artifacts/README.md)
- [Settings implementation](../../MobileHarness/Actions/Tree/Settings/README.md)
- [Actions authoring rules](../../MobileHarness/Actions/AGENTS.md)
- [Independent tree tests](../../Tests/Actions/Contracts/Functions/ActionCapabilityTreeTests.swift)
- [Actual metadata tests](../../Tests/Actions/Contracts/ActionDeclarationTests.swift)
