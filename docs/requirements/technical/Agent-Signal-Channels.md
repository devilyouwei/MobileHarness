# Agent Signal channel registration

Each bundled role declares its directed execution requests and result ingress alongside peer communication in Agent.json. Agents validates required declarations before activation and registers each endpoint incarnation. Gateway owns bounded, in-memory channel definitions and membership. Identical declarations share a definition while each participant has its own directions and handlers. App can use the same registration facility for system endpoints. The Agents runtime registers its own sender for task termination and activity notifications. Every addressed send carries an authenticated source endpoint.

Agents binds the Actions service using the execution host supplied by composition. The Tool terminal uses `tool.call.result.v1`. The Action terminal uses `action.call.result.v1`. A request travels from the caller to the service once. An execution terminal travels from the service directly to the original caller incarnation once per delivery attempt. Each handler consumes its own direction locally. Transport acknowledgments carry no duplicate business result. The result ingress can settle a pending Tool while its request is still awaiting acknowledgment. The caller can submit independent Tools concurrently or await a dependency before submission. Actions owns Action scheduling and physical resource arbitration.

Migrate the bundled role schema, Agents configuration projection, role binding and execution transport, Gateway membership checks and App startup. Remove the shared results endpoint and the bundled feedback field. Role code owns the projection of execution facts into local model input. Retain typed requests, task-scoped events, finite capacities, stale endpoint rejection, cancellation and cleanup.

Verify missing declarations at load, multiple users of one channel, forbidden senders, same-owner concurrent Tool results, ordered Tool workflows, Action settlement, shutdown and endpoint replacement. Update the Agents, Gateway and App technical descriptions, run the repository checks and iOS build, and report each validation category separately.

Validate bundled peer and publication dependencies at resource load. A round branch seal racing with explicit cancellation should propagate cancellation to its workflow, consistent with the whole-round seal.

## Implementation and acceptance

| Owner | Change | Observable acceptance |
| --- | --- | --- |
| Agents resources and AgentConfigurations | Project the six version-15 role resources into version-11 communication declarations. Validate required protocol, direction and unique execution lane names. | Removing a required Assistant protocol reports its role and protocol during load. A Writer request and terminal mapped to one name fail validation. |
| Gateway SignalTransport and SignalRequest | Retain bounded channel definitions in memory. Bind sender, handler and contract to the endpoint token and declared channel. | Writer and Assistant share a definition. Memory cannot send. A retired token fails and the surviving participant continues. A compatible re-registration preserves the handler. |
| Agents AgentContainer, AgentGatewayAssembly and InputGateway | Bind the injected Actions execution host when Agents starts, bind each role's actual endpoint and register the runtime sender. | No execution endpoint exists after App configuration alone. Agents startup creates it. Failed startup unwinds in reverse lifecycle order. |
| Agents ActionExecutionTransport and Actions FunctionContracts | Deliver Tool completions and Action terminals on separate named channels. Validate the lane, originating owner, session and execution identity before local consumption. | A request still in flight receives its result. An Action payload on a Tool result route fails. Remapped Tool channel names work without changes to Actions. |
| Agents workflows and Actions Shell | The role selects independent Tool submissions or awaits dependencies. The Shell owns Action scheduling. | Keep Tool A active until B has completed for the caller. Verify each value for one or two caller endpoints. Run the ordered presentation Tool workflow and the Action FIFO/control tests. |

[Verification results](../../validation/Agent-Signal-Channels.md) cover the focused scenarios, broader checks and device acceptance limits.
