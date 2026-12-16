# Conversation detail state disclosure

In Actions/Tree/History/Presentation/ConversationHistoryView.swift use the function catalog toggle for nonempty sampled State paths. A new detail starts collapsed, shows the path count and expands independently of the function catalog. Preserve selectable chips, ordering, accessibility and the distinct empty and unrecorded messages. This is local presentation state only. Update the Presentation README. Check both disclosure states, fallback content and independent toggling, then run scripts/check.sh and scripts/build-ios.sh.

## Validation on 2026-12-16

The detail now uses its own initially collapsed States toggle. A simulator probe rendered the disclosure with synthetic paths, the catalog open separately, an empty list and missing evidence. Tests/Actions/History/README.md records the native regression case. Full scripts/check.sh, 40 focused history tests, scripts/build-ios.sh and the final simulator app build passed. No full-app tap or VoiceOver acceptance, physical device, research regression or real-model experiment was run.
