# History tests

Test function contracts and execution through production interfaces and explicit stand-ins. Cover observable behavior, failure, cancellation and cleanup. Real-model and device tests require explicit opt-in.

## Files

- [HistoryToolTests.swift](HistoryToolTests.swift)

## Conversation detail disclosure

Open an Assistant request with multiple recorded State paths and a function catalog. Check that States initially shows its count and a right chevron with no chips. Tap the row and verify the recorded paths appear in order, wrap and remain selectable. Check that both collapsed rows have equal height and aligned icons, titles and chevrons, with counts next to each chevron. Tap Function Catalog directly without a separate Actions and Tools row, then collapse States and verify the catalog stays open. Reopen the detail and check that States starts collapsed again. With VoiceOver, check that the disclosure announces its current value.

For an empty list expect None. For missing State evidence expect Not recorded. Neither fallback should expose a disclosure button.

## Timeline alignment

Open an Assistant conversation with user and ReACT requests. Compare rows with short and wrapped summaries at standard and large text sizes. Check that the icon and chevron share the midpoint between row separators, the text remains leading aligned and tapping the row opens its request.
