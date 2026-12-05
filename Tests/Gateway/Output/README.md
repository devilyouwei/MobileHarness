# Output tests

These tests exercise public routing interfaces and explicit fixtures for failure, cancellation and cleanup. Real models and devices have separate acceptance gates.

## Files

- [GatewayContainerTests.swift](GatewayContainerTests.swift)
- [MediaTransportTests.swift](MediaTransportTests.swift)
- [NativeAttachmentTests.swift](NativeAttachmentTests.swift)
- [WindowGatewayTests.swift](WindowGatewayTests.swift)

GatewayContainerTests exercises peer Signal endpoints, admission, pause/resume and event filtering by scope, session and source. Direct execution, correlated receipts, retries and owner retirement are covered in [AgentExecutionBoundaryTests.swift](../../Actions/Execution/AgentExecutionBoundaryTests.swift). The production binding case verifies that Gateway registers no Actions endpoint. Scheduler, resource and result-ledger behavior belong to [Actions execution](../../Actions/Execution/README.md).

Boundary coverage checks addressed and event channel UTF-8 limits, the byte limit of a single envelope, and the invocation snapshot byte ceiling with JSON escaping. A separate test fills the ordinary addressed delivery budget and verifies cleanup still has its reserve.

Channel-wide subscriptions cover multiple task scopes, unscoped events and rejection of overlapping bindings. Subscriptions receive live events only.
