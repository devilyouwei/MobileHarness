# Actions open items

Discuss the proposed change and its verification with the developer before editing implementation or test code. Wait for explicit approval to make those edits. After presenting the outcome, remove an item only when the developer confirms completion or explicitly abandons it. Delete this file only after the developer has confirmed the disposition of every item.

- [ ] Continue reducing the reflected Actions prompt. State compaction has not started. Next, measure the space used by State field descriptions and sampled values, then compare representations that preserve their meaning. In 11 Assistant requests from one device conversation on 2026-12-06, the rendered tree accounted for about 89–91% of system-message characters. In the last request, UI alone occupied 9,521 of the tree’s 24,125 characters. Compare compact representations of Action signatures and parameters, State schemas and sampled values, and workflow instructions. Use the same mounts and State snapshots to measure each section before and after. Verify that the model can still discover a collapsed node, form valid calls and interpret their results. [Prompt renderer](Support/Contracts/CapabilityTree/ActionTreePrompt.swift) · [Agent selection and sampling](../Agents/Support/Context/AgentActionSessions.swift)
- [ ] Evaluate an optional `hidden` parameter on `@Action` that omits the Action from generated prompts even when the Action itself or its owning Node is loaded.
- [ ] Evaluate semantic and keyword discovery across the Actions tree. Configure which root headings appear, retain startup and explicit mounts, and project confident matches into the current request. [Discovery design and evaluation plan](../../docs/requirements/technical/Actions-Tree-Discovery.md)
- [ ] Extend the Action Capability Tree with local Nodes and recursively mounted external Action Call trees. Preserve Shell ordering and scope completion across hosts. [Technical requirements and acceptance criteria](../../docs/requirements/technical/Actions-External-Subtrees.md)
- [ ] Make Actions a stateless capability service and move prompt selection into Agents. Implemented: Actions keeps all definitions, including root System commands, and renders Action call Markdown, Tool schemas, structured metadata and a verifiable manifest from explicit selections; Agents owns selection, load/unload behavior, GlobalState, retention and manifest-verified usage counting. Remaining: replace implicit root Channel creation with host registration and bounded per-session leases. [Ownership design and remaining work](../../docs/requirements/technical/Actions-Prompt-Selection-Ownership.md#remaining-work)
- [ ] Vim is implemented beside Editor with a selectable Writer backend. Remaining: native UI acceptance, cross-backend handoff checks, paired real-model experiments and the maturity review. Track them in the [Vim TODO](Tree/Vim/TODO.md).

## Action App ownership and UI integration

Track each phase here. The [technical requirements and design](../../docs/requirements/technical/Action-App-Cohesion.md) define the boundaries, [delivery order and acceptance criteria](../../docs/requirements/technical/Action-App-Cohesion.md#delivery-milestones).

### M1 App ownership

- [ ] **P1** Review all 15 Apps against the [Tree directory convention](../../docs/requirements/technical/Action-App-Cohesion.md#tree-directory-convention). Start with Speech and Vim. Verify unchanged Node paths, installed members, Channels and localized resources.
- [ ] **P2** Move feature protocols and construction into each App. Pilot Expression, then Editor, Web and Vim. Verify that adding a self-contained App requires no shared host edits. [Contract placement](../../docs/requirements/technical/Action-App-Cohesion.md#contract-placement) · [Assembly design](../../docs/requirements/technical/Action-App-Cohesion.md#proposed-assembly-flow)

### M2 UI SDK and collaborative windows

- [ ] **P3** Support App-owned page factories, menu entries, window renderers and lifecycle bindings. Verify installation, rollback and retirement without feature branches in the UI root. [UI SDK design](../../docs/requirements/technical/Action-App-Cohesion.md#app-owned-interfaces-on-the-ui-sdk)
- [ ] **P4** Route human and Agent commands to the same authorized business instance. Prove shared window state, private page interaction and stale-command rejection in Album. [Shared control design](../../docs/requirements/technical/Action-App-Cohesion.md#shared-state-and-concurrent-control) · [Pilot checks](../../docs/requirements/technical/Action-App-Cohesion.md#migration-pilot-and-acceptance)

### M3 App migration and regression coverage

- [ ] **P5** Migrate each [UI batch](../../docs/requirements/technical/Action-App-Cohesion.md#p5-migration-batches) and retire its previous bindings after verifying the replacement. Track each batch separately.
- [ ] **P6** Remove remaining obsolete paths, update authoring guides and templates, and enforce the [acceptance checks](../../docs/requirements/technical/Action-App-Cohesion.md#migration-and-acceptance) with a self-contained App fixture and integrated regressions.
