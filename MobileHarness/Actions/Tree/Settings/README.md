# Settings app

[Development guide](../../AGENTS.md)

This directory owns [ModelMaintenancePorts](ModelMaintenancePorts.swift). These public contracts compile in FunctionContracts. SettingsAssembly resolves Writer and Decision model selections and constructs their model factories.

## Public interface and ownership

SettingsControls owns the provider request client through joined shutdown. ApplicationControl receives the settings controller and the model resource operations it needs.

SettingsActionApp aggregates the following Nodes. Loading Settings lists its children. Loading one child samples only its visible States and leaves the others collapsed.

| Node | Model Actions | States |
| --- | --- | --- |
| Settings | — | settings, speechCheck |
| [Settings.Bluetooth](Bluetooth/README.md) | control, readStatus, showBluetoothHome | connection |
| [Settings.Models](Models/README.md) | snapshotResources, restoreSource, saveSource, configureSpeech, download, cancel, remove | inventory, resources |
| [Settings.Provider](Provider/README.md) | discoverModels, restoreSettings, saveSettings | confirmed |

[SettingsAssembly](SettingsAssembly.swift) constructs the preferences, provider and model resource services from files, model and maintenance ports. [SettingsPages](SettingsPages.swift) installs the manual routes before business startup so a user can repair configuration. The Settings menu renders contributions from other Apps and keeps its language and device controls local.

Native settings commands remain installed on their owning child for the host. Each child owns its localization table in Resources. Bluetooth also supplies a localized workflow guide.

```mermaid
flowchart LR
    Host[Composition] --> Root[Settings]
    Root --> Bluetooth
    Root --> Models
    Root --> Provider
    Bluetooth --> Device[Peripheral service]
    Models --> Inventory[Model management]
    Provider --> Configuration[Confirmed provider settings]
```

## Internal flow

```mermaid
flowchart LR
    Descriptor[Child declarations] --> Tree[Capability tree]
    Reader[Loaded State reader] --> Service[Existing business or UI owner]
    Service --> Context[Localized facts for this request]
```

## Business contracts

### Responsibility and interfaces

Settings owns provider configuration, credentials, model resources, preferences, diagnostic checks. SettingsActionApp installs handlers over explicit host ports. Models and Provider bind their native configuration handlers, and each child independently exposes its read-only business facts.

```mermaid
flowchart LR
    Native[Native settings intents] --> App[Settings app]
    Host[Composition] -->|settings and resource ports| App
    App --> Models[ModelKit capabilities]
    App --> Storage[Settings and credential stores]
    App -->|Business result| Native
```

### Internal flow

```mermaid
flowchart TD
    Entry[SettingsActionApp] --> Provider[ProviderConfiguration]
    Entry --> Models[ResourceModels]
    Provider --> Transactions[Staged settings transactions]
    Models --> Preferences[Validated preference and artifact operations]
```

[Provider](Provider/README.md) owns provider configuration. [Models](Models/README.md) owns model inventory and preferences. The root also retains the native chat check.

Requests preserve their original invocation identity. Resource generations reject stale updates. Secrets remain in private stores and never enter model Action parameters. Bounded workers and coalesced restoration are joined on shutdown; primary and rollback failures propagate.

### Public State observations

Settings.settings, Settings.Models.resources and Settings.speechCheck expose read-only draft/resource/diagnostic activity. Values exclude credentials. Loading each child exposes its bound annotated commands. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

### Models implementation

SettingsModels declares configuration and artifact Actions and delegates to ResourceModels over injected resource, preferences and inventory ports. ModelResourceCapability.swift contains the business port and its checked defaults. The resource client projects ModelKit inventory into settings and routes configuration, download, cancel and removal through the installed resource manager. Storage settings hold the download source, model selections and speech preferences. ModelKit owns artifact files, transfers and installation receipts.

A settings update compares the confirmed selections, thresholds and voice against the proposed values. The maintenance port fences affected roles during the write. Resource removal quiesces affected work before deleting files. A download acknowledgment allows the UI to track progress. It leaves model selection unchanged.

Speech settings bind models by capability and validate installed artifacts. Keyword confidence and VAD thresholds use stepped values. Optional endpoint confirmation and speech enhancement have their own enablement flags. Restoring preferences reconciles selections against the available artifacts.

The Vision inventory includes optional RetinaFace and MediaPipe Hand rows. Their downloads use the saved Hugging Face endpoint. Installed Vision group readiness still depends on YOLO Pose.

### Execution ownership and lifecycle

ModelResourcesClient and ModelResourceInteractionWorkflow belong to UI/Settings. The root closes admission, cancels/joins restoration, autosave and up to 32 admitted UI operation workers. Coalesced source restoration has at most 32 waiters and explicit shutdown. ApplicationControl consumes typed intent and authorizes functions; actual preference/artifact services remain Actions-owned.

Resource preferences also persist vadOnsetWindows (1…16) and vadThreshold (0.05…0.95 in 0.05 increments). Missing fields decode as 8/0.65; validation rejects invalid ranges and steps. Speech detection edits restore the confirmed source before saving so unfinished domain edits are excluded. A read-only composition port supplies saved settings to perception; persistence errors propagate.

### Speech enhancement preference

`useSpeechEnhancement` is independent of the custom-ASR switch and defaults false when absent in stored records. Enabling requires an installed `deepfilternet3` artifact; restore disables and persists it after removal. The workflow preserves confirmed state on failed saves and does not save unfinished endpoint edits when toggling denoising. Existing bounded resource commands handle download/progress/cancel/delete; removal quiesces the voice owner before artifact deletion. The read-only enablement closure crosses App composition into Agents; Actions never processes PCM.

### Provider implementation

SettingsProvider annotates discoverModels, restoreSettings and saveSettings and delegates implementation to ProviderConfiguration. Provider Actions receive a session-bound request ID. The private request stores hold endpoint and credential values while discovery or settings work is pending. The settings store persists credential references and delegates secret storage to Keychain.

```mermaid
flowchart LR
    Stage["Stage private request"] --> Claim["Check session and claim request"]
    Claim --> Prepare["Prepare model configuration"]
    Prepare --> Save["Persist settings and credential references"]
    Save --> Apply["Apply configuration"]
    Apply -->|failure| Rollback["Restore previous document and report errors"]
```

The settings request store admits 32 staged, executing or completed entries. Unclaimed requests expire after ten seconds. The discovery path filters and deduplicates bounded model lists. A discovered name is a candidate for selection. Actual compatibility is established when the provider handles a request.

Restore callers share a task. Save excludes a concurrent change, persists the document, then applies the prepared configuration. If application fails, the service waits for rollback and retains both failures when rollback also fails. Replacing credentials writes the new secret before committing its reference. Cleanup of unreferenced secrets is best effort.

Assistant, Writer and Decision retain separate selections over the shared provider list. A role change is validated against model capabilities and installation state. The welcome form uses the same transaction.

### Execution ownership and lifecycle

ProviderSettingsClient is a UI-owned request client with coalesced restoration (at most 32 waiters) and joined shutdown. Provider draft/configuration and staging ports live in FunctionContracts; ApplicationControl owns cognitive authorization. UI SettingsFormController owns bounded discovery presentation workers and exposes joined shutdown, invoked by Actions cleanup.
