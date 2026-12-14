# Lifecycle tests

App workflow and composition tests exercise observable behavior, failures, cancellation and cleanup through production interfaces and explicit fixtures. Real models and devices require explicit opt-in.

## File ownership

- [ApplicationEnvironmentInputsTests.swift](ApplicationEnvironmentInputsTests.swift)
- [ApplicationLifecycleTests.swift](ApplicationLifecycleTests.swift)
- [IndependentOutputTests.swift](IndependentOutputTests.swift) exercises independent deliveries and the production Assistant transport, including Tool failure before generation completion, cancellation and ordered Action submission.
