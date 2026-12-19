# Node, Action, State and Event macros

The [Actions authoring API](../../MobileHarness/Actions/ActionMacros.swift) declares the self-description macros. BehaviorDefinitions implements them with SwiftSyntax 603.0.2. It has no UI, device, Agent or runtime service dependency.

## Ownership and generated members

For typed String arguments, @Action accepts a literal values dictionary keyed by external argument name. The generated declaration publishes the choices and the adapter validates supplied values before calling the method. Optionality still follows the signature. Unknown keys, injected slots and non-string arguments cannot receive choices. Custom decoders use explicit ActionParameter metadata.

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

The macro separates business parameters from invocation metadata and [injected protocols](../../MobileHarness/Actions/Support/Injection/README.md). Generated methods resolve business services via InvocationInjection for the current direct call or scheduled lease. They invalidate it on every return. Only business parameters appear in the request factory and wire schema. `ActionExecutionContext` reads metadata from FunctionInput. A required `ActionStateContext` resolves from the current invocation and is absent from injection slots, request factories and model parameters. Each required service uses a two-part path such as `@Inject(.gateway.sender) _ gateway: any GatewayAccess`. The macro rejects duplicate paths and generates both the required slots and the typed resolver calls. Swift checks the value type of each service path. The macro checks the Action route separately.

System transactions declare `route: .context` and accept ActionStateContext. Their generated codecs support both synchronous Round admission and direct Node execution. They cannot request FunctionInput, ActionExecutionContext, injected services, asynchronous work or phase callbacks.

`@Action` and `@State` carry `hidden` (default false) into their installed declarations. The macros preserve native request factories, State keys and readers. The model-facing directory filters hidden members before reflection and resolution.

NodeMacro generates a nested Requests namespace. Requests.Members supplies declaration metadata for every member, including native-only operations. Only model-visible declarations enter the reflected inventory. Its factories build immutable NodeRequest values using the canonical member, scalar labels and optionality. Injected FunctionInput stays on the provider. Literal parameter inventories on custom handlers supply their external labels. Computed inventories use an explicit scalar dictionary. The factory performs no service work. Non-void handlers capture the original Sendable result in a native caller's output slot before creating the wire receipt. Ordinary model calls allocate no native slot.

@Action(name:doc:parameters:...) applies to an instance method. Its local name joins the owning Node path. The optional doc table override selects atomic descriptions, parameter prose and return prose; otherwise the Node table supplies them. Action metadata contains structural parameters, return type, resources and fixed/dynamic execution budgets. App/module Instructions explain workflows separately.

Typed String, Int, Double, Bool and optional scalar parameters derive their wire keys from Swift labels. A method can also receive one injected FunctionInput in any position. The generated throwing FromArguments method checks keys and decodes supplied values before invoking the method. Missing required keys and malformed values throw named argument errors. Only absent optional keys become nil. Synchronous mounted bindings can use the same generated adapter. A single FunctionInput or [String: String] argument uses an explicit parameter inventory and its method-owned decoder. Encodable return values produce text/JSON execution values. Generated static Declaration and Definition metadata factories remain available for explicit low-level binding; the business implementation is always an instance method. nodeFunctions captures that same instance.

There is no explicit node override, static annotated adapter, manual tagForm attribute or ActionCatalog macro. Direct/scheduled routing, execution authority, feedback and resource admission belong to host/runtime interfaces rather than macro attributes.

An instance `@Action(native: true)` contributes an execution function and omits its declaration from the model catalog. The handler checks the bound source, scope and any required host attachment.

## Lifecycle callbacks and validation

Every Action has an ordinary run method. Without lifecycle callbacks it accepts self-closing calls. Supplying start: Self.startMethod and end: Self.endMethod additionally supports paired tags; neither callback may be omitted. Supplying pause and resume requires both. Each callback accepts one unlabeled FunctionInput and is async throws. Generated factories enforce these signatures and nodeFunctions binds callbacks to the owning instance. The scheduler supplies lexical execution identities; the class owns scoped business values and cleanup.

Each method validates only the parameters it consumes before effects. The macro does not extract statements into admission validators or require all phases to consume the combined parameter inventory. Fixed and dynamic budgets pass unchanged to the runtime. Cancellation, cleanup and native failures retain their runtime contracts.

## Event declarations

Declare a private instance property inside a final Node. Use a literal local name and a Sendable payload. The Swift property name determines the generated key. The literal determines the address. The macro rejects duplicate local names and oversized paths.

~~~swift
@Event("partial", delivery: .latest) private var partial: Event<String>
@Event("final") private var finalResult: Event<String>

func publish(_ text: String, finished: Bool) {
    let target = finished ? finalResult : partial
    target.emit(text)
}
~~~

The accessor returns an immutable per-instance source. NodeMacro creates the owner-typed Requests.Events keys and a nodeEvents list of subscription bindings. Event<Void> supports emit(). Emit after a state change, during an operation or from a callback. A State getter remains side-effect free. See the [runtime contract](../../MobileHarness/Actions/Support/Contracts/README.md#node-events).

## State declarations

Requests.States and Requests.Events carry the namespace in each key. A native State reader returns the original value, including optional absence, independently of the model projection.

@State(name:type:) exposes an explicitly typed instance property, or a zero-argument instance method returning a typed Encodable value or MultimodalContextSnapshot. Async and throwing readers are supported. Properties use ActionStateProjection to encode facts or preserve raw media. Multimodal readers require an explicit schema. Generated ReadOnlyAppState metadata binds to the same owner through nodeStates.

@State(fields: .reflected, limits: ...) derives field names, types and constraints from a projection struct. It rejects unknown field limits, untyped fields and private stored fields. Localized field descriptions come from the reader's documentation table.

The property form accepts `scope: .shared` by default. An immutable `StateField<Value>` declares a managed factory. The macro uses Value for the typed key and schema and binds the field through the installed directory. Only this form accepts `scope: .owner`. The Shell selects the instance during sampling and execution.

Computed readers take no caller identity or session. They read app-owned observations without initiating hardware or capture. Macros never Base64-encode media or construct provider request parts. See the [text and media contract](../../MobileHarness/Actions/Support/Contracts/README.md#multimodal-state-interface) and [Node template](../../MobileHarness/Actions/AGENTS.md#node-template).
