# Camera tests

## Capture enhancements

CameraEnhancementTests runs recording preparation through CameraExecutionEndpoint with a bounded parent call and a generated open step. It checks pure settings rejection, completion and error handling for configuration and preview unloading, monotonic countdown deadlines/cancellation, domain recording stop/join/audio-release/background behavior, idempotent save, deferred album publication and image isolation. A generated four-scene MOV exercises native decoding, metadata, frame selection and actual timestamps. Static-scene and duration fixtures cover deduplication and the candidate limit. The Camera.video test projects a recording through AgentChatContextBuilder and checks the metadata, attachment identities, unsupported delivery, retained samples and close cleanup. An invalid clip fixture covers extraction failure. Native recording callbacks and metadata in domain tests are explicit fixtures, not camera/microphone acceptance. PhotographerCameraTests routes all added UI operations through the actual role/Gateway/declared-Action chain. PromptTemplateTests covers loaded aliases, task cleanup ordering and the enlarged Photography catalog budget.

Recording handoff tests exercise the production VoiceRecordingAudioHandoff with an explicit suspended native-stop receipt: microphone sample stop retains ownership, recording admission waits for release, cancellation still joins, and cleanup failure rejects admission. Recording tests assert the actual window-derived angle reaches the native port. Native audio ownership and encoded file orientation still require device acceptance.

## Related presentation and voice regressions

Island tests cover capacity, owner and revision checks, generation changes, coalesced native submissions, late state, permission failures, bounded reminder deduplication, background suspension, shutdown and navigation allowlists. Action tests cover expansion, rejection of custom geometry, task identity, Chinese labels and terminal removal.

Dual presentation covers detail expansion, collapse and completion, refusal to expand ordinary status, camera priority, background summaries, rendering receipts, spectrum updates and foreground independence from system failures. Layout checks cover equal margins, hardware clearance and bounded corner geometry. Device animation requires separate acceptance.

Integration tests parse primary and secondary content, target presentation preferences by activity, open task details and isolate system permission failures. Image registration only supplies display resources. The setPresentation catalog accepts activityID and size. Obsolete layout and animation parameters fail validation.

VoiceTests inject ASR creation and SFSpeechErrorDomain rejection failures. They check error preservation, caption sealing, return to listening, empty-turn completion and successful publication of the next utterance. These fixtures exercise control flow without live Apple speech recognition.

Six toggles and 768 idle revisions from four sources produce six listening Actions. Late busy events cannot override newer revisions. Only aggregate transitions pause and resume listening. Replacing an incarnation with the same status does not repeat a transition.

ActionsContainer tests retain in-flight work, preparation tickets and new admissions in the background, exercise native scene closure and reject execution after invalidation. Timer tests cover elapsed-time encoding, invalid dates, hardware alignment and start time across background and domain updates. Restarting listening resets the timer.

PlatformSystemStatus fixtures cover unknown, charging and low battery values, network path types, offline behavior and invalid battery readings without sampling hardware.

## Related Skill and Writer regressions

Bundled Skill catalog validation includes web-browsing/web-drawing and their dependency expansion. The full behavior fixture explicitly supplies WebCapability alongside other optional host capabilities; it does not perform native browsing or generation.

Catalog tests load each bundled Skill, collect useStates, unload and collect again. They read passive UI and platform state and use fixtures for iOS business nodes and Agent summaries. Web dependencies and ui.web registration and release run without a model or network.

Web tests parse the XML examples from Instructions.md character by character against the expanded catalog. They check aliases, parameters, calls across rounds, creation and edit identity, and prompt size. State tests cover new paths, nested Business values, mixed sources, diagnostic reason codes, shutdown, cancellation, capacity and separation of public Business from internal Runtime state.

Writer owns library access. Fixtures cover writing load failure, Assistant visibility, queries without workspace creation, open, delete, invalid targets and the agents.writer State. WriterAgentTests connect scripted models and presentation fixtures to AgentManager, Gateway and artifact storage to check background admission, streaming edits, publication and terminal reports.

Writer tests compare library, edit and read-only instructions with native tool schemas. They verify edit restoration after questions, text-only requests, answers in subsequent requests, structured receipts, linked files and isolation of Writer bindings.

Continuation tests use ArtifactService, SQLite, controlled presentation and checkpoints. They reject stale streams across sessions, cancellation and recovery. They check busy mutations, nonblocking previews, joined shutdown, abort completion, retained filesystem cleanup errors and closed admission. Tool acceptance, file persistence and delegation completion are checked separately.

Editor integration tests cover default rendering, final preview refresh, linked context, file operations, search pagination, directory moves, diffs, draft recovery, explicit rendering, publication and runtime failures. History tests verify role isolation, complete requests and outcomes after SQLite reopen, image ownership, background creation and Gateway archival. Image fixtures establish persistence behavior only.

Delegation tests cover XML Actions, foreground task preservation, event-triggered inference, FIFO ordering, duplicate messages, competing tasks, interaction ID rejection, redelivery after saturation and presentation before inference. Assistant tests check Action-only Skill declarations, task controls, identity instructions, scheduled Actions and direct Tools.

Failure tests use Gateway, SQLite and scripted providers. They reject a second delegation from a failure event or the same user input, then permit a new user request. A timeout after a successful list operation preserves the modelTransport classification, model, phase, input ID, duration and cleanup cause across SQLite reopen and UI projection.

Independent Writer tasks continue through unavailable recipients and Assistant shutdown. Tests cover single delivery, pause and resume, progress across conversations and shared FIFO ordering. Controlled speech fixtures cover continuous transcription, playback admission, recovery and capture rejection after stop.

Writer independence regressions use real Gateway/SQLite with scripted models: dropped progress reports do not retain the creative slot, and execution retirement supports successive delegations beyond the live-grant bound. Assistant fixtures cover canonical-state reconciliation before new/resumed delegations and stale terminal messages after a new run.

Writer task-Island regressions use actual Gateway direct, Island Actions/Tree/UI state and SQLite with scripted model/rendering. A rejecting Assistant does not prevent start/file-step/terminal display; unavailable presentation retains only the latest task state, old-run callbacks are ignored, and root stop joins its publisher. Component tests cover semantic priority independent of producer names, speech/status coexistence, manual collapse and new-stage expansion. No model is asked to call Island tools. These are not native animation or real-provider acceptance.

Writer failure fixtures retain exhausted attempt counts and classified causes. SQLite reopen verifies the active failed native call and unexecuted siblings have paired outcomes. Assistant notification does not redelegate or rerun generation.

## Files

- [CameraEnhancementTests.swift](CameraEnhancementTests.swift)

Shared-preview unit fixtures use synthetic bytes and an injected save probe. They cover two independent mounts observing all seven held images, shared load/unload, explicit idempotent save, original-byte retention, close clearing, and non-reused IDs after reopening. The fixtures exercise Actions-owned preview memory without native capture.

Capture fixtures construct requests from the current Camera Action declarations so that input validation and business effects use the same canonical paths as the published Node.
