# Local island and Live Activity

IslandState selects content for the scene overlay and the system Live Activity. Sources submit activity identity, priority, detail and live status. Detail and status are selected independently by priority and recency. System selection also checks whether a source allows Live Activity presentation.

IslandHost mounts a single scene overlay above navigation. It owns local layout, tap handling and expansion preference. Moving between pages preserves the activity and its expanded state. The host publishes its occupied frame for surrounding layout.

## Local detail layout and interaction

Tapping the compact Island expands available details. Tapping the expanded Island or swiping up collapses it. The “Hide details” accessibility action occupies no layout space. [IslandHost](IslandHost.swift) measures and renders text using the full row between the leading indicator and the trailing inset or optional thumbnail.

## Default system status

When active content leaves space for the default status, IslandStatusBar renders values supplied through the root's read-only system port. The UI owns refresh and layout. PlatformKit owns native sampling.

## System presentation

IslandSystemPresentation projects a bounded snapshot into ActivityKit. The widget renders from the shared attributes and content state. Scene hiding removes local rendering while the system activity can receive updates. Stopping the root joins cleanup. The process termination hook has a bounded wait and reports whether cleanup finished.

Built-in activity labels opt into locale resolution; free-form content and user-provided details remain verbatim. The system snapshot carries an optional language code. The WidgetKit extension resolves its own paused, stale and ended labels through its bundled catalog, using English for snapshots without a language code.

The activity ledger retains a stable activity_N reference for each native identity through updates and end retries. End is idempotent for an absent activity under the same owner and a nondecreasing revision. An end received before first presentation records a fence in the existing bounded ledger, preventing late older content from appearing. A retry after local removal can still join system reconciliation. Owner, positive revision, root availability and ledger capacity checks remain enforced; explicit remove retains its strict existing-activity contract.

## Admission and ordering

[IslandState](IslandState.swift) accepts up to eight activities. Each update checks the owner, root generation and revision. Repeating an identical current update is idempotent. A retired revision cannot bring back removed content. Thumbnail registration admits one decode at a time, with at most eight retained thumbnails and 4 MiB per input.

The compact view prefers the selected live status and falls back to the detail activity. Expanding preserves the selected detail body while the status header can change. Local expansion preferences stay with the activity ID.
