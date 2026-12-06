# Hierarchical App and root-variable reflection

Date: 2026-12-04

## Scope and API selection

This revision follows the App-root consolidation and retains one deliberate hierarchical example. Album separates library discovery from an independently controlled Home viewer: the root has list/catalog, and Album.Window has six media-window Actions plus selection. Both levels therefore demonstrate Actions and States without introducing duplicate observations. Web could also support a page child, but a second example is unnecessary. Device and Diagnostics are State-only Apps; Camera video operations currently share broader execution/presentation observations rather than owning a separate video State.

The 14 Apps retain 110 published Actions and 37 App States. Album's subtree remains seven Actions and two States. Other Apps remain flat. Album/Window owns its annotated Node, window service and scoped guide; the root explicitly registers the child definition and combines bound interfaces. One shared bilingual catalog holds root and module-relative documentation. No old flat window aliases remain in Actions.

System's dictionary stays available through the existing granular reader. Markdown omits its internal declaration and emits sorted key/value State bullets without descriptions. Empty maps emit no block. JSON quoting preserves empty strings, quotes and newlines. State-value suppression hides these bullets. Captured views retain their prior values after mutations. Root View counts use the number of stored keys; descriptor counts still describe registered readers. App counts and shared multimodal protocols are unchanged.

## Automated checks

| Check | Result |
| --- | --- |
| Python source-index, App inventory, bilingual discovery and State ownership regressions | Passed: 10 tests |
| Swift syntax-only parsing in Actions and Tests/Actions | Passed: 296 files; no compilation or macro expansion |
| String catalog validation and in-memory packaging | Passed: 15 catalogs, 30 localized tables |
| Scoped instruction source indexing | Passed: Album and Album.Window indexed independently |
| Affected technical documentation links | Passed: 365 links, including this report |
| Git diff whitespace check | Passed |

The independent FunctionContracts tree suite now includes parent and child Actions/States, separate visibility, exact State loading, child unloading and subtree removal. Its dictionary cases cover empty maps, insertion, replacement, deletion, captured-view stability, retained granular sampling, arbitrary key/value escaping, empty values, value suppression, byte limits and coexistence with preset States. The Actions declaration suite adds equivalent visibility checks using the real Album macro-generated metadata and inert State readers, including repeated loads and grant-pruned subtree counts. Existing inventory assertions explicitly permit the Album.Window exception.

These Swift regression sources were parsed, not executed. Engineering Swift tests, iOS builds, cross-module integration, real-model experiments, native UI and physical-device acceptance were not run under the staged validation instruction. Agent resources/configuration migration remains outside this change.

## Implementation references

- [Album interface and ownership](../../MobileHarness/Actions/Tree/Album/README.md)
- [Root global-variable projection](../../MobileHarness/Actions/Support/Contracts/README.md#root-global-variable-projection)
- [Independent tree regressions](../../Tests/Actions/Contracts/Functions/ActionCapabilityTreeTests.swift)
- [Real Album metadata regressions](../../Tests/Actions/Contracts/ActionDeclarationTests.swift)
