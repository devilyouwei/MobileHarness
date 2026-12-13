# Storage tests

These tests exercise storage contracts, real temporary files and SQLite. Reopening a database and injecting failures cannot reproduce every process termination. Media import and export use explicit fixtures.

Core covers document persistence, operation admission and lifecycle. Files covers confinement and publication. Database covers repositories, schema, messages, workspaces and albums. Transient audio belongs to [Speech tests](../Actions/Speech/README.md).

## Test levels

See the [test guide](../README.md). Mixed rows include both isolated logic and real component interactions.

| Directory | Level | Tests |
| --- | --- | --- |
| Core | Unit Tests / Integration Tests | [StorageContainerTests](Core/StorageContainerTests.swift), [StorageTests](Core/StorageTests.swift) |
| Core | Integration Tests | [StorageRuntimeTests](Core/StorageRuntimeTests.swift) |
| Database | Integration Tests | [AlbumTests](Database/AlbumTests.swift), [DatabaseTableRecordTests](Database/DatabaseTableRecordTests.swift), [SQLiteDialogLifecycleTests](Database/SQLiteDialogLifecycleTests.swift), [SQLiteRecordTests](Database/SQLiteRecordTests.swift), [StorageRepositoryContractTests](Database/StorageRepositoryContractTests.swift), [StorageSchemaTests](Database/StorageSchemaTests.swift), [WorkspaceRepositoryTests](Database/WorkspaceRepositoryTests.swift) |
| Files | Integration Tests | [LocalFileStoreTests](Files/LocalFileStoreTests.swift) |

## Execution and fixtures

Run ./scripts/check.sh for the default suite. Timing and native window tests run separately. See the [execution guide](../README.md) for opt-in model, network and device checks. Record passing, failing and skipped checks separately. Fixtures establish control flow only.

[SQLiteRecordSupport](Database/SQLiteRecordSupport.swift) provides fixtures and probes for its test target.

## Directory guides

- [Core](Core/README.md)
- [Database](Database/README.md)
- [Files](Files/README.md)
