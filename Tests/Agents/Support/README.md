# Support tests

WorkflowCatalogFixture and ContainerExecutionFixtures install and verify only Actions declarations. Every required Tool must have an installed direct descriptor. FixtureExecutionEngine forwards interruption by handle and full retirement by handle set. Recording schedulers that copy handlers start their task Node explicitly. Assistant setup calls the real Node with the same owner credential used by the workflow.

Agent lifecycle, role and evaluation tests use real interfaces and explicit fixtures to verify observable behavior, failures, cancellation and cleanup. Real models and devices require explicit opt-in.

## File ownership

- [ContainerExecutionFixtures.swift](ContainerExecutionFixtures.swift) supplies a registry for isolated task Node startup and bridges synthetic role prompts to separately installed test handlers by canonical wire address. The fixture registry is detached from a production installation. The synthetic directory and recorder use the fixture credential. The Shell dispatches ordered context commands to the System handler. The lease acquisition hook can retire an owner before the router revalidates the returned lease. FixtureRoundHooks can suspend scheduled admission or reject an Action batch boundary inside the real ActionShell. FixtureActionReceipts keeps bounded terminal evidence for lifecycle and observation tests, deduplicating execution IDs and counting evictions. Real installation identity and stale-reference rejection are exercised in Actions contract tests.
- [DirectInputSupport.swift](DirectInputSupport.swift) retains the running Assistant and Actions host during history requests and joins both during shutdown.
- [FixedTextChat.swift](FixedTextChat.swift) supplies synthetic prompt fixtures. Only tests construct and activate a standalone CapabilityTree when no live host exists.
- [FixtureCommunications.swift](FixtureCommunications.swift) provides peer bindings and a native chat fixture that uses the worker’s direct lifecycle operations. FixtureNativeChatState supplies provider definitions from the fixed registry for sessionless tests.
- [SpeechRequestProbe.swift](SpeechRequestProbe.swift) supplies speech handles and synthetic start, finish and abort receipts for isolated workers.

[WorkflowCatalogFixture.swift](WorkflowCatalogFixture.swift) installs production Action declarations for the original AppWorkflowTests target. IntegrationTests uses ActionCatalogFixture from Actions/Support. Each target initializes independently of other processes.

VisionFixture binds the Actions inference actor to the production semantic consumer for deterministic frame delivery. DirectInputSupport builds isolated Speech sessions for deterministic PCM fixtures. Production roles receive typed Speech results.
