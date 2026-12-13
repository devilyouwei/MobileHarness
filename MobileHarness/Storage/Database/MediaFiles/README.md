# Media Records and App Album

MediaStore coordinates file publication with the SQLite media index. Collecting an item makes it available through album queries and scoped reads.

## Responsibility and relationships

MediaRepository defines file reservations and independent album collection records. MediaStore combines injected metadata and byte stores; SQLiteMediaRepository owns the SQL adapter in StorageSQLite. StorageMedia depends on StorageCore and StorageFiles only. Actions owns photo validation, native effects and presentation; Storage never imports UI, PlatformKit or Agents.

AlbumRecord defines media metadata (MIME, dimensions, optional capture time, camera/import origin), collection time, original creation time and stable keyset cursors. MediaStore exposes capture save/read, explicit collect, importPhoto, albumPage, readAlbum and deleteAlbum. Live model reads retain their source/session/input authorization; user album reads require actual ready collection.

## Publication, collection and recovery

Camera owns temporary previews in Actions memory. An explicit save publishes the original through importPhoto with album collection intent. Uncollected live media uses the ready-file ownership contract. Web screenshot State is owned by Actions.Web. Imports reserve metadata with collection intent before publishing bytes; only ready files become visible. A crash after publication can recover pending files by matching byte size without losing import intent. Uncollected records have null collection time and remain available to authorized live model reads without appearing in the album.

Non-overwriting file publication occurs outside SQL transactions. Failed publication preserves the original error and any compensation error. The original bytes are immutable. Camera JPEG remains limited to 4 MiB; imports permit JPEG/HEIC/PNG up to 32 MiB, with format/dimension validation supplied by the caller. Raw model/history reads retain their 4 MiB bound.

## Capacity and concurrency

One StorageOperationGate serializes file/metadata combinations with 16 bounded waiters. Defaults are 32 files/128 MiB; production uses 1024 retained files/2 GiB. Reject policy never evicts. FIFO policy may evict only uncollected files, oldest first; protected collections alone exceeding admission capacity reject the new file. Failed/unavailable/deleted rows remain as evidence.

Queries return at most 40 photos, ordered by capture time (creation time when absent) and numeric stable ID descending. A cursor uses both values; deleting an earlier row cannot shift later pages as offset pagination would.

Deletion commits state=deleting before removing bytes, then commits deleted. Neither state appears in album queries or authorized history image reads. Failed cleanup is explicit; subsequent operations retry at most 128 pending deletions before proceeding. Failed cleanup can block storage operations until resolved; it cannot resurrect a deleted photo. Cleanup lists at most 128 names per operation, matches only owned capture/import/temp naming conventions and retains pending/ready resources.

Native device acceptance is tracked in [album validation](../../../../docs/validation/Album.md).

[Storage](../../README.md) · [Database](../README.md)

A deletion receipt distinguishes the logical commit from file cleanup. The visible list drops a committed deletion even if the file still requires recovery.

## Movie publication and image isolation

saveVideo accepts a regular .mov source bounded at512MiB and validated video/quicktime metadata, reserves a video row, imports the file and commits ready. It does not collect automatically. collectVideo verifies matching owner and actual byte count before album inclusion. videoURL requires either exact photos/source/session/input ownership or an existing ready album collection. discardVideo is limited to uncollected matching-owner videos and joins physical cleanup. Generic album pagination/export/deletion includes both MIME families.

The historical MediaMetadata/AlbumMediaRecord names and photo_width/photo_height/photo_origin columns are shared metadata carriers; video duration is native-asset-derived above Storage. Image reserve/import/collect and byte reads reject video; 4MiB model/history and32MiB photo-import budgets remain unchanged. Videos share1024-file/2GiB production retention and the16-waiter operation gate; collected files are never evicted. Recovery recognizes owned .mov names, pending publication and deletion, without interpreting video contents.

Preview numbering is owned by the in-memory Camera session. Explicit camera saves use generic album ownership (source=album, empty session/input), so no preview ID or camera-session association enters the media row. The independent media_N remains readable through album interfaces after cache closure. Prompt history reads only captured request logs; it has no preview-cache or saved-media lookup. Media ownership is independent of log retention.

Backend table records/operations are documented in [MediaFileRow](MediaFileRow.swift). Public contracts and workflow compile separately from the colocated GRDB implementation; consumers never import backend row types.

## media_files table

`id` allocates independent media_N identities; relative_path is unique. The row stores image/movie kind/MIME/path/byte count, generic ownership, created/captured dates, publication/deletion state/failure, and optional album date/dimensions/origin. Album and retention indexes retain their original ordering.

SQLiteMediaRepository owns reservation, publication-state changes, album inclusion/paging and pending deletion queries. Typed MediaFileRow decodes optional fields; album projection requires dimensions/origin/date and fails explicitly if a row is incomplete. File publication/cleanup remains in StorageMedia. There is no Camera preview ID allocation or preview-to-album lookup. Pending/failed/deleting states and idempotent album inclusion preserve existing compensation semantics.

## Implementation and boundaries

- [MediaFileRow.swift](MediaFileRow.swift)
- [SQLiteMediaRepository.swift](SQLiteMediaRepository.swift)

GRDB records and SQL operations compile in StorageSQLite. Public records and ports compile in their original SQL-free targets; Package.swift assigns each source exactly once. GRDB row types stay internal. Schema/index definitions and explicit CodingKeys live with the record. Repository entry points use the shared database pool; table helpers borrow the caller's transaction and never independently commit, start workers or create another pool. Connection admission, rollback and joined shutdown follow [SQLite](../README.md); see [Database relationships](../README.md) for adjacent table contracts.

Live image access checks the complete StorageOwner, including source, session and input. Historical diagnostic images come from captured request logs.
