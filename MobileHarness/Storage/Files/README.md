# File and Document Storage

FilesContainer supplies confined file and document stores for settings, photos and workspaces. Each store validates its namespace and path before reading or replacing data.

## Responsibilities and interfaces

StorageFiles depends on StorageCore, Foundation and Synchronization. FilesContainer configures the settings, photos and workspaces namespaces. It exposes document(Value.self, in:name:) and file(namespace:). Callers own their business Codable types. The same container owns configuration documents, photo bytes and workspaces through separate access capabilities.

DocumentStore exposes load, refresh, invalidate, revision-checked save and replace. FileDocumentStore uses envelope version 1, an in-process lock for each file and atomic replacement. The factory, disk backend and explicit memory backend share the 64 KiB default in [DocumentStore.swift](DocumentStore.swift). Each can accept a caller-supplied byte budget. FileStore exposes bounded read, info, putIfAbsent, remove and enumeration. DiskFileStore also owns directories, space reservations and publication. MemoryFileStore serves explicitly selected memory-only use.

## Lifecycle and failures

Construction is inert. Start prepares the settings directory and excludes it from backups. Each namespace belongs to its FilesContainer, and cross-root references fail. The factory reuses backends by location and verifies backend type, capacity and protection. A root retains up to 256 file and document backends. beginClosing closes shared admission synchronously. Close waits for any synchronous file operation already started by a backend actor. Repeated close joins the same task, and retired handles reject new writes and reads.

The document cache advances after a durable write succeeds. Corruption, unknown versions and revision conflicts fail explicitly. File paths reject traversal, symbolic links and capacity violations. Publication uses a temporary file, synchronizes and closes it, then moves it without overwriting the destination. Failures retain primary and cleanup causes. The default disk budget is 32 GiB. Enumeration supports up to four cursors and 128 entries per page. Errors and explicit close release the enumerator.

ModelKit owns model files and caches. File and SQL operations have separate transaction boundaries.

[Storage](../README.md)

## Failure reporting

FilesContainer and FileAccess share the same reporter with DiskFileStore and FileDocumentStore. Factory and backend errors propagate and are reported without waiting for the consumer. Memory backends are selected explicitly.

FileStorageError conforms to Equatable and Sendable like other storage value errors. FileStore and DocumentStore remain separate protocols.

## Passive state reads

FilesContainer.statistics returns closed/file/document counts under its existing lock. It creates no directory, opens no file and changes no admission. Paths, keys and document data remain excluded. Public State formatting belongs to Actions.

## Bounded file-backed media

FileStore.importFile and fileURL support bounded local-file resources without whole-file Data. DiskFileStore rejects symbolic links/non-regular files, invalid paths, empty/oversized import sources and existing destinations. Import copies to a confined temporary file, applies data protection, validates byte count, synchronizes/closes and atomically moves without overwrite. Cancellation before publication removes the temporary copy; publication/cleanup failures remain explicit. fileURL requires a present bounded file inside the namespace; caller lifetime/disposition remains above Files. MemoryFileStore explicitly rejects these native-file operations.

## Consumer workspaces and native file witnesses

FilesContainer.workspaces is a separate opaque namespace, explicitly configured by App (defaulting to WebWorkspaces beside settings for compatible callers). Generic document CAS and disk publication apply without a project schema in Storage. DiskFileStore explicitly implements async fileURL/importFile witnesses so concrete and FileStore existential callers both reach the real disk implementation; unsupported backends retain the explicit default failure.

## Current directories

DiskFileStore.replace atomically replaces an existing file or creates it, including empty text/CSS/JS.
textFiles reads a confined directory in one actor turn, rejecting symbolic links, invalid UTF-8 and missing
directories. directoryContents additionally reports every directory below the listed root, including empty ones.
Generic fileURL permits empty files; media-specific validators still reject invalid assets.
Workspace contracts and file/index coordination belong to [Database/WriterWorkspaces](../Database/WriterWorkspaces/README.md),
not Files. Source files live at writer/workspace_N/relative-path; Files has no project, version or rendering policy.

The audioResources namespace stores device-generated mono Float32 WAV files under Resources/Audio. PersistentAudioFile reads and writes bounded UUID-named files.

Directory snapshots distinguish editable UTF-8 files from binary content. Binary entries carry their size and fingerprint so workspace text updates can retain them without decoding or rewriting them.
