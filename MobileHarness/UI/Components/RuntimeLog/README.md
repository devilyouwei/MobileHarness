# Execution log

RuntimeLogState is an in-memory child of UIContainer. Producers submit UI-owned values through RuntimeLogWriting on the main actor. RuntimeLogView renders channel summaries, action and control results, role lifecycle, decisions and issues.

Records merge by identity. The action view uses the scheduler snapshot. Agent, decision and issue lists retain recent entries and filter them by source and outcome. Expanded records show bounded arguments, results and request evidence. Credential fields are hidden. A superseded decision is distinguishable from a model failure or a returned Boolean value.

The State tab polls its injected reader while visible. It presents current role variables and state selected by active Skills. Image sources are identified without loading their bytes. Closing the root rejects further writes and a replacement UI root gets a fresh log.
