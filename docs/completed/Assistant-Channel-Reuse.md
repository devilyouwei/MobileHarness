# Assistant channel reuse across turns

Implemented 2026-12-17. See the [validation report](../validation/Assistant-Channel-Reuse.md) for tests and remaining device acceptance.

## Failure and scope

Opening a second round can fail before Chat dispatch when the Assistant has also obtained an owner credential for a direct Tool in another session. Inference, Decision and speech Island publications each have their own session. Looking up their persistence must leave the conversation's original peer sender intact. A failed round opening can retain pending user input and cause repeated retries. Queue admission and the model are downstream of this defect.

## Contract

The AssistantChatWorker in Agents/Assistant/Workflow owns the association between a session and its AssistantInvocationPorts. Reuse the same object for persistence and Channel dependencies throughout its live lifetime. Keep the existing worker and session validation in AssistantActionBindings and the identity comparison in Actions. Keep the prompt, credential and private State local to each owner. Direct callers need no root Channel. Use a weak index with dead entries reclaimed on new lookups. Credentials and channel leases already bound by the Actions installation retain live ports. The index must never keep them alive after teardown.

## Verification

Exercise AssistantPromptBinding, OwnerRegistry and ActionShell in Tests/Agents/Core/ContainerContextTests.swift. Open a conversation round, acquire a direct-only Island credential, then run a second round on the original Channel. Interleave another scheduled session and confirm isolation, reuse, and teardown. Document the binding lifetime in the Assistant, Workflow and test Core READMEs. Run focused integration checks, scripts/check.sh and scripts/build-ios.sh. Distinguish device log correlation from device acceptance of the fix.
