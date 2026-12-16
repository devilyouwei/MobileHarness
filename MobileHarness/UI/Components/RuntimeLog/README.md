# Execution log

RuntimeLogState is an in-memory child of UIContainer. Producers submit UI-owned values through RuntimeLogWriting on the main actor. RuntimeLogView renders channel summaries, action and control results, role lifecycle, decisions and issues.

Records merge by identity. The action view uses the scheduler snapshot. Agent, decision and issue lists retain recent entries and filter them by source and outcome. Expanded records show bounded arguments, results and request evidence. Credential fields are hidden. A superseded decision is distinguishable from a model failure or a returned Boolean value.

## State inspection

The State tab polls its injected reader every two seconds while visible. Each refresh replaces the visible rows by path. Every row expands to show the supplied JSON (up to 4,096 characters), including `null`, `""`, `[]` and `{}`, or a labelled read failure. Sorting uses the producer’s write time or the latest observed change to text, images or failure status, with path as the tie-breaker.

Expanded rows show the current sample’s images in order. Each preview decodes the supplied bytes asynchronously at up to 1,600 pixels per side and reports decode failure inline. UI never requests a capture or looks up historical media. Leaving the tab or sheet clears samples and change times. Cancellation, replacement and a newer refresh prevent stale results from restoring discarded images. Closing the root rejects further writes and a replacement UI root gets a fresh log.
