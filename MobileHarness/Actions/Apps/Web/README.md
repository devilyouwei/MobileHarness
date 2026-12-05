# Web page actions

[Development guide](../../AGENTS.md)

## Public interface and ownership

WebActionApp is the only public Node for this App. Its annotated instance methods expose direct `Web.member` addresses. Loading `Web` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[WebActionApp]
    Host[Composition] -->|Injected existing owners| App
    App --> Native[Foundation capability ports]
```

## Internal flow

```mermaid
flowchart TD
    Entry[App instance] --> Metadata[Annotated Actions and States]
    Metadata --> Commands[Ordinary command services]
    Metadata --> Observations[Ordinary observation services]
    Commands --> Owners[App-owned business services]
    Observations --> Owners
    Metadata --> Context[Shared tree and context reflection]
```

## Published members

Actions: `Web.tap`, `Web.browse`, `Web.snapshot`, `Web.inspect`, `Web.navigate`.

States: `Web.pages`, `Web.screenshot`.

[Resources](Resources/) contains the single Web.xcstrings catalog with root member keys. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

All Swift files live directly in this App directory. WebActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Business contracts

Web.screenshot reads the executing Web service’s current capture. The State publishes its canonical Web.screenshot path. Each request samples the service again.

BrowserPage binds Web.Page operations to WebExecutionService. The service addresses the requested window and delegates native navigation, inspection and interaction to the UI web port.

[Page](README.md) owns the function definitions and WebExecutionService. Tools execute directly and Actions use ChannelScheduler. The service accepts one operation at a time, rejects overlap with busy and joins cancelled work. The renderer implements [WebPagePresenting](../../../UI/Components/Web/README.md). [Artifacts](../Artifacts/README.md) owns workspace files and deterministic edits. [Writer](../../../Agents/Writer/README.md) owns the authoring workflow.

[BrowserPage](BrowserPageCommands.swift) implements browser operations over the injected WebCapability. WebActionApp owns their direct annotated interface and binds the same service instance.

Browse opens a Web window or loads a URL into an explicitly targeted Web window. Each window keeps its own WebKit page and history. Inspect, snapshot and navigate resolve an existing Web or Writer window through the shared WindowState. Omitting the target selects the most recently focused Web window. Explicit snapshot and navigation targets must be expanded. Receipts identify the actual window_N and conceal local filesystem paths. Web content is untrusted evidence. Closing a window releases its session. Minimizing it cancels matching work. Stopping the service joins outstanding work and releases the remote sessions.

### Scroll receipt

The up, down, top and bottom commands on Web.navigate clear the previous Web image before invoking the presenter's scroll method. Once WebKit returns its measured change, the service returns windowID, command, scroll.deltaY (signed CSS pixels) and scroll.atBoundary (the edge in the requested direction). A zero displacement at that edge confirms the window was already there. The caller can inspect text or request a fresh screenshot separately. Errors from the scroll operation propagate to its caller.

### Current screenshot State

WebExecutionService owns one in-memory image slot. Browse, explicit snapshot, history navigation and reload invalidate the old image before work and can publish a fresh screenshot on success. Inspect only reads the page. Actions retains the returned image bytes with their actual MIME type and dimensions; it does not apply model-request image limits. Before publishing, the service rechecks cancellation, page instance, capture identity and visibility. Failed or late captures leave the slot empty. Closing or minimizing the target and stopping the service invalidate its image.

The asynchronous screenshotSnapshot() capability returns the current shared image with revision, windowID, screenshotID and capturedAt. The reader checks the existing viewport identity and performs no JavaScript, capture or disk I/O. A visible window can retain its image across focus changes and conversation turns. Dynamic page content reflects the time of the last successful capture.

The BrowserPage instance exposes screenshot as a no-argument State reader. Every loaded consumer receives the same current image; conversation identity does not filter it. Action state readers supply byte-free diagnostic facts. Image-bearing receipts reference the screenshot by ID. The model request log records the actual attachment.

Web.tap takes the current Web screenshotID as snapshotID and normalized coordinates. It checks the window, renderer and viewport identity, consumes the image and returns activated after link or button dispatch. Inspect the destination separately.

### Public State observations

Web.pages lists retained explicit page observations for each window. Reads do not evaluate JavaScript. Native local file URLs are omitted. Web.screenshot continues to expose raw images. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.
