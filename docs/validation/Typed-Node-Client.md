# Typed Node clients and Shell rounds

This record covers the [System tree and typed Node requirement](../requirements/technical/Typed-Node-Client.md) on 2026-12-13. The pre-implementation checkpoint is 3430bf2b. The technical requirement remains open for the remaining migration and acceptance work.

## Public Swift surface

The [authoring fixtures](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) consume the generated API. The checkNodeTypes function was type-checked independently with swiftc against the built Actions and FunctionContracts modules, importing only those public modules. The positive form compiled. Each flag was then set alone.

| Flag | Observed compiler diagnostic |
| --- | --- |
| REJECT_FOREIGN_NODE | The Synthesis request cannot be passed to a Playback client |
| REJECT_EXECUTED_RESULT | A completed Void result cannot be pushed |
| REJECT_MISSING_ARGUMENT | The volume argument is required |
| REJECT_WRONG_LABEL | The level label does not match volume |
| REJECT_WRONG_RESULT | The Void result cannot be assigned to String |

The installed playback fixture feeds XML one byte at a time into AgentGenerator. A probe counts changes from the typed request, the decoded XML request and a direct call on the same installation. The counter fixture exercises an optional initial State, event delivery, repeated waits, a closed round and an independently installed reference. The [role fixtures](../../Tests/Agents/Core/PromptTreeTests.swift) check typed System commands and isolation of mapped references and publications.

## Failures and corrections

- A synthetic Counter registration failed with invalidNode. The fixture now builds an explicit Counter directory and exercises rejection across installations. The positive playback case uses a single installed directory and executor.
- Two early focused runs failed mixedActionOutcomesProduceOneOrderedSystemSection, fullDuplexReACTRepliesReachCaptions, generationRoundActualOutputControlsContinuationForAllThreeRoutes, generationRoundVoidSuccessStopsAndFailuresContinueWithoutReplay and generationRoundFeedbackDeliveryFailureStopsWithoutReplayingEffect. These scenarios create a synthetic prompt and a separate recording host. The [test adapter](../../Tests/Agents/Support/ContainerExecutionFixtures.swift) crosses that boundary by wire address. Production preparation still checks member generation and path. Those cases passed in the following integration run.
- The first full integration run reported four issues across 1,316 tests. Both history restoration variants and the wait and speech conversion test compared installation metadata as part of the emitted token. ActionCall now compares the public path, arguments and scope. The remaining issue was a 60-second timeout for seed 38 in the randomized two-owner scheduler suite. The timeout also reproduced in isolation and had been recorded in [Node Events](Node-Events.md). Lexically blocked descendants now wait at their source before entering shared branches. A focused rerun of seven tests passed, including all 64 seeds, sibling progress, shared barriers, history and wait conversion.
- Earlier checks stopped at a block comment lint error and a redundant initializer diagnostic. Both were corrected. Intermediate verification runs were superseded as the source changed.

## Fixed-output scaling probe

A local Swift harness linked the debug FunctionContracts object. Each directory contained System, a selected Visible node and an unexpanded Hidden branch with N empty child nodes. Directory initialization was timed once after node construction. Each of 201 samples averaged 100 exact path probes of the final hidden node, then timed one projection and static subtree rendering. Times are elapsed nanoseconds from DispatchTime. Each output contained 92 UTF-8 bytes.

| N | Index construction | Lookup p50 | Lookup p95 | Projection and rendering p50 | Projection and rendering p95 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 100 | 243375 | 87 | 90 | 20042 | 22709 |
| 1000 | 1790500 | 93 | 95 | 20250 | 20958 |
| 10000 | 16953416 | 85 | 87 | 19625 | 20750 |

This probe measures a fixed-output shape. It establishes no latency budget or comparison against the prior implementation. The full matrix still needs wide and deep catalogs, reader and allocation counters, multi-role retention, load and unload, push and settlement measurements.

## Initial framework verification

The focused run covering installed catalog export, cursor fencing, typed clients, installed Speech playback, role publications and randomized scheduling passed all five tests. Three additional consecutive runs of the two typed execution tests and all 64 scheduler seeds passed.

The final scripts/check.sh log shows successful boundary checks, 28 Python script regressions, strict Swift formatting and 20 passing Swift Testing runs, including the 1,317-test integration run and the separate 223-test live runtime run. The log also contains 51 explicit skips, including opt-in real-model, network and hardware cases. All five project and property list checks reported OK. The outer zsh status assignment failed after the script completed, so this record relies on the individual check results.

The final scripts/build-ios.sh log contains five successful simulator builds and zero compiler errors. MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM all completed. Verification covered 56 localized Action tables, 58 Agent assets in six packages, the embedded Live Activity and English and Simplified Chinese resources. The interactive zsh wrapper attempted to assign the read-only status variable after the script finished. Build results above come from the five individual xcodebuild results and resource checks.

## Unified invocation and cleanup

The final route uses one FunctionRegistry, ActionIdentifier and FunctionInvocation contract. AgentOutputRouter requires an open Assistant generation round for scheduled admission. Native Tools use indexed descriptor lookup. The generator emits presentationText before synthesis and creates playback only with an audio ID. Immediate peer text stays literal. Acknowledged speech intake, diagnostic lifecycle and per-session shutdown remain separate from public observation streams.

### Failure history

- The first focused run rejected two old unscoped routing fixtures. A synthetic Speech State also lacked its native value. The corrected fixtures supply an open round, terminal delivery and the actual SpeakingPolicySnapshot. The malformed wait case now checks the settled cleanup failure.
- The first full check found five missing bilingual descriptions for native Speech, Camera and History members. All five were added to their owning catalogs. The boundary checks now enforce the shared registry and reject retired adapters.
- The next check reported 18 integration issues in nine tests and five live runtime issues in two tests. Unscoped scheduled tests now start a round or exercise the scheduler directly. Volume tests assert native numbers. The camera test distinguishes a missing preview ID from execution failure. Direct peer caption tests cover both duplex modes. The synthetic task child uses a direct Tool, consumes its own receipt and joins cancellation without scheduling an Action.
- The focused runs passed 63 tests and then 65 tests including the two task-child cases. The generated playback example type-checked again with the public imports. All five negative compilation variants above failed for the intended reason.
- The final simulator build script returned exit code zero for all five schemes, including 56 localized Action tables and the embedded Live Activity. This verifies compilation and packaging only.

### Final regression run

Both repository scripts returned exit code zero. The final `./scripts/check.sh` run passed module boundaries, 28 Python script regressions, strict Swift formatting, 20 Swift Testing runs and all five project and property list checks. This includes the 1,317-test integration run, the 214-test application workflow run and the isolated 223-test live runtime run. The log reports 51 explicit skips. The delayed synthesis, queued audio lifetime, cold recognition overflow, direct Tool ownership and peer stop cases passed. The final `./scripts/build-ios.sh` run also verified 58 Agent assets in six role packages and both application locales.

The source audit found no remaining retired adapter types in production Swift or project references to the 12 removed files. Local links in the changed documents resolve. The worktree passed `git diff --check`.

## Source ownership follow-up

The [file-by-file audit](Typed-Node-File-Audit.md) covers both module roots. Its findings distinguish generated declarations, concrete call producers, transport, engine internals, State projection, acknowledged speech input and unrelated support files. The checks used source markers, symbol references across production and tests, the project file and targeted inspection of dispatch paths.

The first build attempts exposed test references to the deleted channel mirrors and a misplaced Xcode file reference. The first full run was stopped after finding the separate compatibility catalog. Moving the lifecycle tests to the production transport exposed a cancellation race. The failure stream could close first and allow the task group to return normally. Checking cancellation after the first group completion fixed the failure. The focused rerun passed three assembly tests and seven Assistant transport tests. The final run used the strict installer.

- Engineering checks passed. `./scripts/check.sh` returned zero with 28 script regressions, boundary checks, strict formatting, 20 successful Swift Testing runs and five project and property list checks. The log reports 51 explicit skips. The integration run reported 1,317 tests, the App workflow run 214 and the isolated runtime run 223. The source inventory matched all 575 unique paths. The changed documentation links and diff formatting passed validation.
- Builds passed. `./scripts/build-ios.sh` returned zero with five successful builds.
- Research-tool regressions and real-model experiments were not run. The native presentation fixtures are automated. Manual UI and physical-device acceptance remain separate.

## Assistant round lifecycle on 2026-12-14

[GenerationRoundTests](../../Tests/Agents/Core/GenerationRoundTests.swift) exercises partial opening failure before inference, Tool sealing during a suspended Action admission, abort with both queued and active work, and delivery of a seal failure through AssistantExecutionSession in synchronous and full-duplex modes. The malformed stream fixture waits for the first operation to start before sending invalid XML so it observes cleanup of admitted work.

- A manual reader initially failed to compile because its throwing acknowledgment lacked `try`. The first malformed stream fixture sometimes failed before admission. Both were corrected.
- The first full engineering run reported eight issues in five integration tests. The specialist cancellation, history cancellation and three input decision fixtures needed to acknowledge opening before waiting for inference. The production session fixture initially competed with a second output reader. It now leaves consumption to the session. All ten focused tests passed after the corrections.
- The next full integration run reported `agent.error: conflict` during `assistantPhotographyForegroundTasksPersistThroughSQLite`. The fixture then indexed an incomplete round list and trapped. Twelve isolated reruns passed. The log did not identify which persistence operation raised the conflict. No storage behavior was changed.
- The final `./scripts/check.sh` run exited with zero. It passed 28 script regressions and 20 Swift Testing runs, including 1,321 integration tests, 214 App workflow tests and 224 isolated live runtime tests. The SQLite case passed in this run. The log reports 51 explicit skips.
- The simulator build script passed for all five schemes. Research-tool regressions, real-model experiments, manual UI and physical-device acceptance were not run.

## Direct Node calls on 2026-12-14

The production Swift scan found no standalone Agent ToolCall type, callTool or callInternalTool methods. Provider ChatEvent.toolCall and the encoded OutputKind value remain part of their respective wire contracts. The boundary script checks that Agents cannot construct FunctionInvocation or call the executor directly. The execution adapter binds a single member and calls NodeClient.call.

- The first compile exposed a mistaken rename of the Writer history toolPaths field and corresponding assembly references. The next two compiles caught provider-event matches in the Assistant input decision fixture and the Writer communication fixture. Both continue to consume ChatEvent.toolCall. Only Agent output uses nodeRequest.
- Nine focused tests passed against the rebuilt integration bundle. The [Playback test](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) compares the generated request with the parsed provider request including its numeric scalar, rejects another member on the same Node and checks the exact effect sequence. The other cases cover typed return values, session isolation, private completion, Shell boundaries, abort, delivery failure and 36 result combinations.
- The final `./scripts/check.sh` run exited with zero. It passed 28 Python regressions, 20 Swift Testing runs including 1,322 integration tests, 214 App workflow tests and 224 isolated live runtime tests, and five project and property list checks. The log reports 51 explicit skips.
- The simulator build script returned zero for all five schemes. Research-tool regressions, real-model experiments, interactive UI and physical-device acceptance were not run.

### Assistant source review and cleanup

The review covered all 38 Swift files in [Assistant](../../MobileHarness/Agents/Assistant/README.md). Each appears in the Xcode file index. The [cleanup plan](../requirements/technical/Typed-Node-Client.md#assistant-cleanup-after-direct-node-migration) tracks the following changes.

| Original finding | Result |
| --- | --- |
| Missing round identity and parked lookup by call ID | [AssistantChatRoundFeedback](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatRoundFeedback.swift) requires the originating round for active and parked Tool results. [AssistantChatTests](../../Tests/Agents/Assistant/AssistantChatTests.swift) rejects missing and foreign IDs, then accepts the correct result and rejects late delivery after completion. Independent presentation remains in [AssistantToolReceipts](../../MobileHarness/Agents/Assistant/Output/AssistantToolReceipts.swift). |
| Unused prompt injection and observations callback | [AssistantChatWorker](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatWorker.swift) no longer accepts those initializer arguments. Production requires Action sessions. [FixtureNativeChatState](../../Tests/Agents/Support/FixtureCommunications.swift) supplies fixed provider definitions. [GenerationRoundTests](../../Tests/Agents/Core/GenerationRoundTests.swift) owns synthetic photo enrichment. |
| Retained request data | [Generation](../../MobileHarness/Agents/Assistant/Workflow/AssistantChatGeneration.swift) uses image IDs only for request trimming. Retirement releases the active catalog, publication and manifest. Parked rounds retain a frozen catalog for settlement. |
| Redundant provider adapter | [AssistantChatEmission](../../MobileHarness/Agents/Assistant/Output/AssistantChatEmission.swift) dispatches individual events without single-item arrays or a dummy string return. Local failures and System results include the round ID. |

No entire file was identified as safe to delete. The AssistantAgent alias, direct receipt validation, trigger admission tests and historical observation reconstruction have distinct consumers. Historical journal decoding does not initiate execution.

The first compile found an actor isolation error in the initializer guard. Checking the local provider catalog resolved it. The focused run passed 15 tests covering both duplex modes, native and XML continuation, photo success and failure, history and session commands.

The cleanup run of `./scripts/check.sh` returned zero. It passed 28 script regressions and 20 Swift Testing runs including 1,322 integration tests, 214 App workflow tests and 224 isolated runtime tests. The log recorded 51 explicit skips. All five simulator schemes passed `./scripts/build-ios.sh`. Research-tool regressions, real-model experiments, interactive UI and physical-device checks were not run.

## Shell-owned Action results on 2026-12-14

The [round contract](../requirements/technical/Typed-Node-Client.md#shell-owned-round-results) is exercised by [ActionAuthoringTests](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) and [GenerationRoundTests](../../Tests/Agents/Core/GenerationRoundTests.swift). A nested wait closes last but occupies the first report slot. The tests also check typed and XML values, one terminal per logical pair, partial failure, duplicate correlation, subscriber limits, late replay, repeated settlement, cancellation and empty rounds.

- The initial fixture had a duplicate local variable. A subsequent run timed out for both host cancellation timings. Cancellation can retire the transcript before delivery of the final Action evidence. The worker now validates the surviving execution scope and checks the transcript when present. A focused rerun passed both timings and paused duplex recovery.
- The final focused run passed 23 tests. The Shell joins both lanes once and the router projects their individual outcomes. The test fixture uses synthetic capabilities.
- During concurrent changes the first simulator build saw mixed Node API revisions. Another build encountered a locked Xcode build database after three schemes. A serialized rerun of ./scripts/build-ios.sh passed all five schemes. Strict formatting also required corrections in concurrently modified files.
- The final ./scripts/check.sh run returned zero with 28 script regressions, 2285 named Swift pass records, 51 explicit skips and no recorded issues. The isolated runtime phase completed in 214.4 seconds. Research-tool regressions, real-model experiments, manual UI and physical-device checks were not run.

## Execution surface cleanup on 2026-12-14

- A duplicate local name in the new test blocked the first focused build. After renaming it, the focused Swift run exited successfully with three explicit skips. It verified native numeric arguments through scheduling and snapshot creation, XML text arguments, playback effects, photo feedback and cleanup failure under both feedback policies.
- `./scripts/check.sh` exited successfully with 28 script tests, 2,285 named Swift pass records, 51 explicit skips and no recorded issues. Reliable retries, expired delivery, batch isolation and failure retention passed. The isolated runtime phase finished in 213.788 seconds.
- `./scripts/build-ios.sh` passed all five simulator builds and resource checks. The run did not exercise real models, research tools, interactive UI or physical devices.

## Wake-name settings on 2026-12-14

The [wake-name migration](../requirements/technical/Typed-Node-Client.md#host-wake-name-configuration) uses in-memory profiles, synthetic speech providers and captured playback requests. These checks do not measure microphone accuracy or audible playback.

- Compilation of the voice input path caught an old profile callback at microphone startup. Startup and candidate checks now use the same Speech owner. Eleven focused tests passed, including eight interruption scenarios. The profile deletion scenario confirms that a queued acknowledgement cannot play its previous file after cleanup.
- The first simulator run passed five schemes. The first script run reported eleven missing catalog lookups. Adding the bilingual catalog resolved those lookups. The next run identified the requirement that Node source and resources match their declared path.
- The expanded focused run passed 12 tests including model directory isolation and denial of edits from a reader or a stale editor. After the script stopped at the directory check, strict formatting and the two Swift test phases ran separately. All 20 runs passed, including 1,323 integration tests, 214 App workflow tests and 224 isolated runtime tests, with 51 explicit skips. All five project and property list checks passed. Research-tool regressions, real-model experiments, interactive UI and physical-device checks were not run.

## Input-bound ActionSession on 2026-12-14

The predecessor of the [shared tree requirement](../requirements/technical/Typed-Node-Client.md#shared-capability-tree-and-shell) was exercised with installed fixture capabilities. The final focused run passed 15 tests. Cases covered direct and scheduled denial, isolated same-name rounds, stale handles, typed GlobalState, live role updates, frozen snapshots and cancellation after revocation.

The first engineering run identified a missing ActionSession navigator reference. The second reached the previously recorded private wake-name ownership mismatch. The project now lists the SwiftPM source next to ActionShell. The index check verifies the exact Detection source and resources, native-only Actions and translated member descriptions for this private Node. The runtime test confirmed that the editor remains outside model discovery.

The final `./scripts/check.sh` run exited successfully. All 28 script regressions and 20 Swift runs passed with 2,288 named pass records, 51 explicit skips and no recorded issues. The isolated runtime suite completed in 213.358 seconds. Project and property list validation passed. `./scripts/build-ios.sh` succeeded for all five simulator schemes. No research-tool, real-model, interactive UI or physical-device acceptance was performed.

## Shared Capability Tree and Shell on 2026-12-14

The [current design](../requirements/technical/Typed-Node-Client.md#shared-capability-tree-and-shell) supersedes the input-bound session entry point above. The production Agent runtime binds the host installation and Shell. Fixtures can use isolated installations. Tests check identical typed and dynamic Node objects, separate role projections and variables, frozen publications, denied calls, owner-specific registration and cancellation, lease replacement and revocation.

During migration the generated namespace binder needed a type-erased return and the Agent registry needed to read the bound tree's directory. The first focused test pass then succeeded. The initial full check rejected two closure loops under the Swift format rules. The first lease release callback failed Swift concurrency checking until it captured the scheduler explicitly. The next engineering run rejected an equality assertion on NodeError. The corrected test pattern-matches the stale-reference case.

The Swift 6 compiler type-checked the [Actions README example](../../MobileHarness/Actions/README.md#responsibilities-and-boundaries) and the additional typed projection, recognition, detection, synthesis and playback expressions against the package modules. The standalone compiler needed the package's C module include paths for CXGrammar and the FluidAudio wrappers. This verified signatures only.

### Sparse projection probe

A local Swift harness linked Debug FunctionContracts and constructed System → Wide → N children. After warming up with 10,000 children, it timed index creation once per size and measured 201 samples per operation after discarding one warm-up. Values are nanoseconds, shown as p50 / p95. Role setup creates 16 empty PromptSelection values over one directory. Mutation loads and unloads the last path. Rendering includes the selected leaf and its collapsed parent, with no State sampling.

| Children | Index once | 16 selections | Load + unload | Exact lookup | 32-child page | Projection + docs | UTF-8 bytes |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 100 | 146125 | 22958 / 23917 | 10875 / 11209 | 84 / 125 | 2375 / 2417 | 15750 / 16708 | 87 |
| 1000 | 1184291 | 21958 / 22291 | 10166 / 10333 | 84 / 125 | 2500 / 2542 | 16167 / 16458 | 88 |
| 10000 | 11740417 | 21083 / 21708 | 10250 / 10459 | 84 / 125 | 2542 / 2584 | 16167 / 16791 | 89 |

The harness also loaded the first child after the last, verified declaration order, unloaded the last child and checked the prior view stayed unchanged. A separate directory probe with a second System child measured median single-selection rendering of 25.4, 25.4 and 25.0 microseconds respectively. Expanded parents still pay for all direct summaries they display. These local timings establish no device latency budget. Deep paths, retained memory, maximum selections and end-to-end model latency remain outside this probe.

### Final checks for shared ownership

`./scripts/check.sh` exited successfully. All 28 script regressions and 20 Swift runs passed with 2,288 named pass records, 51 explicit skips and no recorded issues. IntegrationTests completed in 265.041 seconds and the isolated runtime run in 214.087 seconds. Project and property list checks passed. All five simulator builds in `./scripts/build-ios.sh` succeeded. Markdown path checks and `git diff --check` passed. These checks exclude research-tool regressions, model experiments, interactive UI and physical-device acceptance.

## Caller-independent Nodes and Channel-bound context on 2026-12-14

The [current interface](../requirements/technical/Typed-Node-Client.md#caller-independent-nodes-and-channel-bound-context) removes the task-local ActionContext and PromptTree.root. Native calls use the live installation with no execution owner. The Agent provider Tool adapter retains producer checks and attachments. Context-only commands reject direct Node use at runtime. The System macro hides the transaction from generated request factories and wire parameters.

The first Actions compile exposed a stale route check in Round.push. After replacing it with context dispatch, the Actions and Agents targets compiled. An initial focused pass covered 39 tests. The first full check flagged a trailing closure on the capability binding. The first simulator link also referenced inconsistent SystemActions initializer signatures during edits. The corrected call labels passed strict formatting. A fresh run of `./scripts/build-ios.sh` passed all five simulator schemes.

After the final source edits a targeted Swift run passed 11 tests covering ownerless playback, synthetic live Vision events and reads, hidden injected arguments, ordered context results, role isolation, frozen manifests, failed mutation rollback, cancellation, and scripted multi-round Camera and NexArm workflows. No real devices or live models were used. The public Actions README sample and the positive typed Node fixture type-checked with Swift 6. All five negative fixtures failed as intended for a foreign namespace, an executed value passed to push, a missing argument, a wrong argument label and a wrong result type.

The final `./scripts/check.sh` run exited successfully. All 28 script regressions and 20 Swift runs passed, with 2,288 named pass records, 51 explicit skips and no recorded issues. The integration run completed in 287.755 seconds and the isolated runtime run in 215.425 seconds. Project and property list checks passed. The changed Markdown files had no unresolved relative file links and `git diff --check` passed.

## Actions and Agents interface audit on 2026-12-14

The [audit plan](../requirements/technical/Typed-Node-Client.md#actions-and-agents-interface-audit) covers both installed capability infrastructure and role workflows.

| Scope | Swift sources | Review and evidence |
| --- | ---: | --- |
| Actions root, Composition, Support | 6 + 10 + 71 | One installed tree and Shell. Prompt commands follow the declaration route. Round admission keeps identity, output and context completion together. Duplicate GlobalState paths fail installation. |
| Actions Tree | 272 | 32 Node declarations, 201 Actions, 68 named States and 37 Events. The source audit removed unused packet forwarding and a playback argument. Native speech grants and workspace ownership remain explicit. |
| Agents root and Support | 8 + 75 | No construction of a CapabilityTree or ActionShell in Agents. AgentRuntimeAssembly obtains the catalog and Shell from one installation. Only AgentOutputRouter pushes scheduled output. Observation scopes cannot open rounds. |
| Assistant and Writer | 38 + 37 | Assistant binds a per-role PromptTree and supplies a sampled snapshot to shared Chat. Writer uses its fixed Tool projection and typed State reads. Two authorized fixture identities exercise the same routing code. |
| ApplicationControl, Memory, SpeechPerception, VisionPerception | 21 + 10 + 16 + 15 | All use the producer-bound execution port. Shipped output permissions remain unchanged. The external interruption publisher remains a Gateway entry point. |

The scan inspected Swift declarations and references across production and test sources, checked for identical source files and retired interfaces, and parsed 32 localization catalogs and 37 JSON resources including six version-17 role manifests. No identical Swift file pairs were found within either module. Reference counts alone do not establish reachability. Macro readers, platform delegates, Round metadata and host entry points were checked separately. No generic ActionContext or ActionSession remains in the runtime. ActionExecutionContext still carries invocation metadata. The stored feedback code for a context command inside a pair remains stable. Older conversation journals and saved settings retain their read paths.

[Prompt Tree tests](../../Tests/Agents/Core/PromptTreeTests.swift) check frozen publications, transactional failure, shared identities and diagnostic GlobalState isolation. [Context command tests](../../Tests/Agents/Core/ContextCommandTests.swift) check parsed declarations and paired-call rejection. [Runtime tests](../../Tests/Agents/Core/RuntimeTests.swift) exercise authorized output as Assistant and Writer fixtures. [Execution boundary tests](../../Tests/Actions/Execution/AgentExecutionBoundaryTests.swift) check independent settlement for equal round identifiers.

The first focused test build found a test helper outside the Vim test target. The fixture now uses its configured host tree. A subsequent focused run passed 23 tests. A later simulator rebuild caught a missing actor hop in the Vision failure callback. Restoring that hop allowed all five simulator schemes to build successfully. The final build log reported no warnings from Actions or Agents Swift sources.

The final ./scripts/check.sh run exited with status 0. All 28 Python engineering regressions and 20 Swift runs passed. The log contains 2,289 named pass records, 51 explicit skips and zero recorded issues. The isolated LiveRuntimeTests phase passed. The final ./scripts/build-ios.sh run exited with status 0 for MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM. The first Swift example in the Actions README type-checked without package access. Project file and folder references cover all 579 Swift sources. Relative document paths and diff whitespace checks passed. Research-tool regressions, real-model experiments, interactive UI and physical-device acceptance were not run.

## Direct Tool and scheduled Action separation on 2026-12-14

The [execution requirement](../requirements/technical/Typed-Node-Client.md#direct-calls-and-scheduled-actions) was checked with Swift fixtures. Gated Playback verified immediate native rejection, correlated model feedback, the reverse conflict under a fail-fast scheduled policy, and reuse after release. The initial independent-lifetime fixture timed out because it supplied an incarnation rejected by the test host. It now takes the owner from the authorized fixture job. All 18 focused tests passed, including an unauthorized Tool during a scheduled effect and Action settlement with a blocked direct caller.

The final `./scripts/check.sh` exited successfully. All 28 Python engineering regressions and 20 Swift runs passed with 2,294 named test passes, 51 explicit skips and no recorded issues. The isolated live runtime and native presentation phase passed. SwiftPM reported unhandled repository images and an incremental UI bundle warning. The source ownership check found exactly one compilation target for each of the 65 Support Swift sources, including all five moved execution files in ExecutionRuntime.

`./scripts/build-ios.sh` passed for MobileHarnessSimulator, ModelKitAppleLLM, ModelKitNemotron, ModelKitRuntime and ModelKitSilero. These are simulator builds. No research-tool regressions, real-model experiments, manual UI checks or physical-device acceptance were run for this change.

## Channel dependency injection on 2026-12-14

The [injection contract](../requirements/technical/Typed-Node-Client.md#external-dependency-injection) was checked with the package macro, local service fixtures and the installed ActionsContainer. A separate external Swift caller type-checked registration, typed requests and private State reads. Inside the package, the Swift compiler accepted the two-component sender path and rejected nine variants covering bare and incomplete annotations, redundant roots, unknown members, strings, aliases, duplicate paths, mismatched protocols and incompatible routes.

ActionAuthoringTests checked two same-name paths with a common interface using synthetic descriptors, forged argument rejection, expired invocation adapters, reference conflicts and direct-call isolation. A mixed round with no dependencies returned three missingDependency results with no started effects and then completed volume control. A Gateway-only registration delivered once to the in-memory sender. ContainerContextTests exercised an Assistant worker with local storage, private task and speaking reads, policy notifications, and observation teardown on suspension and close.

Initial lint flagged the existing XML label `agent_id`. A declaration-local naming exception keeps the wire key stable. Two initial inventory assertions expected send to disappear without a Gateway. The tests now require its declaration to remain installed. The superseded run stopped before its queued timing phase. The final `./scripts/check.sh` passed both phases with 28 Python engineering tests, 20 Swift runs, 2,296 named Swift passes and 51 explicit skips. The isolated live runtime run finished in 214.905 seconds. `./scripts/build-ios.sh` passed for MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM.

No research-tool regressions, real-model experiments, manual native UI checks or physical-device tests were run. The fixture sender does not establish external transport acceptance. These checks do not individually certify every concurrency and contention scenario in NC-22 through NC-37.

## Interruption of a sealed reply on 2026-12-15

The [round interruption requirement](../requirements/technical/Typed-Node-Client.md#interrupting-a-sealed-reply) distinguishes a cancelled waiter from a failed stop. A deterministic test cancelled the endpoint, observed CancellationError on the sealed settlement and then requested explicit cleanup. Before the fix both the single wait and paired wait threw CancellationError during that last step. The original settlement must still replay cancellation.

After the change, the [boundary tests](../../Tests/Actions/Execution/AgentExecutionBoundaryTests.swift) confirmed two cleanup joins without another effect and the same cancelled waiter. A separate test used the production router to interrupt a submitted wait and close another round in the same session. Both tests passed 100 repetitions. The duplex fixtures exercised successful continuation and the blocked state on actual cleanup failure. These tests use synthetic work and do not identify which bounded queue rejected the reported device input.

The full check script exited successfully, including 1,344 IntegrationTests and 224 LiveRuntimeTests. NativePresentationTests stopped reporting at cameraNativeMetalDrawStopAndLayerHandoff. The other 13 cases passed separately. The Metal case returned no terminal result even on isolated reruns and remains unconfirmed. All five simulator schemes and the signed device build passed. The app was updated in place on an iPhone 17 Pro. Installation was verified without testing a live interruption. No research regressions or real-model experiments ran.

## Owner credentials and managed State on 2026-12-17

The [owner State requirement](../requirements/technical/Typed-Node-Client.md#owner-credentials-and-managed-state) follows checkpoint fe432c48. The [installed container tests](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) cover shared GlobalState, separate private values, task filtering across roles and sessions, read-only projections, frozen prompts, observation counts, credential retirement, lease replacement and foreign installation rejection. The [direct call tests](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) verify that an ExecutionOwner without a credential cannot mutate Task.list.

Early Agent fixtures attempted to reuse credentials across independently built prompt and execution directories. The recording host now issues its own credential. The first project check also found a missing ManagedState.swift navigator entry. The corrected project passed the ownership checks.

- Engineering checks ran with Swift 6.4.2 on arm64 macOS. `./scripts/check.sh` exited successfully. The main integration run reported 1,360 tests and the separate real-time suite reported 224. The script also passed 28 Python checks, Swift formatting and project metadata validation. After adding cleanup notifications and weakening the manager capture, 21 focused Swift tests passed. These included [host policy and task notification isolation](../../Tests/Agents/Core/ContainerContextTests.swift), 20 Writer feedback cases and 19 Writer workflow modes.
- The native presentation suite emitted a start without a result for cameraNativeMetalDrawStopAndLayerHandoff. An isolated runner exited without a terminal event. The xUnit retry failed to parse its incomplete report. The other 13 native presentation cases passed separately. The Metal case remains unconfirmed.
- All five simulator schemes built with `./scripts/build-ios.sh`. The bundle checks covered 66 localized Action documentation tables. The isolated simulator run of `./scripts/simulator/test-composition.sh` reported a passing production inventory with 31 Nodes, 181 Actions, 65 States and 17 host entries. GlobalState, Task.list and Speech.speaking appeared once each. This verifies registration. The Swift container tests exercise per-owner behavior.
- The Assistant offline research tools passed all 54 tests with `python3 -m unittest discover -s experiments/assistant -p 'test_*.py'`. No real-model requests, manual native UI interaction or physical-device acceptance ran for this change.

### Installation identity follow-up

Credentials and projection bindings now compare the installation’s identity object. Five focused tests passed, including rejection of a foreign projection during grant reuse, rejection of private reads through another directory and release of the directory while a settled round survives. The five simulator schemes passed again.

The follow-up `./scripts/check.sh` run exited 1. The 1,360-test integration run passed. The 224-test live suite reported one failure in `bluetoothFeedbackHealthDoesNotCancelExecutionOrDisableManualControl` with `motionTimedOut([8])`. That Bluetooth fixture passed three consecutive isolated reruns. Camera Metal completed successfully this time. Native presentation output stopped at the Web pixel test. All four Web cases passed together in an isolated run. The research tools, production composition probe, real models and physical devices were not rerun for this follow-up.

## Shared Speech controls on 2026-12-17

The [shared Speech requirement](../requirements/technical/Typed-Node-Client.md#shared-speech-controls) was checked with installed Actions and scripted Assistant fixtures. The initial conversation test started Assistant before activating the Actions tree and failed with a stale reference. The fixture now follows application startup order.

- All 15 focused tests passed. [BehaviorAssemblyTests](../../Tests/Actions/Execution/BehaviorAssemblyTests.swift) reads the same listening policy from two sessions after disabling speaking and verifies an unchanged microphone revision. [ActionDeclarationTests](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) covers shared reads, observations, prompts and owner retirement. [ActionAuthoringTests](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) covers cancellation, queued playback, muted cached and file requests and reopening.
- [ListeningModeTests](../../Tests/Agents/Assistant/ListeningModeTests.swift) checks startup restoration, precedence of an explicit live setting, suppressed Chat dispatch and wake behavior. [ContainerContextTests](../../Tests/Agents/Core/ContainerContextTests.swift) checks the shared gate alongside private tasks.
- `./scripts/check.sh` passed formatting, 28 Python checks, the 1,362-test integration run and project metadata checks. The additional microphone case was included in the focused run. The script exited 1 after one of 224 live tests failed. The eight-second assertion in `nexArmMissingFeedbackEndsAwaitWithoutReplayAndNextRequestCanRun` failed and the isolated retry passed in 2.049 seconds. A separate full rerun with `swift test --filter LiveRuntimeTests` passed all 224 tests in 215.524 seconds, including the same case in 2.021 seconds.
- The native presentation runner and a separate retry started `cameraNativeMetalDrawStopAndLayerHandoff` without a terminal result. This case remains unconfirmed. The other 13 native presentation tests passed separately.
- All five simulator builds passed via `./scripts/build-ios.sh`. The production inventory from `./scripts/simulator/test-composition.sh` passed and included Speech.listening, Speech.speaking and Speech.setSpeaking once each.
- All 54 Assistant offline research-tool tests passed. No real models, manual UI acceptance or physical-device audio checks were run.

## Swift System namespace on 2026-12-17

The [source index](../../scripts/resources/index-action-apps.py) exposes all 17 first-level Apps under System. Sixteen Apps also have short Swift names. Task always uses `System.Task`. Comparing the old and new generators on the same sources produced byte-identical path lookup tables, App inventory, instructions and prompts for all 33 compiled Node namespaces.

The first test build found that the new UI alias shadowed the UI module in a composition test. The affected files now use imported types or contextual initializers. Six focused Swift tests passed, including [qualified and short Node identity and XML playback](../../Tests/Actions/Contracts/ActionAuthoringTests.swift), owner State isolation and conversation State reads.

The engineering script `./scripts/check.sh` exited successfully with 29 Python checks, strict formatting, 1,363 integration tests, 224 live tests and project metadata checks. The native presentation log showed only the start of `cameraNativeMetalDrawStopAndLayerHandoff`. A separate retry also produced no terminal event. The other 13 native presentation tests passed in isolation.

All five simulator builds passed. The isolated production composition test reported 31 installed Nodes, 181 Actions, 65 States and 17 host entries. It recorded `Task.update`, `Task.list`, `Speech.setSpeaking` and `Speech.speaking` once each and no `System.` prefix. The 54 offline Assistant research-tool tests passed. Real-model and physical-device acceptance were outside this run.

## AgentTask and installation-owned credentials on 2026-12-17

The [AgentTask requirement](../requirements/technical/Typed-Node-Client.md#agenttask-and-installation-owned-credentials) follows checkpoint eab0b2ae. The [source index](../../scripts/resources/index-action-apps.py) exposes every first-level App under System and under its short name. The [authoring tests](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) check that AgentTask and System.AgentTask identify the same State and that typed requests emit AgentTask.update. [Assistant fixtures](../../Tests/Agents/Core/AgentTaskSkillTests.swift) send unqualified XML paths.

The first test compilation found two asynchronous persistence lookups that had relied on the enclosing Shell call's await. The fixtures now await the lookup directly. Fourteen focused Swift tests passed, including all 19 scripted Writer workflow modes with scheduling omitted. The [container test](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) starts without execution configuration, reads a durable projection, replaces a revoked credential and checks shutdown against both the registry and a retained credential.

All five simulator schemes built with `./scripts/build-ios.sh`. The isolated `./scripts/simulator/test-composition.sh` run passed with 31 Nodes, 181 Actions, 65 States and 17 host entries. The inventory contains AgentTask, AgentTask.update, AgentTask.finish, AgentTask.cancel and AgentTask.list once each. It contains no Task App paths or System prefix. The subsequent change to perform final validation and issuance together on the manager actor passed the five simulator builds again. All 15 focused tests passed on that revision. The added [stop during persistence lookup](../../Tests/Actions/Execution/AgentExecutionBoundaryTests.swift) case confirmed rejection of the pending request and revocation of the original grant without scheduling.

The engineering script `./scripts/check.sh` exited successfully. It passed 29 Python checks, formatting and project metadata checks, 1,364 integration tests and 224 real-time tests. The integration phase compiled before the final manager isolation adjustment and the additional stop case, which were covered by the focused rerun above. NativePresentationTests recorded ten passes and stopped reporting at the first Web case. All four Web cases passed in an isolated follow-up after the real-time suite.

All 54 offline Assistant research-tool tests passed. No real-model experiments, interactive UI acceptance or physical-device tests ran for this change.

## Remaining acceptance

The generated Swift surface uses namespaced factories and typed keys. Custom computed argument inventories retain their dynamic decoder. Host discovery is paged. Role tree queries use a mapped view, and a frozen publication supplies the manifest for one generation. Speech startup, acknowledged semantic input, diagnostics and joined teardown still use their dedicated session contracts. Removing those ports requires the parity checks listed in section 6.3 of the requirement.

Real-model experiments, interactive native UI acceptance and physical-device microphone, routing, duplex interruption, speaker and background recovery checks remain separate from the engineering and offline results above.
