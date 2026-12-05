# Technical concepts

This glossary defines project terminology. [Architecture](Architecture.md) describes module collaboration. The [technical design](../MobileHarness/README.md) describes implemented interfaces and runtime boundaries. Biological analogies illustrate how responsibilities are organized.

## Input → Cognition → Action

**Signal** is the project's term for two kinds of data input.

| Kind | Origin and examples | Delivery |
| --- | --- | --- |
| Physical-world Signal (external) | A person taps a UI control, speaks into the microphone, or appears in a camera frame. | UI or PlatformKit exposes the input directly. A Perception Agent can subscribe through a local SignalListener. |
| Agent-to-Agent Signal (internal) | SpeechPerception publishes a recognized utterance to Assistant, or Writer reports a delegated task's outcome to Assistant. | Gateway transports the message between Agents through the declared request or event channel. |

UI, PlatformKit, ModelKit and Storage expose their own local interfaces. An observation's origin determines its meaning. Calling a model produces a call result, and reading a persisted task produces a state snapshot. A local subscription may notify a reader that fresh state is available.

| Term | Meaning |
| --- | --- |
| Perception | Fast, shallow interpretation of external input. A fixed handler can map a tap to a business operation. A small specialized model such as a YOLO detector can identify objects in a camera frame. Perception can complete a routine request by calling an Action and returning its result. |
| Cognition | Deliberative processing that draws on context, reasons across observations and can reflect on an outcome to revise a decision. A Cognition Agent typically uses a reasoning-capable LLM for this work. |
| Agent | A role that owns input admission, business state and authorized output. |
| Gateway | The transport for internal Signals between Agents. |
| Capability | An injected, typed model, device, storage or presentation interface. |
| Action | A business function with defined arguments, effects, completion and failure semantics. The Agent calls the Actions execution interface directly. |
| ActionCall | The text-based Action invocation protocol, with task-scoped Channel and wait semantics. |
| ToolCall | A native function call issued by a model or a fixed workflow. It uses the shared execution contract and bypasses the Action Channel and wait queue. |
| Call result | A return value, failure or completion report delivered directly to the caller, synchronously or through an owner-bound callback. The originating workflow can use it to continue reasoning. |
| Function Token | A structural element of the mixed natural-language/XML Action protocol. Model tokenization is a separate layer. |
| Task | The Agent's persistent natural-language goal in its task variable. Setting the goal starts a goal record. Clearing it with a summary closes the record and compacts the associated history. Skills are loaded separately. |
| Skill | Reusable workflow instructions, function bindings and useStates declarations. Execution authority is checked separately. |
| State | Bounded current facts exposed by the business owner. The owner retains its internal objects and execution state. Agent variables such as task, mood and listening are also State, with model reads and writes scoped to the Agent's namespace through state.set and state.clear where exposed. |
| Delegation / send | A message conveying a user request to a peer independently of the sender's state. Delivery acknowledges admission. |
| useStates | The state sources requested by a loaded Skill. Each model request samples them again. Each source has its own consistency boundary and authorization. |
| Request catalog | The loaded Skills and functions frozen for a model request and used to interpret and validate its output. |

## Admission, execution and completion

Publish selects declared subscribers. Send addresses a recipient. Communication admission confirms that a message has been accepted for processing. A peer's TaskResult reports its task outcome. An Action or Tool result reports what happened to the caller's invocation. A request reply has the completion semantics declared by its own protocol.

An event channel binds a protocol, producers and consumers. An execution channel orders Actions within a task. A wait joins work in its declared scope. Independent tasks can run concurrently. Resource contracts determine rejection, handoff and exclusivity.

Model generation, function completion, audio drain, rendering and physical arrival have separate completion criteria. A cancellation request initiates cleanup under the responsible owner.

## Identity, state and ownership

Agent incarnation, session, input, task, decision, call and Signal causality each identify a distinct scope. Runtime identities fence late results. Committed business record IDs support durable tracing. Each owner defines its identifier format.

Model residency and individual inference operations have separate owners. Root services or business owners retain long-lived work. Pages own presentation state and explicitly page-scoped tasks.

UI plays the role of a web frontend built with HTML, CSS and JavaScript. Agents play the role of its business backend. A tap or swipe is a physical-world Signal. UI handles pressed-state feedback, scrolling, static navigation and other changes to presentation state locally, keeping Agent dispatch off the gesture path.

For example, tapping Next on already loaded history updates the page index in UI. If the next page needs more records, UI submits a load request to Perception and renders the reply. Loading, changing or persisting business data belongs on the Agent side. Perception can call the authorized Action directly. If the user asks what changed across the records and why, Perception can send that request through Gateway to a Cognition Agent for reasoning.

ProcessingContext carries local request, session, generation, turn and causal identity. Messaging, task and device execution authority come from their respective owners. UI request acceptance, business completion and native or physical completion are separate boundaries.

## Extended concepts

Fast and slow cognition describe reactive and deliberative processing. Edge and cloud collaboration describes explicit selection of a remote capability. Embodiment refers to observable environmental effects. Compute capacity, background execution and physical safety each require their own evidence. Proposed scope is tracked in [requirements](requirements/README.md).

## Native input and semantic Signal flow

For example, a shutter tap is a physical-world Signal from UI. Perception interprets the tap and calls the camera Action. The camera returns a photo reference to the calling Agent. If the Agent then informs a peer that the photo is ready, that message is an internal Signal and travels through Gateway. A later camera frame is a new physical-world Signal. The photo reference remains associated with the call that produced it. The [boundary audit](validation/Signal-Execution-Boundary-Audit.md) records differences between the defined flow and current implementations.

Publication confirms local admission. Consumers own subscriptions and task/session correlation. Assistant listens to Writer during its role lifetime and tracks each task separately. Pub/sub delivery is best effort and provides no replay for late subscribers. Addressed request protocols specify a reply. Business consumers own durable recovery and local acknowledgment.

Agents declare publication and request protocols. Startup validates declarations against code capabilities. Subscriber availability is evaluated at runtime, and a publication can have zero listeners.
