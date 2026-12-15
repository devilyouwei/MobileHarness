# Independent Expression app

[Development guide](../../AGENTS.md)

This directory owns [ExpressionTypes](ExpressionTypes.swift). These public contracts compile in FunctionContracts.

## Responsibility and interfaces

ExpressionActionApp is the root Node and runtime owner for express, setExpression, setReplyWaiting and setLoading. Its canonical paths are Expression.express and its peer commands. It declares no startup or resident defaults; Agent configuration selects loading.

```mermaid
flowchart LR
    Caller[Authorized caller] --> Node[ExpressionActionApp]
    Host[Composition] -->|expression ports| Node
    Node --> Presenter[ExpressionPresentation]
    Presenter --> UI[Native expression renderer]
```

## Internal flow

```mermaid
flowchart TD
    Run[Single call] --> Present[Present transition]
    Present --> Restore[Join restoration]
    Start[Paired start] --> Values[Private bounded lexical map]
    End[Matching end] --> Restore
    End --> Remove[Remove inner owner]
    Remove --> Parent[Resolve nearest remaining ancestor]
```

The class in [ExpressionActionApp.swift](ExpressionActionApp.swift) co-locates annotated Actions and private lifecycle helpers. The bounded owner map permits nested overlays without sharing a mutable current value across channels. Failed opening clears its value and joins restoration. Primary and cleanup failures remain separate evidence.

[ExpressionCapabilities](ExpressionCapabilities.swift) defines the expression and loading ports. [ExpressionPresentation](ExpressionPresentation.swift) applies updates to the renderer using the [native eye expression mapping](EyeExpression.swift). Request-wait ordering and loading revisions belong to this app. Both commands report acceptance of Island feedback independently of eye animation completion. Caption/voice/gaze presentation belongs to Avatar; the expression app has no dependency on its implementation. Composition supplies an existing voice presentation connection and the native expression renderer.

[Resources](Resources) owns bilingual atomic documentation. [Instructions](Resources/Instructions.en.md) teaches transient, persistent and paired use. State reads and loading have no rendering side effect.

## Public State observations

ExpressionActionApp.current reads the native renderer target and transition activity beside its Actions. It returns null without native UI injection and does not render during a read. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.
