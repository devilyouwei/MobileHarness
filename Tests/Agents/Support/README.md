# Support tests

Agent lifecycle, role and evaluation tests use real interfaces and explicit fixtures to verify observable behavior, failures, cancellation and cleanup. Real models and devices require explicit opt-in.

## File ownership

- [ContainerExecutionFixtures.swift](ContainerExecutionFixtures.swift)
- [DirectInputSupport.swift](DirectInputSupport.swift)
- [FixedTextChat.swift](FixedTextChat.swift)
- [FixtureCommunications.swift](FixtureCommunications.swift) provides peer bindings and a native chat fixture that uses the worker’s direct lifecycle operations.
- [SpeechRequestProbe.swift](SpeechRequestProbe.swift)

[WorkflowCatalogFixture.swift](WorkflowCatalogFixture.swift) installs production Action declarations for the original AppWorkflowTests target. IntegrationTests uses ActionCatalogFixture from Actions/Support. Each target initializes independently of other processes.

DirectInputSupport builds isolated Speech sessions for deterministic PCM fixtures. Production roles receive typed Speech results.
