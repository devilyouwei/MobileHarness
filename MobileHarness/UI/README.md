# UI — Presentation and interaction

[Development guide](AGENTS.md)

## Responsibilities and boundaries

UI owns presentation state, native rendering and typed interaction receipts. Its ports use UI-owned values. The target has no dependencies on other project modules.

App retains one UIContainer per scope. Actions submits presentation commands and role-owned subscribers consume requests from child containers. Finite transitions report what the renderer actually completed.

Interaction routing follows the [overall design rule](../README.md#two-ui-interaction-paths): presentation-only changes stay in UI; native pages send typed business requests to the responsible perception Agent, which can return data directly or call Actions. Gateway carries peer messages when another role is involved. UI handlers submit intent and do not implement business queries, persistence, device operations or domain lifecycle coordination.

## Upstream and downstream

```mermaid
flowchart LR
    User["Touch and text input"] --> UI["UIContainer"]
    App -->|Scene and system ports| UI
    UI -->|Typed requests| Agents
    Actions -->|Presentation commands| UI
    UI -->|Presentation receipts| Actions
    UI --> Native["SwiftUI, UIKit, Metal, WebKit and ActivityKit"]
```

## Directory ownership

| Area | Responsibility |
| --- | --- |
| UIContainer, UIFailure | Root composition, admission, failure reporting and native presentation lifecycle |
| [Root](Root/README.md) | Scene composition, persistent Home, navigation and overlays |
| [Shared](Shared/README.md) | Request sources, presentation tokens and capture surfaces |
| [Components](Components/README.md) | Reusable views, Window, Web, Island and RuntimeLog |
| [Conversation](Conversation/README.md) | Face, subtitles, notices and Metal rendering |
| [Camera](Camera/README.md) | Video frames, overlays and captured media |
| [Album](Album/README.md) | Home album window, selection and playback |
| [Settings](Settings/README.md) | Configuration drafts, devices, records and settings album |
| [Diagnostics](Diagnostics/README.md) | Diagnostic inputs and result views |

Root composes the views. Each feature owns its state, rendering and typed input. The single UI target shares the admission and observation mechanisms in Shared.

## Direct interfaces and data flow

An App can register a Home window renderer on WindowState and a touch-operated page with an optional Settings menu entry on NavigationState. Menu entries have a stable destination, localized title, accessibility identifier and display order. Model-driven input uses the mounted Home window surface. The native page owns rendering and applies its typed business reply. [Presentation components](Components/README.md) publish selected values and supported input operations. Callers using the same scene observe the same focus, geometry and navigation. Business owners choose which private values to publish.

The host supplies the application locale and a binding for the language picker on the Settings landing page. UI resolves built-in copy through its English-source String Catalog. The system island receives the locale with its presentation snapshot. The app island re-renders built-in labels when the locale changes.

UIContainer constructs stable child capabilities when the root is created.

| Capability | Owner |
| --- | --- |
| home, camera | UIHomeContainer and UICameraContainer |
| settings, modelResources, history, album, devices | Settings child containers |
| navigation, diagnostics | UINavigationContainer and UIDiagnosticsContainer |
| windows, web, island, runtimeLog | WindowState, WebPageContainer, IslandState and RuntimeLogState |

A view submits a typed request. Its consumer executes the operation and returns a result. Presentation values update the feature state and the native renderer. Listening controls have a dedicated single-slot source. Ordinary request sources admit up to 64 outstanding requests.

The root retains native lifecycle and presentation objects without exporting a model State tree. Actions Apps own read-only State projection. RuntimeLog retains its native display reader. Credential drafts never enter public App State.

WriterRecordsControlling supplies a live workspace activity snapshot, record pages and explicit cursors. Settings retains loaded pages across navigation. [Writer records](Settings/README.md#writer-records-and-workspaces)

## Internal flow

```mermaid
flowchart TB
    Root["Scene and navigation"] --> Pages["Conversation, Camera, Album, Settings and Diagnostics"]
    Pages -->|User intent| Child["Feature container"]
    Child --> Requests["Shared typed request and receipt"]
    Child --> State["Feature state"]
    State --> Pages
    Root --> Components["Window, Web, Island and RuntimeLog"]
    Pages --> Native["Native rendering and presentation receipts"]
    Components --> Native
```

<a id="生命周期与完成"></a>

## Lifecycle and completion

Construction and startup establish presentation capabilities. Invalidation closes real-time admission and releases transition waiters. Stop joins UI-owned work and retires the root. Feature revisions and media generations fence updates within that root.

Scene hiding stops local rendering while preserving an active session's presentation identity. System Live Activity updates can continue. Returning mounts the current state.

Home and its windows remain mounted beneath navigation. The island uses a scene overlay. Window visibility follows the Home boundary. Domain owners receive minimize, resume and close requests and decide how they affect device work.

Native renderers own display and GPU completion. Page settlement, transition completion and command admission have distinct receipts. UIFailure preserves the original error and cleanup failures.

## Key components

[Window](Components/Window/README.md) owns capacity, stacking, layout and transitions. [Island](Components/Island/README.md) selects activity detail and live status independently.

[Conversation](Conversation/README.md) owns the eyes, halo and subtitle slots. It drives the listening wave at the bottom of Home from measured microphone bands.

[Application architecture](../README.md)

The island receives default system status through a read-only port. Root binds status-bar visibility to the mounted presentation.

CameraPresenting exposes a bounded, cancellable fresh-frame geometry receipt for capture startup. UICameraContainer resolves it from admitted camera frames or lifecycle failure, without broadcasting frame traffic as Facts; Actions awaits the receipt before requesting device capture. See [Camera](Camera/README.md) for admission, deadlines and cleanup.

[Web](Components/Web/README.md) is a stable child capability, owned by UIContainer. It creates WKWebView on demand and exposes load/observe/snapshot/navigation receipts; each web window mounts the session for its own ID. The Web App binds a renderer to each web window through the window registry. UI imports WebKit only in the owning component and never imports model, business or storage modules.

Window validates supplied icons and measures their minimized cards. Business files remain with their owners.

Activity producers submit content and priority. IslandContent.loading supplies a compact indicator and optional expanded icon and text. Home readiness and expression rendering are independent of activity publication. IslandState selects the visible items and retains the expansion preference across navigation.

ui.web indexes passive session summaries by window identity. ui.windows covers all creators. Reading these projections leaves web pages idle.

Explicit updates and clears control each subtitle slot. Ending listening clears both slots.

Local web previews reuse a confined document and its native surface. Full navigation restores the viewport where possible. The caller owns the files and their authorized root.

Writer record pages display supplied execution times, operation titles, state and source details.

A window title and subtitle can be updated without focusing the pane. Root passes the subtitle into the web content bar.

Failed request badges use the error treatment. The business provider supplies the operation title.

Settings shares row geometry between the My Assistant and My Writer histories.

Conversation-history image presentation distinguishes missing or cleared request-log images from read/decode failures. The workflow supplies the outcome through the UI-owned HistoryImageAvailabilityError contract; UI does not access the Camera cache or select model images.

Camera gallery renders supplied session catalog metadata and scoped read results, with bounded stack thumbnails and zoomable current/adjacent pages. CameraState owns presentation only; closing/eviction and model selection belong to Actions. Shutter controls overlay the live image with a translucent gradient.

Clearing one invocation log or all shared logs removes prompt and generation diagnostics. The selected business record still contains text and tool outcomes.

Root mounts the injected startup overlay. Settings restores the provider list, presents its private welcome form when needed and opens model selection on a successful save.

Agent Models exposes shared cloud providers and downloads, with independent Assistant, Writer and Decision settings.

Conversation history displays dispatched model requests. The role histories display task requirements and outcomes alongside the associated messages. Discarded inputs can produce transient feedback without creating history rows.

Root displays the current HomeNotice above navigation. Conversation owns its replacement and expiry.

User subtitles occupy the upper slot and Assistant subtitles the lower slot. Both use the shared fading text component.

The Speech Recognition settings page exposes stepped onset-window and probability sliders via injected model-resource controls. UI owns only the editable values and feedback; see [Settings](Settings/README.md).

Speech Recognition presents the optional DeepFilterNet3 artifact and independent denoising control through existing resource requests. UI owns drafts/presentation, while Actions validates and persists installed-model requirements; it does not run audio inference.

Typed external request and fact subscriptions use UI-owned [SignalListener](Shared/README.md#ui-owned-signallistener). UI owns producer identity, request receipt, bound and generation. The injected Agent owns the consumer and joined business processing. UI page lifetime does not own long-running work.

## Public State boundary

UI retains native observable rendering values and control operations. It exports no Agent State schema, generic reader catalog or model-context serializer. Actions Apps project their own feature observations; Actions UI owns generic Window/Toast/Island/capture States. Native presentation getters do not activate controls or capture pixels.
