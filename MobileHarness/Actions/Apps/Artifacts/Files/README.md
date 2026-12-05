# Artifact file operations

[App design](../README.md) · [Development guide](../../../AGENTS.md)

ArtifactFiles declares Artifacts.Files and binds eight instance Actions: list, read, search, edit, replace, remove, move and removeTree. It has no public State. The root App explicitly registers this child and passes the same ArtifactWorkspace adapter to both levels. Files-prefixed documentation lives in Resources/Artifacts.Files.xcstrings; [Instructions](Resources/Instructions.en.md) is scoped to Artifacts.Files.

ArtifactEditing owns draft mutations, fresh read references, file versions, streaming and cancellation cleanup. ArtifactContentParser tracks incremental lexical checkpoints. File operations use the root's existing editor identity and workspace lifetime. Validation failures preserve current content. Root savepoints, workspace-wide diff/restoration, rendering and publication remain coordinated by ArtifactService. Loading or unloading this Node changes visibility without starting or destroying a separate editing session.
