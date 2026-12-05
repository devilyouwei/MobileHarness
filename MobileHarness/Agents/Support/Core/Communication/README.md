# Messaging contracts and delivery evidence

AgentMessaging binds sends, replies and subscriptions to a role identity. CommunicationPolicy matches the protocol and direction declared by each endpoint. A sender declares its request channel, and a consumer declares the channel it may subscribe to dynamically. The transport checks the endpoint incarnation. Roles validate the business payload and decide when processing completes.

A directed request returns the receiver's reply. Publication confirms local admission, then each subscribed branch delivers independently. A later subscriber cannot recover a missed publication. The subscriber owns its cancellation handle.

AgentTaskSignal carries task scope, identity and bounded payload. The registry checks participants, duplicate IDs and terminal state. Progress and terminal events share a protocol and use the envelope kind to distinguish them. DeliveryHistory and SignalObservation retain bounded diagnostic evidence.

```mermaid
flowchart LR
    subgraph Cognition["AGENTS · Communication semantics"]
        A["Producing role"]:::agent
        P["AgentPeerTransport / AgentPeerOutputPort<br/>Policy · Schema · Receiver selection"]:::agent
        C["AgentCore.Communication<br/>Contracts · Task · Causal evidence"]:::agent
        R["Receiving role"]:::agent
        A -->|OutgoingAgentMessage| P
        C -->|used by| P
    end
    G["Gateway.SignalTransport<br/>Bound endpoints · Opaque payloads"]:::gateway
    P ==>|authorized envelope| G
    G -.->|bound callback / admission receipt| P
    P -->|validated AgentInput| R
    classDef agent fill:#ede9fe,stroke:#7c3aed,color:#2e1065
    classDef gateway fill:#fef3c7,stroke:#d97706,color:#451a03
    style Cognition fill:#faf7fd,stroke:#a78bfa
```

Every role retains the unified observation entry, including request-only callers. Consumers select static subscriptions for role lifetime or own dynamic handles for narrower lifetimes. Assistant statically listens to Writer and keeps task/session tracking separate; task completion never unsubscribes that channel. Trusted termination facts retain their authenticated host binding. Task tracking is in-memory and owned by the consuming business owner; there is no broker replay or stored-record reconciliation.

[OutgoingAgentMessage.swift](OutgoingAgentMessage.swift) carries the producer’s outgoing message and optional target. The producer records its identity, contract and causal parent as composition evidence. Gateway separately records admission and delivery.
