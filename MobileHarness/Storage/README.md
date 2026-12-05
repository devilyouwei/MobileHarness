# Storage — Cache / Database / Files

[Development guide](AGENTS.md)

## Responsibilities and boundaries

Storage provides temporary bytes, structured persistence and confined filesystem capabilities. App owns
construction, paths, dependency injection and lifecycle. Storage never imports Agents, Actions, Gateway,
UI, PlatformKit or ModelKit, and does not decide model work, scheduling, rendering or user messages.

## Upstream and downstream

```mermaid
flowchart LR
    App["App"] -.->|inject paths and database backend, start / stop| S["StorageContainer"]
    Agents["Agents"] <-->|conversation, task, communication and cache ports| S
    Actions["Actions"] <-->|files, workspaces, media, settings and cache ports| S
    S -->|structured failures| App
    S <-->|confined files and SQLite transactions| IO["Sandbox filesystem / SQLite"]
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Internal ownership

| Owner | Interface and downstream relationship |
| --- | --- |
| StorageContainer | Composes CacheContainer, DatabaseStorage and FilesContainer; App starts/stops it |
| StorageCore | Root StorageFailure and Support contracts: IDs, classified snapshots, gates and errors; no project dependencies |
| StorageCache | CacheContainer entry, immutable byte leases, namespaced buffers and audio scopes; depends on Core |
| StorageFiles | Generic documents, controlled paths, bytes and directories; depends on Core |
| StorageDatabase | Database lifecycle/ports and Workspaces file/index coordination; consumes domain contracts and Files |
| StorageChat / StorageTasks | Conversation rounds, requests, summaries and delegation contracts; Chat consumes Tasks |
| StorageMedia / StorageDevices | Media publication and device records; Media consumes Files |
| StorageSQLite | Table-owned public contracts and GRDB operations selected by explicit sources, cross-table transactions and one shared pool; implements all database ports |

## Internal flow

```mermaid
flowchart TB
    Root["StorageContainer"] --> Cache["CacheContainer · buffer, audio and image leases"]
    Root --> Files["FilesContainer · confined documents and bytes"]
    Root --> Database["DatabaseStorage · repository ports"]
    Database --> SQLite["StorageSQLite · one shared pool"]
    Database --> Workspaces["WorkspaceStore · file and index coordination"]
    Media["MediaStore · file and album publication"] -->|MediaRepository| Database
    Workspaces --> Files
    Workspaces -->|metadata and current index| SQLite
    Media --> Files
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Lifecycle and data flow

Construction creates no directories or database. Start prepares Files and opens/recovers the database
before publishing ports. Failure retains original and cleanup errors. Stop closes admission, joins
startup and in-flight work, closes Cache/Files and shuts down the database; repeated stops join the
same result. Existing handles reject new work after closure. App stops consumers before storage.
SQLite uses WAL, FULL synchronization, foreign keys, four readers, one writer plus sixteen waiting
writes and at most sixty-four admitted operations. Overflow fails explicitly; failed persistence never
becomes memory-only success. Recovery records interrupted facts and never replays model/device work.

## Persistence contracts

[Database](Database/README.md) assembles thirteen tables, including invocation evidence. Assistant conversations, foreground tasks and complete messages are independent of Writer workspaces and delegation/message records; only communication and request logging are shared. Raw rounds survive task summary projection. Full HTTP request/response bytes (including SSE and images), parameters and generation metadata live in deletable logs. Clearing logs preserves business messages and results; lists/context do not load Base64. SQLiteSchema opens version 20261201 directly, upgrades 20261123 in place and rebuilds unrecognized versions. See [schema preparation](Database/README.md#schema-and-lifecycle). Credentials and models are outside this database.

[Workspaces](Database/WriterWorkspaces/README.md) coordinates current filesystem source and SQL metadata. Writer-owned selection atomically binds a delegation to one workspace without moving existing messages; Storage validates persistence constraints without choosing the work from natural language.
No source body or historical file version is stored in SQLite. [Files](Files/README.md) owns generic
atomic replacement and sandbox checks. Media files remain independent of conversation deletion.
[Cache](Cache/README.md) owns temporary buffers; [Support](Support/README.md) owns reusable contracts.

## Observation and failure reporting

StorageContainer.statistics returns typed lifecycle and capacity accounting from CacheContainer.statistics, FilesContainer.statistics and DatabaseStorage.phase. Reading these values does not open files, start a database or allocate caches. The database phase is a native persistence lifecycle fact. SQLite failures and cleanup errors retain their original explicit error contracts.

Storage owns no model State declarations, path registry or JSON context exporter. Actions' Diagnostics.Storage owns field explanations and public State reflection. Durable history/media records remain repository data rather than automatically published context.
