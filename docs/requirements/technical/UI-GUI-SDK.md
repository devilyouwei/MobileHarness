# Native GUI SDK and the UI Action app

The first implementation stage targets the UI foundation, its UI Action adapter and the Action and State macros. Other apps continue to use existing registrations. Full regression, native interaction and model acceptance follow the later app and Skill migration.

## Foundation and public contract

The scene owns window identity, geometry and navigation. Contributed content uses the same WindowHost and the same input and screenshot surface as built-in content. Developers use native views with explicit component metadata and handlers. A snapshot describes supported controls, their public values and operations. Private drafts and secure input stay in the view. The UI Action app dispatches against the recorded instance and checks the live surface before invoking the handler. Toast is observable transient presentation. A business operation retains its own completion semantics.

## Implementation

Extend WindowState, the root renderer and PresentationCapture. Adapt Album photos and Home window controls, backed by native SwiftUI components. Provide typed editing, selection, activation and content zoom through the existing snapshot session. Preserve existing coordinate input. UI modules share one app identity. Action and State macros declare an app-relative path. Generate read-only State descriptions for scoped readers, including structured fields and media.

The UI and Actions READMEs own the public interfaces. Window, Shared, Album, Settings, Action Window and the macro README own their local mechanics. Application composition injects the existing scene services. Later work moves role grants, startup loads and Skill removal through the Agent boundary.

## On-demand UI components

Keep window operations, window inventory, registered controls and window screenshots on the UI root. Move activity control, transient notices and native navigation observations into UI.Island, UI.Toast and UI.Navigation. The parent mount lists the available child summaries. Each child contributes its own actions, state schemas and localized documentation only when selected. Keep the existing service lifetimes and bind internal role activity tools directly to the new canonical paths.

Update Actions/Tree/UI, its scoped resource catalogs, the Actions tree inventory and the role tool declarations in Agents. Verify parent-only loading, independent child loading and unloading, localized discovery, and the existing island lifecycle tests.

## Review surface

| App module | New actions | Published State |
| --- | --- | --- |
| Window | inspect, resize, operate | windows, components |
| Toast | inspect, show, dismiss | visible |
| Presentation | Captures use the Window actions | screenshots |

The [UI app entry](../../../MobileHarness/Actions/Tree/UI/UIActionApp.swift) publishes the catalog and its read-only bindings. The [workflow instructions](../../../MobileHarness/Actions/Tree/UI/Resources/Instructions.en.md) distinguish window size, content zoom and input dispatch. Source-built apps can contribute a window renderer or a named touch-only page to the existing scene. Voice exposure of new paths, inference-time mounting of the full State tree and model audio adaptation belong to the subsequent Agent migration.

## Acceptance

Check shared geometry after moving one window, separate state for separate instances, the active navigation target over a retained Home, single-use input, duplicate component IDs, disabled controls, expired captures, field bounds, private values, content zoom versus window maximization, and transparent Toast expiry. Compile the integrated application during development. Defer engineering tests, experiments and device acceptance to the coordinated validation phase.

The [source-built Action app plan](Action-App-Packages.md) covers migration of business owners and discovery after the GUI stage.
