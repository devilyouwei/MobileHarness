# Voice album window verification

December 2, 2026. The [requirement](../requirements/product/Voice-Album-Window.md) covers the separate Home window and spoken media selection.

## Engineering tests

Four targeted Swift tests passed. They cover the Assistant Skill's seven Album bindings, type-filtered pages with stable media IDs, cursor mismatch, unsupported search, singleton focus independently of Camera, photo presentation acknowledgment and cancellation of a stale selection. The first compilation of the new SQLite test fixture selected an asynchronous overload. The fixture now uses the concrete synchronous repository method. A subsequent album-wide run passed 16 tests across UI and integration targets, including existing navigation, native image formats, media retention and deletion.

The repository check stopped at the documentation check for Actions/Speech/Support. The full test suite did not run through that script. The album tests ran through SwiftPM separately.

## Build

All five iOS Simulator schemes passed through build-ios.sh. Verification of the built App passed for Agent and Skill resources, Actions translations, Live Activity and bilingual resources.

## Native playback

An isolated application on an iPhone 17 Pro iOS 27 simulator mounted the production WindowHost and AlbumWindowView. It opened the Album, supplied a synthetic photo and waited for detail view acknowledgment, then supplied a five-second local MOV. The probe observed AVPlayer playing, paused it, confirmed paused status, resumed it, then returned to the grid and verified the same window ID. The probe supplied media directly to the browser. It used neither user media nor a microphone.

Physical-device acoustic interaction and model selection from live speech remain untested. Research tool regressions and real-model experiments were not run.

## Home window entry

After removal of the Home shortcut, an iOS Simulator XCTest launched the production interface in English, dismissed onboarding if present and confirmed the Settings button was hittable. Neither the former `home.album` identifier nor a button labeled “Album” was present on Home. Opening Settings exposed the separate `settings.user.album` button. The UI test and all 16 album-related Swift tests passed. The full engineering check stopped on missing directory documentation under Actions/Speech and Agents.

Device installation and launch succeeded on an iPhone 17 Pro. Its installed application inventory reported version 0.1.0, build 2026120205.
