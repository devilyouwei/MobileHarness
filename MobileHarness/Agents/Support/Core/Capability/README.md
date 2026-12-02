# Capability — Declarations, model catalog and execution permissions

CapabilityRegistry resolves role-visible names against declarations and validates permissions. Context and documentation builders project the approved catalog into a request.

## Responsibilities and interfaces

Configuration validation, Action/native-name resolution, cognitive permission checks and catalog rendering use system libraries and neutral FunctionContracts. Domain handlers validate business constraints and physical eligibility. Provider adapters own transport.

```mermaid
flowchart LR
    subgraph Cognition["AGENTS · Capability policy"]
        A["Roles / Skill selection"]:::agent
        C["AgentCore.Capability<br/>Catalog · Alias resolution · Permissions"]:::agent
        B["Agents output adapter<br/>Frozen decision authorization"]:::agent
        A -->|builds / reads| C
        C -->|immutable catalog| B
    end
    G["Gateway public ports"]:::gateway
    B ==>|authorized request| G
    classDef agent fill:#ede9fe,stroke:#7c3aed,color:#2e1065
    classDef gateway fill:#fef3c7,stroke:#d97706,color:#451a03
    style Cognition fill:#faf7fd,stroke:#a78bfa
```

Agents uses the frozen capability catalog before submission to Gateway. Gateway never imports or queries this cognitive permission contract.

## Files

| File | Responsibility |
| --- | --- |
| [AgentConfiguration.swift](AgentConfiguration.swift) | JSON schema versions, communication declarations, function configuration and native parameter validation |
| [ActionPath.swift](ActionPath.swift) | Canonical domain/module/function address |
| [ActionRegistration.swift](ActionRegistration.swift) | Model-visible Action and code-owned InternalAction declarations |
| [ToolRegistration.swift](ToolRegistration.swift) | Native Tool definitions, arguments and code-owned InternalTool declarations |
| [CapabilityRegistry.swift](CapabilityRegistry.swift) | Immutable catalog, internal permissions, alias resolution and call authorization |
| [ControlRegistration.swift](ControlRegistration.swift) | Role-owned controls, self/peer destinations and validated ControlCall values |
| [CapabilityDocumentation.swift](CapabilityDocumentation.swift) | Function and argument documentation |
| [CapabilityContextBuilder.swift](CapabilityContextBuilder.swift) | Renders the output protocol and Channels and Actions from the effective catalog |

## Internal data flow

```mermaid
flowchart LR
 J["AgentConfiguration JSON"]:::host
 V["Validate structure, identity and communication"]:::host
 R["Visible Actions and Tools"]:::host
 I["Code-owned internal calls"]:::host
 P["Execution permissions"]:::host
 B["CapabilityContextBuilder and documentation"]:::host
 T["Generation.PromptTemplates"]:::host
 J --> V --> R --> B
 R --> P
 I --> P
 T --> B
 R -->|"resolveAction / resolveTool"| O["Resolved calls"]:::host
 classDef ui fill:#e0f2fe,stroke:#0284c7,color:#0c4a6e
 classDef platform fill:#dcfce7,stroke:#16a34a,color:#14532d
 classDef model fill:#f3e8ff,stroke:#9333ea,color:#581c87
 classDef storage fill:#fef3c7,stroke:#d97706,color:#78350f
 classDef agent fill:#eef2ff,stroke:#6366f1,color:#312e81
 classDef gateway fill:#ffedd5,stroke:#ea580c,color:#7c2d12
 classDef action fill:#ffe4e6,stroke:#e11d48,color:#881337
 classDef host fill:#f1f5f9,stroke:#64748b,color:#334155
```

## Declarations and permissions

After parameter and enum validation, resolveTool preserves an explicit ID or assigns a UUID.

Configuration is limited to 64 KiB, 128 combined visible/internal capabilities, 16 Channels and 32 parameters per function. An Action group key defines its Channel. The exact `*` and empty keys select the source main and use no business Channel slot. An empty group declares the Channel. Aliases are unique across the catalog and sorted traversal makes rendering deterministic. Unrecognized configuration fields reject.

Actions use canonical domain/module/function addresses and separate model aliases. Native Tools retain their provider definitions. Required and optional parameters must be disjoint. Action resolution and InternalAction.call use the registered Channel. Authorization checks both path and Channel. XML calls validate raw parameter limits and required arguments, then discard undeclared keys. Native Tools and Actions preparation validate constructed argument keys and enumerations. Unknown aliases and missing required parameters reject.

InternalAction and InternalTool contribute code-owned permissions. Model resolution, XML aliases, Skill instructions and catalog visibility are independent of instance, task and resource authorization.

## Prompt rendering and communication restrictions

CapabilityContextBuilder renders Channels, aliases, documentation, argument types, required fields and constraints from the immutable visible catalog. The shared output protocol teaches the self-closing default. Before the channel entries, the catalog lists the visible aliases that also accept paired tags and those that require them. Empty lists are omitted. Identical descriptions and constraints appear once. The catalog limit is 65,536 UTF-8 bytes. CapabilityDocumentation retains doc and parameters. Referenced instructions own examples.

Agents loads the output protocol and Action catalog templates. `protocolRules()` reads the fixed XML and scheduling instructions. `catalog(_:)` groups Actions and parameters by Channel, and `catalogSection(_:)` adds the section heading. Native Tool definitions travel in the model request. Template loading and rendering propagate errors. Roles and Skills supply identity, examples and workflows.

`restrictingCommunication` selects previously declared contracts, preserves role identity and category, and validates the derived configuration without mutating cached resources. The current packaged schema is v11. The decoder also reads v9 and v10. V11 reads channel declarations and takes local feedback from role code.

Native parameter values have no generic byte ceiling in capability resolution/permission checks. Required/optional keys, key names/count, alias ownership and declared enums remain validated; concrete domains own semantic constraints. XML generation retains its separate tag grammar limits.

Configuration requires a valid category. Category is descriptive and does not grant execution permissions. Invalid fields, unsupported versions and unknown categories reject.

## Agent controls

Model-visible functions fall into two classes. Actions (`actions` scheduled through a Channel, `tools` called directly) enter Actions through Gateway. Controls are run by the owning Agent and never reach Actions. A ControlRegistration (alias, path, parameter schema, documentation, `destination`) is a fixed capability of its owner, added through `CapabilityRegistry.adding(controls:)`; Skills do not grant or release controls. `ControlDestination` is `self` (the owner's own Task/Skill/round state) or `peer` (another Agent). The owner keeps the declarations and the operation it dispatches on; today only Assistant hosts controls ([AssistantControls](../../../Assistant/Controls/AssistantControls.swift)). `resolveControl` validates parameters with the same rules as `resolveAction` and returns a ControlCall that carries the destination and no Channel. AgentGenerator rejects any control inside a paired Action, including `peer`, as `controlInsideGroup`; rejections of a control alias carry `CallRejection.Kind.control`. Controls share the alias and path namespace with actions and tools (duplicate and invalid names are rejected) and count toward the 128-entry limit. `permits(ControlCall)` checks registration and parameter schema. CapabilityContextBuilder renders controls as a separate "Agent controls" block without a Channel heading; each entry heading shows its destination (`Control send (peer):`).

An owner also supplies a `ControlGuidance` (its per-language `Controls.md`) through `adding(controls:controlGuidance:)`. The registry accepts guidance only together with controls, `AgentSkillLoader.registry` re-reads it for the current prompt language, and CapabilityContextBuilder renders it verbatim after the control declarations under the template `guidance`. Support renders but never interprets the text, so another Agent adds controls with resources only.

The Action declaration supplies the allowed XML forms and parameter schema. Skill bindings choose aliases and optional named business channels. An omitted Action channel selects the source main, and Tool calls use direct execution. Both `Shell.Scheduler.wait` and `UI.Expression.express` accept a single call or a pair. The current catalog authorizes each form at generation and dispatch. It forwards declared argument strings to Actions, where each handler validates their meaning during preparation. Basic Interaction teaches durations, grouping and expression restoration. When decoding older Skill bindings, Agents maps the former Wait address to the current one and converts its legacy scheduling grant into an Action grant. The role configuration decoder likewise imports an older scheduling grant into the ordinary registration list.
