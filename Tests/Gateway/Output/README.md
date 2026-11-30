# Output tests

These tests exercise public routing interfaces and explicit fixtures for failure, cancellation and cleanup. Real models and devices have separate acceptance gates.

## Files

- [GatewayContainerTests.swift](GatewayContainerTests.swift)
- [MediaTransportTests.swift](MediaTransportTests.swift)
- [NativeAttachmentTests.swift](NativeAttachmentTests.swift)
- [WindowGatewayTests.swift](WindowGatewayTests.swift)

GatewayContainerTests exercises Signal endpoints, admission, pause/resume, execution forwarding and event filtering by scope, session and source. It verifies that a real Action request behind a timer receives its admission receipt before dispatch, that a second Tool returns to the caller while the first Tool remains active, and that cancellation joins cleanup. Subscription cancellation permits the current callback to acknowledge its event and closes subsequent delivery. Scheduler, resource, direct-call and result-ledger tests belong to [Actions execution](../../Actions/Execution/README.md).

Boundary coverage checks addressed and event channel UTF-8 limits, the byte limit of a single envelope, and the invocation snapshot byte ceiling with JSON escaping. A separate test fills the ordinary addressed delivery budget and verifies cleanup still has its reserve.

Channel-wide subscriptions cover multiple task scopes, unscoped events and rejection of overlapping bindings. Subscriptions receive live events only.

Vision-session tests use real Gateway and Actions endpoints with fixture camera startup and presentation. Synchronous reentry triggers cycle detection. An independent session receives skeleton and gaze Tool receipts after the original request returns. Pausing joins the session waiting for the next frame.
