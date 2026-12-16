# Conversation detail context rows

In Actions/Tree/History/Presentation/ConversationHistoryView.swift place States and Function Catalog in matching disclosure rows. Use the same icon column, title styling and minimum height, with counts directly before aligned chevrons. Remove the redundant Actions and Tools label and its unused UI/Shared localization. Keep expansion independent and preserve accessibility, missing data, catalog diagnostics and selectable paths. Update the History Presentation README and the Tests/Actions/History native regression. Verify simulator layout, scripts/check.sh and scripts/build-ios.sh.

## Validation on 2026-12-16

The two matching headers now toggle independently. An iPhone 17 Pro simulator probe with sample counts verified the collapsed rows and each expanded state. All five simulator schemes built and 40 history tests passed. The initial engineering phase failed two Assistant message assertions and one prompt resource test. All three passed individually after the concurrent rebuild. The serial phase remained queued at the time of recording. No physical device, research-tool or real-model checks were run.
