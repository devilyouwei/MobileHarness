# Xcode Application Project

## Responsibilities

The project builds and signs the iOS hosts, provides device, simulator and model validation schemes, and mirrors source directories in the navigator. Each source has one compilation owner. Shared package sources stay out of App Sources.

## Source and target ownership

MobileHarness and MobileHarnessSimulator compile the App entry, Composition and system callback adapters. AppStorage owns ApplicationContainer.swift. The Foundation-only AppLifecycle target owns ApplicationLifecycle.swift. [Package.swift](../Package.swift) and project.pbxproj define membership and exclusions.

HarnessKit supplies shared modules. The MOBILEHARNESS_BUILD_VARIANT=simulator variant excludes the default device-only Gemma CoreAI backend. Agents, Actions, Gateway, UI, foundational modules and model adapters compile in their package targets. The project references those sources for navigation only. [ChannelBindings](../MobileHarness/Actions/Support/Contracts/ChannelBindings.swift), NodeClient, [ManagedState](../MobileHarness/Actions/Support/Contracts/ManagedState.swift) and ActionShell belong to FunctionContracts. The Contracts group keeps [Channel registration](../MobileHarness/Actions/Support/Contracts/ActionShell.swift), [round admission](../MobileHarness/Actions/Support/Contracts/Round.swift) and [results](../MobileHarness/Actions/Support/Contracts/RoundResult.swift) in FunctionContracts. The [Composition group](../MobileHarness/Actions/Composition/README.md) contains the host assembly and catalog. Support shows [ActionLocalization](../MobileHarness/Actions/Support/ActionLocalization.swift) and [ActionShellPrompt](../MobileHarness/Actions/Support/ActionShellPrompt.swift) in Actions. Execution shows [ResourceCoordinator](../MobileHarness/Actions/Support/Execution/ResourceCoordinator.swift) in ExecutionRuntime.

The [Injection group](../MobileHarness/Actions/Support/Injection/README.md), including [ChannelState](../MobileHarness/Actions/Support/Injection/ChannelState.swift), belongs to the Actions package target. AgentContainer, AgentFailure, the role containers and Support/AgentContainerLifecycle appear in their owning groups. Agents owns its failure channel. The UI package owns pages and native rendering resources. Workflows belong to their business modules.

Writer projects its tool definitions from the Actions Tree folder, including the root send Action, Task and Workspace. Their string catalogs belong to the Actions build plugin.

Source groups mirror physical directories and reference existing files. Current targets and source files define ownership. See the [architecture](../MobileHarness/README.md) and [App composition](../MobileHarness/App/Composition/README.md).

## Configuration and resources

[Config](../Config/README.md) owns shared build settings, permissions, entitlements and AppInfo.plist. The ignored Local.xcconfig holds local signing settings. The final bundle check verifies CADisableMinimumFrameDurationOnPhone from AppInfo.plist. The requested refresh rate does not establish actual device performance.

The project omits DEVELOPMENT_TEAM. Device hosts and extensions import local signing through Shared.xcconfig. The extension inherits GENERATE_INFOPLIST_FILE and defines its own plist, display name, isolation and permission overrides. Config/InfoPlist.xcstrings appears with other Config files. IslandStatus.xcstrings appears under UI/Components. Navigator placement and resource build membership are independent. Framework entries must reference valid files or SwiftPM products. Delete stale references and empty groups when removing sources.

Device and simulator resource lists stage model catalogs and licenses only. Weights, graphs and tokenizers stay outside the bundle. SwiftPM declares Agent, Skill and Core protocol resources. Scheme cleanup and final package checks prevent stale incremental resources. See [Resources](../MobileHarness/Resources/README.md).

## Build interfaces and acceptance

scripts/check.sh checks source boundaries, target ownership, tests and project metadata. scripts/build-ios.sh builds MobileHarnessSimulator, ModelKitRuntime, ModelKitNemotron, ModelKitSilero and ModelKitAppleLLM in sequence and verifies packaged resources. The MobileHarness scheme supports signed device builds. See [scripts](../scripts/README.md) for commands and toolchain constraints.

Real models, microphone input, playback, camera, Bluetooth, robotic arm behavior, native interaction, latency and sustained thermal performance require separate acceptance. Record runs, installations and failures in [validation](../docs/validation/README.md) and navigation or ownership changes in [history](../docs/history/README.md).

## Test navigation

Tests contains engineering regressions. Experiments contains Python model experiments, datasets and configuration outside App and SwiftPM compilation. Both groups follow directory ownership. The root Package.swift lists test membership through testSources. When moving a file, update its source path and navigator group together and preserve existing file IDs and target settings.
