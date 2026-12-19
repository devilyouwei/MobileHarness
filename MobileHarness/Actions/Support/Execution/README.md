# Shared Actions execution

[ActionExecutionCoordinator](ActionExecutionCoordinator.swift) connects one installed catalog to two independent entry points. [Shell](../Shell/README.md) owns ordered Action work. Direct Node calls return to their caller. Both paths share the container's preparation port, admission, lifecycle and resource permits. This directory and Shell compile together in ExecutionRuntime.

[ActionExecutionCoordinator.swift](ActionExecutionCoordinator.swift) is the facade. ActionsContainer builds it from the container's own preparation/execution and the resource definitions supplied at composition; it owns an ActionsAdmission gate in the same file that opens at start and closes at invalidation or stop. suspend cancels and joins scheduler, direct and resource work and releases leases so the Shell can reopen. shutdown additionally closes the Shell permanently and preserves primary and cleanup failures. Agents binds the execution host once at service startup through bindFeedback, supplying the endpoint-identity check and the feedback exit; before binding, scope checks pass and feedback reports closed. Direct Tool calls, scheduled Action calls and resource leases use the same preparation, permit and cancellation contracts. The direct dispatcher verifies the supplied owner against the source and any operation already on the request before preparing a provider call. It rejects a second active call with the same owner, execution ID, input and optional round correlation before starting its handler. State nodes are `actions.scheduler`, `actions.direct` and `actions.resources`.

[Config.swift](Config.swift) defines capacities, deadlines and scheduler defaults. Root and business Channel limits apply only to scheduled admission. See [Shell capacity](../Shell/README.md) for waiting and overflow. The coordinator binds execution feedback once per installation and reopens admission only after suspension cleanup.

## Direct calls

A local Node uses DirectExecutionDispatcher with no execution owner. The dispatcher allocates a request ID and leaves source and session empty. It shares capacity, validation, resource arbitration, cancellation and shutdown with provider calls. Provider calls carry a verified owner, scope, optional round correlation and any authorized attachment. Round correlation neither opens a batch nor participates in Shell settlement. They remain subject to manager checks.

Tool calls have no scheduling Channel. Each admitted call goes from ActionExecutionCoordinator.execute to DirectExecutionDispatcher in its own task, independently of other calls, including calls to the same function. A Tool never enters a root or business Channel and an Action wait cannot hold it. Tool requests use the direct execution interface and return results in process. Resource permits, admission capacity and explicit ordering chosen by the caller still apply.

[DirectExecutionDispatcher.swift](DirectExecutionDispatcher.swift) admits up to 128 active Tool calls and rejects overflow with directCapacityExceeded. Each accepted direct Node call starts its own task and can run alongside other calls. A caller that requires ordering awaits each completion before submitting the next call. The dispatcher validates endpoint scope, prepares the Tool and rechecks admission. It constructs a fresh invocation with explicit direct ports and, for authenticated calls, a separate OwnerCredential. A native call may include a credential without an execution owner. A native Node call leaves the source and execution session empty and grants no endpoint authority. Resolving private State requires a live credential for this installation. No root lease or event source is inherited. Direct load and unload use the explicit grant to resolve System.prompt. An absent required slot fails with missingDependency before the shared resource permit is acquired. It discards preparation on every terminal path. Caller cancellation, suspension and stop join actual work.

## Resources

[ResourceCoordinator](ResourceCoordinator.swift) is the actor-owned arbiter for declared function and host resources, with live permits, bounded handoff and joined cleanup. Agents-authored opaque owner/preemption policy and Actions-supplied native stop callbacks reach it through ResourceDefinition at composition. holdings is the sole occupancy authority; device health, physical stop and Channel ordering are separate. Public snapshots are unlocked or locked(ExecutionOwner?), where nil means host use; release or late completion removes only its matching token. A definition declares owners, lease requirement, executionGroup, explicit preempts and a stop callback; intersecting multi-resource siblings retire together.

run reserves the actual writer before starting its task, binds owner and held IDs with a ResourceExecutionPermit and removes matching transient holdings after joined return. Effects validate the inherited permit; ended, revoked or handed-off uses reject. Caller cancellation remains cancellation unless a returned report carries an independent real execution or cleanup failure. Lease-bound effects also check the live lease and deadline. Direct use fails immediately on contention with `ResourceError.busy`. The caller can handle the error locally. For a model request the Agents adapter returns a structured `resourceBusy` failure with the call ID. A scheduled job using one resource with waitsForScheduledUse enabled can await temporary occupancy in its existing Channel slot. Up to 256 cancellable waiters per coordinator observe release and revalidate before claiming the resource. All affected siblings are reserved before awaiting stop/cancel/revoke/join, and a successful handoff stays reserved until the exact requester grants or retires it. The handoff itself waits for revocation, native stops and prior uses to finish, with no internal timeout. If a stop stalls, the resources remain occupied. After cleanup, acquisition rechecks cancellation and admission before granting a lease. Software cleanup never proves hardware stop, arrival or clearance.

| Boundary | Limit / policy |
| --- | --- |
| Resource definitions / owners each | 64 / 128 |
| Standalone lease request | One to eight resources |
| Resources per invocation | Up to eight through the FunctionContracts invocation limit |
| Live leases | 32 |
| Active uses / retained cleanup attempts | 256 / 32; unfinished cleanup retained |
| Cleanup subscribers | Eight observers per in-flight handoff, sharing its cleanup task |
| Lease duration | >0 through 60 seconds, explicit renewal |
| Resource waiting queue | Direct conflicts fail immediately. An eligible single-resource scheduled call may wait for release within the active-use bound. |

The [Execution coordinator](ActionExecutionCoordinator.swift) connects resource revocation to cancellation of scheduled Actions. ResourceCoordinator invokes the supplied revoke callback and joins cleanup.

Production camera capture requires its persistent lease, acquired through CameraResourceBinding through the same execution coordinator. NexArm's six motors share a writer group and run through the execution coordinator's current-context resource run. Manual Settings control is an explicit host bypass.

Scoped resource closure joins selected uses, lease revocations and existing handoffs. Every selected stop runs even if a sibling fails. Closing a set of operations or an entire endpoint incarnation throws collected native errors after these joins. The resource coordinator retains the first cleanup failure for lifecycle observation.

## Resource lifecycle completion

ActionExecutionCoordinator joins ResourceCoordinator.closeLifecycle during suspension and shutdown. This internal operation propagates native stop and cleanup failures. There is no separate nonthrowing ResourceCoordinator shutdown adapter; standalone resource tests observe the same throwing lifecycle operation. Execution lease scopes and lexical Action scopes remain distinct from shared app State, which has no caller scope.
