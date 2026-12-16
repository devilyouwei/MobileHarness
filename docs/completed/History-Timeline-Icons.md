# Conversation timeline icon alignment

In Actions/Tree/History/Presentation/ConversationHistoryView.swift center each Assistant request icon and disclosure chevron against the full text stack, for both user and ReACT rows. Remove the chevron offset. Preserve typography, wrapping, insets, badges and navigation. Update the Presentation README and Tests/Actions/History regression instructions. Verify short and multiline layouts and run scripts/check.sh and scripts/build-ios.sh.

## Validation on 2026-12-16

The row now uses centered alignment and no chevron offset. An iPhone 17 Pro simulator probe rendered the request layout with synthetic user and ReACT turns at Large and XX Large text sizes. Both icons followed the vertical center of short and wrapped content. All 40 focused history tests and five simulator builds passed. The full check passed its 28 script tests and was queued for SwiftPM when recorded. No physical device acceptance, research regression or real-model experiment was run.
