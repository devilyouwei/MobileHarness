# Actions Support and Composition ownership audit

## Scope

The review covered the 104 Swift files present in the two directories before the change. Support contained 65 contract files, 16 Shell files, seven call adapters, five function mechanisms and one localization loader. Composition contained ten files. The review also covered the Shell prompt resources, the build manifest, Xcode navigation, Node factories and the clients of the domain contracts.

## Findings and disposition

| Source area | Finding | Result |
| --- | --- | --- |
| Support/Contracts | Domain ports were interleaved with execution contracts. Some contained executable business rules, including camera capture limits, diagnostic readiness and Editor path validation. | [Package.swift](../../Package.swift) selects 20 domain sources under Tree for the same public FunctionContracts target. Camera, Speech, Avatar, Expression, UI, Editor, NexArm, Settings, Task and System own their respective sources. Existing clients retain their imports and qualified names. |
| Support/Contracts/CapabilityTree | Rendering looked for a root Action named load and inserted English usage text even when rendering another language. | System owns the localized load documentation and bilingual guide. The renderer handles headings, visibility, expansion counts and Node-supplied content. |
| Composition/BehaviorProtocolBindings | One switch encoded receipt behavior for nine Apps, including Camera and History exceptions. | Each owning App declares its returning Tool members. Composition registers these policies by the compiled App ID. The completion-only default also applies to root and unknown domains. |
| Composition/ActionsBusinessAssembly | Local versus cloud model selection, provider construction and speech preference projections depended on Settings business rules. | Settings resolves Writer, Decision and Home selections and projects the detector preferences. Composition connects the results to the host. |
| Composition/ActionsBusinessAssembly | Capture lease requirements, motor ID formatting and the link between motor resources and native stop were defined at the execution root. | Camera supplies its capture resource. NexArm supplies motor resources, stop callbacks and the adapter to the shared coordinator. |
| Composition/ActionsBusinessBindings | Voice construction inputs and outputs, camera maintenance and Bluetooth snapshot protocols described individual capabilities. | Speech owns its assembly contracts. CameraCoordinator and BluetoothWorkflow implement their narrow host ports directly. |

## Shared interfaces retained

Support/Call, Function, Shell and Localization operate on declarations, invocation context, resources, output or packaged strings. The Shell guide uses real Node paths as scheduling examples. ActionAssemblyRequest and ActionUIFacades aggregate interfaces across multiple Apps. ActionExecutionContext carries the caller's workspace editor grant as well as request, session and reply identities. These shared structures do not choose a workspace, device or model.

Composition explicitly connects installed Apps, registers native surfaces and coordinates worker shutdown and rollback. ActionEndpoints and RuntimePresentation retain the attachment lifetime and forward to the owning capability. These files still refer to concrete Nodes at the composition boundary. Domain sources and runtime targets are listed in the [Actions module guide](../../MobileHarness/Actions/README.md#source-and-target-ownership).

## Verification on 2026-12-12

| Check | Result |
| --- | --- |
| Engineering checks | `./scripts/check.sh` exited 0, including the architecture checks, 26 Python regressions, Swift format, both Swift test phases and plist validation. The first phase included 1,305 integration tests. The Tool receipt regression exercised 16 paths. Opt-in device tests were skipped. |
| iOS build | `./scripts/build-ios.sh` exited 0 for all five simulator schemes. Agent resource packaging, the embedded Live Activity and English and Simplified Chinese resource checks passed. |
| Source and documentation | The selected Tree sources compile in FunctionContracts. Local Markdown link targets and diff formatting were checked. |
| Research-tool regressions | Not run. No experiment runner changed. |
| Real-model experiments | Not run. |
| Manual native UI and physical-device acceptance | Not run. |
