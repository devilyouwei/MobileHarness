# Conversational Avatar app

[Development guide](../../AGENTS.md)

This directory owns [UIFeedbackTypes](UIFeedbackTypes.swift), [UIPresentationTypes](UIPresentationTypes.swift). These public contracts compile in FunctionContracts.

## Public interface and ownership

AvatarActionApp is the only public Node for this App. Its annotated instance methods expose direct `Avatar.member` addresses. Loading `Avatar` exposes its direct Actions and States, with no intermediate module. Private implementation services receive the same injected business/native owners and retain their original resource, cancellation and cleanup responsibilities. They publish no second Node or declaration catalog.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[AvatarActionApp]
    Host[Composition] -->|Injected existing owners| App
    App --> Native[Foundation capability ports]
```

## Internal flow

```mermaid
flowchart TD
    Entry[App instance] --> Metadata[Annotated Actions and States]
    Metadata --> Commands[Ordinary command services]
    Metadata --> Observations[Ordinary observation services]
    Commands --> Owners[App-owned business services]
    Observations --> Owners
    Metadata --> Context[Shared tree and context reflection]
```

## Published members

Actions: `Avatar.playCue`, `Avatar.vibrate`, `Avatar.moveEyes`, `Avatar.beginReplyTurn`, `Avatar.setTranscript`, `Avatar.finishTranscript`, `Avatar.print`, `Avatar.setVoiceState`.

States: `Avatar.conversation`.

[Resources](Resources/) contains the single Avatar.xcstrings catalog with root member keys. [Instructions](Resources/Instructions.en.md) contains the combined workflows. No startup loading policy is declared by this App. State readers observe existing owners and never activate native services for reflection. Host binding omits unavailable capabilities.

## Source layout

[Presentation](Presentation/) — Presentation adapters bind conversation state, feedback and microphone levels to UI.

All Swift files live directly in this App directory. AvatarActionApp.swift owns self-description and binding. Files ending in Commands.swift implement grouped business operations; files ending in Readings.swift implement observations and their reflected value types. Other source files retain the business services, native adapters, resources and algorithms named below. Implementation grouping does not create model-visible path components.

## Business contracts

### Responsibility and interfaces

Avatar owns captions, voice indicators, gaze and user feedback. It does not own expressions, recording, recognition, audio synthesis or camera processing. [Expression](../Expression/README.md) is independently loadable. The host injects presentation ports and manages the live voice/camera connections.

```mermaid
flowchart LR
    Caller[Authorized caller] --> App[Avatar app]
    Host[Composition] -->|narrow ports| App
    App --> GUI[Foundation UI]
    App --> Feedback[Native feedback port]
```

### Internal flow

```mermaid
flowchart TD
    Entry[AvatarActionApp] --> Commands[Caption / VoiceState / Gaze / Feedback]
    Commands --> Adapter[AvatarPresentation]
    Adapter --> Voice[Injected voice connection]
    Adapter --> Eyes[Injected gaze operation]
    Adapter --> Native[Weak feedback port]
```

[Conversation](#conversation-implementation) owns caption append/replacement, turn fences, voice indicators and trusted microphone spectrum delivery. [Gaze](GazeControlCommands.swift) validates a normalized target. [Feedback](#feedback-implementation) owns bounded cue and haptic requests. [AvatarPresentationCapabilities](AvatarPresentationCapabilities.swift) defines the update interface implemented by [AvatarPresentation](Presentation/AvatarPresentation.swift). [Resources](Resources) owns localized atomic descriptions. [Instructions](Resources/Instructions.en.md) teaches combinations.

### Lifecycle and failures

RuntimePresentation in Composition supplies weak connection getters. Missing endpoints throw scopeClosed for effectful operations. Observation output is delivered only while a voice connection exists. Caption retirement, sequence/generation checks and native completion remain owned by the presentation endpoint. Feedback validates ranges before effects and completes on cue drain or pulse submission. No app startup-loading or residency policy is defined here.

### Public State observations

Avatar.conversation projects voice/reply activity, readiness and queue counts from retained native conversation values. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.

### Conversation implementation

AvatarActionApp delegates its caption and voice indicator Actions to CaptionControl and VoiceIndicator, which use the injected AvatarPresentationCapability. ConversationPresentationController applies conversation updates to the active UI session. It checks the presentation token, turn and sequence before forwarding each update. Transcript and voice-state calls also match the recognition turn held by Speech. Reply playback checks cancelled turns independently of caption ownership.

Agents authorizes calls before Gateway admission. Actions owns execution and UI owns the rendered state.

| File | Responsibility |
| --- | --- |
| [CaptionControlCommands.swift](CaptionControlCommands.swift) | Validate caption arguments and invoke the presentation port. |
| [ConversationPresentation.swift](Presentation/ConversationPresentation.swift) | Track recognition and reply identities and reject stale or cancelled updates. |
| [ConversationPresentationController.swift](Presentation/ConversationPresentationController.swift) | Deliver accepted text and voice state and join expression acknowledgments. |
| [VoicePresentationHandling.swift](../Speech/VoicePresentationHandling.swift) | Declare the session presentation interface. |
| [VoiceIndicatorCommands.swift](VoiceIndicatorCommands.swift) | Validate voice status and submit it for display. |

SpeechPerception replaces or finalizes the user transcript. ASR and typed home input can update the user slot while Assistant continues appending to the current reply. A beginReplyTurn for a different user turn retires the previous reply and clears its slot. The UI keeps the latest 32 retired reply turn IDs to fence a delayed begin. Reply fragments also require the active caption owner.

Assistant establishes its reply identity with beginReplyTurn. The source sequence ledger admits up to 32 producers. Future updates must match the current turn, source, request and group. A continuation in the same user turn retains the text already displayed. Caption retirement leaves admitted playback under its execution owner. Recognition restart resets the recognition fence.

Caption ownership is independent of model preparation and Assistant inference activity.

### Feedback implementation

AvatarActionApp delegates feedback to FeedbackControl, which validates the requested tone, volume or haptic pulse and invokes the injected port. A tone completes after playback drains. Haptic completion records pulse submission.

FeedbackTone caches six mono Float PCM waveforms at 48 kHz. It scales the immutable samples for each request. The native playback owner controls the device and its audio session.
