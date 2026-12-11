# Artifact file operations

[App design](../README.md) · [Development guide](../../../AGENTS.md)

ArtifactFiles declares Editor.Files and binds applyEdits, closeFile, createFile, deleteFile, deleteTree, findText, listFiles, moveFile, openFile, prepareEdit, replaceText, viewLines. It has no public State. The root App explicitly registers this child and passes the same ArtifactWorkspace adapter to both levels. Files-prefixed documentation lives in Resources/Editor.Files.xcstrings; [Instructions](Resources/Instructions.en.md) is scoped to Editor.Files.

ArtifactEditing owns draft mutations, fresh read references, file versions, streaming and cancellation cleanup. ArtifactContentParser tracks incremental lexical checkpoints. File operations use the root's existing editor identity and workspace lifetime. Validation failures preserve current content. Root savepoints, workspace-wide diff/restoration, rendering and publication remain coordinated by ArtifactService. Loading or unloading this Node changes visibility without starting or destroying a separate editing session.

Opening a file activates its session-local buffer. Viewing lines returns a bounded selection and fresh reference. Apply edits validates every original range and builds the candidate draft before persistence. Conflicting and overlapping ranges fail as one batch.

`findText` takes `type`: `content` (default) or `filename`, a case-insensitive glob over file names (full paths when it holds `/`) returning `path` and `bytes` per match with the same `nextOffset` paging.
