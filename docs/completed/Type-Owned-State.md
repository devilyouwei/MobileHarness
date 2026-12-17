# Type-owned in-memory State

## Contract and implementation plan

Actions registers the live instance of any Swift class or actor. The dynamic Swift type identifies its private domain within one installation. Repeating registration returns the same opaque grant. Reject concurrent claimants of that type. Revocation or loss of the object ends access. A replacement can acquire a fresh grant and reuse the in-memory values until Actions shuts down. Keep the existing domain bound and reject overflow. Serialized roles, configuration, endpoint, incarnation and session cannot select a domain.

- ActionsContainer and Support/Contracts/ManagedState own registration, lifetime and memory cells. Remove generic persistence readers and invalidation callbacks. ActionShell, ChannelBindings and Injection separate optional credentials from execution leases. Unregistering an owner invalidates its Channels. Closing a session retires its leases only.
- CapabilityTree, PromptTree, CapabilityTree snapshots, DirectExecutionDispatcher and Node calls accept optional authority. Anonymous calls keep shared access. Omit private samples and reject private reads, observations and writes before effects. Check live grants against the installation.
- Agents/Support/AgentOutputRouter binds a verified instance to a single credential. AgentRuntime, AgentRuntimeLogWorkflow, Assistant and Writer use it for snapshots, Tools and scheduled work. Retain execution validation, cancellation and correlation independently.
- Agents/Support/Core/Runtime/AgentManager stops execution admission first and runs stop observers alongside role cleanup. Finish credential revocation after both have joined so a terminal task receipt can still be applied. Cover this order in direct-only stop tests. Shell cleanup must also detach observers of abandoned objects when a successor registers.
- Tree/AgentTask and AgentRepositories keep committed records in memory through task-specific receipts from Assistant invocation ports and Writer delegation. Terminal runtime cleanup removes the corresponding task. Preserve database and recovery behavior. Track [task ownership migration](../requirements/technical/AgentTask-Ownership.md) separately.
- Update MobileHarness, Actions, Contracts, Injection, CapabilityTree, AgentTask, Agents, Assistant, Writer and fixture READMEs. Exercise registration, replacement, two sessions, cross-installation rejection, anonymous access, observation cleanup, direct and scheduled task updates and persistence failures in Actions and Agents tests. Run engineering checks and iOS builds.


## Delivery

Implemented on 2026-12-18. Actions uses the dynamic Swift metatype as the domain key and the reflected name for diagnostics. Static workflow instructions can mention a private path. Anonymous snapshots omit the field, value and manifest entry. AgentTask business ownership remains a [separate requirement](../requirements/technical/AgentTask-Ownership.md). See the [validation record](../validation/Type-Owned-State.md).
