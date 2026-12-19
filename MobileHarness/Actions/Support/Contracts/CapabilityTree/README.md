# Capability directory, rendering and manifest

[Development guide](../../../AGENTS.md) · [Function contracts](../README.md)

The installed index retains every native declaration. The model index omits hidden Actions, including paired forms, while retaining visible unloaded members. Required and exact expansion, counts, scoped catalogs and projection exclude hidden members and hidden-only branches. State readers run only after visibility and scope filtering. A model cannot load or resolve a hidden member by guessing its path. Installation prunes guide sections with a hidden canonical `[[reference]]`. Authors must also check unmarked prose and examples.

The directory and its descriptors have stable reference identity per installation. [PromptSelection](PromptSelection/README.md) stores startup and dynamic selections, usage and incremental reference counts for one registered type or anonymous [PromptTree](../../../PromptTree.swift). The directory remains independent of every caller. Collapsed ancestors use an index of visible children in installation order. Expanded nodes present their immediate discovery summaries. See [Agent context](../../../../Agents/Support/Context/README.md) for role ownership.

| File | Responsibility |
| --- | --- |
| [ActionCapabilityNode.swift](ActionCapabilityNode.swift) | Immutable installed Nodes, the module builder and `ActionCapabilityError` |
| [ActionCapabilityDirectory.swift](ActionCapabilityDirectory.swift) | `ActionCapabilityDirectory`, `ActionCapabilitySelection`, `ActionCapabilityFootprint` and `ActionCapabilityView` |
| [ActionTreePrompt.swift](ActionTreePrompt.swift) | Action call Markdown, State sampling and media for one view |
| [ActionCallManifest.swift](ActionCallManifest.swift) | Declarations a rendering presented, their byte costs and call verification |
| [PromptSelection](PromptSelection/README.md) | Explicit and automatic Node selection, residency, usage credit and replacement per caller |
| [ActionCapabilitySnapshot.swift](ActionCapabilitySnapshot.swift) | One frozen publication and the directory's render and measure entry points |

## Installed tree

Privileged callers use children(of:language:after:limit:) for pages of 1 to 128 direct children in installation order. A cursor is valid only with its original directory, parent and language. The catalog(at:scope:language:maximumBytes:) export returns static documentation and guides within one combined UTF-8 budget or throws promptCapacity. Neither operation reads State. Role callers use their mapped views and published manifests.

ActionCapabilityDirectory builds a path index, parent offsets, member descriptors, State lookup and required-child and leaf indexes once per installation. Each directory creates an InstallationIdentity object. Credentials retain only that identity for reference comparison, so a stale grant cannot keep the directory alive. NodeRef carries a generation UUID and an offset. ActionMemberRef identifies an Action in that generation. An old reference cannot select a replacement binding. Canonical paths remain stable across installations. The view shares the immutable member index and preserves localized declarations. Its docs and instructions operations accept current, children and subtree scopes. Static documentation uses a 256 KiB default output limit and performs no State sampling.

`ActionCapabilityNode` stores an immutable tree. The shared module builder groups host-bound declarations by App and module, including State-only branches. Most shipped Apps use empty `member.module` addresses, so this builder creates direct `App.member` leaves. Editor.Files owns file operations. Speech.Playback and Speech.Detection own playback and diagnostic observations. Settings.Bluetooth, Settings.Models and Settings.Provider own peripheral connections, model inventory and confirmed cloud settings. Each business Action or State reader is a terminal node at its canonical path. System commands, GlobalState and the hidden owner field System.prompt live directly at the root.

Each Node stores immutable `actionCount` and `stateCount` totals for its direct declarations and every descendant. `stateCount` includes the root GlobalState when present. State readers, fields and media are never evaluated for counting. A selection changes visibility, not the available subtree inventory.

GlobalState is a bound State on the installed System Node. All selections use the same reader. A second State with the same path fails installation. `requiredChildren` name children that always follow their parent's presentation. A host can make an App permanently visible by marking it required at the root.

The module builder also retains Event-only branches. Inspect events on the owner for canonical paths, payload metatypes and delivery policies. Calling listen with a NodeEventKey checks the registered payload type and returns a typed stream. A canonical string returns an erased Sendable stream. Both resolve only within the receiving subtree. Event declarations add no callable leaves, State readers or manifest entries. See [Node events](../README.md#node-events).

## Directory interface

`ActionCapabilityDirectory` wraps the root and answers every query from explicit inputs.

| Operation | Contract |
| --- | --- |
| node(at:), isRequiredChild(_:) | Browse independently of prompt selection. Unknown paths throw unknownNode. |
| isMediaState(_:) | Check the installed schema. Missing and non-media States return false. |
| `footprint(of:)` | Nodes a path or selection makes visible and expanded. Callers use footprints for residency and usage credit. |
| `project(_:language:translations:)` | One localized `ActionCapabilityView` for a selection. |
| `readState(path:)` | Package inspection can read one installed State independently of prompt selection. Public clients use typed State keys. |
| `markdown(_:…)`, `measure(_:…sampledStateBytes:)` | Render without State values, or count UTF-8 bytes using previously sampled sizes. Neither reads State. |
| `snapshot(_:…)` | Project, read each presented State once and render. Cancellation stops sampling. |

`ActionCapabilitySelection` is a set of canonical paths. The root is always presented. A selected path presents its ancestors with their summaries, includes required children, and expands its own member leaves. An exact Action or State path presents only that member under its ancestors. Overlapping selections merge once, so removing one path keeps members that another path still presents. All lookups resolve complete dot-separated components.

`ActionCapabilityView` carries each Node's localized summary, description, visibility, expansion, Actions, States, Instructions and subtree counts. `declarations` lists the callable declarations in directory order. `toolContexts(under:)` returns a dictionary keyed by canonical Action path; omit the argument or pass the empty path to select every Tool. A node path selects its visible subtree, an Action path selects that Tool, and a path with no visible Action returns an empty dictionary. `instructions(under:)` returns visible guides beneath an exact path in directory order.

Projection expands overlapping paths into one footprint. Each expanded Node adds its member leaves once. Repeating a dynamic load updates usage without rebuilding its footprint. Unload uses saved contributions and checks unselected paths against the parent and required-child indexes. Removing a selection preserves paths still covered by another selection.

## Rendering

[ActionTreePrompt](ActionTreePrompt.swift) traverses one view in deterministic depth-first order. Each expanded node groups its local Actions, States and Instructions with recursive child headings. A direct deep selection projects the ancestor path with its summary. Missing or whitespace-only guides produce no Instructions section, and collapsed children contribute no workflow text. One shared Action template uses the XML signature as its heading. Attributes are required unless marked optional. Parameter details convey documented meanings, ranges and accepted literals. A description identical to the constraints is rendered once, and a parameter or State field with a self-explanatory name may omit its description. Documented results and supported execution controls follow the signature. A collapsed node shows its status and subtree inventory. The localized System guide explains how to expand nodes.

For each parameter name, the renderer remembers the last full choice list printed within the same Node. A localized constraint can cite that Action's canonical path in backticks and quote any additional literals the same way. The renderer omits the repeated list only if all referenced choices remain valid and every addition is explicit. An isolated selection prints its complete list. The original declaration, native Tool schema and validation retain every choice.

The view selects optional workflow text with exact-language selection and English fallback, and Action translations and State schemas for the request language with English fallback. `sampled(view:)` reads presented States once, inserts UTF-8 facts and attachment IDs under each State, preserves field documentation and hints for fields missing from the sample, and retains typed images and audio by path. A failing reader renders its error at its own path. The installation binds shared fields once. A verified credential resolves private fields during this pass. Anonymous snapshots omit private fields from the projected view, manifest and samples. Static declaration discovery remains independent of sampling. Only sampled values survive in the snapshot. The caller can set a UTF-8 output budget; overflow throws `promptCapacity` before returning a partial directory. Invocation examples always use canonical paths. `ActionTreePrompt.Options` independently selects descriptions, invocation syntax, parameter details, returns, controls, State schemas, access labels, fields, values, instructions and subtree counts.

`sampledStateBytes` reports the UTF-8 length of sample-dependent field hints, values and attachment references per State. A caller may retain these sizes to measure alternative selections later without reading State again.

## Manifest and verification

The directory builds an InstalledActionIndex of exact Action paths, declarations, member references and paired paths. Each projection shares its model-visible subset without retaining State readers in the manifest. `resolve` verifies the original arguments before constructing a ResolvedAction. It carries the installed member, execution route and lexical boundary. The FunctionRequest retains this member until preparation. The Agent cannot set an execution owner or select a Channel through XML.

Every rendering returns an `ActionCallManifest` frozen with its text. It lists the Nodes, Actions and States it presented. Each Node entry records whether it was expanded and the bytes of its own section, excluding child sections; the section sizes sum to the rendering size. Each Action and State entry records its owning Node section and its own bytes.

`verify(_:scope:)` checks a resolved `FunctionRequest` against the model-visible installed declarations without reading caller state. Only `action(at:)` and the rendered inventory depend on presentation. Verification rejects an unknown Action, an opening or closing phase for an Action without paired form, arguments on a closing phase, missing required arguments, undeclared arguments, and values that do not parse as the declared scalar type or are not among its accepted literals. XML attributes are verified as text; native Tool arguments may also carry typed scalars.

## Snapshots

`ActionCapabilitySnapshot` freezes one selection, its view, one pass of State samples and the rendered prompt and manifest. `markdown(_:)` and `measure(_:)` accept `.all`, `.subtrees` or another `.selection`. Subtree queries return visible paths in tree order, render overlapping paths once and preserve the snapshot's language, options and byte budget. A visible collapsed Node returns its heading, summary and expansion status. A hidden or unknown subtree throws `unknownNode`, an empty list returns empty text, and the empty root path selects System. A `.selection` scope re-renders another selection with the same samples, for example a budget-reduced request. Measurement uses the same renderer in counting mode and performs no State I/O.

```swift
let directory = try actions.installedTree().directory
let snapshot = try await directory.snapshot(.init(["Camera", "Editor.Files"]), language: "en")
let markdown = snapshot.markdown
let fileTools = snapshot.view.toolContexts(under: "Editor.Files")
let guides = snapshot.view.instructions(under: "Editor") // Localized source sections.
let projected = guides.map { ActionWorkflowGuide.render($0, names: ["Editor.saveWorkspace": "save"]) }
let reduced = try snapshot.measure(.selection(snapshot.selection.removing(["Camera"])))
try snapshot.manifest.verify(FunctionRequest(actionPath: path, parameters: arguments))
```
