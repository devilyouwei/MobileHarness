# Actions app ownership split

Date: 2026-12-04. Scope: Actions, its existing Actions test sources and current technical documentation. Foundation implementation and Agents were not migrated.

## Implementation boundary

Expression is an independent root with direct Actions. Avatar owns conversational presentation; Settings owns native configuration workflows. History, Bluetooth and Camera own their corresponding presentation services. UI contains only Window, Toast, Presentation and Island. RuntimePresentation coordinates connections and forwarding from Composition; feature effects live with their apps.

Device exposes nine read-only States over the existing PlatformStateReading interface, including separate system locale and application language. No startup paths, residency defaults or required-module declarations were added to Expression or Device. Existing host startup configuration was not changed.

## Source and resource checks

| Check | Result | Limitation |
| --- | --- | --- |
| Swift source syntax | Passed for 281 files | No type checking, macro expansion, compilation or execution. |
| Existing source-index regressions | Six passed | Confirms source discovery and documentation constraints, not runtime behavior. |
| Catalog packaging validation | 46 catalogs and 92 language tables passed | In-memory validation using the existing packaging tool. |
| Localized Action parameter references | 229 matched; no mismatches | Static comparison with source inventories. |
| Documentation file links | 556 checked; no missing target | Limited to Actions, Actions test READMEs and the overall architecture document. |
| UI dependency scan | No concrete business presenter references | Static check of Apps/UI source. |
| Expression/Device startup-policy scan | No app-level declarations | Confirms no startup/residency/required-module policy in these sources. |
| Diff formatting | Passed | git diff --check. |

## Test and acceptance status

Actions test sources were updated for canonical addresses and the split presentation interfaces. Device fixtures cover unloaded readers, explicit loading without callable grants, independent system/application language, unloading, null/unknown observations and propagated native/decode failures. These Swift tests were not executed.

scripts/check.sh, iOS builds, cross-module integration, research-tool regressions, real-model experiments, native UI and physical-device acceptance were not run, following the staged refactor instruction.

Agent call paths, grants, prompt consumers and fixtures need their later migration. Existing Agent documentation also contains old owner links; it was left outside this source-only Actions task. No compatibility aliases were retained for old UI business addresses or port names. This report does not establish an application build or native behavior pass.

[Design](../requirements/technical/Action-App-Packages.md#app-ownership-split-and-platform-state-exposure) · [Device interface](../../MobileHarness/Actions/Apps/Device/README.md) · [Expression interface](../../MobileHarness/Actions/Apps/Expression/README.md)
