# Actions capability tree

[Development guide](../AGENTS.md)

Each App has one AppActionApp.swift entry and one public root Node. Direct members use `App.member` addresses. A child Node adds its name to the member address. Loading an App exposes its direct bound members; declared child Nodes remain unexpanded until loaded; ordinary business files do not create an intermediate Module or require another load. System retains its bare root commands.

System owns the permanent root of the capability directory. [Child apps](#app-capability-tree) own their business operations and state. Its localized Node summary is stored in System.xcstrings. Its child headings list installed app paths with their own localized summaries. Loading a shipped App reveals its direct Actions, States and Instructions. The common tree retains support for deeper Nodes when explicitly declared. Declare the root with `@Node(path: "", doc: "System")`. It publishes root commands with bare canonical names and a dynamic global-variable dictionary. System names the Swift root, heading and resource catalog. Root Node prose uses summary and optional doc catalog keys. The model invokes their bare names, for example `<wait></wait>`, `<load path="Album"/>` or `<send agent_id="..." text="..."/>`.

## Root capability tree

The root path is the empty string. The labels below show the names callers use. The business Apps attach directly to this same root. Their complete branches are shown in the [App capability tree](#app-capability-tree).

```text
System ("")
├── load         [caller-local action]
├── unload       [caller-local action]
├── set          [scheduled action]
├── unset        [scheduled action]
├── wait         [scheduled action]
├── send         [scheduled action, requires a peer messaging port]
├── GlobalState  [shared state]
└── AgentTask, Album, Editor, Avatar, Camera, Device, Diagnostics, Expression,
    History, NexArm, Settings, Speech, UI, Vim, Vision, Web, Workspace  [direct App nodes when bound]
```

| Command | Observable effect |
| --- | --- |
| `load` / `unload` | Update the registered owner’s selection. Every handle for that owner sees the committed change on its next request. Loading includes ancestors and required children. A module opens its direct actions, and an exact Action path selects that leaf. Load returns an operation/path receipt. Unload releases the named dynamic selection and completes without a value. Pass `recursive="true"` to also release descendant selections. By default other loads continue to expose their members and ancestor headings. |
| `set` / `unset` | Set or remove a string in the root’s `GlobalState` map. All agents and sessions in one installation share the map. Scheduled and direct calls return the operation and key on success. |
| `wait` | Delay or join scheduled work on the current source. The [execution scheduler](../Support/Shell/README.md) owns ordering, cancellation and settlement. |
| `send` | Deliver text to a peer Agent through the injected messaging port. This Action is present only when the host binds that port; Gateway remains the peer transport. |

[SystemActions](SystemActions.swift) implements the root commands. The wait declaration directly names startWait and endWait. Its macro builds the internal phase adapter. startWait delegates directly to wait, which owns duration parsing and sleeping. The initializer injects the clock once; generated run and start callbacks capture the same Node instance. Both a single call and an opening accept an optional duration. An absent duration completes immediately; a supplied value is validated inside wait. The matching closing joins that frame's descendants without delaying a second time. The root schedules wait. The `load` and `unload` methods declare `route: .context` and accept ActionStateContext. SystemActionApp.apply invokes their generated argument codecs synchronously at Round admission. A direct call uses the generated Node handler with an explicit credential. Both resolve `System.States.prompt` and stage a candidate under the field lock. Only a validated candidate commits. The field is hidden from model reflection. A Channel can read or observe its [selection summary](../Support/Contracts/CapabilityTree/PromptSelection/README.md). `send` delegates to the sender selected by `@Inject(.gateway.sender)` and preserves the original FunctionInput for reply correlation. [System.xcstrings](Resources/System.xcstrings) supplies their English and Chinese documentation.

The directory renders an explicit selection. The Markdown hierarchy represents expanded and available branches directly, without a duplicate tree State. A deep path retains ancestors as context.

The root exposes `GlobalState` as an observable shared StateField containing a string dictionary. Native callers use `try await root.read(System.States.GlobalState)` and `try await root.observe(System.States.GlobalState)`. Prompt sampling and diagnostics use this same reader. Submit `System.set(key:value:)` or `System.unset(key:)` through a Round or a direct root call. The execution receipt confirms the commit. A later successful commit to the same key wins.

SystemActions validates keys of 1–64 UTF-8 bytes, values up to 1,024 UTF-8 bytes, a maximum of 32 keys and 4,096 encoded JSON bytes. The main actor serializes validation, commit and notification. Invalid writes preserve the previous map. Unchanged values and removal of absent keys produce no notification. The map starts empty and survives prompt reset, session closure and suspension. Shutdown clears it. Already sampled snapshots retain their own facts.

[Root instructions](Resources/Instructions.en.md)

## Instance authoring pattern

Use this Node as the root example: constructor-injected services, computed State properties, instance Action methods and private lifecycle/helpers. @Node collects the annotated members into nodeFunctions, nodeStates and the static declaration inventory. Do not write per-Action Function properties or manual State encoders. Source callbacks use Self.method; generated code captures the owning instance. System validates changes through the optional ChannelPrompt for this invocation. The empty path belongs to System. Child Apps use their own stable paths and injected business services.

## App capability tree

The Swift namespace begins at `System`. The index attaches each App to that root and each child to its declared parent. `System.Speech.Playback` and `Speech.Playback` identify the same type. Only first-level Apps have short aliases. `AgentTask` and `System.AgentTask` leave Swift concurrency’s `Task` available. Use `System.UI` when a module or local symbol could make the short name ambiguous.

The root has an empty wire path. Swift qualification never changes XML, Tool names or State keys.

| Swift | Canonical address |
| --- | --- |
| `System.wait(time: 0.5)` | `wait` |
| `System.Speech.Playback.setVolume(volume: 0.8)` or `Speech.Playback.setVolume(volume: 0.8)` | `Speech.Playback.setVolume` |
| `System.AgentTask.update(text: "Review")` | `AgentTask.update` |
| `System.AgentTask.States.list` | `AgentTask.list` |

Read each address from its App down to its leaf, for example `Editor.Files.viewLines`. The diagram follows the compiled App entries and their explicit child definitions. The permanent root also has its own [System members](#root-capability-tree).

- `[action]` is a model-discoverable command when its handler is bound and the caller has access.
- `[state]` is a read-only projection when its reader is bound.
- `[host]` is an implemented function for native callers. It appears in the execution catalog when registered and stays outside model discovery.

The diagram shows the source inventory. Host bindings determine the installed inventory, and a caller's selection determines which members appear expanded in its prompt. Paired handlers, execution controls and fields inside a State share their parent member’s address.

```text
System ("")
├── load         [action]
├── unload       [action]
├── set          [action]
├── unset        [action]
├── wait         [action]
├── send         [action, requires a peer messaging port]
├── GlobalState  [state]
├── AgentTask
│   ├── cancel  [action]
│   ├── finish  [action]
│   ├── list  [state]
│   └── update  [action]
├── Album
│   ├── back  [action]
│   ├── catalog  [state]
│   ├── list  [action]
│   ├── open  [action]
│   ├── openPhoto  [action]
│   ├── pause  [action]
│   ├── playVideo  [action]
│   ├── resume  [action]
│   ├── selection  [state]
│   └── zoomPhoto  [action]
├── Editor
│   ├── Files
│   │   ├── applyEdits  [action]
│   │   ├── closeFile  [action]
│   │   ├── createFile  [action]
│   │   ├── deleteFile  [action]
│   │   ├── deleteTree  [action]
│   │   ├── findText  [action]
│   │   ├── listFiles  [action]
│   │   ├── moveFile  [action]
│   │   ├── openFile  [action]
│   │   ├── prepareEdit  [action]
│   │   ├── replaceText  [action]
│   │   └── viewLines  [action]
│   ├── closeWorkspace  [action]
│   ├── compareWithSavepoint  [action]
│   ├── createSavepoint  [action]
│   ├── createWorkspace  [action]
│   ├── deleteWorkspace  [action]
│   ├── describeWorkspace  [action]
│   ├── deselectWorkspace  [action]
│   ├── openWorkspace  [action]
│   ├── openWorkspaces  [state]
│   ├── pageWorkspaceCatalog  [action]
│   ├── publishWorkspace  [action]
│   ├── renameWorkspace  [action]
│   ├── restoreSavepoint  [action]
│   ├── resumeWorkspace  [action]
│   ├── saveWorkspace  [action]
│   ├── searchWorkspaceCatalog  [action]
│   ├── selectedWorkspace  [state]
│   ├── workspaceCatalog  [state]
│   └── workspaceContext  [state]
├── Avatar
│   ├── beginReplyTurn  [action]
│   ├── conversation  [state]
│   ├── finishTranscript  [action]
│   ├── moveEyes  [action]
│   ├── playCue  [action]
│   ├── print  [action]
│   ├── setTranscript  [action]
│   ├── setVoiceState  [action]
│   └── vibrate  [action]
├── Camera
│   ├── close  [action]
│   ├── closeVision  [action]
│   ├── configure  [action]
│   ├── execution  [state]
│   ├── flip  [action]
│   ├── flipVision  [action]
│   ├── hardware  [state]
│   ├── ignoreVideo  [action]
│   ├── loadPreviewImage  [action]
│   ├── open  [action]
│   ├── openVision  [action]
│   ├── performAlbum  [host]
│   ├── presentation  [state]
│   ├── preview  [state]
│   ├── retry  [action]
│   ├── retryVision  [action]
│   ├── saveAllPhotos  [action]
│   ├── savePhoto  [action]
│   ├── saveVideo  [action]
│   ├── showPose  [action]
│   ├── startRecording  [action]
│   ├── stopRecording  [action]
│   ├── takePhoto  [action]
│   ├── unloadPreviewImage  [action]
│   └── video  [state]
├── Device
│   ├── accessibility  [state]
│   ├── applicationLanguage  [state]
│   ├── audio  [state]
│   ├── battery  [state]
│   ├── clock  [state]
│   ├── locale  [state]
│   ├── network  [state]
│   ├── permissions  [state]
│   └── thermal  [state]
├── Diagnostics
│   ├── agents  [state]
│   ├── application  [state]
│   ├── gateway  [state]
│   ├── model  [state]
│   └── storage  [state]
├── Expression
│   ├── current  [state]
│   ├── express  [action]
│   └── setExpression  [action]
├── History
│   ├── clearLogs  [action]
│   ├── delete  [action]
│   ├── list  [action]
│   ├── presentation  [state]
│   ├── read  [action]
│   ├── readFull  [host]
│   ├── startNew  [action]
│   └── summarize  [action]
├── NexArm
│   ├── aim  [action]
│   ├── celebrate  [action]
│   ├── connection  [state]
│   ├── control  [action]
│   ├── dance  [action]
│   ├── lookAround  [action]
│   ├── moveMotor  [action]
│   ├── nodHead  [action]
│   ├── reset  [action]
│   ├── resetMotor  [action]
│   ├── setTracking  [action]
│   ├── shakeBase  [action]
│   ├── shakeHead  [action]
│   ├── tiltWrist  [action]
│   └── waveWrist  [action]
├── Settings
│   ├── Bluetooth
│   │   ├── connection  [state]
│   │   ├── control  [action]
│   │   ├── readStatus  [action]
│   │   └── showBluetoothHome  [action]
│   ├── Models
│   │   ├── cancel  [action]
│   │   ├── configureSpeech  [action]
│   │   ├── download  [action]
│   │   ├── inventory  [state]
│   │   ├── remove  [action]
│   │   ├── resources  [state]
│   │   ├── restoreSource  [action]
│   │   ├── saveSource  [action]
│   │   └── snapshotResources  [action]
│   ├── Provider
│   │   ├── confirmed  [state]
│   │   ├── discoverModels  [action]
│   │   ├── restoreSettings  [action]
│   │   └── saveSettings  [action]
│   ├── settings  [state]
│   └── speechCheck  [state]
├── Speech
│   ├── Detection
│   │   ├── activity  [state]
│   │   ├── configure  [host]
│   │   ├── direction  [state]
│   │   ├── directionChanged  [event]
│   │   ├── failed  [event]
│   │   ├── features  [state]
│   │   ├── keywordDetected  [event]
│   │   ├── level  [state]
│   │   ├── levelChanged  [event]
│   │   ├── start  [host]
│   │   ├── started  [event]
│   │   ├── status  [state]
│   │   ├── stop  [host]
│   │   ├── stopped  [event]
│   │   ├── voiceEnded  [event]
│   │   ├── voiceStarted  [event]
│   │   └── voiceUpdated  [event]
│   ├── Playback
│   │   ├── cancelled  [event]
│   │   ├── completed  [event]
│   │   ├── failed  [event]
│   │   ├── paused  [event]
│   │   ├── resumed  [event]
│   │   ├── setVolume  [action]
│   │   ├── speak  [action]
│   │   ├── started  [event]
│   │   ├── status  [state]
│   │   └── volume  [state]
│   ├── Recognition
│   │   ├── failed  [event]
│   │   ├── final  [event]
│   │   ├── partial  [event]
│   │   ├── start  [host]
│   │   ├── started  [event]
│   │   ├── status  [state]
│   │   ├── stop  [host]
│   │   ├── stopped  [event]
│   │   ├── transcribe  [host]
│   │   ├── transcript  [native state]
│   │   └── utteranceStarted  [event]
│   ├── Synthesis
│   │   ├── audioReady  [event]
│   │   ├── cancel  [host]
│   │   ├── cancelAll  [host]
│   │   ├── cancelled  [event]
│   │   ├── completed  [event]
│   │   ├── failed  [event]
│   │   ├── getJob  [host]
│   │   ├── progress  [event]
│   │   ├── queued  [event]
│   │   ├── started  [event]
│   │   ├── status  [state]
│   │   └── synthesize  [host]
│   ├── WakeName  [host only]
│   │   ├── beginEnrollment  [host]
│   │   ├── cancelEnrollment  [host]
│   │   ├── close  [host]
│   │   ├── delete  [host]
│   │   ├── open  [host]
│   │   ├── profile  [native state]
│   │   ├── quietTimeoutSeconds  [native state]
│   │   ├── save  [host]
│   │   └── setQuietTimeout  [host]
│   ├── listening  [state]
│   ├── listeningChanged  [event]
│   ├── prepare  [host]
│   ├── runDetection  [host]
│   ├── setListening  [action]
│   ├── setSpeaking  [action]
│   ├── speaking  [state]
│   ├── speakingChanged  [event]
│   ├── status  [state]
│   ├── statusChanged  [event]
│   └── update  [host]
├── UI
│   ├── Island
│   │   ├── current  [state]
│   │   ├── end  [action]
│   │   ├── present  [action]
│   │   └── setPresentation  [action]
│   ├── Navigation
│   │   └── current  [state]
│   ├── Toast
│   │   ├── dismiss  [action]
│   │   ├── inspect  [action]
│   │   ├── show  [action]
│   │   └── visible  [state]
│   ├── components  [state]
│   ├── inspect  [action]
│   ├── move  [action]
│   ├── operate  [action]
│   ├── resize  [action]
│   ├── screenshots  [state]
│   ├── snapshot  [action]
│   ├── swipe  [action]
│   ├── tap  [action]
│   ├── window  [action]
│   └── windows  [state]
├── Vim
│   ├── Files
│   │   ├── createDirectory  [action]
│   │   ├── createFile  [action]
│   │   ├── deleteFile  [action]
│   │   ├── deleteTree  [action]
│   │   ├── findText  [action]
│   │   ├── listFiles  [action]
│   │   ├── moveDirectory  [action]
│   │   ├── moveFile  [action]
│   │   ├── openMatch  [action]
│   │   ├── setDirectoryExpanded  [action]
│   │   ├── showTree  [action]
│   │   ├── tree  [state]
│   │   └── viewLines  [action]
│   ├── beginInsert  [action]
│   ├── cancelInsert  [action]
│   ├── closeBuffer  [action]
│   ├── closeTab  [action]
│   ├── closeWindow  [action]
│   ├── closeWorkspace  [action]
│   ├── compareWithSavepoint  [action]
│   ├── context  [state]
│   ├── createSavepoint  [action]
│   ├── createWorkspace  [action]
│   ├── describeWorkspace  [action]
│   ├── deselectWorkspace  [action]
│   ├── ex  [action]
│   ├── finishInsert  [action]
│   ├── focusTab  [action]
│   ├── focusWindow  [action]
│   ├── insert  [action]
│   ├── insertText  [action]
│   ├── inspect  [action]
│   ├── keys  [action]
│   ├── listBuffers  [action]
│   ├── listLayout  [action]
│   ├── openBuffer  [action]
│   ├── openTab  [action]
│   ├── prepareInsert  [action]
│   ├── publishWorkspace  [action]
│   ├── renameWorkspace  [action]
│   ├── restoreSavepoint  [action]
│   ├── resumeWorkspace  [action]
│   ├── saveWorkspace  [action]
│   ├── splitWindow  [action]
│   ├── workspace  [state]
│   └── writeBuffer  [action]
├── Web
│   ├── browse  [action]
│   ├── closeWorkspace  [action]
│   ├── inspect  [action]
│   ├── navigate  [action]
│   ├── openWorkspace  [action]
│   ├── pages  [state]
│   ├── previewWorkspace  [action]
│   ├── renderWorkspace  [action]
│   ├── screenshot  [state]
│   ├── snapshot  [action]
│   ├── tap  [action]
│   └── workspaces  [state]
└── Workspace
    ├── close  [action]
    ├── create  [action]
    ├── open  [action]
    └── render  [action]
```

## Ownership and source layout

[AgentTask](AgentTask/README.md) owns private active tasks, database transitions, interruption recovery and progress presentation. System.send carries questions and reports. [Workspace](Workspace/README.md) coordinates editing and rendering services for authorized assignments.

The Tree root owns SystemActions.swift, SystemActionApp.swift, the System send port and Resources/. Domain ports used by the host live with the Node that defines their meaning. Package.swift selects these files for FunctionContracts so callers retain the same import. Each shipped child Node has a directory matching its declared path, including [Speech.Playback](Speech/Playback/) and [Speech.Detection](Speech/Detection/). Shared App services live at the App directory root. Editor and Vim each retain a Files child for file operations; Settings groups Bluetooth, Models and Provider into three independently loadable children. Album has one public Node and owns its native views in a private Presentation directory. The entry class co-locates annotated Action and State methods, their local names and injected implementation dependencies. Commands.swift files implement grouped operations. Readings.swift files read native/business observations and define reflected value structures. Other files own business lifetimes, media, resource arbitration and native adapters. Source filenames carry no runtime identity.

The App root delegates to the same implementation service instances used by native callers. Ordinary services have no @Node, @Action or member @State declarations and no duplicate function catalogs. Reflected fact structures may use @State(fields:) in their owning files. Splitting implementation never requires another model-visible path component.

[Album](Album/README.md), [Camera](Camera/README.md), [Web](Web/README.md), [Editor](Editor/README.md), [Vim](Vim/README.md), [History](History/README.md), [Speech](Speech/README.md), [AgentTask](AgentTask/README.md) and [NexArm](NexArm/README.md) own their business operations. [Expression](Expression/README.md) owns independent expression effects. [Avatar](Avatar/README.md) owns captions, gaze, voice indicators and feedback. [UI](UI/README.md) owns generic GUI operations. [Device](Device/README.md) owns native host State, [Diagnostics](Diagnostics/README.md) owns operational State, and [Settings](Settings/README.md) owns native configuration, safe observation and its [Bluetooth child](Settings/Bluetooth/README.md).

## Declaration and binding

The source index discovers AppActionApp.swift entries. Every App entry declares `@Node(path: "App", doc: "App")`. Instance @Action methods, @State readers and private @Event sources bind to their owning Node. Native listeners use the generated Events keys. EditorActionApp, SettingsActionApp and SpeechActionApp explicitly supply their child Node definitions and combine both owners' bound interfaces. Loading a Node exposes each bound annotated member at its canonical path. The root's definitions and appStates omit unavailable optional host dependencies. Unannotated attachment adapters appear only in the execution catalog. Camera/History/Speech append their native attachment handlers at this same entry boundary, preserving completion policy and speech pause/resume/cancel controls.

Self-contained Apps construct their own instances through SelfContainedActionApp. Connected Apps return an ActionAppBinding from a typed factory. The installed catalog retains the resulting instances for both calls and State. The generated nodeFunctions/nodeStates contain metadata and bound methods; they are not a second service registry. Composition collects the host-bound definitions and builds the common tree. Generic tree support still permits deeper branches for other uses, with Editor, Settings and Speech providing the shipped hierarchical examples. One Action counts once regardless of lifecycle callbacks, and one State counts once regardless of fields or media. Unexpanded App hints show the available recursive totals after host binding.

App entries declare no new startup/resident policy. Existing caller startup references use the App path, such as UI. An unload changes visibility rather than stopping shared business objects or clearing media; the owning service lifecycle performs cleanup.

<a id="static-resources"></a>

## Node-owned resources

Each Node owns a Resources directory beside its implementation by convention. @Node.doc explicitly selects a globally unique catalog name; the filesystem does not define its path. Root catalogs are App.xcstrings; child catalogs use the complete Node name, such as Editor.Files.xcstrings or Settings.Bluetooth.xcstrings. Each catalog holds English and Simplified Chinese together. Parent catalogs contain no child member documentation.

```text
Editor/
  EditorActionApp.swift
  Resources/
    Editor.xcstrings
    Instructions.en.md
    Instructions.zh-Hans.md
  Files/
    ArtifactFiles.swift
    Resources/
      Editor.Files.xcstrings
      Instructions.en.md
      Instructions.zh-Hans.md
AgentTask/
  AgentTaskActionApp.swift
  AgentTaskTypes.swift
  AgentTaskPresentation.swift
  Resources/
    AgentTask.xcstrings
    Instructions.en.md
    Instructions.zh-Hans.md
```

Use App.summary and optional App.doc for root discovery; child discovery uses the complete path, such as Editor.Files.summary. Existing member keys remain App-relative even in a child catalog: Files.viewLines.doc, Files.viewLines.parameters.path.doc and optional Files.viewLines.returns.doc. State fields use the same addressing rule, such as Bluetooth.connection.fields.phase.doc. Root members use local keys, such as openPhoto.doc and selection.fields.mediaID.doc. Types, requiredness and execution limits remain in Swift. Media bytes remain in app-owned State rather than documentation.

The resource packager recursively finds catalogs and emits language-specific Foundation tables. Duplicate table filenames or missing required translations fail packaging. @Node selects the owning table without changing canonical Action or State paths. [System](Resources/) follows the same layout with its empty runtime path and System catalog name.

## Optional localized workflow instructions

A Node may provide Resources/Instructions.en.md and Resources/Instructions.zh-Hans.md when sequencing, State interpretation across operations or lifecycle guidance adds value beyond atomic descriptions. Both files start with the same explicit path header, for example `<!-- path: Editor.Files -->`; System uses an empty path. Filenames require an explicit language. The indexer validates nonempty bodies and unique path/language pairs, removes the header and generates localized workflow text. It scans recursively rather than inferring ownership from folders.

Loading a Node selects only the requested language's guide, falling back to English. Child guides appear only when that child is loaded. A Node without a guide emits no Instructions section; whitespace-only supplied text is also omitted by reflection. No empty placeholder guide is needed. Device, Diagnostics and Settings root rely on localized Node/State explanations and have no workflow guide. [Editor.Files](Editor/Files/Resources/), [Settings.Bluetooth](Settings/Bluetooth/Resources/) and [AgentTask](AgentTask/Resources/) own their guides separately from parent Nodes.

Guides teach tasks rather than repeat parameter catalogs. Follow the [authoring rules](../AGENTS.md#writing-workflow-instructions): explain prerequisites, protocol-neutral steps with canonical Action references, receipt-dependent transitions, relevant States, completion evidence and useful failure recovery. Keep bilingual workflows equivalent and identifiers unchanged. Provider request assembly and model-specific media encoding remain outside these resources.
