# Model Management and Default Assembly

ModelScope coalesces root preparation with up to 32 waiters and rejects overlapping configuration changes. The root exposes four child capabilities and keeps ModelManager private.

## Summary

Shared directory for independent lifecycle, artifact acquisition and default-provider assembly targets.

## Ownership and boundaries

ModelKitRuntime depends only on ModelKit. Management owns ModelState (including registered/constructing), maps Core ModelResourceState exhaustively, and injects loading limits. Its throwing ModelManager initializer defaults to four concurrent loaders and 32 waiters per resource; positive custom limits are permitted and invalid values fail before registrations are created. ModelKitDefaults uses ModelAssembly SPI for production registration/replacement and depends on Runtime/concrete providers. ModelKitHub separately depends on Runtime/HuggingFace. Defaults composes the bundled catalog, ModelArtifactDiskStorage and Hub downloader; the host supplies business quiescence; Runtime imports no concrete provider or Storage. Directory grouping does not permit reverse dependencies.

| Target | Explicit root source ownership |
| --- | --- |
| ModelKitRuntime | ModelManager.swift, ModelRegistration.swift, ModelArtifactContracts.swift, ModelArtifactStore.swift, ArtifactDownloadTransport.swift, ModelArtifactDiskStorage.swift, ModelDownloadBackgroundService.swift; Config/ModelArtifactCatalog.swift and Config/model-catalog.json in the sibling directory |
| ModelKitDefaults | ModelContainer.swift at the module root, plus ChatDefaults.swift, SpeechDefaults.swift, VisionDefaults.swift, SpeechProviderSelection.swift |
| ModelKitHub | HuggingFace/ source files |

The two targets use explicit disjoint sources/excludes; Defaults is rooted at ModelKit to include the public entry file, while Runtime is rooted at Support to include Config and Management. Registration and artifact contracts are separated by file; native archive transfer remains Runtime-owned. Each ModelContainer owns its manager/configuration; Chat, Decision, Speech and Vision have separate capability registrations. SpeechProviderSelection chooses once before admission; it never retries failed active inference on another provider.

## External relationships and data flow

The diagram shows runtime calls and data flow, not compilation dependencies.

```mermaid
flowchart TB
 Host[Host configuration and lifecycle] --> Defaults[Default assembly and selection]
 Defaults -->|Register factories and bindings| Manager[ModelManager]
 Host -->|Acquire, load, unload and artifact operations| Manager
 Manager -.->|Context with validated load limits| Factory[Registered provider factory]
 Factory --> Provider[Concrete capability provider]
 Provider -->|Inference lease| Resource[ModelResource]
 Manager -->|Resource lifecycle and maintenance fence| Resource
 Manager -->|Transfer and publication operations| Artifacts[ModelArtifactStore]
 Host -.->|Business quiescence| Artifacts
 Artifacts --> Storage[ModelKit disk storage]
 Artifacts --> Downloader[Injected downloader implementation]
```

## Public lifecycle

get by capability or ModelID preserves provider identity. Deferred get constructs only the lightweight provider; default get/load/warmup loads resources. Unload releases weights and retained handles reload later. Availability checks lightweight capability state, independently of residency. Shutdown is a terminal owner operation.

| Boundary | Limit / policy |
| --- | --- |
| Registrations / default bindings | 32 / seven; atomic collision rejection |
| Concurrent factories | Four; excess construction rejects |
| Concurrent loaders | Configurable positive limit, default four; no loader queue |
| Construction waiters | 32 per model |
| Resource load waiters | Configurable positive limit, default 32 per resource |
| Active inference | Exactly one per model |
| Unload / replacement | One transition per entry; overlap rejects |
| Shutdown | One shared joined task |

Concurrent gets coalesce construction. Factory failure cleans its context and permits explicit future acquisition; failed load retains provider for explicit retry. Cancelled waiters do not cancel shared work. Unload gates and drains without cancelling admitted sessions; shutdown cancels/joins construction/load/inference, including pending replacement candidates. Generations prevent late load restoring retired resources.

Explicit SPI replacement constructs candidate before retiring old resource, validates identical capabilities and cancels/joins old handles. Candidate failure retains old provider. Consumers must resolve the new binding. releaseWhenIdle memory pressure skips busy/loading/unconstructed entries and drops idle weights atomically, without timed eviction or byte promises.

<a id="local-model-resources--current-contract"></a>

## Artifact contracts and operations

ModelRegistration associates providers with artifact IDs. Schema v2 declares HF repository/revision/patterns/stripPrefix or HTTPS ZIP URL/optional archive SHA-256 plus license/compatibility/required files. Bounds: 1 MiB catalog, 32 packages, 128 patterns and 4096 required files. Malformed/traversing sources reject; estimatedBytes is display/storage estimate, not integrity evidence.

ModelArtifactStore owns two active package slots and eight FIFO pending requests; overflow rejects. Persist generations before admission, validate a symlink-free installed tree (16,384 entries/32 GiB) and required files, then atomically publish through ModelKit disk storage with actual path/size receipt. ZIP bounds are 64 MiB compressed/256 MiB expanded with safe extraction and optional archive trust anchor. No duplicate permanent SDK cache exists.

Valid settled receipts determine installed state. Identity/revision/path/actual size failures remain observable, with explicit delete available. A valid published installation survives later transfer-index write failure as a bookkeeping warning. Cancel after installation is a no-op; explicit active cancel joins and discards staging. HF and URL transient failure retains compatible generation/completed files for explicit retry/relaunch; network codes remain explicit.

## Maintenance and background separation

Delete gates every referencing resource before host quiescence, drains/unloads, joins transfer cancellation, removes files, then reopens admission. Retained handles cannot reload mid-delete. Installing never starts inference. Background native transfer/OS reattachment belongs to ModelKit download transports; Manager retains package state independently of pages. Force-quit/server resume behavior remains conditional rather than guaranteed.

## Default assembly and provider selection

| Capability | Binding |
| --- | --- |
| Chat | Gemma 4 E2B QAT; explicit cloud configuration replaces chat only |
| Recognition | Enabled installed available Nemotron, else modern Apple |
| Synthesis | Selected installed available MOSS or Kokoro, else Apple |
| VAD | Energy by default; Silero requires an explicit selection and an installed artifact |
| End-of-turn confirmation | Off by default; Smart Turn requires an explicit selection and an installed artifact |
| Face | RetinaFace, independent and loaded on demand |
| Hand | MediaPipe Hand, one registration and lease for the palm and landmark graphs |
| Pose | yolo26n-pose only |
| Judgment | No default; missingDefault |

Stable speech facades select before an operation; active inference failure does not switch provider. Custom recognition/synthesis default off. Local adapters never auto-download. Kokoro’s model and optional voice ID are updated together and resolved for each synthesis request. Apple recognition combines transcriber/detector; ordinary silence timing uses external Silero/Energy rather than assumed native activity callbacks.

Automatic Apple recognition reads the host locale at provider selection. Apple English and Simplified Chinese each use a registered managed resource. Availability, preparation, and transcription resolve through the same selector. Explicit recognition locales remain available through Nemotron when it is selected.

## Instance assembly and replacement

Each ModelContainer owns one assembly task and its resource root/configuration. At most 32 callers join that instance; distinct roots never share a manager. Caller cancellation does not cancel shared assembly. Failure is retained without an alternate manager; shutdown stays terminal.

configureChat updates the language scope’s selected Chat binding. Cloud requests reuse registered clients keyed by fixed configuration. A nil cloud configuration selects the supplied local ID, which defaults to Gemma. Other resources/defaults remain. Consumers resolve current binding each request; configured does not mean network reachable/authenticated. configureArtifacts validates matching identities/revisions/directories and injects protocols without importing Storage. JSON defines files, never executable factories.

## Preparation and residency

Registration is lazy. App includes selected Zipformer and Smart Turn in the home preparation scope. Standalone ModelContainer clients can use installed-detector observation. Explicit voice admission/diagnostics prepares other selected capabilities and drains real synthetic TTS warmup without playback. Failure propagates. Independent per-model leases let ASR/VAD cooperate but reject overlap on the same model.

Large local Gemma/Nemotron/MOSS/Kokoro and pose releaseWhenIdle opt into memory-pressure policy; Silero/system speech retain. Local Gemma requires supported OS/hardware/artifacts; explicit cloud works without Gemma artifacts. Native simulator CoreAI support is a separate backend constraint.

[HuggingFace transfer](HuggingFace/README.md) · [Core lifecycle mechanisms](../Core/README.md)

[Parent design](../README.md)

## Current language binding

ModelLanguageContainer resolves the current chat binding and forwards its capabilities, availability and requests. Provider failures reach the caller through the chat interface.

## Artifact file ownership

ModelKit owns its own installed and staging directories, receipts and transfer recovery. The App passes system events into the same scoped transfer service.

Each root owns its registration, resident resources and transfer services.

ModelContainer composes the four child capabilities and their private default assembly.

Language and vision share ModelResourceControlling. Speech status follows the selected provider and unloading a category drains its local and system backends.

Disk storage validates path components against an immutable character set before accessing the artifact root.

ModelFailure preserves the original lifecycle or configuration error and any cleanup errors.

Root stop cancels unfinished preparation, joins it and reports cleanup failures. Nonthrowing availability queries return an unavailable value and report the underlying cause.

ModelScope reports typed root failures. Streams retain their provider-specific failure contracts.

Warmup calls reportLoading only while a resource is actually loading. Already resident or unmanaged resources skip that interval.

## Artifact observation

The artifact capability exposes independent bounded newest-one revision observation. Changes wake consumers without JSON fingerprints or business polling. Native progress reports synchronously coalesce; cancellation detaches observers and shutdown ends streams.

## Direct container contract

Artifact revision observers are independently bounded to 16 newest-one streams. Native progress coalesces synchronously, changes wake consumers without JSON polling, and close ends observation. Current cross-module ownership is defined by the [overall design](../../../README.md).

## Simulator assembly

The simulator dependency graph excludes CoreAI. A request for an unavailable provider fails explicitly.

## Passive state reads

ModelManager exposes registered resource state snapshots and inference-lease activity without constructing or loading providers. ModelArtifactStore.stateSnapshot reads only in-memory transfer/queue/delete/failure/restoration state, unlike snapshots() which can restore transfer records and inspect installation. SpeechSelection.stateSnapshot reads backend-routing preferences classified as Runtime; it does not resolve providers or probe artifacts. ModelScope retains the already-prepared manager as an owner alias for passive reads.

ModelState has stable raw values and finite cases for registration/resource State reflection. Container Runtime and resource child descriptors share that vocabulary; no debug description is used as the State wire value.

ModelManager.resourceIDs returns registry identities only. resourceStateSnapshot(id) reads one selected resource; module metadata catalogs never enumerate all resource state values. Capability parent State contains indices, with resource phase/lease reflection available only through the exact resource reader.

ChatDefaults registers local and cloud factories by ModelID. SerialChat queues local requests behind one active request. Cloud requests reuse a configured client and have independent leases.

Transfer recovery uses the active plan and verified files. An invalid receipt requires explicit removal and a fresh download.

SerialChat forwards full native calls through the existing 128-event queued session without a single-event byte ceiling. Local pending-request bounds and cancellation/cleanup FIFO are independent of argument size; backend capability and token-window errors remain explicit.

The default assembly registers d3-edge, vela3-fast, vela3.1-fast and laya-multilingual as decision providers with independent retained resources and matching artifact IDs. D3Edge, Vela3Fast, Vela31Fast and LayaMultilingual contain their respective graphs, weights, configurations and tokenizers. Laya uses the portable iOS source graph with its download prefix stripped. Vela uses the same catalog schema and required-runtime-file checks as other packages. Removing a package fences and joins its provider before deleting files.

Catalog schema v2 optionally declares architectureVariants per package, overriding source, requiredFiles and estimatedBytes. Decode validates every variant, including variants for other devices, with the existing bounds and path rules; at most 16 architecture keys are allowed. Default assembly resolves the physical iOS architecture before configuring the artifact store. Packages without a matching variant retain their source declaration. Resolved catalogs omit variants so downloads, required-file checks and receipts share one revision and file contract. Runtime consumes architecture strings without importing CoreAI.

## Enhancement registration

`ProvidedCapability.enhancement` and typed `.enhancement` acquisition map to `deepfilternet3`, using the `DeepFilterNet3` artifact directory. The speech container exposes availability, enhancement and explicit load/status/unload/warmup. This optional capability has no fallback. The root local-model preparation step supports deepfilternet3; App selects it only when its artifact snapshot is installed, independent of the listening enablement preference.

## Catalog, disk and URL ownership

[model-catalog.json](../Config/model-catalog.json) is owned with its parsing and validation by [Config](../Config/README.md), compiled as a ModelKitRuntime package resource and read through `ModelArtifactCatalog.bundled()`. It describes acquisition and compatibility only. The host owns the selected/default model, inference parameters and persisted business preferences.

`ModelArtifactDiskStorage` implements the SDK storage port with bounded JSON reads, confined relative paths, symlink rejection, disk reservations, backup exclusion, after-first-unlock protection on iOS, receipts and no-overwrite directory publication. Transfer indexes retain the version-1 envelope for compatibility. Metadata and weights use the same ModelKit root, independent of Storage lifecycle.

`upsertArtifact` adds or updates custom declarations and persists the catalog. Bundled declarations are immutable through this API and follow SDK releases; restoration merges current bundled declarations with persisted custom entries. Removing a custom package also removes its declaration, while bundled entries remain downloadable. Installed or transferring entries reject mutation; callers remove the installed copy first. Default provider identities/revisions/directories remain fixed by assembly, while custom declarations do not register executable inference providers. Catalog reads and downloads use the restored catalog. Package/file limits apply to edits as well as bundled declarations.

Sources support Hugging Face repositories, HTTPS `urlArchive` ZIPs, and HTTPS `urlFile` with exactly one required destination path. URL files are limited by estimatedBytes (at most 32 GiB); ZIPs retain 64 MiB compressed/256 MiB expanded limits. Optional SHA-256 verifies downloads. URL transfers retain bounded resume data tied to the exact URL and byte bound, with a deterministic incoming filename. HTTP 200 and resumed 206 responses are accepted; subsequent installation still verifies bounds and receipts. Network failure retains the generation for retry; explicit cancel joins and removes staging. Server support and OS scheduling determine whether a transfer can resume.

`ModelDownloadBackgroundService` owns up to ten OS completion handoffs. The App forwards identifiers/completions and provides preparation of the same model root; it does not manage files or downloads. Native transport delegates own reattachment and event completion. App's short OS execution allowance is independent of the long-lived background URLSession transfer.

Catalog retirement cancels and joins orphaned native sessions before discarding their staging, reports the retired ID through the module failure callback, and persists the remaining transfer index. Existing installed weights are not automatically deleted. This prevents removed declarations from blocking unrelated restoration.

ArtifactStore.observeChanges returns ModelKit.StateSignalListener<UInt64>. Its producer is model.artifacts.revision with a new generation per source binding. It uses the existing latest-one stream and 16-observer limit; cancellation removes the exact observer token, and consumers join their own processing tasks.

## Selectable language registrations

Chat and native Decision registrations declare a stable selectable ID, supported modes and associated artifact ID. Manager indexes the existing registrations. The language port projects public descriptors and resolves the same IDs to execution bindings and preparation. Gemma’s resource ID is `chat`, its selectable ID and artifact ID are `gemma4-e2b`. Artifact-backed display names come from the bundled catalog. Apple declares its system identity and supplies OS availability through its lightweight provider.

Zipformer registers as `keywordSpotting` under the speech defaults. Its
artifact has an independent install receipt and maintenance fence. Foreground
preparation observes the catalog state; only an installed artifact is warmed.
The provider identity supplies the registration ID, selection title and the
identity returned with a keyword match.

ModelManager supports ordinary unload and cancelling unload by concrete registration ID. It reserves the registration before awaiting work and releases the fence only after the resource is drained. Required artifact checks run against the configured installation state.
