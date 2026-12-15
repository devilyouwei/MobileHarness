# Listening wave

## Implementation plan

Supersede the [glass orb](Listening-Glass-Orb.md) with a single blue and violet wave inspired by the third reference. Keep the active microphone session, scene and Home route gates in UI/Conversation/ConversationView.swift. Preserve the existing audio chain, playback, Island, eye gestures and execution log alignment. No new thinking or playback indicator.

Rename UI/Components/VoiceOrb.swift to VoiceFeedback.swift and update the Xcode navigator and scripts/checks/check-modelkit-boundaries.py. Use SwiftUI with Conversation/ListeningHalo.metal for overlapping translucent ribbons with lit edges, tapered ends and fine strands. Microphone level controls amplitude and brightness. High frequencies add detail. Keep the surface local, noninteractive and bounded. Freeze for Reduce Motion.

Update UI, Components, Conversation, Root, scripts and Presentation test READMEs. Retain signal bounds and reduced motion tests in Tests/UI/Presentation/EyeGeometryTests.swift. Render sample frames with simulated levels. Run check.sh and build-ios.sh. Live audio and sustained performance require device acceptance.
