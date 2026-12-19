# Media Records and App Album

MediaStore publishes originals for the App album and coordinates file recovery with SQLite.

## Responsibility and relationships

MediaRepository defines reservations, publication, album paging and deletion. MediaStore combines injected metadata and byte stores. SQLiteMediaRepository owns SQL in StorageSQLite. StorageMedia depends on StorageCore and StorageFiles. Actions owns camera previews, validation, native effects and presentation.

AlbumRecord describes MIME type, dimensions, optional capture time, camera or import origin, album date, original creation time and stable paging cursors. MediaStore exposes importPhoto, saveVideo, albumPage, readAlbum, isAlbumVideo, videoURL and deleteAlbum.

## Publication, collection and recovery

Camera retains temporary photos and sampled movie frames in memory and owns one temporary movie file. Only explicit import or save reserves a media_N row. The reservation records album intent before writing bytes. Only ready album rows are visible. Recovery can finish a pending publication after verifying the file size. Legacy uncollected files remain outside the album and can be reclaimed. No source, session, input or preview ID authorizes media access.

Non-overwriting file publication occurs outside SQL transactions. Failed publication preserves the original error and any compensation error. Photos up to 32 MiB use importPhoto. Callers validate format and dimensions. Originals are immutable.

## Capacity and concurrency

One StorageOperationGate serializes file/metadata combinations with 16 bounded waiters. Defaults are 32 files/128 MiB; production uses 1024 retained files/2 GiB. Reject policy never evicts. FIFO policy may evict only uncollected files, oldest first; protected collections alone exceeding admission capacity reject the new file. Failed/unavailable/deleted rows remain as evidence.

Queries return at most 40 items, ordered by capture time (creation time when absent) and numeric stable ID descending. A cursor uses both values; deleting an earlier row cannot shift later pages as offset pagination would.

Deletion commits state=deleting before removing bytes, then commits deleted. Neither state appears in album queries or reads. Failed cleanup is explicit; subsequent operations retry at most 128 pending deletions before proceeding. Failed cleanup can block storage operations until resolved; it cannot resurrect a deleted photo. Cleanup lists at most 128 names per operation, matches only owned capture/import/temp naming conventions and retains pending/ready resources.

Native device acceptance is tracked in [album validation](../../../../docs/validation/Album.md).

[Storage](../../README.md) · [Database](../README.md)

A deletion receipt distinguishes the logical commit from file cleanup. The visible list drops a committed deletion even if the file still requires recovery.

## Movie publication and image isolation

saveVideo accepts a regular QuickTime movie up to 512 MiB. Publication commits a ready album item after verifying byte count. videoURL validates the album record and returns a bounded local file URL. readAlbum rejects videos. Both media types share paging, deletion, recovery and capacity. Duration is derived from the asset above Storage.

Prompt history reads captured request logs independently of the Camera cache and album. Album ownership and retention are independent of log deletion.

Backend table records/operations are documented in [MediaFileRow](MediaFileRow.swift). Public contracts and workflow compile separately from the colocated GRDB implementation; consumers never import backend row types.

## media_files table

`id` allocates independent media_N identities; relative_path is unique. The row stores image/movie kind/MIME/path/byte count, created/captured dates, publication/deletion state/failure, and optional album date/dimensions/origin. Album and retention indexes retain their original ordering.

SQLiteMediaRepository owns reservation, publication-state changes, album paging and pending deletion queries. Typed MediaFileRow decodes optional fields; album projection requires dimensions/origin/date and fails explicitly if a row is incomplete. File publication/cleanup remains in StorageMedia. There is no Camera preview ID allocation or preview-to-album lookup. Pending/failed/deleting states and album intent preserve existing compensation semantics.

## Implementation and boundaries

- [MediaFileRow.swift](MediaFileRow.swift)
- [SQLiteMediaRepository.swift](SQLiteMediaRepository.swift)

GRDB records and SQL operations compile in StorageSQLite. Public records and ports compile in their original SQL-free targets; Package.swift assigns each source exactly once. GRDB row types stay internal. Schema/index definitions and explicit CodingKeys live with the record. Repository entry points use the shared database pool; table helpers borrow the caller's transaction and never independently commit, start workers or create another pool. Connection admission, rollback and joined shutdown follow [SQLite](../README.md); see [Database relationships](../README.md) for adjacent table contracts.
