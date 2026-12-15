# Listening glass orb

## Implementation plan

Replace the in-app microphone bars with a 56-point glass sphere near the bottom safe area. In UI/Conversation/ConversationView.swift observe microphone bands separately while the voice session is active, Home is visible and the scene is active. Keep the eye gesture, captions, playback, Island and existing audio contracts unchanged. In UI/Root/ApplicationRootView.swift align the log to the trailing edge during listening.

Replace UI/Components/VoiceBars.swift with VoiceOrb.swift and update the project navigator and scripts/checks/check-modelkit-boundaries.py. Map the existing smoothed bands to bounded intensity and treble values. Use SwiftUI and a small Metal color effect in Conversation/ListeningHalo.metal for curved water, shifting illumination and glass reflections. Limit scheduled motion to 30 Hz and freeze it for Reduce Motion. No new capture or audio storage.

Replace the obsolete path tests in Tests/UI/Presentation/EyeGeometryTests.swift with signal and accessibility regressions. Update the UI, Conversation, Root, Components, Presentation test and scripts READMEs. Run check.sh and build-ios.sh. Verify artwork with simulated input separately from device microphone and GPU performance acceptance.
