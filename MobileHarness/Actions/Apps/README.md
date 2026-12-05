# Source-built Action apps

[Development guide](../AGENTS.md)

Each App has one AppActionApp.swift entry and one public root Node. Direct members use `App.member` addresses. A child Node adds its name to the member address. Loading an App exposes its direct bound members; declared child Nodes remain unexpanded until loaded; ordinary business files do not create an intermediate Module or require another load. System retains its bare root commands.

## App capability tree

Read each address from its App down to its leaf, for example `Artifacts.Files.read`. The diagram follows the compiled App entries and their explicit child definitions. The permanent root also has its own [System members](../System/README.md#root-capability-tree).

- `[action]` is a model-discoverable command when its handler is bound and the caller has access.
- `[state]` is a read-only projection when its reader is bound.
- `[host]` is an implemented function for native callers. It appears in the execution catalog when registered and stays outside model discovery.

The diagram shows the source inventory. Host bindings determine the installed inventory, and a caller’s mount determines which members appear expanded in its prompt. Paired handlers, execution controls and fields inside a State share their parent member’s address.

```text
(root)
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
├── Artifacts
│   ├── Files
│   │   ├── edit  [action]
│   │   ├── list  [action]
│   │   ├── move  [action]
│   │   ├── read  [action]
│   │   ├── remove  [action]
│   │   ├── removeTree  [action]
│   │   ├── replace  [action]
│   │   └── search  [action]
│   ├── delete  [action]
│   ├── describe  [action]
│   ├── diff  [action]
│   ├── open  [action]
│   ├── preview  [action]
│   ├── publish  [action]
│   ├── rename  [action]
│   ├── render  [action]
│   ├── restore  [action]
│   ├── resume  [action]
│   ├── savepoint  [action]
│   ├── searchWorkspaces  [action]
│   └── start  [action]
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
│   └── unloadPreviewImage  [action]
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
│   ├── setExpression  [action]
│   ├── setLoading  [action]
│   └── setReplyWaiting  [action]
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
│   │   └── status  [state]
│   ├── Playback
│   │   ├── setVolume  [action]
│   │   └── speak  [action]
│   ├── listening  [state]
│   ├── prepare  [host]
│   ├── runDetection  [host]
│   ├── setListening  [action]
│   ├── setSpeaking  [action]
│   ├── speaking  [state]
│   └── update  [host]
├── Task
│   ├── begin  [action]
│   ├── current  [state]
│   └── finish  [action]
├── UI
│   ├── close  [action]
│   ├── components  [state]
│   ├── dismissToast  [action]
│   ├── endActivity  [action]
│   ├── focus  [action]
│   ├── inspect  [action]
│   ├── inspectToast  [action]
│   ├── island  [state]
│   ├── maximize  [action]
│   ├── minimize  [action]
│   ├── move  [action]
│   ├── navigation  [state]
│   ├── operate  [action]
│   ├── presentActivity  [action]
│   ├── resize  [action]
│   ├── restore  [action]
│   ├── screenshots  [state]
│   ├── setActivityPresentation  [action]
│   ├── showToast  [action]
│   ├── snapshot  [action]
│   ├── swipe  [action]
│   ├── tap  [action]
│   ├── toast  [state]
│   └── windows  [state]
└── Web
    ├── browse  [action]
    ├── inspect  [action]
    ├── navigate  [action]
    ├── pages  [state]
    ├── screenshot  [state]
    ├── snapshot  [action]
    └── tap  [action]
```

## Ownership and source layout

Prefer App Swift files at the App directory root. Artifacts retains a Files child for file operations; Settings groups Bluetooth, Models and Provider into three independently loadable children. Album remains flat. The entry class co-locates annotated Action and State methods, their local names and injected implementation dependencies. Commands.swift files implement grouped operations. Readings.swift files read native/business observations and define reflected value structures. Other files own business lifetimes, media, resource arbitration and native adapters. Source filenames carry no runtime identity.

The App root delegates to the same implementation service instances used by native callers. Ordinary services have no @Node, @Action or member @State declarations and no duplicate function catalogs. Reflected fact structures may use @State(fields:) in their owning files. Splitting implementation never requires another model-visible path component.

[Album](Album/README.md), [Camera](Camera/README.md), [Web](Web/README.md), [Artifacts](Artifacts/README.md), [History](History/README.md), [Speech](Speech/README.md), [Task](Task/README.md) and [NexArm](NexArm/README.md) own their business operations. [Expression](Expression/README.md) owns independent expression effects. [Avatar](Avatar/README.md) owns captions, gaze, voice indicators and feedback. [UI](UI/README.md) owns generic GUI operations. [Device](Device/README.md) owns native host State, [Diagnostics](Diagnostics/README.md) owns operational State, and [Settings](Settings/README.md) owns native configuration, safe observation and its [Bluetooth child](Settings/Bluetooth/README.md).

## Declaration and binding

The source index discovers AppActionApp.swift entries. Every App entry declares `@Node(path: "App", doc: "App")`. Instance @Action methods and @State readers bind to their owning Node. ArtifactsActionApp, SettingsActionApp and SpeechActionApp explicitly supply their child Node definitions and combine both owners' bound interfaces. Loading a Node exposes each bound annotated member at its canonical path. The root's definitions and appStates omit unavailable optional host dependencies. Unannotated attachment adapters appear only in the execution catalog. Camera/History/Speech append their native attachment handlers at this same entry boundary, preserving completion policy and speech pause/resume/cancel controls.

The generated nodeFunctions/nodeStates contain metadata and bound methods; they are not a second service registry. Composition collects the host-bound definitions and builds the common tree. Generic tree support still permits deeper branches for other uses, with Artifacts.Files and Settings.Bluetooth providing shipped hierarchical examples; other Apps remain flat. One Action counts once regardless of lifecycle callbacks, and one State counts once regardless of fields or media. Unexpanded App hints show the available recursive totals after host binding.

App entries declare no new startup/resident policy. Existing caller startup references use the App path, such as UI. An unload changes visibility rather than stopping shared business objects or clearing media; the owning service lifecycle performs cleanup.

<a id="static-resources"></a>

## Node-owned resources

Each Node owns a Resources directory beside its implementation by convention. @Node.doc explicitly selects a globally unique catalog name; the filesystem does not define its path. Root catalogs are App.xcstrings; child catalogs use the complete Node name, such as Artifacts.Files.xcstrings or Settings.Bluetooth.xcstrings. Each catalog holds English and Simplified Chinese together. Parent catalogs contain no child member documentation.

```text
Artifacts/
  ArtifactsActionApp.swift
  Resources/
    Artifacts.xcstrings
    Instructions.en.md
    Instructions.zh-Hans.md
  Files/
    ArtifactFiles.swift
    Resources/
      Artifacts.Files.xcstrings
      Instructions.en.md
      Instructions.zh-Hans.md
Task/
  TaskActionApp.swift
  ForegroundTaskJournal.swift
  Resources/
    Task.xcstrings
    Instructions.en.md
    Instructions.zh-Hans.md
```

Use App.summary and optional App.doc for root discovery; child discovery uses the complete path, such as Artifacts.Files.summary. Existing member keys remain App-relative even in a child catalog: Files.read.doc, Files.read.parameters.path.doc and optional Files.read.returns.doc. State fields use the same addressing rule, such as Bluetooth.connection.fields.phase.doc. Root members use local keys, such as openPhoto.doc and selection.fields.mediaID.doc. Types, requiredness and execution limits remain in Swift. Media bytes remain in app-owned State rather than documentation.

The resource packager recursively finds catalogs and emits language-specific Foundation tables. Duplicate table filenames or missing required translations fail packaging. @Node selects the owning table without changing canonical Action or State paths. [System](../System/Resources/) follows the same layout with its empty runtime path and System catalog name.

## Optional localized workflow instructions

A Node may provide Resources/Instructions.en.md and Resources/Instructions.zh-Hans.md when sequencing, State interpretation across operations or lifecycle guidance adds value beyond atomic descriptions. Both files start with the same explicit path header, for example `<!-- path: Artifacts.Files -->`; System uses an empty path. Filenames require an explicit language. The indexer validates nonempty bodies and unique path/language pairs, removes the header and generates localized workflow text. It scans recursively rather than inferring ownership from folders.

Loading a Node selects only the requested language's guide, falling back to English. Child guides appear only when that child is loaded. A Node without a guide emits no Instructions section; whitespace-only supplied text is also omitted by reflection. No empty placeholder guide is needed. Device, Diagnostics and Settings root rely on localized Node/State explanations and have no workflow guide. [Artifacts.Files](Artifacts/Files/Resources/), [Settings.Bluetooth](Settings/Bluetooth/Resources/) and [Task](Task/Resources/) own their guides separately from parent Nodes.

Guides teach tasks rather than repeat parameter catalogs. Follow the [authoring rules](../AGENTS.md#writing-workflow-instructions): explain prerequisites, ordered XML calls, receipt-dependent transitions, relevant States, completion evidence and useful failure recovery. Keep bilingual workflows equivalent and identifiers unchanged. Provider request assembly and model-specific media encoding remain outside these resources.
