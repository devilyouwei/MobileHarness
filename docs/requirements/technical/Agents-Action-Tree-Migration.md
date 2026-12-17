# Agents consuming the Actions tree

Possession of ActionsContainer gives the caller access to every installed Action and State. A mount controls prompt presentation only. The root exposes load, unload, set, unset, wait and send.

Speech exposes the speaking policy and its optional wake condition. Quiet mode keeps listening active. The AgentTask App projects active tasks to the Dynamic Island and State. Agents forward committed changes from shared task storage. Actions composition binds task presentation to a stable UI slot and joins cleanup before UI teardown.

The root send Action accepts a target agent ID and text. Composition supplies a dedicated delivery port. The messaging implementation correlates replies to the original interaction and uses Gateway for peer delivery. A successful send confirms delivery. The executor reports task completion separately.

Actions exposes the complete installed catalog through ActionsContainer. Prompt mounts control visibility only. The System root has bare load/unload/set/unset/wait commands and conditionally binds send when the host supplies the peer-message port. System.send forwards the original invocation so the host can preserve reply correlation. No Agent or Gateway protocol is part of the Actions interface.

In the consumer phase, inject the container into Agents, migrate role workflows, remove execution channel bindings and grant configuration, and retain Gateway for peer messages. Writer uses native tool calling. Validate direct calls and State reads before and after unloading a prompt node. Run integration and device acceptance after the consumer migration.

App's ModuleRegistration passes the configured ActionsContainer to AgentContainer. AgentRuntimeAssembly binds the Actions feedback callbacks to the existing role input projection and supplies the direct execution engine to AgentOutputRouter. Started, control and terminal receipts retain their execution owner and original call/round identifiers. Role Agent.json files list startup visibility and peer channels. Assistant applies mount changes through its own Actions mount and uses the AgentTask, Speech and bare send declarations from the tree. Writer selects Artifacts tools for its current workflow from installed declarations and retains its role-local native tools.

In-flight Tool identity remains unique within the original owner, input and batch. The direct dispatcher rejects duplicate admissions before the handler starts. Regression fixtures use the direct execution path for receipts, retries, owner checks and cancellation, and assert that Gateway has no Actions endpoint.

ModelKit's neutral ChatMessage must carry request-only audio bytes when the selected backend accepts audio input. Its Responses adapter currently handles text and images. Preserve the State reference and an explicit unsupported delivery status for other backends. Do not insert Base64 in Markdown or persist request audio in conversation history.

Speech.speaking and Speech.listening are shared per installation. Speech.setSpeaking controls playback and Assistant Chat admission. The interaction session saves a restart snapshot. AgentTask.list shows only the authenticated owner’s active work. AgentTask.update, AgentTask.finish and AgentTask.cancel affect only the authenticated caller. Their Node-owned bilingual resources explain these workflows.

## Role resource ownership

Each of the six roles owns its configuration, descriptions, localized prompts and supporting assets under its own `Resources/<Role>.bundle`. SwiftPM copies each named directory into the Agents resource bundle. The loader indexes installed role packages once from the bundle and validates role names and descriptors. Application composition still binds role implementations. Remove the separate resource index and the module-level Resources directory.

Move the remaining delegation and State media templates to Assistant, their sole consumer. Assistant owns its peer directory formatting, validates its chat template keys at startup, and supplies its media templates to the shared context builder. Keep locale fallback and prompt text. The common authoring template covers package structure, lifecycle, channels, startup paths and resource validation. Each role chooses its own inputs, models, call protocol and workflow. Assistant emits XML Actions, and Writer provides native Tool schemas.

Update Package.swift, Xcode navigator groups, AgentConfigurations, AgentPrompts, Assistant request assembly, the packaged-resource verifier, and affected tests. Validate role bundle discovery, byte-for-byte packaging, localized prompt loading and rejection of missing or unexpected packages.

## Role State ownership and authoring

Role descriptors declare identity, peer channels, and startup visibility. Remove the `states` field from every descriptor and reject it in the strict v17 schema. Actions Apps declare and reflect the model-facing State tree. Speech and AgentTask mutations enter through their typed Actions and use the existing conversation and persistence services for native effects, task lifecycle, and history association. Remove the parallel variable table, trigger registry, and private log projection. Assistant retains typed conversation data for quiet mode and task history. Archives without a typed speaking policy start with speech enabled. The runtime log displays mounted Actions States.

Place the role template and development examples in Agents/AGENTS.md. Describe configuration, localization, and data flow in Agents/README.md, and update build and documentation references. Verify that every role descriptor uses the same field set, that the old field is rejected, and that quiet-mode policy, task history, and mounted State reads retain their behavior.

### Execution Log State inspection

AgentRuntime binds the Assistant's active session to AgentRuntimeLogWorkflow. Use the same [OwnerCredential](Typed-Node-Client.md#owner-credentials-and-managed-state) for prompt and diagnostic sampling. A refresh reads each visible State once from the existing role tree, without publishing a prompt or changing retention. Reject stale sessions, mounts and cancelled reads. Omit missing and unmounted paths. Show an explicit failure for a mounted reader that throws.

UI/Components/RuntimeLog/RuntimeLogState.swift and RuntimeLogView.swift must expose an expandable row for every sample, including `null`, `""`, `[]` and `{}`. Keep the bounded JSON display and render the same sample's actual image attachments in order. Release the samples when leaving the tab or sheet. Keep this data in memory and independent of request history.

Cover shared Speech and owner-scoped AgentTask reads, visibility, empty values, failed reads, image replacement and cleanup in Tests/Agents/Core and Tests/UI/Presentation. Update the architecture, Actions Injection, Agents and its Support and Context guides, UI RuntimeLog and the corresponding test READMEs.

## Foreground State triggers

[Accepted Trigger design](https://chatgpt.com/space/page_0a6b0d02ee8881918046ab8b3f4aa1be)

Actions adds a cancellable multi-path observation contract beside `getState`. Bound State readers can attach an owner-published change source. The source signals after the owner commits data. The Actions container forwards a coalesced notification per observer; consumers read current values from the same installed State tree regardless of the prompt mount. Unknown and read-only sources without notification support fail explicitly. Voice speaking policy and active task records supply the initial production change sources.

The Agent Trigger runtime runs foreground-only Swift rules. A rule names its State dependencies, optional time window, predicate, wait limit, and workflow. Each evaluation samples the current dependencies. The runtime keeps one deadline-bound match per rule, rechecks it before retrying busy admission and prevents a schedule occurrence from being admitted twice. A foreground generation fences late reads and admission. Scene invalidation closes the gate immediately and joins Trigger work before teardown.

Assistant owns its developer binding in `Assistant/Trigger`. The typed admission checks current conversation work and active user goals before it reserves a role workflow. The phase ships a deterministic test rule instead of a user-visible automatic task. Rules and State remain Swift-owned, and existing prompt and role JSON formats are unchanged. Update Actions and Agents ownership guides, the Assistant workflow, and the App composition lifecycle documentation.

Validate coalesced State notifications, first-read ordering, cancellation, busy/expired candidates, rechecking current values, timed composition, and foreground loss. Exercise the production Assistant admission separately from the rule runtime.

## Assistant call dispatch cleanup

Publish scheduled channels and caller-local mount dispatch on installed Actions declarations. Parse mount commands as ordinary XML Action calls, then dispatch them synchronously against the initiating role's Actions mount. The same projection validates the candidate catalog before a mount mutation commits. Preserve call identity, receipt ordering and lexical group rejection. Remove the retired Agent control-call catalog and avoid changing execution pause, resume and interruption messages.

The AgentTask App validates request text and the Speech App validates and projects speaking policy. Agent ports bind session, caller and lifetime. Storage enforces task transitions. The Gateway port authenticates System.send.

## Assistant task boundaries and speaking admission

Follow [shared agent tasks](Assistant-Writer-Task-Routing.md). Keep ordered user input and all retained conversation groups intact when a task finishes. Store its result separately from chat.

Assistant reads the installed Speech.speaking State at input and Chat dispatch boundaries. Quiet user inputs go to the existing Decision workflow with the latest utterance and wake condition. Runtime receipts still settle their original call. Quiet blocks fresh Chat dispatch and automatic continuation after a round settles. A successful wake commits speaking before releasing the same input. Keep the existing explicit wake mechanisms and retain independent Trigger admission for autonomous workflows. Verify that both spoken and typed input respect the gate, and that a model-directed quiet transition can complete its own round.

## Agents cleanup batch one

Remove the obsolete Assistant media reset and retire the v11 configuration decoder and v9 implicit communication routes. Tests construct explicit typed communication and invocation catalogs or use the current v17 role descriptor. Current peer channels, capability validation and local feedback remain in effect. Correct technical READMEs and bilingual Assistant samples to use current Action paths and direct execution terminology.

Move Assistant reply and lifecycle queries into its lifecycle workflow. Keep effective catalogs and Action settlement with round feedback. Remove unused resident and receipt snapshot interfaces and keep the private context query available to tests. The runtime-log adapter reads mounted Actions States through AgentStateContext. Remove the dedicated Assistant State directory while retaining the existing runtime-log display and active-session selection.

Remove empty production Trigger registration and lifecycle calls. Preserve the shared foreground execution algorithm, Assistant's typed admission, and their test coverage. Update the manifest and Xcode references for the removed or renamed files. Leave peer and direct execution adapter decomposition to a separate batch.

## Agents cleanup batch two

Split the mixed role output binding into a local AgentExecutionPort and an AgentPeerOutputPort. Only role stream pumps may route both kinds of envelope. UI actions, native tools and presentation receive the local port. Writer receives local execution and peer/task capabilities separately. Preserve producer identity, call authorization, task retirement, output ordering, direct results and round and cancellation joins.

Use Support/Execution for local call projection, dispatch and feedback. Move peer endpoint routing and peer output semantics to Support/Communication. The root output coordinator retains common lifetime and envelope handling. Only peer messages and task-termination notices travel through Gateway. Action results and activity callbacks reach the original role in process and feed the existing diagnostic log. Rename AgentStateContext to AgentActionsContext while preserving its prompt mounts and direct installed State reads. Update role and composition docs, manifests, the Xcode navigator and call-site tests. The architecture check follows the new source paths and enforces the execution directory's independent imports.

## Agents cleanup batch three

Reorganize the six shipped roles within their existing directories. Keep runtime entry points, role bundles, public command paths, input admission, call order, result correlation, persistence and cancellation behavior. Keep the generic AssistantChatWorker and concrete AssistantAgent alias. Workflows bind to the role's existing action and peer ports.

| Role | Source ownership |
| --- | --- |
| Assistant | Place speaking admission and listening policy in Input. Move speech activity, playback feedback and reply interruption handling into a focused Input extension on the existing worker. Keep conversation lifecycle, Task boundaries and model rounds in Workflow. |
| ApplicationControl | Keep one input admission and result staging path, with dedicated device/environment handling, settings requests and receipts, and diagnostic presentation. Preserve event validation and processing counts. |
| Memory | Consolidate history classification and admission within Input, and direct history reads, Tool dispatch and result publication within Output. Preserve the separate title generator. |
| SpeechPerception | Rename the voice adapter to VoiceInteractionBindings. VoiceInteractionSession retains ownership of preparation, startup and cleanup. |
| VisionPerception | Keep CameraRequestContext with the request workflow and VisionPublicationContext with semantic output. [Vision](Vision-Action-Ownership.md) owns frame ordering and inference. |
| Writer | Separate file-content requests and source streaming from the native tool control loop. Keep local tool declarations and Artifacts tool projection in separate workflow files. Preserve model request recording, edit retries and uncertain-commit behavior. |

Update the affected role and module READMEs, Xcode source references, path-based architecture checks and test call sites. Bring the Agents-specific checks in line with the existing one-way dependency on Actions and the removal of the Skill loader. Reuse existing workflow regressions and verify that moved code retains its paths, ordering and bounds.

## Whole-project verification and repair

Verify the installed Actions tree, Node-owned documentation and instructions, State and media sampling, peer-only Gateway traffic and Agents' direct execution and State reads through the injected ActionsContainer. Preserve Agent-private conversation and runtime data and the protocol adapters used to dispatch Actions. Remove retired Skill fields from current request metadata and presentation while keeping previously stored records readable.

Repair the existing Bluetooth build regression by giving the native BLE driver its packet-decoding cache and keeping the thread-safe native snapshot reader separate. Update the affected module and role documentation, architecture assertions, project references and regression fixtures as failures are identified. Migrate tests that still exercise removed APIs to their current owning interface when the underlying behavior still exists. Run the full Swift and Python engineering suites, the simulator build matrix and the iOS device target. Report device installation, native UI acceptance and real-model runs separately from build results.

Use the injected ArtifactCapability directly in the Artifacts and Files Nodes. Remove the redundant forwarding class that shadows the workspace storage service. Name the History command adapter separately from the UI conversation value so each protocol resolves to its own type.

Restore the AgentContainer host lifecycle and native perception entry points required by App composition. Bind the prepared role runtime to the injected ActionsContainer and the separate peer Gateway, and release the runtime binding during host teardown. Keep typed environment inputs for ApplicationControl and leave public State publication in Actions.

Keep the PlatformContainer native memory-warning event subscription for the App-owned relay that releases model resources. The event stream has no Action State schema or model reflection.

Bind native navigation and Album presentation from UIContainer directly to App presentation. Pass the Actions-owned Writer export port to App presentation during execution binding and release it during teardown. Bind runtime resource definitions in App alongside the export port, leaving both out of the Agent business bindings.

Keep the full State media selection in Actions. The shared Chat request adapter preserves existing request attachments and includes the newest eligible State media within the ModelKit count and byte limits. The request manifest identifies omitted attachments so a large Camera or screenshot State can still produce a valid model request.
Use the complete Chat request budget for mounted Actions Markdown. Read active requirements through AgentTask.list and evict older conversation groups as the request grows.

Link the WebKit simulator acceptance host against the compiled UI module and its resource bundle. This exercises the same renderer as the App after removal of the old UI State snapshot source. Wait for the scripted UIKit scroll to reach the WebKit content viewport before measuring whether a document patch preserves it.
Preserve the most recent visual viewport when applying a local WebKit document patch at non-default zoom. When the reading anchor survives, correct its position relative to the visible viewport after WebKit has applied its own scroll anchoring. Use the previous absolute viewport only when the anchor was removed. Keep touch, wheel and native scroll gestures in control while they are active. Verify the iOS pinch-zoom case and macOS page zoom with content inserted above the anchor.

Keep mount receipts small. Assistant validates the candidate catalog before committing the change, then records the command and its target. The next request obtains its only copy of the full mounted context from Actions.

Use the asynchronous Web capability requirement for its shared screenshot reader. The passive read must reach the service even when invoked through a protocol value. Settings transactions invoke the host maintenance hooks only when installed. A settings service used without a host still validates and persists its changes. History presentation shows structured request media on user messages, matching the model transcript contract. Update the owning Web, Settings, Assistant output and UI guides along with the corresponding regressions.

Bring engineering fixtures up to the installed app addresses, root control tags and phase-local parameter validation. Native SwiftPM builds copy string catalogs as resources; compile the UI catalog with the installed Xcode utility before running a manually linked native fallback so tests exercise localized text.

Enforce the required preview ID at the Camera save Action boundary. Missing IDs fail before calling the camera owner, so direct native Tools and model Action Calls use the same exact-selection contract.

Freeze the former Controls protocol comparison against the archived resource revision it measures. Its offline replay reads a research-owned snapshot with the original source hashes. The production tree supplies no legacy resources to that runner.

## Validation

The source index passed all 14 resource and XML contract checks. AgentCore and ExecutionRuntime built after correcting the Actions tree's declaration type annotation. The full Agents target stopped in PlatformKit because NexArmBluetooth still calls the removed NativeBluetoothTelemetry.latest and receive members. The repository check stopped in SwiftPM manifest sandbox initialization, and the iOS build stopped during dependency or simulator access. Swift integration, real-model and device acceptance remain pending. Some existing Skill-era tests still reference retired APIs and need migration before full regression coverage.

After removing the module-level resource tree, a standalone SwiftPM fixture verified role discovery, rejection of empty or malformed packages, bilingual Assistant templates, and Writer's independent prompt keys. The packaging verifier matched 56 files across six role packages and 38 Action string tables, and rejected an extra packaged role. The SwiftPM manifest, Agent resource boundary check, Xcode navigator inventory, Swift syntax for 218 files, and 22 offline Python checks passed. The full repository check still stopped at SwiftPM sandbox initialization. The iOS build stopped during package resolution because Xcode could not write its caches, and the simulator service was unavailable. Real-model, native UI and device acceptance were not run.

For the v17 descriptors, scoped Swift verification exercised the exact field decoder against six packaged role files, rejected a reintroduced `states` field, and round-tripped the typed speaking policy. The resource verifier checked 56 Agent assets and 38 Action tables again. Swift syntax, the Xcode project and 22 offline Python checks passed. With cached dependencies and the native build system, the targeted Swift regression reached compilation and stopped in PlatformKit at the existing NexArmBluetooth references to removed NativeBluetoothTelemetry members. The full iOS build stopped at Xcode cache permissions, and device acceptance was not run.

Foreground Trigger verification passed five isolated Swift tests using the shipped State contracts and Agent runtime. They cover coalescing and cancellation, busy retry with two dependencies, loss of a matching value, scheduled expiration and a late background read. Swift syntax, Xcode project validation and 22 offline Python checks passed. The standard check stopped at SwiftPM manifest sandbox initialization. A repository Swift retry with cached packages stopped at the existing NexArmBluetooth telemetry compile error, before the Assistant integration fixture ran. The iOS build stopped during GitHub dependency resolution. Native UI, real models and physical devices were not exercised.

Assistant call dispatch passed 28 isolated Swift tests using the production tree and parser contracts, AgentTask and Speech transition policies and Trigger runtime. Swift parsing, scoped formatting, the generated Actions index, the bilingual feedback keys, Xcode project lint and 22 offline Python checks passed. The standard repository check stopped at SwiftPM sandbox initialization. The cached Swift run reached the existing NexArmBluetooth telemetry errors before the Agents integration tests could run. The iOS build stopped during dependency resolution because GitHub was unreachable. Research tooling, real models and physical devices were not exercised.

Speaking admission passed two isolated Swift checks using the production state reader and gate methods with host substitutes. They cover re-reading a changed speaking policy without a prompt mount and fencing the reader on context close. Swift parsing, scoped formatting, Xcode project lint and 22 offline Python checks passed. The repository check stopped at SwiftPM sandbox initialization. The cached Swift run stopped at the existing NexArmBluetooth telemetry errors, so the expanded Assistant quiet-mode integration scenario could not run. The iOS build stopped during GitHub dependency resolution. Research tooling, real models and physical devices were not exercised.

Cleanup batch one passed 31 isolated Swift checks covering the shared contracts, mounted Action parsing, explicit peer routes, native Tool projection and the retained Trigger runtime. The production manifest parsed with SwiftPM sandboxing disabled. Swift parsing, scoped formatting, Xcode and plist lint, documentation and navigator path checks, bilingual examples and 22 offline Python checks passed. The standard repository check stopped at SwiftPM sandbox initialization. The cached Swift run stopped at the existing NexArmBluetooth telemetry errors before Agents integration tests. The iOS build stopped during GitHub dependency resolution. Research tooling, real models and physical devices were not exercised.

Cleanup batch two passed two isolated Swift tests built from the production output router, execution adapters, peer transport and shared contracts. The fixture supplied the role implementation catalog. The tests cover route isolation, correct mixed-stream routing, execution feedback delivered to the original incarnation, and activity delivery without Gateway endpoints. The production SwiftPM manifest, Swift parsing, scoped formatting, 19 Xcode navigator file references, four owning README link sets and 22 offline Python checks passed. The standard repository check stopped at SwiftPM sandbox initialization. A retry with the separately verified manifest reached an older check for the removed CapabilityContextBuilder source. The cached repository Swift test stopped in PlatformKit on NexArmBluetooth's removed telemetry members. The iOS build stopped at GitHub dependency resolution. Research tooling, real models, native UI and physical devices were not exercised.

Cleanup batch three passed seven isolated Swift tests using the production Writer control and content workflows, the production Artifacts projection and the camera and pose contexts. The fixture supplied non-persistent history and role configuration collaborators. The tests cover native Control and content request separation, source handling and failed-stream cleanup, local versus Artifacts tool exposure, camera task phases and pose-context decoding and recovery. Swift parsing, scoped formatting, the SwiftPM manifest, Xcode project lint, all 134 navigator references for the six roles, the role README source links and 22 offline Python checks passed. Source comparison also verified the moved interruption, settings receipt and content-stream bodies. The standard repository check stopped at SwiftPM sandbox initialization. With the verified manifest, the architecture check reported existing Actions documentation, navigator and assembly issues. The cached repository Swift test again stopped at missing PlatformKit NexArm telemetry members. The iOS build stopped during GitHub dependency resolution. Research tooling, real models, native UI and physical devices were not exercised.

### Whole-project repair evidence

The dependency-boundary checker, 22 Python engineering tests and Xcode configuration lint passed. The isolated Swift FunctionContracts suite passed 26 tests against the shipped tree, State and execution-contract sources. These tests cover recursive discovery, exact member expansion, subtree removal, resident paths, Markdown context, raw image/audio projection and observable State. The iOS Debug device App built for arm64 and passed strict signature validation. The package verifiers checked 38 localized Actions tables, 56 assets across the six roles, App and Live Activity localization, and the embedded native Live Activity. The native simulator production-composition acceptance passed startup, settings requests and shutdown with an isolated App scope.

The native WebKit simulator test passed local HTML/CSS/JavaScript rendering, screenshots, nested workspace assets, independent page sessions, PDF export, remote navigation and viewport preservation across incremental and full updates. At 1.5× zoom, the test verified that a move from 2,400 to 2,700 points remained in effect after the next document patch.

All five simulator build schemes passed. The offline research tooling suite passed 45 tests using the pinned NumPy version in a temporary Python dependency directory. The historical Controls experiment replay used 35 frozen resources from its recorded Git revision. The research run used synthetic evidence and no real-model evaluation.

The first complete macOS test binary exposed a request overflow after mounting Camera, an asynchronous Web screenshot dispatch mismatch and a crash in an independent model preference save. The mount receipt now carries the operation and target only, the Web State reads the service through the asynchronous capability, and independent Settings services omit host maintenance callbacks. The Debug device target rebuilt after these fixes and passed strict signature verification. The latest iOS simulator App also passed the isolated production-composition check. An earlier rerun timed out during simulator installation, and the successful retry reused the compiled App with a longer installation timeout. Device installation and physical acceptance are separate.

The macOS package built all engineering test targets. A targeted run passed 56 Swift tests covering recursive mounts, translated descriptions, State observation and media, Assistant loading and Camera continuations, shared Web screenshots, Settings preference transactions, wait validation and Gateway isolation from direct execution. The native SwiftPM fallback used the Xcode-compiled UI strings from the production catalog.

The first complete serial engineering phase reported 2,009 tests and identified 11 failing test definitions. The Camera save regression now rejects a missing preview ID before the owner runs. The remaining failures used retired fixture paths, the old static capability view or old receipt expectations. All 11 reran successfully on the rebuilt package. The Debug device App rebuilt with the Camera fix, passed strict signing verification, and retained all 38 Action tables, 56 Agent assets and native Live Activity resources.

The macOS native presentation retry passed 13 tests. Its WebKit test verified that inserting content above the anchor at 1.25× page zoom retains the original reading position and keeps the same document and node. A diagnostic probe observed WebKit already applying the 250-point insertion before the host correction. The final renderer preserves that correction and the corresponding device build passed strict signature verification. The isolated Mac Metal window test could not reach its visible-window precondition while the console was locked.

Twelve targeted NexArm regressions passed after the fixtures switched to canonical `NexArm` and `Avatar` paths, exposed the installed NexArm subtree, and registered only handlers backed by the fixture ports. The tests covered validation, queue ownership, base and gesture execution, and recovery across four simulated Bluetooth faults. Physical serial and BLE acceptance remain separate.

The final serial ordinary Swift run reported 2,009 test definitions, with 1,974 passing and 35 skipped by their platform or opt-in conditions. All five simulator schemes rebuilt successfully after the final WebKit correction. The separate iOS WebKit acceptance passed at 1.5× native zoom, preserving the scroll position after a move from 2,400 to 2,700 points across the next document patch.

The final serial live-runtime phase reported 233 test definitions, with 221 passing and 12 gated skips. The separate native presentation phase confirmed 13 passes on the same binary. The on-screen Mac Metal test retains its separately recorded locked-console result. These phases used the native SwiftPM build with cached dependencies and the Xcode-generated localized UI resources. Device installation, physical arm operation and real-model experiments were outside these runs.

The Writer pagination XCTest initially timed out under concurrent host load. It passed in 98 seconds on a fresh simulator with the final App, an isolated synthetic SQLite and workspace seed, and parallel testing disabled. The extended Writer records scenario requires its completed evaluation seed and remains unverified in this run.
