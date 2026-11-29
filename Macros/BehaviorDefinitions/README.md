# Callable Action Macro

Purpose: declare intrinsic metadata beside a business function. Design goals: one attribute/signature, canonical invocation and explicit dependency injection.

ActionCatalogMacro implements the current MemberMacro expansion signature with `conformingTo`, avoiding the deprecated compatibility default. It collects the same factories and generates the same declarations without adding conformances.

```mermaid
flowchart LR
    Attribute[Intrinsic @Action metadata] --> Compiler[SwiftSyntax peer macro]
    Compiler --> Factory[ActionFunction factory]
    Dependencies[Support catalog injection] --> Factory
    Factory --> Catalog[Pure CapabilityModule]
    Catalog --> Host[Host registration / protocol bindings]
```

@Action generates factories accepting ActionHandler or ActionCompletionHandler with FunctionInput. Functions may return ordinary values that their catalog adapts to ActionCompletion.value. Metadata includes address, kind/completion, resources and constant/dynamic budgets. An optional `tagForm` declares single, paired or both XML forms. Macro expansion preserves the tag form in the localized declaration. Each handler owns its argument validation.

```swift
@Action(domain: "UI", module: "Gaze", title: "moveEyes")
public static func moveEyes(invocation: any FunctionInput, using update: ...) async throws { ... }
```

Protocol availability, direct/scheduled execution and native feedback are absent from the attribute and generated ActionFunction. Host-created ActionBinding owns these policies; Agent configuration/code separately grants exposure and permission. Support catalogs explicitly bind dependencies and Swift checks captured values. Invalid attachment produces a compiler diagnostic. SwiftSyntax603.0.2 remains pinned.

standard callable inputs use FunctionInput/FunctionContracts; common execution and call protocols belong to independent Gateway targets. This directory retains its existing ownership, resource/permission and lifecycle boundaries.

## Action-owned documentation and Skill instruction contract

@Action generates the declaration and two definition factories that share it. @ActionCatalog reads the annotated module's factory calls using the local syntax tree. CapabilityModules explicitly composes domains.

## Channel-owned Action ordering

@Action and generated ActionFunction factories have no serialization argument or implicit exclusion. Host scheduling stays outside macro generation.

## Action timeout contract

BehaviorDefinitionMacro passes dynamicTimeout and timeout to ActionFunction. Runtime validates precedence for dynamic budgets.

## Acceptance scope

- Real-model and native wire-protocol interaction require separate acceptance.

## Pure input preparation

@Action emits validatingInput by reusing leading pure argument-decoding/validation statements. Expansion stops before injected capability references, await or return. Authors keep that prefix effect-free; actual business preconditions/effects remain in the handler and run again at execution. Both preparation and execution use the same validator.
