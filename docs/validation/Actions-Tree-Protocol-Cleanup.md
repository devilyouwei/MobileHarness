# Actions tree protocol cleanup validation

Date: 2026-12-04. Scope: Actions source, its BehaviorDefinitions macro implementation, Actions test sources and owning documentation. Agents and foundation implementation were not migrated.

## Engineering checks

| Check | Result | Boundary |
| --- | --- | --- |
| Swift syntax parsing | Passed for 267 files | Actions, Tests/Actions and BehaviorDefinitionMacro.swift; no type checking, macro expansion or linking. |
| Action app source-index regressions | Six passed | Existing scripts/checks/test_action_app_index.py; no compiled app execution. |
| Localization packaging validation | Passed | 43 catalogs, 86 language tables validated in memory using the existing resource packager. |
| Localized parameter references | Passed | 235 documentation references matched source-declared Action parameters. |
| Documentation local paths | Passed | 545 paths checked with no missing targets. |
| Retired API source scan | Passed | No old registration macro, explicit macro owner override, declaration JSON/provider exporter, prompt alias map, scoped preview call, paired-only branch or SDK-name alias remained in Actions source. |
| Diff and authored whitespace | Passed | git diff --check and Actions/test/macro source whitespace scan. |

The first macro syntax command omitted -enable-bare-slash-regex and rejected the file's existing regex literals. Parsing with that language option passed; the final 267-file check used the same option.

## Tests updated but not executed

Actions fixtures now use instance Nodes. Coverage changes address inert preparation followed by method-owned validation, canonical prompt paths, complete instance expression callback binding, declaration round trips, rejection of the retired paired-only form, and failure propagation through endpoint/session/full resource lifecycle closure. Their source alignment and parsing do not establish runtime correctness.

## Deferred verification and integration

Swift tests, scripts/check.sh, iOS builds and cross-module integration were not run under the requested staged refactor sequence. Research-tool regressions and real-model experiments were not run. Native UI and physical-device acceptance were not performed.

Agents still calls the removed ActionDeclaration exporters and uses paired-only/static fixture declarations. Those consumers require their later migration; no compatibility implementation was kept in Actions. This report does not claim that the application currently builds.

See the [implementation plan](../requirements/technical/Action-App-Packages.md#removal-of-superseded-actions-interfaces) and [current contract](../../MobileHarness/Actions/Support/Contracts/README.md#canonical-reflection-and-authoring).
