# Gateway — Internal Signal communication

[Development guide](AGENTS.md)

## Ownership and interfaces

GatewayContainer owns the App-scoped transport, admission and bounded observation scopes. SignalTransport owns endpoint identity, envelope validation, addressed Send, typed Request/Reply and channel-ordered best-effort Pub/Sub. The Gateway target uses system libraries and has no project dependencies. Endpoint owners register handlers and supply their payload types, size policies and deadlines.

## Direct relationships

```mermaid
flowchart LR
    App["App Composition"] -.->|configure transport and register connections| G["GatewayContainer"]
    Agents["Agents endpoints"] <-->|requests, replies and events| G
    Actions["Actions execution endpoint"] <-->|requests, acknowledgments and feedback| G
```

App configures the transport and connects the [Agents adapters](../Agents/Support/README.md) and [Actions execution endpoint](../Actions/Support/Shell/README.md). Each receiving endpoint owns authorization, payload interpretation and business results. Addressed sends carry in-process `Sendable` values and dispatch them to the registered endpoint without serialization.

## Internal flow

```mermaid
flowchart TB
    Envelope["Endpoint and envelope"] --> Admit["Validate token, deadline and capacity"]
    Admit --> Kind{"Delivery facility"}
    Kind -->|Send or typed Request| Direct["Run addressed handler"]
    Kind -->|Pub/Sub| Queues["Reserve subscriber FIFO branches"]
    Direct --> Return["Return acknowledgment, reply or failure"]
    Queues --> Publish["Return local admission to publisher"]
    Queues --> Deliver["Deliver in order within each branch"]
```

| Area | Responsibility |
| --- | --- |
| GatewayContainer / GatewayFailure | Root configuration, admission, revision-fenced lifecycle and isolated observation scopes. |
| [Input](Input/README.md) | Opaque endpoint delivery, registered request and event contracts, capacity accounting, ordering and joined retirement. |

## Signal channel ordering

Addressed Send and Request can run concurrently on the same channel and target within the shared capacity budget. A deadline applies after dispatch, and the transport joins cancelled delivery tasks. Pub/Sub delivers in admission order for each channel and subscriber. Each branch has its own bounded queue. Publishers receive local admission without waiting for subscriber completion. SignalChannelDispatcher also offers bounded per-channel producer queues for callers that must preserve their own submission order.

## Lifetime and capacity

Construction creates stable transport and admission ports. App configures the root once, opens it after its dependencies start and closes it before releasing endpoint owners. Suspend closes ordinary admission and joins outstanding ordinary deliveries. Trusted cleanup retains reserved capacity while draining. Stop closes the main transport and any observation scope and joins their work. An isolated observation scope owns independent transport and cleanup under the root's admission fence. Root observation scope capacity is one.

SignalTransport allows up to 128 endpoints. Each envelope can declare up to 8 MiB. Addressed Send and Request also share an independent budget of 256 active deliveries and 8 MiB of retained bytes. Ordinary deliveries can use 240 slots. Control and cleanup retain a reserve of 16 slots and 256 KiB within the shared limits. Overflow rejects admission. Request descriptors may reserve a byte budget for replies. In-process value replies can reuse the caller's bounded request lifetime without reserving serialized reply bytes. Receiver validation, expiry and endpoint replacement still apply.

## Limits and defaults

[Config.swift](Config.swift) owns envelope fields, addressed admission and cleanup reserves, event schema and binding limits, and ordered dispatcher capacity. [SignalEventConfiguration](Input/SignalEvents.swift) validates per-transport event overrides and builds its standard instance from those defaults. GatewayContainer admits one isolated observation scope at a time.

## Reflexive state reads

Gateway state reports transport phase, endpoint and delivery counts, bytes, publications, branches and observers. State readers are independent actor-isolated snapshots. Execution, resource and role state belong to their respective owners.

A transport retains channel names and kinds in memory. Each endpoint binds its own protocol and direction. Directed sends check the source grant and receiving endpoint. Pub/Sub uses the producer and subscription handles. [channel declaration contract](../Agents/Resources/AgentAuthoring.md#channels--信道声明)
