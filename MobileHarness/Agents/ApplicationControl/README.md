# ApplicationControl

ApplicationControl subscribes to typed Home, History, configuration, device and diagnostic requests. Home text is published on user.input.text.v1. UI submission completes when Gateway accepts the publication, including when Assistant is offline. History metadata snapshots, full reads and archive pages call History.readFull directly with a request-bound typed result slot. History mutations travel to Memory through Gateway. Before sending the new-conversation mutation to Memory, ApplicationControl waits for the conversation.new.v1 reply from Assistant confirming retirement of any foreground goal.

ApplicationControl is a deterministic Agent for application settings, model resources, device administration, window commands, and diagnostic presentation. Its [role descriptor](Resources/ApplicationControl.bundle/Agent.json) classifies it as a perception Agent. It applies policy and correlates requests with execution results. Actions owns configuration transactions, device operations, and presentation writes. UI owns local interaction state such as drafts, focus, scrolling, and navigation gestures.

[AgentContainer](../README.md#lifetime-inputs-and-failures) owns the role's lifetime. ApplicationControl subscribes to UI requests and observes typed facts through injected interfaces. Its decision path runs in code and makes no Chat requests.

## Upstream and downstream interfaces

```mermaid
flowchart LR
    Host["Agents root"]
    UI["UI request sources<br/>Home, History, Settings, Model Resources, Devices, Diagnostics, Windows"]
    Platform["PlatformKit<br/>Connection facts"]
    Model["ModelKit artifacts<br/>Resource revisions"]
    Runtime["Injected environment and failure sources"]
    Control["ApplicationControl"]
    Actions["ActionsContainer"]
    Readers["Agents State catalog<br/>agents.applicationcontrol"]
    Issues["Injected runtime issue publisher"]

    Host -->|"Install, start, set foreground, stop"| Control
    UI -->|"Typed requests"| Control
    Control -->|"Typed replies and failures"| UI
    Platform -->|"Read-only fact stream"| Control
    Model -->|"Revision invalidation stream"| Control
    Runtime -->|"Direct typed observations"| Control
    Control -->|"Identity-bound tool calls"| Actions
    Actions -->|"Tool result for the waiting caller"| Control
    Control -->|"Passive State snapshot"| Readers
    Control -->|"Issue records and eligible bottom Toasts"| Issues
```

ApplicationControl invokes settings, device, speech diagnostics, presentation and window functions through Actions. App binds its staging and maintenance ports at composition. Gateway carries the role's peer notifications and fixed-task messages.

## Internal execution flow

```mermaid
flowchart TB
    UI["Typed UI requests"]
    Env["Environment facts"]
    Revision["Artifact revision"]
    Connection["Connection facts"]
    Failure["Container and runtime failures"]
    Actions["ActionsContainer"]
    Gateway["Gateway peer messaging"]
    Reply["UI reply or failure"]
    Issues["Runtime issue output"]
    State["Agents State catalog"]

    subgraph Role["ApplicationControl"]
        Session["Execution session<br/>Register, bind identity, join on shutdown"]
        UIInputs["UI subscriptions<br/>Validate request and correlate reply"]
        EnvWorker["Environment worker<br/>Coalesce latest fact by category"]
        ResourceObserver["Resource observation session<br/>Fence revisions by foreground epoch"]
        Policy["Agent policy and Context<br/>Admit, classify, correlate"]
        Calls["Fixed tool permissions<br/>Build business calls and Home feedback"]
        Output["Request-scoped execution and independent output consumer"]
        Snapshot["Passive State projection"]

        Session -.-> UIInputs
        Session -.-> Output
        UIInputs -->|"Settings, resources, and device intents"| Policy
        UIInputs -->|"Window and detection calls"| Calls
        EnvWorker --> Policy
        ResourceObserver -->|"Request the next inventory snapshot"| UIInputs
        Policy --> Calls
        Calls --> Output
        Policy --> Snapshot
        Output -->|"Request completion"| UIInputs
    end

    UI --> UIInputs
    Env --> EnvWorker
    Revision --> ResourceObserver
    Connection --> Policy
    Failure --> Policy
    Output -->|"Submit calls"| Actions
    Actions -->|"Return tool outcomes"| Output
    Output -->|"Publish peer messages"| Gateway
    Output -->|"Advance originating transaction"| Policy
    UIInputs --> Reply
    Policy --> Issues
    Snapshot --> State
```

| Component | Responsibility |
| --- | --- |
| [ApplicationControlContainer.swift](ApplicationControlContainer.swift) | Owns the installed session and environment worker, forwards foreground changes, and projects passive State. |
| [ApplicationControlExecutionSession.swift](ApplicationControlExecutionSession.swift) | Registers the role, binds the Gateway consumer, drains independent output, and joins shutdown. |
| [ApplicationControlUI.swift](Input/ApplicationControlUI.swift) | Owns typed UI subscriptions and routes admitted requests to their workflows. |
| [ApplicationControlAgent.swift](ApplicationControlAgent.swift), [ApplicationControlContextState.swift](ApplicationControlContextState.swift) | Admit inputs, maintain Context, correlate pending calls, and advance requests from actual outcomes. |
| [ApplicationControlFunctions.swift](Output/ApplicationControlFunctions.swift), [ApplicationControlPolicy.swift](Workflow/ApplicationControlPolicy.swift) | Own fixed invocation permissions and pure classification of device facts and failures. |
| [ApplicationEnvironmentInputs.swift](Input/ApplicationEnvironmentInputs.swift), [ResourceObservationSession.swift](Input/ResourceObservationSession.swift) | Coalesce environment facts and manage the foreground-scoped revision subscription. |
| [ApplicationControlInputs.swift](Input/ApplicationControlInputs.swift), [ModelResourceInputs.swift](Input/ModelResourceInputs.swift), [ProviderInputs.swift](Input/ProviderInputs.swift) | Define typed local intents, observations, and the business payloads accepted through fixed-task envelopes. |

## Request and completion contracts

[ApplicationControlUI](Input/ApplicationControlUI.swift) submits wake-name requests through the editor client for Speech.WakeName. The Node adapter maps the UI request to a typed call and reads back the saved profile and timeout. Recording progress stays on its native stream. The existing diagnostic start and stop requests retain microphone ownership.

- **Settings and Provider.** The role coordinates restore, save, and model discovery using private request IDs. Provider drafts, including credentials, stay in the session's private request service. Store, restore, and discovery belong to [Provider Actions and its request client](../../Actions/Tree/Settings/README.md). Save and restore advance on structured completion, and the registered request port supplies form values. Discovery returns its result as a business value. Writer's independent reasoning selection and Decision's local mode, provider ID, and model selection travel through the same typed configuration path.
- **Model resources.** The role coordinates inventory reads, downloads, cancellation, removal, and source or speech preferences. A ModelKit artifact revision invalidates the inventory and triggers a fresh snapshot through [ModelResources Actions and its request client](../../Actions/Tree/Settings/README.md). The observer processes each artifact revision while its foreground epoch is active. A failed inventory read reaches the UI and the observer continues with the next revision. Cancellation closes and joins the artifact listener. Preference changes persist before speech binding, so a later binding error preserves the effects already committed. The resource preference transaction forwards the optional synthesis voice ID with the model map through save, restore, and binding.

The resource intent bounds the encoded speech model map to 1,024 bytes and validates identifier lengths. Actions validates capability and model selections against the speech catalog.
- **Devices and windows.** The role maps typed device commands to `Settings.Bluetooth.control` or `NexArm.control` and maps window commands to six registered UI tools. It resolves the current window reference before dispatch and passes it as `windowID`. The window request returns after its tool outcome is available. Camera capture and media ownership stay with their existing owners. See [Settings Bluetooth](../../Actions/Tree/Settings/Bluetooth/README.md), [NexArm](../../Actions/Tree/NexArm/README.md) and [UI Actions](../../Actions/Tree/UI/README.md).
- **Diagnostics.** The diagnostics subscription starts sound source localization, interruption-keyword tests and wake-word enrollment through `Speech.Detection.run`. The start request completes on the first microphone frame. A retained handle lets a later stop request join microphone cleanup. Enrollment stop requests carry a run identifier so stale requests leave newer captures running. The settings subscription also lists, saves and deletes interruption phrases in the shared speech lexicon. [Speech Actions](../../Actions/Tree/Speech/README.md) owns detection execution and presentation.

For settings, resources, and devices, request-scoped execution returns the business result or failure to its caller. Provider and resource failures carry their structured code when available. The settings controllers own form revisions, refresh generations, notices and errors. Provider and resource request clients adapt these replies for UI and coalesce restoration requests.

## Observations and presentation

- **Environment.** One worker keeps at most one pending observation per category (scene, devices, capabilities, and model preparation). The latest pending observation replaces the previous one for its category. The role records revisions and rejects stale or conflicting observations. ApplicationControlAgent projects the latest accepted preparation fact through its dedicated UI.Island publication. IslandContent.loading pairs the spinner with a CPU icon. A new model name opens localized detail text. An unnamed loading fact keeps a compact indicator. Idle ends only this publication. Preparation requires no expression permission or receipt.
- **Bluetooth.** The role subscribes to device snapshots and returns typed nearby-device rows for a manual scan. Connection facts drive the Home indicator and the role's connection Island through feedback tools. On a state change, the Island briefly uses high priority. After three seconds, a connected or connecting state drops to background priority, and a disconnected state is removed. New changes cancel and join the previous timer. The role exposes presentation failures through Runtime State.
- **Runtime issues.** The role directly accepts typed container and runtime failure observations while running or paused. An injected publisher writes [Runtime Issues](../../UI/Components/RuntimeLog/README.md) and eligible bottom Toasts. The role retains up to 128 event keys. A first occurrence without a call ID can raise a notice when its age is between −5 and 15 seconds. Call-associated, repeated, and older events are retained as diagnostic evidence. Assistant interruption-capture diagnostics also stay in Runtime Issues. The Assistant's watchdog owns their recovery notice.

## State and lifecycle

Fixed requests use the context ledger for admission and replies. ApplicationControlContextState holds pending call IDs and environment contracts.

The container exposes `agents.applicationcontrol` through the Agents State catalog. The Business projection includes model preparation and task phases from committed Context when available. The Runtime projection includes scene, sequence metadata, installation and closure, role phase, queue counters, and presentation failure. A passive read leaves an uninitialized role cold and yields unknown fields where there is no observation or committed Context. Assistant's BasicInteraction selects only `modelPreparation` from this source for model requests. Native navigation is managed by the touch UI. Registering a Settings menu entry or page factory grants no Agent navigation or credential access. Window inputs resolve to their installed renderer and lifecycle owner. Album selection commands can include the observed selection identity to reject a changed target. Device and capability observations remain local policy inputs.

UI request sources have bounded admission and dedicated control slots for supported stop or cancellation commands. Window handling allows four concurrent ordinary operations and one close control slot. The role bounds short admission waits and tracked fixed tasks at 32 each. It caps the output buffer at 256 and retained input evidence at 4,096 records. Requests beyond capacity fail explicitly. Session IDs, request IDs, and revisions fence late outcomes. A failed Context commit preserves the preceding committed State and propagates the error.

The execution session owns registration and the identity-bound consumer. Leaving the foreground stops speech detection, pauses resource observation, and pauses the running Agent. Returning to the foreground restores resource observation and resumes the paused Agent. Root shutdown closes admission, joins the environment worker, and cancels and joins subscriptions and other owned work. The session joins both connection and preparation Island cleanup before retiring the Gateway identity.

Model resource save intents transport vadOnsetWindows and vadThreshold through the existing authorized saveSource function and return the persisted draft.

Resource save and restore use the same request-scoped Tool calls for the capability-to-model ID map and VAD settings. Result validation accepts only declared fields. The binding applies the committed model map to ModelKit. SpeechPerception reads enhancement and quick-interrupt policy at capture admission.

## Directory ownership

The workflow identifies generated requests and keeps private attachments outside scalar arguments. The execution port binds them to the authorized node.call and returns the original correlated receipt. Business Tools run through the bound role port and return to the original caller independently of model rounds. The role keeps pending requests, environment revisions and lifecycle status in private context.

[Input](Input/) owns UI subscriptions, signal selection and admission. [Workflow](Workflow/) owns request sequencing and result handling. [Output](Output/) declares fixed tools and dispatches calls through the bound execution port.

| Workflow | Responsibility |
| --- | --- |
| [ApplicationControlRequests](Workflow/ApplicationControlRequests.swift) | Serializes role admission, unwraps fixed tasks, stages outputs until the input is committed, and settles Tool receipts, including settings/device results against the original request. |
| [ApplicationDeviceWorkflow](Workflow/ApplicationDeviceWorkflow.swift) | Handles device intents, environment snapshots and Bluetooth presentation revisions. |
| [ApplicationSettingsSignals](Workflow/ApplicationSettingsSignals.swift) | Admits provider and model resource signals. |
| [ApplicationDiagnosticPresentation](Workflow/ApplicationDiagnosticPresentation.swift) | Validates runtime failures and publishes diagnostic issues even when the context repository is unavailable. |
| [ApplicationSettingsRequests](Workflow/ApplicationSettingsRequests.swift) | Coordinates typed UI transactions for settings, windows and speech diagnostics. |
