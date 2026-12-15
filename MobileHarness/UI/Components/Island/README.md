# Local island and Live Activity

IslandState selects content for the scene overlay and the system Live Activity. Sources submit activity identity, priority, detail and live status. Detail and status are selected independently by priority and recency. System selection also checks whether a source allows Live Activity presentation.

IslandHost mounts a single scene overlay above navigation. It owns local layout, tap handling and expansion preference. Moving between pages preserves the activity and its expanded state. The host publishes its occupied frame for surrounding layout.

## Local detail layout and interaction

Tapping the compact Island expands available details. Tapping the expanded Island or swiping up collapses it. The “Hide details” accessibility action occupies no layout space. [IslandHost](IslandHost.swift) measures and renders text using the full row between the leading indicator and the trailing inset or optional thumbnail.

### Expanded background

IslandState.backgroundStyle defaults to `.gradientGlass`. Set it to `.black` for a solid local surface. Compact mode and Reduce Transparency always use black. Changing the preference updates the local renderer while leaving activity identities, expansion and system snapshots intact.

IslandHost clips a dark system blur to the same continuous corners as the shell. The black band covers at least the expanded header and 35 percent of the height. Below it a black gradient fades to 10 percent over the material, exposing the underlying colors and a half-point rim. A solid cover moves between opaque and clear with the shell animator. Interrupted transitions resume from the visible opacity. Expanded handoffs keep the same blur view. Reduce Motion leaves the blur at full opacity and fades only foreground content and the cover.

## Default system status

When active content leaves space for the default status, IslandStatusBar renders values supplied through the root's read-only system port. The UI owns refresh and layout. PlatformKit owns native sampling.

## System presentation

IslandSystemPresentation projects a bounded snapshot into ActivityKit. The widget renders from the shared attributes and content state. Scene hiding removes local rendering while the system activity can receive updates. Stopping the root joins cleanup. The process termination hook has a bounded wait and reports whether cleanup finished.

Built-in activity labels opt into locale resolution; free-form content and user-provided details remain verbatim. The system snapshot carries an optional language code. The WidgetKit extension resolves its own paused, stale and ended labels through its bundled catalog, using English for snapshots without a language code.

The activity ledger retains a stable activity_N reference for each native identity through updates and end retries. End is idempotent for an absent activity under the same owner and a nondecreasing revision. An end received before first presentation records a fence in the existing bounded ledger, preventing late older content from appearing. A retry after local removal can still join system reconciliation. Owner, positive revision, root availability and ledger capacity checks remain enforced; explicit remove retains its strict existing-activity contract.

## Admission and ordering

[IslandState](IslandState.swift) accepts up to eight activities. Each update checks the owner, root generation and revision. Repeating an identical current update is idempotent. A retired revision cannot bring back removed content. Thumbnail registration admits one decode at a time, with at most eight retained thumbnails and 4 MiB per input.

The compact view prefers the selected live status and falls back to the detail activity. Expanding preserves the selected detail body while the status header can change. Local expansion preferences stay with the activity ID.

## Loading and handoff

IslandContent.loading accepts a title for accessibility, an optional SF Symbol and optional detail text. A nonempty detail opens the Island. Both renderers place loading on the left, including for producers that supplied it as the secondary indicator. The compact icon moves to the right and the expanded icon sits beside the text. Reduce Motion uses a static ellipsis. A loading detail takes the header over lower or equal priority status. Higher priority status keeps its slot. Home can supply a local waiting label without consuming a producer slot or creating a Live Activity.

When a mounted expanded activity ends without an expanded successor, IslandState keeps one pending collapse for 220 ms. IslandHost retains the rendered shell and disables interaction during this gap. The ledger, thumbnails and system snapshot update immediately. A new expanded detail cancels the collapse and replaces the body in place. Expiry renders the latest compact state or closes the overlay. Manual collapse and scene detachment bypass the delay.
