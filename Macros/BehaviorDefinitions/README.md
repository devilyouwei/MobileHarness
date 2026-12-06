# Node, Action and State macros

The [Actions authoring API](../../MobileHarness/Actions/ActionMacros.swift) declares three self-description macros. BehaviorDefinitions implements them with SwiftSyntax 603.0.2. It has no UI, device, Agent or runtime service dependency.

## Ownership and generated members

```mermaid
flowchart LR
    Node[Final instance Node] --> Metadata[Canonical Node and member metadata]
    Node --> Bindings[Bound instance functions and State readers]
    Metadata --> Host[Host assembly]
    Bindings --> Host
```

@Node(path:doc:) requires a final class and a literal dotted path. The empty path identifies System. It collects only annotated instance methods and properties in that class body, generates nodeDefinition, nodeFunctions and nodeStates, and collects nested Nodes through childDefinitions. Ordinary helpers stay private to Swift. An app can compose owners in separate files through an explicit childDefinitions list. Folder placement does not define addresses.

```swift
@Node(path: "Notes.Editor", doc: "Notes.Editor")
final class NotesEditor: Sendable {
    @State(name: "title")
    let title: String

    init(title: String) { self.title = title }

    @Action(name: "read")
    func read() -> String { title }
}
```

## Action metadata and binding

@Action(name:doc:parameters:...) applies to an instance method. Its local name joins the owning Node path. The optional doc table override selects atomic descriptions, parameter prose and return prose; otherwise the Node table supplies them. Action metadata contains structural parameters, return type, resources and fixed/dynamic execution budgets. App/module Instructions explain workflows separately.

Typed String, Int, Double, Bool and optional scalar parameters derive their wire keys from Swift labels. A method can also receive one injected FunctionInput in any position. The generated throwing FromArguments method checks keys and decodes supplied values before invoking the method. Missing required keys and malformed values throw named argument errors. Only absent optional keys become nil. Synchronous mounted bindings can use the same generated adapter. A single FunctionInput or [String: String] argument uses an explicit parameter inventory and its method-owned decoder. Encodable return values produce text/JSON execution values. Generated static Declaration and Definition metadata factories remain available for explicit low-level binding; the business implementation is always an instance method. nodeFunctions captures that same instance.

There is no explicit node override, static annotated adapter, manual tagForm attribute or ActionCatalog macro. Direct/scheduled routing, execution authority, feedback and resource admission belong to host/runtime interfaces rather than macro attributes.

## Lifecycle callbacks and validation

Every Action has an ordinary run method. Without lifecycle callbacks it accepts self-closing calls. Supplying start: Self.startMethod and end: Self.endMethod additionally supports paired tags; neither callback may be omitted. Supplying pause and resume requires both. Each callback accepts one unlabeled FunctionInput and is async throws. Generated factories enforce these signatures and nodeFunctions binds callbacks to the owning instance. The scheduler supplies lexical execution identities; the class owns scoped business values and cleanup.

Each method validates only the parameters it consumes before effects. The macro does not extract statements into admission validators or require all phases to consume the combined parameter inventory. Fixed and dynamic budgets pass unchanged to the runtime. Cancellation, cleanup and native failures retain their runtime contracts.

## State declarations

@State(name:type:) exposes an explicitly typed instance property, or a zero-argument instance method returning MultimodalContextSnapshot. Async and throwing readers are supported. Properties use ActionStateProjection to encode facts or preserve raw media. Multimodal readers require an explicit schema. Generated ReadOnlyAppState metadata binds to the same owner through nodeStates.

@State(fields: .reflected, limits: ...) derives field names, types and constraints from a projection struct. It rejects unknown field limits, untyped fields and private stored fields. Localized field descriptions come from the reader's documentation table.

State readers take no caller identity, session or scope. They read app-owned observations without initiating hardware or capture. Macros never Base64-encode media or construct provider request parts. See the [text and media contract](../../MobileHarness/Actions/Support/Contracts/README.md#multimodal-state-interface) and [Node template](../../MobileHarness/Actions/AGENTS.md#node-template).
