# Writer tests

The Editor and Vim hosts install Delegation and Workspace with their existing editor and Web services. The bilingual projection test decodes the provider schema, checks aliases in each layer and verifies the four finish outcomes. Scripted calls pass through authenticated direct execution. The fixtures verify task admission, question correlation, publication and render evidence without Shell rounds.

WriterAgentTests and WriterVimBackendTests capture the installed catalog and both ActionsContainer.executionPorts through AgentActionPorts. The scripted Vim workflow verifies that three visible files appear together in the next control request. The opt-in `writerLiveCSSAndJSSplitComparison` case uses the existing `MH_SMOKE_API_URL`, `MH_SMOKE_API_KEY` and `MH_SMOKE_MODEL` provider configuration with `MH_WRITER_SPLIT_SMOKE=1`. It records a synthetic CSS/JS delegation in a temporary directory and checks the system message following the split.

Tests for the Agent lifecycle, role and evaluation capabilities of this directory. Tests verify observable behavior, failures, cancellation and cleanup through real interfaces and explicit stand-ins; real-model and device cases keep explicit gates.

Control request captures verify a stable bilingual policy, separate Entry and editing guidance, ordered revisions in the dynamic task section, late updates before finish and expiration of older User inputs under both window limits. SQLite recovery tests check repeated revisions after clearing request logs.

## File ownership

- [WriterAgentTests.swift](WriterAgentTests.swift) covers live workspace activity, terminal markers, inherited selection, repeated entry, request ownership, Writer lifecycle behavior and the app runtime's backend default and overrides.

[WriterEvaluationRunnerTests.swift](WriterEvaluationRunnerTests.swift) owns deterministic regressions of the communication helpers and a single-model, single-task smoke of at most eight requests (off by default). The optional `MH_WORKFLOW_GUIDE_SMOKE=1` case exercises literal replacement with angle brackets and an ampersand through the native editing tools. Multi-case and multi-model comparisons belong to experiments.

[WriterWorkflowTests.swift](WriterWorkflowTests.swift) uses a scripted model to verify the control and content flows, recovery, cancellation, commit, tool pairing and isolated history across workspace switches. It keeps the AppWorkflowTests compilation boundary and installs production declarations with that target's WorkflowCatalogFixture. Cancellation waits have deadlines and join the task's terminal state, and initialization failures cannot loop forever.

[WriterCommunicationFixture.swift](WriterCommunicationFixture.swift) owns the temporary workspaces and hosts needed by the single delegate smoke and the native rendering and schema regressions; it provides no batch model evaluation entry point.

[WriterVimBackendTests.swift](WriterVimBackendTests.swift) compiles in the separate `VimTests` target. It runs the Writer workflow cases from [writer-workflow-cases.json](../../../experiments/writer/datasets/writer-workflow-cases.json) — diagram, multifile, partial-resume, file-operations, markdown and javascript-repair — with WriterAgent on the Vim backend, a real ArtifactService, VimService, ActionsContainer and Gateway, and a scripted control model. The script reads the sampled Vim context of each request for fresh references and tree revisions, and fails if an editing request does not carry exactly one context observation. A further case makes twenty file switches and jumps. Render results come from a stand-in that reports `errors` for scripts containing `throw new Error`; this is not WebKit or native UI acceptance.

WriterTestRequester is a test-only requester: it only sends by protocol and returns the delivery receipt, writes no message records and never re-reads results; Writer records the received request as the receiver. Reports are fire-and-forget, and lost reports are not resent.

Repair regressions include a scripted control loop that alternates two edits, observes a refusal before the replay can execute, and completes a different repair. Sequence tests cover explicit no-net-change and three-state loops.

WriterVimBackendTests exercises rejected Ex commands through the real Vim backend, including a repeated command after reading, correction with insert and the three-failure limit for alternating errors.

The Vim repair fixture reads two files and uses the earlier read reference after a rejected command. It verifies published UTF-8 text and SQLite tool outcomes.
