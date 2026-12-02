# UI business functions

UIModule connects authorized presentation calls to UI-owned capabilities. The domain handles conversation, expressions, gaze, pose, feedback, navigation, resources and runtime displays.

## Responsibilities and relationships

This domain executes presentation requests for expressions, conversation, gaze, pose, feedback, navigation, resources and runtime state. Agents selects the operation, Gateway delivers the registered call and App injects the native capabilities and root lifetime. The foundational UI module owns pages, renderers and mutable display state. Camera, speech and Task execution have separate endpoints. All files here compile into Actions.

## Source ownership

| Owner | Responsibility |
| --- | --- |
| [RuntimePresentation](Runtime/RuntimePresentation.swift) | Validate presentation identity, deliver to root capabilities and weakly bind session endpoints. |
| [UIActions](../Support/Contracts/ActionNamespaces.swift) | Shared function namespace. |
| [UIModule](UIModule.swift) | Bind presentation, diagnostics, Bluetooth and loading capabilities. |
| [Conversation](Conversation/README.md) | Validate caption, voice and expression updates against session and producer identity. |
| [Expression](Expression/README.md) | Manage finite expression overlays, persistent base expressions and model loading and request indicators. |
| [Feedback](Feedback/README.md) | Validate cue and haptic parameters. PCM generation is independent of device playback. |
| [Navigation](Navigation/README.md) | Submit a destination and trusted call context. The endpoint admits presentation and owns the page lifetime. |
| [Pose](Pose/README.md) | Present gaze and skeleton data independently of scenes and models. |
| [Resources](Resources/README.md) | Present resource snapshots and classified results and failures. Download and model preference changes belong to their owners. |
| [Runtime](Runtime/README.md) | Present classified issues, Bluetooth status and Island content. ApplicationControl classifies issues. |
| [Support](Support/) | Shared presentation ports. |

## Functions and completion

| Module | Input | Completion |
| --- | --- | --- |
| Expression | express/setExpression take emotion. setReplyWaiting takes enabled and requestID. | express joins presentation and restoration. Base and waiting updates complete on acceptance. |
| Caption | beginReplyTurn/finishTranscript take no arguments. print/setTranscript take text. | Turn, finalization or text update accepted. |
| VoiceState | listening, hearing or processing | Status accepted. Microphone control has its own owner. |
| Gaze | Finite x/y, each from −1 to 1 | Target accepted. |
| Pose | JSON payload | Replace the skeletons. Empty people clears them. |
| HistoryPresentation | showHistory takes no arguments | Injected history endpoint completes. |
| Feedback | playCue takes cue/volume. vibrate takes style/intensity/count/intervalMS. | Cue drains or bounded haptic pulses are submitted. |
| ResourcePresentation | showResources, showResourceFailure, showResourceOperationFailure, showResourcePreferenceFailure, showProviderResult | Resource snapshot or structured presentation receipt. |
| Navigation | open takes destination | Structured receipt after navigation completes. |

Most presentation functions have a five-second budget. showResources has sixty seconds. Each declaration defines which visual transition, submission or state acceptance completes its call.

## Parameters and execution

express accepts closed, smile, happy, laugh, thinking, surprised, sad, love, angry, scared and playful. setExpression also accepts clear. A failed or cancelled express attempts restoration. ExpressionCleanupFailure preserves primary and cleanup errors.

print accepts nonempty text up to 2,000 UTF-8 bytes. setTranscript accepts up to 4,096 bytes and permits an empty transcript. beginReplyTurn and finishTranscript reject parameters. Pose payload limits are documented in [Pose](Pose/README.md).

playCue defaults to wake at volume 0.85. vibrate defaults to heavy at intensity 1, count 1 and interval 80 ms. The host checks native audio and haptic availability. Six cues and five styles are supported. Volume and intensity range from 0 to 1, count from 1 to 3 and interval from 40 to 250 ms.

Resource presentation uses a positive UInt64 generation and error text up to 2,048 bytes. Preference failure reasons are invalidSource, recognitionRequired, synthesisRequired, keywordInterruptRequired and execution. Provider receipts use requestID and an optional provider-prefixed failure code up to 64 bytes. URLs and credentials stay with the provider. Navigation supports home, settings, language, speech, vision, bluetooth and history. Recognition and synthesis map to speech.

WindowModule and WindowExecutionService provide generic window controls. UI owns presentation and WindowContentLifecycle owns domain pause, resume and close. IslandActions and IslandPresentationService validate and execute each Agent's presentation. UI owns local layout, animation, mounting, capacity, ActivityKit submission and teardown. UI.Island.setPresentation accepts compact or expanded with detail. See [Runtime](Runtime/README.md).

<a id="ui-shared-ports"></a>

## Presentation ports

[UIPresentationCapabilities](Support/UIPresentationCapabilities.swift) separates caption and expression requests. The conversation controller validates reply-caption ownership. RuntimePresentation applies the request-wait Tool directly to the root expression port, even before any caption exists. Local preparation has its own revisioned loading input. [Presentation types](../Support/Contracts/UIPresentationTypes.swift) · [Actions](../README.md) · [Function contracts](../Support/Contracts/README.md)
