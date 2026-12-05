# Manual Navigation and Actions

Users operate native navigation pages by touch. Both a native page and a conversation can request the same business data without opening a page or calling a page presenter.

## In scope

- Preserve non-window feedback, including captions, expressions, toasts, Home indicators and Island activities. A feedback update may display information while a page is visible. It must not navigate, edit a form or activate a page control.
- UI owns routes, local edits, selection, loading indicators and presentation of errors. Keep model-driven window controls scoped to Home business windows. Verify that a window interaction cannot activate a native navigation entry.
- A native page sends a typed business request to its perception Agent. ApplicationControl handles settings and Bluetooth requests and decides whether to answer locally or invoke an internal Tool. The UI consumes the response and owns its display.
- Actions owns device and data operations. A model-issued Action and a code-issued Tool can reach the same installed handler. Directory expansion follows the shared Node rules.
- For Bluetooth, let the caller obtain device IDs and names while the page is closed. Closing a page must not cancel another caller’s scan.

## Proposed implementation order

| Step and owner | Existing files to trace | Removal or change |
| --- | --- | --- |
| 1. Bluetooth business operations | NexArmControlService.swift, NexArmDeviceAdapter.swift, BluetoothWorkflow.swift, BluetoothInteractionWorkflow.swift, SettingsBluetooth.swift, BluetoothViewReadings.swift | Separate scan ownership from page visibility. Derive observations from the device service. Define how scan completion, empty results, cancellation and failure reach each caller. |
| 2. Perception and page response | ApplicationDeviceWorkflow.swift, ApplicationSettingsRequests.swift, ApplicationSettingsSignals.swift, ApplicationCommandExecution.swift, ApplicationControlFunctions.swift, MemoryHistoryWorkflow.swift | Replace commands that push results to settings pages with typed replies or subscriptions. Remove the matching internal Tool grants when their callers migrate. |
| 3. Resource, provider and history pages | SettingsModels.swift, SettingsProvider.swift, ResourceNoticesCommands.swift, HistoryActionApp.swift, HistoryPresentationAdapter.swift | Retire page-only display commands. Split mixed query/display handlers first. Preserve transaction results, rollback, credential staging and request correlation. |
| 4. UI and composition | ApplicationRootView.swift, NavigationState.swift, PresentationInteraction.swift, ActionsBusinessAssembly.swift, RuntimePresentation.swift, ServiceFactories.swift | Bind data ports to the request owner and presentation to UI. Audit Home component activation, coordinates and stale snapshots for indirect navigation. Remove unused page presenter bindings. Trace manual OS settings links in CameraConversationSurface.swift and BluetoothWorkflow.swift and keep user-initiated navigation with UI. |
| 5. Verification | Actions contract tests, ApplicationControl request tests, App composition and native UI acceptance | Exercise touch navigation, model-call rejection for page controls, scan results through both protocols, overlapping callers, a late page reply and one delivery of each failure. Reconcile catalogs, localized instructions, tests and technical READMEs. |

## Commands and entry points

- Remove the page writes `Settings.Bluetooth.showBluetoothSettings`, `Settings.Provider.showProviderResult`, `Settings.Models.showResourceFailure`, `showResourceOperationFailure` and `showResourcePreferenceFailure` from the callable catalog and their callers. The UI can still present the corresponding request failure via its existing feedback surface. Keep the Home connection indicator.
- Split `Settings.Models.showResources` and `History.showHistory` into a data response and local rendering. Migrate the Memory caller and the ApplicationControl workflows before deleting old bindings. Preserve provider saves, resource operations and history queries with their existing validation.
- Check both interaction paths on the Home settings gear in CameraConversationSurface.swift. Preserve physical touch, remove the synthetic navigation callback and verify that coordinates and stale window captures cannot reach native navigation either.
- Verify with the native page closed that Tool and Action callers can obtain scan results for their own request. Cover zero devices, delayed discovery, adapter failure and cancellation. Exercise manual save and history refresh, shared scans, and continued caption, expression, toast and Island feedback.

The Bluetooth settings view owns its cancellable scan request and renders typed results. ApplicationControl observes the service snapshot through its device access port and supplies live connection and telemetry data to the UI. The native device service owns shared discovery demand, bounded sampling and teardown.

## Validation

The [validation record](../../validation/Manual-Navigation-and-Actions.md) describes the simulator probe, catalog checks and execution results.
