# Diagnostic forms and results

UIDiagnosticsContainer creates the speech and audio-detection presentation states and shares the UI root's admission gate. The forms send typed requests to injected controllers. The executing owner handles capture, inference, playback and cancellation.

The synthesis form displays the actual result or failure. The debug chat view runs one check at a time and cancels page-owned work on disappearance. AudioDetectionWorkflow combines typed input and a settings section for the detection controls. The view keeps the reported measurements separate from its own refresh state.

## Sound source localization and interruption keywords

The localization button toggles capture on the Speech page. Its snapshot exposes the microphone route, spatial capture support, fallback, level and estimated direction. Actions updates measurement freshness. Leaving the page or entering the background submits a stop through the control request lane.

The interruption-keyword sheet displays one editable list across languages. It uses a typed settings request for each read, addition, rename and deletion. During a test the list is fixed. Each new match scrolls the phrase into view and briefly enlarges and highlights it, including consecutive matches of the same phrase. The test stops when the user taps Stop test, dismisses the sheet or leaves the page. Both diagnostics use a single microphone scope.

## Wake-name requests

The Speech settings editor submits read, open, begin, cancel, save, delete and close through the typed AudioDetectionState request port. Begin returns a bounded stream of progress snapshots with accepted and pending counts, speech activity, the last accepted suggestion and feedback. The editor and each run have separate identifiers. Native start and stop requests also identify the run so delayed cleanup cannot stop a replacement capture.

## Passive state observation

The owning stateSnapshot entry point reads current local business/capability values and runtime admission/work facts in the owner's isolation domain. It performs no action, acquisition or device activation. The module root composes the explicitly selected fields; unknown diagnostic coverage is not healthy evidence. Domain-specific completion and failure contracts above remain authoritative.

Diagnostic test running/stopping, audio workflow phase, support/capture/fallback and sample rate are Runtime. The audio child Business contains actual input route, signal/level, direction/angles and optional permission observations. Stable raw-value enums, units and value sets describe these fields. Reading does not refresh, alter expiry or activate capture. Business sampleAgeSeconds/signalFresh/directionFresh distinguish historical display values from current receipt/angle evidence; missing receipt/deadline remains unknown.

UIDiagnosticsContainer returns only its local admission and speech/audio indices. SpeechDiagnosticState and AudioDetectionState own independent stateSnapshot() async throws readers. Sampling the root never reads child workflow, configuration or sensory values.
