# Gateway development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and each affected capability README. Protocol-neutral internal transport.

## Ownership

| Area | Responsibility |
| --- | --- |
| Root | Configuration, admission, isolated observation scopes, lifecycle and structured failures. |
| [Input](Input/README.md) | Endpoints, envelopes, Send, Request/Reply, subscriptions, capacity, ordering and cancellation. |

## Development boundaries

- Use system libraries only. Endpoint owners supply identity, protocols, payload types and routing parameters. Never import or special-case Agents, Actions, App, foundation SDKs, roles, business paths or Signal types.
- Endpoint owners construct and validate business payloads, authority and outcomes. Transport validates registered types, versions, bytes and deadlines. Never translate or fabricate business replies.
- Send and Request share admission and may run concurrently. Callers own required submission ordering. Do not implement Action channels, Tool policies, task queues or cognitive orchestration here.
- Pub/Sub keeps a bounded FIFO per channel/subscriber. Publication acknowledges local admission, not subscriber success. Do not replay to late subscribers or retry accepted branches after unrelated failures.
- Review duplicate registration, generation replacement, request cycles, cancellation and cleanup. Late replies must not reach successor endpoints. Every queue needs a bound and explicit overflow policy.
- Expose typed native transport statistics only. Public State metadata, registries and context reflection belong to Actions Diagnostics.

## Example

Register an Int payload and reply handler using one versioned descriptor. Assert opaque delivery/type validation in [GatewayContainerTests](../../Tests/Gateway/Output/GatewayContainerTests.swift); application computation stays in the handler.
