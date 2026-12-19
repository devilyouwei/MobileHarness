# Hidden members and System.prompt owner State

## Scope

2026-12-18, macOS arm64 with Xcode. The working tree extends `f0514eeb` and covers steps 1 and 2 of [Owner State and model visibility](../requirements/technical/Actions-Owner-State-and-Visibility.md#delivery-and-acceptance). Writer retains its fixed Tool projection. AgentTask persistence and presentation remain separate.

## Observable behavior

- [Action authoring](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) installs synthetic visible and hidden members. English and Simplified Chinese projections omit hidden-only branches, guides referencing hidden Actions, Tool schemas, State samples and exact hidden paths. The test checks zero hidden reader calls before a trusted native read. Existing XML tests still resolve visible unloaded Actions.
- [System commands](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) check load receipts, optional recursive unload, invalid flags and unchanged State on failure. The test uses the installed Speech.speaking leaf. The fixture has no playback service.
- [Prompt handling](../../Tests/Agents/Core/PromptTreeTests.swift) exercises a direct authenticated load before Channel registration, private read and observation, an ordered unload, unchanged frozen snapshots, other-owner isolation, anonymous rejection, revocation and observer termination. Additional cases cover cross-session usage, replacement, shutdown, reconfiguration, stale publications, reset and expiry.

## Checks

- The first test compile found a remaining provider binding. The first targeted run exposed the missing playback fixture. After those corrections 94 targeted Swift tests passed. The first repository checks caught a missing localized descriptor and a Swift formatting violation. Both were corrected.
- `./scripts/check.sh` exited successfully. The boundary checks, 29 Python engineering tests, strict Swift formatting, 2,166 ordinary Swift tests, 224 LiveRuntimeTests and property list checks passed. Native presentation results are accounted for separately.
- The combined NativePresentationTests run stopped reporting during the camera Metal handoff. A separate whole-suite run stopped during the WebKit test. A final SwiftPM xUnit export returned 1 with an XML parse error after the Metal test started. The SwiftPM test helper completed 13 tests with the Metal test excluded, then the isolated Metal test passed with a complete xUnit record. All 14 cases have passing evidence across runs. A single uninterrupted suite run remains unverified.
- `./scripts/build-ios.sh` passed for MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM with code signing disabled.
- `python3 -m unittest discover -s experiments/assistant -p 'test_*.py'` passed all 54 offline research-tool tests.
- Real model experiments, interactive UI acceptance and physical-device deployment or testing were outside this run.

## Follow-up cleanup

The follow-up removed the extra dependency route parameter, Assistant provider wrapper, task provider cast, duplicate binding paths and test-only validation entry point. The remaining workspace and gateway services are invocation-scoped. The Assistant task writer remains attached to its session until the AgentTask migration.

- 138 focused Swift tests passed, including a live Round with a rejecting candidate validator. It reported one failed execution, kept the previous selection and revision, and produced no observer invalidation.
- Swift type checking with the built macro plugin accepted an ActionStateContext command and a scheduled gateway service. It rejected the removed prompt path and context commands using raw FunctionInput, ActionExecutionContext or injected services.
- The five unsigned iOS builds and 54 offline Assistant research-tool tests passed again. No real-model or device run was performed.
- The first cleanup run of `./scripts/check.sh` recorded a failed cancellation counter assertion in `gatewaySendTimeoutCancelsReceiverAndReleasesCapacity`. Five isolated reruns and the 28-test GatewayContainerTests group passed. The test sends directly through SignalTransport. No Gateway code or timeout was changed.
- A complete serial rerun of `./scripts/check.sh` exited 0. All 2,166 ordinary Swift tests including the Gateway timeout, 224 LiveRuntimeTests, 29 engineering script tests, boundary checks, formatting and plist checks passed.
- Native presentation passed across separate runs. The first run confirmed ten cases including Metal before ending during WebKit. The four WebKit cases passed together. A run excluding Metal also finished all thirteen selected cases. A process exit code without a terminal test event was excluded from the count.
