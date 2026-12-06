# System root app

System owns the permanent root of the capability directory. [Child apps](../Apps/README.md) own their business operations and state. Its localized Node summary is stored in System.xcstrings. Its child headings list installed app paths with their own localized summaries. Loading a shipped App reveals its direct Actions, States and Instructions. The common tree retains support for deeper Nodes when explicitly declared. Declare the root with `@Node(path: "", doc: "System")`. It publishes root commands with bare canonical names and a dynamic global-variable dictionary. System names the heading and resource catalog only; root Node prose uses summary and optional doc catalog keys. The model invokes their bare names, for example `<wait></wait>`, `<load path="Album"/>` or `<send agent_id="..." text="..."/>`.

## Root capability tree

The root path is the empty string. The labels below show the names callers use. The business Apps attach directly to this same root. Their complete branches are shown in the [App capability tree](../Apps/README.md#app-capability-tree).

```text
System ("")
├── load         [caller-local action]
├── unload       [caller-local action]
├── set          [caller-local action]
├── unset        [caller-local action]
├── wait         [scheduled action]
├── send         [scheduled action, requires a peer messaging port]
├── GlobalState  [session state]
└── Album, Artifacts, Avatar, Camera, Device, Diagnostics, Expression,
    History, NexArm, Settings, Speech, Task, UI, Web  [direct App nodes when bound]
```

| Command | Observable effect |
| --- | --- |
| `load` / `unload` | Change the app, module or Action paths visible to this role and session on its next request. Loading includes ancestors and required children. A module opens its direct actions, and an exact Action path selects that leaf. Unloading releases the named dynamic selection. Pass `recursive="true"` to also release descendant selections. By default other loads continue to expose their members and ancestor headings. |
| `set` / `unset` | Set or remove a string in the root’s `GlobalState` map. Loaded apps share the same role/session scope. A fresh session starts empty. |
| `wait` | Delay or join scheduled work on the current source. The [execution scheduler](../Support/Shell/README.md) owns ordering, cancellation and settlement. |
| `send` | Deliver text to a peer Agent through the injected messaging port. This Action is present only when the host binds that port; Gateway remains the peer transport. |

[SystemActions](SystemActions.swift) implements the root commands. The wait declaration directly names startWait and endWait. Its macro builds the internal phase adapter. startWait delegates directly to wait, which owns duration parsing and sleeping. The initializer injects the clock once; generated run and start callbacks capture the same Node instance. Both a single call and an opening accept an optional duration. An absent duration completes immediately; a supplied value is validated inside wait. The matching closing joins that frame's descendants without delaying a second time. The root schedules wait. The mount view marks `load`, `unload`, `set` and `unset` for caller-local dispatch. They use SystemSession, an injected port; SystemActionApp binds that port to a mutex-protected candidate mount and commits it only after success. A Node without a bound session can wait but rejects mount/cache mutations. `send` delegates to a host-injected peer messaging port and preserves the original FunctionInput for reply correlation. [System.xcstrings](Resources/System.xcstrings) supplies their English and Chinese documentation.

The mount reflects its directory through toMarkdown after load or unload. The Markdown hierarchy represents expanded and available branches directly, without a duplicate tree State. A deep load retains ancestors as context.

The root exposes `GlobalState` as one dictionary State. The directory lists its canonical name and map schema. Sampling adds the current session’s dictionary value, including an empty object for a new session. SystemActionApp binds its generated reader to an immutable cache snapshot from the selected mount; later mutations cannot change an issued view. GlobalState is the role/session’s free-form string cache. Set and unset are its writers. Cache keys can have the same names as tree nodes or States. GlobalState holds up to 32 keys. Keys allow 1–64 UTF-8 bytes, values allow up to 1,024 bytes, and the encoded map allows 4,096 bytes. Rejected writes leave previous values intact. Agent-owned state and app-owned read-only projections have their own declarations.

[Root instructions](Resources/Instructions.en.md) · [Development guide](../AGENTS.md)

## Instance authoring pattern

Use this Node as the root example: constructor-injected services, computed State properties, instance Action methods and private lifecycle/helpers. @Node collects the annotated members into nodeFunctions, nodeStates and the static declaration inventory. Do not write per-Action Function properties or manual State encoders. Source callbacks use Self.method; generated code captures the owning instance. Session lifetime and scheduling selection belong to the app entry. The empty path and caller-local mount bridge are specific to System; child apps use their own stable paths and injected business services.
