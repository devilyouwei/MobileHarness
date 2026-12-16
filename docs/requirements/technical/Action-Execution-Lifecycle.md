# Action feedback, lifecycle control and continued speech

See the [approved feedback and interruption design](https://chatgpt.com/space/page_d7804d5c963881919c9567e8e4c2cb3e). The transport sections below record successive design decisions. The [Actions guide](../../../MobileHarness/Actions/README.md) and [Agents guide](../../../MobileHarness/Agents/README.md) describe the installed interfaces.

<a id="调用方选择-action-或-tool2026-11-28"></a>

## Caller choice of Action or Tool (2026-11-28)

Expose each installed business Action as both an ActionCall and a ToolCall. Both use the same implementation, argument checks, resource rules, execution budget and canonical catalog capacity. Remove the per-path protocol choice in `BehaviorProtocolBindings.swift`. Preserve the existing Tool receipt policies and a separate limit on direct calls in flight.

The caller chooses the protocol. ActionCalls enter a Shell Channel queue and follow ordering and `wait` rules. ToolCalls start independently, sharing resource admission and cancellation cleanup. A caller requiring serial execution awaits each Tool before submitting the next. Keep business declarations, role permissions and scheduling independent. Roles use internal grants for Island presentation. Assistant XML and Writer native Tools retain their respective paths.

Align the Actions directory, Shell design, Agent grants and architecture. Verify both protocols across the catalog. Exercise ordered Action calls to the same Channel and concurrent Tools without resource conflicts. Run focused Swift regressions, engineering checks and simulator builds.

## Vision session isolation

Opening, retrying or switching cameras starts a long-lived vision session. A Swift task inheriting the initiating Gateway request chain caused later `UI.Pose.showPose` and `UI.Gaze.moveEyes` calls to the same endpoint to fail with `cyclicRequest`, even after the original request returned.

- Launch an independent session task in [VisionPerceptionContainer](../../../MobileHarness/Agents/VisionPerception/VisionPerceptionContainer.swift). Preserve ownership of the handle, main actor isolation, overlapping admission checks, cancellation and joined cleanup.
- Follow SpeechPerception in [VisionAgentSession](../../../MobileHarness/Agents/VisionPerception/VisionAgentSession.swift). Route Tool envelopes through the role-bound `callTool` and consume the actual completion in the session. Use `execute` for other envelopes. Preserve `tool.call.v1`, `execution.call.result.v1`, Gateway cycle detection, Actions admission and `perception.vision.pose.v1` observations.
- Consume the injected model capability. YOLO uses `ModelVisionContainer`, the registered `yolo26n-pose` model, ModelKit warmup and inference leases. Validate the artifact at load.
- Use [GatewayContainerTests](../../../Tests/Gateway/Output/GatewayContainerTests.swift) to start a session from a real execution endpoint. Reject immediate reentry. After return, verify that skeleton and gaze Tools each execute once and deliver receipts. Pause must cancel and join a session awaiting a frame. Align [VisionPerception](../../../MobileHarness/Agents/VisionPerception/README.md) and the architecture.

See [Vision isolation validation](../../validation/Action-Execution-Lifecycle.md#2026-11-28-vision-请求链隔离) for engineering, model and device results.

## Execution boundaries

- Actions scheduling and the result ledger supply actual starts, completions and cleanup evidence. The feedback design uses trusted Assistant instance and session identity for directed delivery. Correlate calls by ID. A start means execution began. Terminal events preserve success, failure, cancellation and known effects. A queued cancellation may have only a terminal event.
- Assistant explicitly opens and closes each model round. Report its start and terminal event separately from individual calls, including empty rounds. Normal closure seals and drains. Interruption, cancellation and errors close admission and settle the round.
- Track each interruption by request ID. Acceptance closes in-flight and queued work owned by that Assistant instance in the session, possibly across open rounds. Join direct work, scheduled branches, unused preparation permits and result delivery before reporting round and interruption completion. The scheduler confirms native cleanup per owner, including calls outside rounds. Preserve per-call projections for other agents.
- Assistant confirms cleanup from terminal feedback. Session closure, role shutdown and interruption have separate lifetimes. If cleanup fails or completion feedback is missing, show a Home Toast, retain input and pause automatic replies. A failed call with confirmed cleanup can settle as failed. Duplicate and late events belong only to their original session, round or interruption.

## Continued speech window

- At full-duplex interruption admission, Assistant records a monotonic timestamp. SpeechPerception reports actual 512-sample VAD windows. Count 64 windows in the same capture generation starting after admission. Onset and progress share the ordered VAD channel. Final ASR settles independently. See [one-way speech perception](One-Way-Speech-Perception.md).
- The window spans 2.048 seconds at 16 kHz. Wait for final ASR if speech was underway at admission or began by window 64. Later speech enters the ordinary queue. Speech continuing a keyword in the same utterance retains its ID until final transcription. Speech after the utterance ends requires a new VAD onset.
- Capture replacement or disconnection invalidates the previous generation. Restart counting at the first valid new window. Retain confirmed execution cleanup. Report stalled capture or feedback as an error and keep the observation incomplete.
- Before replying, require confirmed execution cleanup, 64 actual windows, resolved onset candidates and settled ASR for confirmed speech. Cleanup includes stopping prior generation and finishing audio output. Remove the post-playback timer and synthetic successful round receipts.

## Implementation and acceptance

Actions contracts, scheduling and results own per-call facts and joined cleanup. Transport and Agent adapters own feedback, session and round checks and compatibility projections. Assistant Workflow owns semantic scheduling and input admission. SpeechPerception owns VAD windows.

Cover normal completion, failure, interruption, cancellation, empty and multi-Action rounds, and interruption across rounds. Check independent boundaries, identities, actual outcomes, failed cleanup and late or repeated feedback. Exercise permutations of window completion, cleanup and outstanding ASR, including capture replacement, rapid continuation and empty transcripts.

<a id="action-实例生命周期与控制"></a>

## Action instance lifecycle and control

An Action definition describes a capability. Each invocation creates a new execution with an `executionID`, state, controller, resources and terminal result. Pause and resume keep that instance.

### Channels and messages

The initial Gateway design defined these independent channels.

| Directed message | Direction | Contract |
| --- | --- | --- |
| `ActionCall` | Assistant → Gateway → Actions | Deliver the parsed call, execution envelope and scheduling instructions. Actions applies Channel, resource and `wait` rules. |
| `ActionControl` | Assistant → Gateway → Actions | Deliver `executionID`, `controlID`, increasing per-execution `controlSequence` and a typed `command`. A separate ingress accepts pause, resume and single-instance cancellation while the execution occupies its Channel. |
| Execution feedback | Execution layer or round coordinator → Gateway → owning agent | Independently report boundaries for calls, rounds and interruptions, state changes and control receipts. |

Both forward channels used `SignalTransport.send` with separate contracts and admission limits. Gateway forwarded to its trusted receiver through `GatewayExecution` and neutral interfaces. Acceptance confirmed admission. Pub/Sub distributes observations such as voice activity to multiple consumers. Directed messages carry commands and confirmed feedback.

Each start includes `executionID`, `callID`, optional `roundID` and bound controls. Preserve the Shell `ExecutionStart` identity through Assistant feedback. Independent controllable calls can receive starts outside rounds. Use `ActionExecutionStateChange` for intermediate states and `ActionControlReceipt` for each command outcome including errors. A single `ExecutionResult` carries final status, value, effects, structured errors and cleanup evidence. The coordinator separately reports each round's start, end reason and cleanup by `roundID`. Keep interruption feedback separate. Redelivery retains identity.

Assistant runtime policy issues controls. Validate endpoint, incarnation and session, then have Actions recheck ownership, sequence and capabilities by explicit execution ID. Unknown and unauthorized instances both return inaccessible. Keep lifecycle commands on a trusted port and business calls in the model catalog.

### Lifecycle

```mermaid
stateDiagram-v2
    [*] --> Queued
    Queued --> Preparing
    Preparing --> Running: execution starts
    Running --> Pausing: pause accepted
    Pausing --> Paused: pause confirmed
    Pausing --> Running: failed, still running
    Paused --> Resuming: resume accepted
    Pausing --> Resuming: resume supersedes pause
    Resuming --> Running: resume confirmed
    Resuming --> Paused: failed, still paused
    Resuming --> Pausing: pause supersedes resume
    Queued --> Finalizing: cancelled or rejected
    Preparing --> Finalizing: failure or cancellation
    Running --> Finalizing: completion, failure or cancellation
    Pausing --> Finalizing
    Paused --> Finalizing
    Resuming --> Finalizing
    Finalizing --> Terminal: settled
    Terminal --> [*]
```

- The execution layer owns queueing, preparation, start, finalization and settlement. Publish `ExecutionStart` only on first entering `running`. Queued cancellation or failed preparation can settle directly. Resumption emits a state change.
- Pause and resume are optional. Confirm `paused` only after effects stop and resumable state is preserved. Failed transitions return to the confirmed stable state with a failure receipt. When safe continuation is uncertain, settle as failed with effect and cleanup evidence.
- Finalization closes control admission, revokes transitions and joins execution and native cleanup. Report exactly one `succeeded`, `partialFailure`, `failed` or `cancelled` outcome with errors and timeouts as evidence. Apply existing failure and interruption checks when cleanup is uncertain.
- Pause retains Channel position, required resources and execution budget. Elapsed timeout includes paused time. `wait` awaits terminal completion while other Channels continue independently. Cancellation, shutdown and resource revocation take priority.
- Assistant tracks successful Actions by terminal result. Control receipts and intermediate state feed diagnostics. Semantic interruption waits for cleanup before truncating and persisting the reply.

### Swift implementation and control interfaces

Swift supports class inheritance and overriding. Protocols enforce requirements across classes and structures. The design uses composition. The execution state machine supplies the fixed flow and Actions provide business hooks. See [inheritance](https://raw.githubusercontent.com/swiftlang/swift-book/main/TSPL.docc/LanguageGuide/Inheritance.md) and [protocols](https://raw.githubusercontent.com/swiftlang/swift-book/main/TSPL.docc/LanguageGuide/Protocols.md).

The execution layer creates instances and owns preparation, transitions, cancellation, cleanup and feedback. Validate returns through `ActionCompletion` and settle thrown errors and cancellation consistently. Explicitly await shutdown and cleanup. Native services retain their isolation. Recheck instance and transition identity across suspension points even with [actor isolation](https://raw.githubusercontent.com/swiftlang/swift-book/main/TSPL.docc/LanguageGuide/Concurrency.md).

```swift
// Interface sketch. Registration reuses ActionBinding and ActionCompletionHandler.
protocol ActionExecutable: Sendable {
    func execute(_ invocation: any FunctionInput) async throws -> ActionCompletion
}

protocol ActionPauseControl: Sendable {
    func pause() async throws
    func resume() async throws
}
```

Adapt registered handlers through `ActionCompletionHandler`. The original migration covered static functions and closures. Declare pause and resume together and bind an `ActionPauseControl` per execution before publishing its start. The default capability set is empty. Check declarations against endpoints and controllers at registration.

Successful `pause()` and `resume()` confirm native state. Commit `paused` or `running` and generate a receipt. The scheduler accepts `cancel` for one execution. The terminal event confirms actual stop and cleanup. Other executions in the round retain their ordering. Associate receipts with request ID and state version. Distinguish applied, already at target, superseded, unsupported, invalid state, ended, inaccessible, capacity exceeded and execution failure. Only retained instances owned by the caller can report ended.

The catalog describes declared controls. Execution start identifies the controls actually bound. Recheck authorization, capabilities and current state when applying each command. Specify admission states, interface, priority and receipt meaning for new commands. Domain Actions validate their own parameters.

### Concurrent control and receipts

Serialize state commits per instance. Keep one native transition and one pending intent. A newer opposite command supersedes the pending intent, cancels the previous transition and joins it before proceeding. Send superseded receipts. Reject stale callbacks by identity. Reuse the original receipt for a duplicate `controlID`. An old `controlSequence` cannot execute again after eviction.

Bound control ingress independently, reject overload and reserve receipt capacity on acceptance. Retry delivery only. Version state changes monotonically per instance. Under backpressure, coalesce intermediate states to the latest version and retain terminal and accepted-command receipts through settlement. Assistant checks instance and version for duplicate or late updates.

### Naming and file ownership

Use `callID` for an invocation, `executionID` for an actual execution, `controlID` for a lifecycle request, `roundID` for a model round, `controlSequence` for request order and `stateVersion` for execution state. Use role-specific names such as `activePlaybackExecutionID` and `pendingControl`.

[AgentOutput.swift](../../../MobileHarness/Agents/Support/Core/Output/AgentOutput.swift) owns Agent calls and feedback. [Agents execution support](../../../MobileHarness/Agents/Support/Execution/README.md) owns the caller adapter. [ExecutionResult.swift](../../../MobileHarness/Actions/Support/Contracts/ExecutionResult.swift) defines execution starts and results. [ActionControl.swift](../../../MobileHarness/Actions/Support/Contracts/ActionControl.swift) holds neutral control requests, receipts and capabilities. [SpeechPlayerCommands.swift](../../../MobileHarness/Actions/Tree/Speech/Playback/SpeechPlayerCommands.swift) owns playback commands.

### Speech integration

- Register a controller per `Speech.Playback.speak` execution. Assistant associates the reply and playback through `ExecutionStart`. Preserve full-duplex onset confirmation and per-window VAD. Carry the desired level across segments of one reply and target each new execution by its own ID.
- Fade out, confirm pause and retain playback position and buffer. Confirm resumption from the same position and fade in. Preserve debounce and the approximately 120 ms gain transition.
- `Speech.Playback.setVolume` is an independent Tool accepting normalized volume and an optional execution ID. Assistant derives volume from suppression level and waits for success before sending resume. Tool success confirms the target gain. The native player performs the transition.
- Semantic interruption cancels the round. A paused player must exit, clear buffers and release resources. Later resume commands expire with the instance. See [speech energy suppression](../product/Assistant-Speech-Energy-Suppression.md).

### Implementation and acceptance

| Owner | Responsibility |
| --- | --- |
| Actions contracts, Shell, scheduling and results | Neutral control and feedback types, capability registration, arbitration, lifecycle and receipts |
| Gateway input, Agents support, Assistant output and workflow | Directed calls, controls and feedback, execution identity, active playback and desired level |
| Actions Speech and PlatformKit Audio | Instance controller and native pause, resume and failure confirmation |

Integrate the shared runtime and handler adapters before Speech. Extend other Actions individually. Update the corresponding READMEs and architecture. Cover finite Actions without controls, isolated channels, independent instance and round feedback, cross-session rejection, late or duplicate events, backpressure, paused waits, completion races, cleanup and unique terminal events. Verify playback position, segment transitions, non-speech windows, semantic interruption during pause and persisted truncation. Record native fade, pause, resume and listening quality separately on a device.

### Gateway channel ownership

Gateway owns admission, capacity and shutdown. Directed Send accepts bounded concurrent requests per channel. Await the receiver's receipt or typed reply. On deadline, cancel and join the handler. The default is 30 seconds. Typed requests and long operations may define other deadlines. An earlier envelope deadline wins. Pub/Sub confirms local admission. Each subscriber sees admission order per topic. Independent subscribers and topics can run concurrently. Speech submits its declared topics in business order.

Preserve the receiver's actual failure on revocation or caller cancellation. Cancelling the timer cannot override that result. Report actual expiration as timeout.

The original directed design separated Assistant publications from requests. Control sequence numbers arbitrate concurrent commands. Register the round first. Admit preceding ActionCalls before `wait` and Action closure. Seal the Tool branch independently and settle both before closing the round. Execution Channels, resource waits and result retries belong to Actions. Support concurrent native Tools for the same function. Test concurrent directed calls, post-send timeouts, topic ordering, cross-topic overlap and Action boundaries.

### Invocation identity and round settlement

Use typed scheduling scopes for model rounds, tasks and inputs. Tools outside a round settle through their original call. Seal and cancel Actions by explicit scope. Keep `inputID`, `roundID`, `callID`, `executionID` and control identity separate. Model history maps the round ID to the request ID. The Assistant Island uses this same request identity to fence completion.

A rejection before an instance exists may omit execution identity. Execution results retain the original ID. An unconfirmed directed timeout still requires the original terminal result. Missing feedback after sealing fails settlement. Assistant validates and projects each terminal record once. Queue delivered rounds for settlement by ID before the next semantic batch, preserving the original input without requeueing. Retain interruption, cancellation, the original round record and separate `callID + ".result"` ReACT input. Verify pre-execution rejection, equal IDs in different scopes, controls and fused-input boundaries.

### Round boundaries and replies

The two-branch design assigned each protocol an explicit boundary carrying `roundID`, `scope` and a trusted caller. Assistant submitted calls after both start acknowledgments. Admit Actions in generation order before sending End. Execute Tools concurrently and send End after result delivery. End acknowledges sealing per caller and branch. Report one terminal round after both settle. Interruption closes that same round after cleanup. Gateway forwards typed calls without interpreting rounds or waits.

The initial protocols used `action.result.v1`, `tool.result.v1` and `action.control.result.v1` for results and `action.execution.event.v1` for lifecycle changes. Preserve Action terminal semantics and ReACT. Test waits, both seals, late rejection, interruption and result ownership.

In full duplex, prepare admitted inputs under the Storage write gate by conversation and original input ID. Concurrent Decision or interruption writes to other records leave admission intact. Protect against conversation changes, missing inputs and repeated dispatch.

See [protocol verification](../../validation/Full-Duplex-Playback-Admission.md#action-与-tool-调用协议). Check speech and wait interleaving, role declarations, Tool causality and queued cancellation. Observe the expected execution state before reading diagnostics. Rerun concurrent timeout tests in isolation.

Roles subscribing to Action results and lifecycle events retain separate inputs. Infer their types independently. Assistant explicitly selects its combined feedback payload. Use `AgentArchitectureTests` to verify that delegated roles receive their own results and continue. Register the internal playback capability in Bluetooth fixtures.

### Moving execution adapters out of Gateway

This migration isolated transport. See [symmetric execution](#symmetric-assistant-and-writer-execution) for the subsequent result design.

GatewayContainer assembles transport and isolated observation scopes. Remove its FunctionContracts dependency. SignalTransport validates generic endpoints and envelopes. App ModuleRegistration connects Actions receivers to Agents senders. Actions contracts define payloads, replies and ownership. Receivers dispatch calls, round boundaries and controls and validate execution identity. Agents selects protocol, authorization and projection. Inject resource, cancellation, cleanup and snapshot management. Diagnostic observation scopes use isolated transport and role adapters that reject execution.

The migration carried calls and rounds on separate Action and Tool channels. `tool.call.v1` used typed request/reply like Action and Control. Writer and Assistant obtained model Tool results from the original request. Assistant retained independent branch closure and ReACT. In-process reference replies could omit serialized reply reservation while requests retained byte, concurrency and deadline limits.

Update Gateway, Actions Shell and contracts, Agents Support, Writer, App Composition and architecture. Verify start and stop, endpoint ownership, capacity, timeouts, branch sealing, ActionControl, Writer workspace execution, streamed writes and history pairing.

### Direct Assistant native Tool settlement

The direct reply migration removed a second model Tool delivery. Assistant and Writer awaited the original `tool.call.v1` result. Assistant passed it locally to round processing. Both success and rejection retained the invocation ID, result or failure, cancellation, captured snapshot and history. Seal the Tool branch after local handling. Preserve interruption, ordering and dedicated role feedback. Verify concurrency, seal ordering, rejection, failure, interruption cleanup, observation pairing and compatibility with explicit feedback consumers.

### Symmetric Assistant and Writer execution

The symmetric transport proposal routed requests through role → Agents → Gateway → Actions and results back to the originating role. It kept `action.call.v1` and `tool.call.v1`, separate boundaries and a common acknowledgment and result interface. Actions scheduled Action calls and executed Tools directly. Both sent terminal results through reverse directed Send. Tool requests retained timeout and cancellation and acknowledged after receipt.

`CallResultSignal` carried an `ExecutionResult` or direct Tool value or error. Agents validated the Actions sender and execution owner. InputGateway checked the role session and declaration and projected `ActionResult` or `.actionFinished`. Match Tool waiters by owner, original input, optional round and execution ID. Native call IDs may recur across inputs or rounds. Assistant uses the originating round and Writer uses `toolCallID`. Retain receipt confirmation, shutdown and transient pressure handling. Retry only result delivery. Gateway handles generic transport of in-process `Sendable` values. Local admission rejections, delayed device failures and specialized observations retain their own feedback contracts.

Align Actions, Agents, Gateway, App Composition and architecture. Test original terminal delivery, wrong endpoint or session, retries, round settlement, native replies and playback controls.

### Round-independent Tools and one-way execution feedback

- The subsequent transport used `execution.call.result.v1` for terminal feedback and a separate event contract at the same receiver for starts and control state. Control retained directed Send and receipts. Agents delivered results locally to callers or subscribers, preserving specialized workflows and diagnostics. Gateway owned generic endpoints, delivery, confirmation, cancellation and timeout.
- `AssistantGenerationTransport` admits Tools with bounded concurrency. The original consumer returned each result immediately. Optional `roundID` determines inclusion in sealing. Join independent calls on output session closure. Slow calls leave the output reader and other rounds free.
- `Speech.Playback.setVolume` and `Speech.Listening.update` use direct Tools. Resume only on successful volume adjustment matching active playback. Validate authenticated ownership and sequence. Speech Perception owns listening policy and checks session and revision. Preserve grouped caption and speech scheduling. Remove the dedicated volume Action scope.
- Verify immediate replies, unrelated progress during slow calls, original ownership, volume ordering, resume dependencies and listening revisions.

### Internal controls in execution logs

The earlier control design recorded authorized `state.set`, `state.clear`, `state.get`, `skill.load`, `skill.unload` and `send` operations through `AssistantControlExecution`. Preserve the model call ID, true outcome, duration, parameters and value or error. Project through injected `RuntimeLogWriting`.

`RuntimeLogState` retained 100 terminal Control records independently of scheduler snapshots. Merge them on the Action page with a Control label and filters for source, Channel and status. Home uses scheduler summaries. Keep colored Channel labels sized to their text and padding without decorative dots. Verify success, failure, cancellation, parameter and result projection, filtering and retention across snapshot refreshes.

### Island publication isolation

Speech capture can submit Island updates inside an Actions callback. `AgentIslandPublication` isolates task-local values when starting its sender so it cannot inherit a Gateway request chain. Preserve a single worker, the latest pending value, retry pacing, cancellation and joined shutdown. Verify independent publication to the same endpoint and rejection of true nested cycles.

## Assistant inference presentation

AssistantExecutionSession owns the Thinking Island. The worker signals generation activity once per request and releases it on provider completion, failure or cancellation, including failures before stream creation. A stale end cannot clear a newer request. The inference indicator consumes no Expression grant, call or receipt. Reply start, captions and speech keep their scheduled Action ordering. See [model preparation and inference ownership](Home-Model-Reload.md#separate-model-preparation-from-assistant-inference).
