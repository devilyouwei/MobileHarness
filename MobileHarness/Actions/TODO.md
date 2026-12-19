# Actions open items

Discuss the proposed change and its verification with the developer before editing implementation or test code. Wait for explicit approval to make those edits. After presenting the outcome, remove an item only when the developer confirms completion or explicitly abandons it. Delete this file only after the developer has confirmed the disposition of every item.

- [ ] Continue reducing the reflected Actions prompt. State compaction has not started. Next, measure the space used by State field descriptions and sampled values, then compare representations that preserve their meaning. In 11 Assistant requests from one device conversation on 2026-12-06, the rendered tree accounted for about 89–91% of system-message characters. In the last request, UI alone occupied 9,521 of the tree’s 24,125 characters. Compare compact representations of Action signatures and parameters, State schemas and sampled values, and workflow instructions. Use the same mounts and State snapshots to measure each section before and after. Verify that the model can still discover a collapsed node, form valid calls and interpret their results. [Prompt renderer](Support/Contracts/CapabilityTree/ActionTreePrompt.swift) · [Agent selection and sampling](../Agents/Support/Context/AgentPromptRegistry.swift)
- [x] Support `hidden: true` on both `@Action` and `@State`. Filter before discovery, State sampling, prompt rendering and Tool schema generation. Preserve native access checks. [Visibility and verification](../../docs/requirements/technical/Actions-Owner-State-and-Visibility.md#model-visibility)
- [x] Declare hidden owner State `System.prompt`. Move paging into its field, retire prompt injection and share one checked command path across scheduled and direct callers. [Design and migration](../../docs/requirements/technical/Actions-Owner-State-and-Visibility.md#system-prompt-state)
- [x] Move task lifecycle, persistence and presentation into [AgentTask](../../docs/requirements/technical/AgentTask-Ownership.md). Retire both Agent-supplied writers. [Engineering checks](../../docs/validation/AgentTask-Ownership.md)
- [ ] Review workspace and messaging as separate capabilities under the [dependency migration](../../docs/requirements/technical/Actions-Owner-State-and-Visibility.md#delivery-and-acceptance).
- [ ] Evaluate semantic and keyword discovery across the Actions tree. Configure which root headings appear, retain startup and explicit mounts, and project confident matches into the current request. [Discovery design and evaluation plan](../../docs/requirements/technical/Actions-Tree-Discovery.md)
- [ ] Extend the Action Capability Tree with local Nodes and recursively mounted external Action Call trees. Preserve Shell ordering and scope completion across hosts. [Technical requirements and acceptance criteria](../../docs/requirements/technical/Actions-External-Subtrees.md)
- [ ] Developer acceptance of the shared Capability Tree and Shell. Each registered type retains one prompt selection across sessions. Each execution owner uses its own bounded root lease. [Ownership design and acceptance criteria](../../docs/requirements/technical/Actions-Prompt-Selection-Ownership.md)

## Action App ownership and UI integration

M1–M3 closed on 2026-12-13. The [verification record](../../docs/validation/Action-App-Cohesion.md) separates automated evidence, simulator builds and device acceptance. The [technical requirements and design](../../docs/completed/Action-App-Cohesion.md) define the boundaries, [delivery order and acceptance criteria](../../docs/completed/Action-App-Cohesion.md#delivery-milestones).

### M1 App ownership

- [x] **P1** Review all 15 Apps against the [Tree directory convention](../../docs/completed/Action-App-Cohesion.md#tree-directory-convention). Start with Speech and Vim. Verify unchanged Node paths, installed members, Channels and localized resources.
- [x] **P2** Move feature protocols and construction into each App. Pilot Expression, then Editor, Web and Vim. Verify that adding a self-contained App requires no shared host edits. [Contract placement](../../docs/completed/Action-App-Cohesion.md#contract-placement) · [Assembly design](../../docs/completed/Action-App-Cohesion.md#proposed-assembly-flow)

### M2 UI SDK and collaborative windows

- [x] **P3** Support App-owned page factories, menu entries, window renderers and lifecycle bindings. Verify installation, rollback and retirement without feature branches in the UI root. [UI SDK design](../../docs/completed/Action-App-Cohesion.md#app-owned-interfaces-on-the-ui-sdk)
- [x] **P4** Route human and Agent commands to the same authorized business instance. Prove shared window state, private page interaction and stale-command rejection in Album. [Shared control design](../../docs/completed/Action-App-Cohesion.md#shared-state-and-concurrent-control) · [Pilot checks](../../docs/completed/Action-App-Cohesion.md#migration-pilot-and-acceptance)

### M3 App migration and regression coverage

- [x] **P5 implementation** Migrate each [UI batch](../../docs/completed/Action-App-Cohesion.md#p5-migration-batches) and retire its previous bindings after verifying the replacement. Track each batch separately.
  - **5.1 Album** — Page, window, selection identity and media routes migrated. See the [cross-input tests](../../Tests/Actions/UI/AlbumNavigationTests.swift).
  - **5.2 Editor, Vim and Web** — Typed workspace wiring and window renderers migrated. The integrated suites exercise window selection, draft generation and joined shutdown.
  - **5.3 Settings, History and Diagnostics** — Settings owns its manual screens. History owns the record menu, routes and native record views. Speech detection owns the diagnostic controls. The production simulator probe verifies startup and provider save/readback.
  - **5.4 Avatar, Expression and Task** — Keep the shared Home and Island surfaces. Each App binds its own presentation or task port. The engineering suites cover producer identity and completion.
  - **5.5 Camera, Speech and NexArm** — Camera owns the capture window, Speech constructs the voice and detection sessions, and NexArm groups connection, motion and tracking. The signed iPhone build passed. Device acceptance is tracked below.
- [x] **P6** Remove remaining obsolete paths, update authoring guides and templates, and enforce the [acceptance checks](../../docs/completed/Action-App-Cohesion.md#migration-and-acceptance) with a self-contained App fixture and integrated regressions.

### Physical-device acceptance for P5.5

- [x] Camera preview opened, the green camera indicator cleared after closing, and reopening restored a responsive preview on the installed iPhone build.
- [x] Speech detection produced live feedback and returned to its idle button after cancellation.
- [x] The operator confirmed that the microphone indicator cleared after cancellation with other listening sessions stopped.
- [x] The operator confirmed NexArm connection, motion cancellation and shutdown with the peripheral present. See the [verification record](../../docs/validation/Action-App-Cohesion.md#device-resource-handoff).
