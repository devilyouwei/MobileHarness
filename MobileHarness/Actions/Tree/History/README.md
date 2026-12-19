# Conversation history actions

[Development guide](../../AGENTS.md)

## Public interface and ownership

[HistoryPages](HistoryPages.swift) registers My Assistant and My Writer in Settings. [Presentation](Presentation/) renders tasks inside the corresponding message history. Writer has a separate incoming message list for workspace management. App supplies the authorized record and artifact ports for each role.

HistoryActionApp is the only public Node for this App. Its annotated instance methods expose direct `History.member` addresses. Loading `History` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[HistoryActionApp]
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

Actions: `History.clearLogs`, `History.startNew`, `History.summarize`, `History.delete`, `History.list`, `History.read`.

States: `History.presentation`.

[Resources](Resources/) contains the single History.xcstrings catalog with root member keys. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

[Reading](Reading/) — Read services project conversation records through injected history ports.

[HistoryActionApp](HistoryActionApp.swift) declares the public members and the private readFull Tool. The latter consumes the original native request attachment through HistoryReadAdapter. [HistoryWorkflowBinding](HistoryWorkflowBinding.swift) configures the native workflow with the History page size, dialog identity parser and busy-error mapping. Composition supplies its request handlers.

## Business contracts

<a id="preview-references-in-history"></a>

### History reads and images

[HistoryFullReadService](Reading/HistoryFullReadService.swift) uses AgentTaskBoundaryReading from the same database as the conversation store to read task boundaries for the Assistant request IDs on each native detail page. The request IDs remain valid when producer session metadata changes or is absent. An indexed batch returns task requirements and outcomes, including updates to a task seen on a previous page. Reading a single request, exporting model evidence and querying History from a model remain independent of these annotations.

List queries read conversation headers. Detail queries page through indexed messages. Full reads return typed results through a request-private slot that validates the caller and session. Diagnostic images come from the selected invocation log. Clearing that log removes its images while keeping the business record.

[HistoryQueryService](Reading/HistoryQueryService.swift) returns at most five conversation headers per call. A detail page holds up to two request entries. Header previews retain up to 40 UTF-8 bytes. Detail input and response previews retain up to 80 and 160 bytes respectively, stopping on character boundaries. The next offset advances by the number of returned items.

Starting a new conversation returns the ID actually archived, if any. Deletion and title updates report the committed outcome. Automatic titles and explicit retries share one worker slot. Shutdown joins that worker, and cancellation preserves any write that already committed.

### Execution ownership and lifecycle

ApplicationControl submits list metadata, detail and archive paging requests through the request-private `History.readFull` Tool. [HistoryReadAdapter](Reading/HistoryReadAdapter.swift) validates the session and request, reads through the injected data port, and returns a typed reply or failure to the originating request. The metadata reply includes the current conversation header, archive headers and any unsaved checkpoint error. Model-facing list and read Actions return their bounded business projections.

The native [history workflow](../../../UI/Settings/ConversationHistoryWorkflow.swift) owns the selected conversation, displayed archive, pagination, loading indicators and errors. It applies a fresh snapshot after a manual mutation. Automatic title jobs persist their result and publish a change notification. Only a subscribed page uses that notification to request updated data.

### Public State observations

History.presentation projects retained paging/mutation activity through its State reader. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

[HistoryConversationCommands](HistoryConversationCommands.swift) validates App call arguments and delegates to the injected query and mutation ports. The UI history conversation value carries presentation data.
