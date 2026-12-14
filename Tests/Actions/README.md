# Actions tests

Function contracts and business execution. Stand-ins for device, model and presentation endpoints do not prove native effects; resource ownership, cancellation joins, completion semantics and error evidence are verified through production interfaces.

Contracts: declarations and both protocols. Execution: assembly, composition, resources and observation. NexArm: policy, planning and workflows. Camera, Speech, System, History, UI and Vim: their business capabilities.

## Test layers

[Action authoring tests](Contracts/ActionAuthoringTests.swift) cover two providers with the same leaf name, argument isolation, adapter expiry and mixed rounds with missing dependencies. The sender is an in-memory fixture.

Uses the [shared Tests layering](../README.md#测试分层). A mixed row means a file contains both independent logic units and real component collaboration; classify by the actual case boundary, not by the target name.

| Capability | Layer | Files or case groups |
| --- | --- | --- |
| Camera | Unit Tests / Integration Tests | [CameraEnhancementTests](Camera/CameraEnhancementTests.swift) |
| Contracts | Unit Tests / Integration Tests | [ActionAuthoringTests](Contracts/ActionAuthoringTests.swift)、[ActionContractTests](Contracts/ActionContractTests.swift) |
| Contracts | Unit Tests | [ActionDeclarationTests](Contracts/ActionDeclarationTests.swift) |
| Contracts/Functions | Unit Tests | [FunctionContractTests](Contracts/Functions/FunctionContractTests.swift) |
| Contracts | Integration Tests | [UnifiedCapabilityTests](Contracts/UnifiedCapabilityTests.swift) |
| Execution | Integration Tests | [ActionCompositionTests](Execution/ActionCompositionTests.swift)、[ActionLifecycleTests](Execution/ActionLifecycleTests.swift)、[ActionObservationTests](Execution/ActionObservationTests.swift)、[ActionsContainerTests](Execution/ActionsContainerTests.swift)、[BehaviorAssemblyTests](Execution/BehaviorAssemblyTests.swift) |
| History | Integration Tests | [HistoryToolTests](History/HistoryToolTests.swift) |
| NexArm | Unit Tests / Integration Tests | [NexArmAimTests](NexArm/NexArmAimTests.swift)、[NexArmArrivalPolicyTests](NexArm/NexArmArrivalPolicyTests.swift)、[NexArmCausalTests](NexArm/NexArmCausalTests.swift)、[NexArmTelemetryTests](NexArm/NexArmTelemetryTests.swift)、[NexArmTests](NexArm/NexArmTests.swift) |
| NexArm | Integration Tests | [NexArmBluetoothIntegrationTests](NexArm/NexArmBluetoothIntegrationTests.swift)、[NexArmSerialAcceptanceTests](NexArm/NexArmSerialAcceptanceTests.swift) |
| NexArm | Unit Tests | [NexArmConnectionPolicyTests](NexArm/NexArmConnectionPolicyTests.swift) |
| Speech | Integration Tests | [SpeechPlaybackTests](Speech/SpeechPlaybackTests.swift) |
| System | Integration Tests | [ProviderDiscoveryTests](System/ProviderDiscoveryTests.swift)、[ResourceInventoryTests](System/ResourceInventoryTests.swift)、[ResourcePreferencesTests](System/ResourcePreferencesTests.swift) |
| System | Unit Tests / Integration Tests | [ProviderSettingsTests](System/ProviderSettingsTests.swift) |
| UI | Integration Tests | [AlbumNavigationTests](UI/AlbumNavigationTests.swift)、[UIToolTests](UI/UIToolTests.swift) |
| UI | Unit Tests / Integration Tests | [FeedbackActionTests](UI/FeedbackActionTests.swift) |
| Vim | Unit Tests / Integration Tests | [VimDifferentialTests](Vim/VimDifferentialTests.swift), [VimEngineTests](Vim/VimEngineTests.swift), [VimServiceTests](Vim/VimServiceTests.swift); compiled in the separate `VimTests` target |

## Execution and stand-in boundaries

Run `./scripts/check.sh` by default; real deadlines and native window regressions are isolated by the existing serial phases. Model, network and device switches and native standalone entries are listed in the owning capability README and the [execution index](../README.md#执行入口). Record passes, failures and skips separately for each run, and never label stand-in results as native acceptance. `swift test --filter VimTests` runs the Vim target alone.

## Helper code

[NexArmLegacyArrivalTracker](NexArm/NexArmLegacyArrivalTracker.swift)、[NexArmLegacyDiagnosticController](NexArm/NexArmLegacyDiagnosticController.swift)、[ActionCatalogFixture](Support/ActionCatalogFixture.swift)、[ActionTestRegistry](Support/ActionTestRegistry.swift)、[BehaviorContractFixtures](Support/BehaviorContractFixtures.swift)、[ResolvedCallSupport](Support/ResolvedCallSupport.swift) provide fixtures, probes or registrations for their compilation target; they are not a separate test layer.

## Capability documentation

- [Camera](Camera/README.md)
- [Contracts](Contracts/README.md)
- [Execution](Execution/README.md)
- [History](History/README.md)
- [NexArm](NexArm/README.md)
- [Speech](Speech/README.md)
- [Support](Support/README.md)
- [System](System/README.md)
- [UI](UI/README.md)
- [Vim](Vim/README.md)
