# Database tests

## Album contracts

The tests cover legacy database removal, album collection, retention protection, paging, deletion cleanup, import bytes and permission failures. Physical-device acceptance is tracked separately.

The Photography completion fixture uses the localized wording “App相册”. It and the Assistant Controls.md fixture exercise separate success examples and verify that unrelated Tasks remain active.

## File ownership

- [AlbumTests.swift](AlbumTests.swift)
- [DatabaseTableRecordTests.swift](DatabaseTableRecordTests.swift)
- [SQLiteDialogLifecycleTests.swift](SQLiteDialogLifecycleTests.swift)
- [SQLiteRecordSupport.swift](SQLiteRecordSupport.swift)
- [SQLiteRecordTests.swift](SQLiteRecordTests.swift) covers record persistence and the Assistant timeline projection of action results through paged and detail reads.
- [StorageRepositoryContractTests.swift](StorageRepositoryContractTests.swift)
- [StorageSchemaTests.swift](StorageSchemaTests.swift) owns the direct-store history workflow fixture used to verify that a conversation detail can retrieve its logged image.
- [WorkspaceRepositoryTests.swift](WorkspaceRepositoryTests.swift) checks content timestamps and Writer list paging after an older workspace changes.

DatabaseTableRecordTests verifies that Writer terminal records go only to writer_executions and that cleanup can finish after a permission-retirement failure is recorded as cleanup_failed.

Failed Writer history is checked against a temporary SQLite database for empty edits, render diagnostics and a host refusal.
