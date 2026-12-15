# Conversation — Home presentation

UIHomeContainer owns the persistent Face, subtitles, home notices and finite expression effects. Views draw the supplied conversation state and submit interaction through typed ports.

## Responsibilities and interfaces

UIHomeContainer creates ConversationState, HomeNoticeState, HomeEffectsWorkflow and ConversationExpressionPresentation. It exposes ConversationPresenting, HomeEffectsPresenting and ExpressionPresenting to production callers. Callers supply values validated for their session and round. This directory owns native face rendering, consumes caption, spectrum and overlay components, and returns user intents and renderer acknowledgments.

| File | Responsibility |
| --- | --- |
| UIHomeContainer.swift | Child composition, root admission, invalidation and stop |
| ConversationState.swift | Conversation values, caption geometry, presentation protocols and expression transactions |
| ConversationView.swift | Home and launch surfaces with separate spectrum, expression and caption observation |
| HomeNoticeState.swift | Single application notice, deduplication and expiry |
| HomeEffectsWorkflow.swift | Reply caption opacity |

Root hosts the [runtime log](../Components/RuntimeLog/README.md), navigation, background gradient and transient toast. HomeNoticeState assigns a new toast_N reference to each presentation; runtime issues keep their own identity for deduplication and native dismissal. The home surface reads production state. [UI root](../README.md) · [Native components](../Components/README.md)

## Captions, expression and interaction

A successful half-second LongPressGesture submits one listening toggle. Accessibility activation uses the same port. Short taps, double taps, release and view exit submit no press request. A zero-distance drag updates local press feedback and the normalized light origin. The listening workflow owns the startup cue. A stop intent can interrupt a reply.

SpeechPerception starts the user caption on the first accepted transcript event for a new utterance. Home text starts it when the typed request receipt is accepted. The current Assistant reply can continue appending alongside the new transcript, including after ASR finalization. When Assistant dispatches a request for a different user turn, beginReplyCaption clears the old reply and transfers ownership. Continuation requests in the same turn retain the reply. Superseded reply fragments cannot refill the cleared slot. Voice shutdown and root invalidation clear both captions.

ConversationCaptionLayout keeps the user caption above the eyes and the reply below with at least 24 points between their bounded regions. Components retain the most recent 320 complete Characters and animate text and opacity. Both caption renderers fence fades by root generation. The expanded Island owns the task goal. The listening wave and Island playback meter may be visible together. inputQueue projects queued and classifying counts. Assistant publishes Decision results to the generic Island.

## Waiting, notices and lifecycle

Assistant starts the request indicator before model inference and releases it on the provider completion event, failure or cancellation. Downstream speech and caption work can continue. The root expression port tracks the request ID independently of caption text, playback and microphone state. A separate revisioned input represents local model preparation. The eye-size layers animate while either reason is active and use static asymmetric sizes with Reduce Motion. A finite expression can change the eye pose while the request animation continues. Root invalidation clears both reasons.

HomeNoticeState owns one expiring notice for the whole app. Classified failures retain diagnostic identity and deduplication. Settings confirmations and other transient messages use the same slot. Replacement cancels the previous expiry. The root displays the notice above the bottom safe area across navigation and sheets. Captions continue independently. Full diagnostics remain in the log.

Root admission and generation tokens reject stale or unavailable updates. Capability owners validate session and round. Invalidation releases expression waiters and clears live state. Stop joins outstanding expiry work. Physical-device animation, foreground behavior, persistence and device-state acceptance require their own evidence.

## Preparation and loading

HomeModelPreparation is independent of voicePhase. UIHomeContainer admits preparation updates during its lifetime and clears them on invalidation or stop. An unavailable model disables new interaction while an active session can still stop. The launch placeholder displays closed eyes. Checking leaves existing content visible. Preparing displays the native Companion loading expression without loading text. Failed preparation exposes a retry button. The home surface offers no manual cancel control.

ExpressionPresenting.setLoading accepts a revision and returns applied, superseded or rejected. A skipped revision still advances the watermark. Conflicting requests at the same revision and stopped roots reject. A late start after preparation ends is superseded. Actual preparation can cover the sleeping or active face. It cancels active finite expression acknowledgments, retains the base expression and rejects new performances as busy until loading ends. Request-wait decoration permits finite expressions.

## Direct container contract and inputs

UI-owned typed request/reply ports have one consumer and at most 64 outstanding requests including accepted work. Execution completion has a separate acknowledgment. Cancellation, consumer exit, root invalidation and late replies are generation-fenced. [Overall design](../../README.md)

UIHomeContainer exposes HomeInput for text and listeningRequests for voice controls. The latter accepts submitControl and has one outstanding slot independent of text processing. Both follow root availability, generation and stop rules. Composition supplies each port to its responsible consumer.

## Expression state projection

ConversationExpressionPresentation owns the base expression, a stack of at most nine overlays and one transition waiter. Each overlay records the effect's owner and expression. A lexical descendant may overlay its parent's expression after the previous transition finishes. An unrelated owner receives busy. A matching end removes the top overlay and restores its parent, or the latest base when the stack empties. A stale end cannot clear the current overlay. Invalidation and loading takeover release outstanding renderer waits.

The ui.home.expression reader reports the effective target, base, active owner, renderer availability, loading and transition state. Renderer completion requires the matching acknowledgment. UIHomeContainer indexes the expression reader and reports home interaction facts. Admission and renderer availability remain runtime facts. voicePhase describes user interaction. The root Island owns Bluetooth, task and voice summaries. ConversationVoiceFeedback mounts the noninteractive [VoiceFeedback](../Components/VoiceFeedback.swift) only for an active voice session on the visible Home route in an active scene. Its center sits 38 points above the lower layout edge. Only microphone measurements drive the wave amplitude and highlights. The system voice accessory uses a status icon.

<a id="眼睛与光源"></a>

## Native face, eyes and light

NativeCompanionSurface, EyeGeometry, ListeningMotion, MetalHaloRenderer and ListeningHalo.metal belong to this directory. The UI SwiftPM target processes the shader. UIHomeContainer owns HomeInput.

Every expression uses eight clockwise cubic segments with corresponding control points. Eye width, spacing and height use 21%, 19% and 25% of face width respectively. The camera supplies normalized eyeGaze. Changes in gaze or face width update a bounded position layer. Perception owns smoothing.

Paths, shadows and transforms interpolate from their current presentation values. Typical transitions last 650 ms, wake takes 180 ms and close takes 460 ms. Blink and breath use independent animations, begin after waking and stop during sleep, invalidation or window removal. Reduce Motion simplifies repetition. Replacement or renderer loss terminates the matching wait without reporting success.

ListeningLightOrigin clamps normalized coordinates, with a per-axis fallback for nonfinite input. ListeningMotion captures origin and start at a new listening generation. The eyes and halo share a submission time. Moving the light during steady listening leaves the active wave in place.

## Metal halo

Pipeline preparation runs off the main actor. One full-screen triangle draws the wavefront, tail and edge light. Initial opacity is at least 0.85. Entry and exit take 320 ms, expansion about 720 ms and stabilization about 1.05 seconds. Reduce Motion retains a static field with simplified transitions.

A dedicated thread owns CAMetalDisplayLink, one latest snapshot, at most one coalesced wake and up to three in-flight GPU commands. Saturation skips a display opportunity. Transitions request the screen refresh rate, steady motion requests 60 Hz and idle renderers pause. The renderer requests a new rate only when it changes. Thread handle and exit state are lock-protected under the same restricted unchecked Sendable pattern used by Camera. Shutdown closes admission, unregisters the display link on its thread, stops the run loop and joins GPU completion off the main thread. Frame, scale or drawable size changes update layout without implicit animation. The listening wave uses a separate SwiftUI shader function in the same Metal library and shares no draw state with the halo.

An injected callback reports the first pipeline or GPU failure and latches that renderer closed. A fresh renderer can accept work. Eye transitions keep their own acknowledgments. Unchanged motion, dimensions or visibility leave the thread asleep.

Loading eyes retain the open-eye path topology. Separate Core Animation parent layers alternate scale between 1.12 and 0.68 over 1.2 seconds while position and brightness stay steady. Reduce Motion uses static asymmetric eyes. Completion, window removal, backgrounding and teardown remove the loop and reset scale. This animation uses the native layers independently of the Metal halo and listening state.
