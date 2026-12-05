# Storage development guide

Applies to this directory and its descendants. Read the [repository rules](../../AGENTS.md), the [module design](README.md), and the affected storage contracts first.

## Ownership

| Location | Responsibility |
| --- | --- |
| Module root and [Support](Support/README.md) | StorageContainer, structured failures, neutral storage contracts, and shared mechanisms. |
| [Cache](Cache/README.md) | Temporary data, scopes, immutable bytes, and leases. |
| [Files](Files/README.md) | Confined paths, atomic file operations, and file lifecycle. |
| [Database](Database/README.md) | Table ownership, SQLite adapters, transactions, schema versions, and recovery. |

## Development boundaries

- Keep Storage independent. Use its public data types and injected interfaces. Storage must never import another project module, copy a peer's private data model, depend on the current screen, or interpret Agent intent.
- Change the owning table, repository, or file operation. Use one transaction for cross-table writes and the existing compensation and recovery contract for operations spanning SQLite and files. Surface commit failures, version conflicts, and partial effects.
- Validate names and paths within their owning root. Media, temporary artifacts, and database records have separate lifecycles. Keep user files, credentials, and local databases out of commits. Diagnostics read existing facts without opening a database or creating directories.

## Development SQLite schema policy

- MobileHarness is in development. When a persistence change requires a different table shape or stored representation, update the canonical schema, row types, queries, and write paths in the same change. Bump the schema version when an existing database cannot be opened under the new contract.
- Use the development reset and rebuild path for incompatible SQLite data. On the physical device used for development, validate the new schema with a fresh SQLite database. Scope a reset to that installation's development database and SQLite sidecar files.
- Prefer one current representation. Remove obsolete columns, JSON fields, dual writes, legacy decoders, migrations, fallback reads, and tests whose sole purpose is preserving a superseded development format. New compatibility code requires an explicit data-preservation requirement. Test fresh creation, reset of incompatible data, reopening the current version, and failure handling.

## Model request logs

- [ModelRequestLog](Database/ModelRequestLog/README.md) owns the diagnostic request and response for each dispatched model invocation, including follow-up rounds. Preserve the complete final request as captured, including ordered messages and roles, tool calls and results, image payloads, and request parameters. Preserve raw application-level HTTP bodies when available and identify local or partial captures explicitly. Prepared requests that never dispatch do not create request logs.
- Details and the Prompts view must derive the displayed context from the selected invocation's recorded request. Preserve message order, role, and image association in the presentation. Surface unavailable or partial context explicitly. Business history, a newly assembled prompt, and current media caches cannot supply missing diagnostic request content.
- Keep full request context and its images in the request log. Message rows hold business content and structured facts. Clearing one request log or all request logs removes the corresponding diagnostic payloads and images while preserving conversation text, business results, and structured facts. Late capture updates must never recreate a cleared log.

## Example

Workspace updates use the atomic write capability in [Files](Files/README.md) and the transaction contract of the [database file index](Database/README.md#工作区文件索引). The caller supplies an authorized target identity. Storage validates and commits the record. [Storage tests](../../Tests/Storage/README.md) use isolated databases and temporary files to cover write failures, version conflicts, and reopening.

## Public State ownership

Expose ordinary typed native results and lifecycle/accounting values only. Do not add public Agent State schemas, context paths, generic State registries or model prompt serialization. Actions Apps own all public State projection. Internal observable/native state remains with its capability owner.
