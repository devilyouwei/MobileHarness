# Independent Expression app

[Development guide](../../AGENTS.md)

This directory owns [ExpressionTypes](ExpressionTypes.swift). These public contracts compile in FunctionContracts.

## Responsibility and interfaces

ExpressionActionApp exposes two Actions, `Expression.express` for a temporary reaction and `Expression.setExpression` for the persistent base. Agents choose when to include the Node in a prompt.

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

[ExpressionCapabilities](ExpressionCapabilities.swift) defines the expression port. [ExpressionPresentation](ExpressionPresentation.swift) forwards effects through the current voice connection. The [native mapping](EyeExpression.swift) translates the semantic eye expressions. Avatar owns captions, voice feedback and gaze. Progress indicators belong to [Island](../../../UI/Components/Island/README.md).

[Resources](Resources) owns bilingual documentation. [Instructions](Resources/Instructions.en.md) teaches transient, persistent and paired use. Both Actions derive their allowed values from the same emotion enum. Only the persistent Action accepts `clear`. When both Actions are visible, its parameter refers to the choices printed for `express`.

## Public State observations

ExpressionActionApp.current reads the native renderer target and transition activity beside its Actions. It returns null without native UI injection and does not render during a read. State metadata, descriptions and serialization belong to this app; the GUI/native SDK supplies ordinary typed values only.
