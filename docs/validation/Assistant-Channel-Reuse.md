# Assistant channel reuse validation

The [channel reuse contract](../completed/Assistant-Channel-Reuse.md) applies to the Assistant worker and its injected ports. On 2026-12-17 the working tree based on `6fc656a5` included the [input recovery change](Assistant-Input-Recovery.md). Tests ran on macOS 27.2.1 with Xcode 27.2 (27B52) and Swift 6.4.2.

## Reproduction and diagnosis

The two reported issues shared an input and round. The opening path in [AgentOutputRouter](../../MobileHarness/Agents/Support/AgentOutputRouter.swift) sends a failed terminal receipt if Shell registration fails. The Assistant cannot submit the model request until round opening succeeds.

A local replay ran two successive rounds for a single conversation using the installed Shell and the same owner. Both succeeded. An intervening credential lookup for a direct Island session changed the conversation sender object while preserving the original prompt identity. The next registration failed with `invalidInvocation`. The direct session had no Channel. After the change the same replay preserved both identities and reused the original Channel.

Device database transfer timed out and the retry stalled. Temporary copies were removed. The original device trace was not independently recovered. The causal reproduction is local.

## Automated evidence

The [Channel regression](../../Tests/Agents/Core/ContainerContextTests.swift) opened conversation rounds around two direct credential lookups and another scheduled session. It verified Channel reuse, sender isolation and release after revocation. Five focused Swift tests passed, including the existing State, retry and Island scenarios.

A separate local replay ran AssistantExecutionSession, AgentOutputRouter and ActionsContainer with scripted Chat, synthetic audio handles and test Action effects. Three consecutive final transcripts produced three completed turns and three Chat requests. Each turn emitted Island present and end commands, and returned the queue to zero.

The final `./scripts/check.sh` passed 29 Python checks, 2,159 regular Swift tests and 224 live runtime tests. The native presentation phase recorded ten passes, then stopped reporting at the first Web test. All four Web tests passed separately. The five focused tests also passed again after changing the weak test reference to a constant.

The first `./scripts/build-ios.sh` run built four schemes before Xcode reported a changed build model while preparing ModelKitAppleLLM. A full rerun of the command passed all five simulator schemes.

## Offline checks and device scope

All 54 offline Assistant tests passed. The signed Debug build passed code signature and packaged resource checks. It was installed on the paired iPhone 17 Pro and the running process matched the new installation. The build used the existing app identity and data container.

No live inference or physical microphone conversation was run. Device acceptance should verify a second and third utterance after the previous reply and its Island indicator have finished, without restarting listening.
