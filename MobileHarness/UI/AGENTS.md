# UI development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and the README for each affected view or component.

## Ownership

| Area | Responsibility |
| --- | --- |
| Module root and [Root](Root/README.md) | UIContainer, neutral public contracts, root composition, navigation and presentation |
| [Shared](Shared/README.md) and [Components](Components/README.md) | Request admission, capture surfaces and reusable native components |
| [Conversation](Conversation/README.md), [Camera](Camera/README.md) and [Album](Album/README.md) | Face, conversation, lens, media and pose presentation |
| [Settings](Settings/README.md) and [Diagnostics](Diagnostics/README.md) | Configuration, observation pages, input and actual results |

## Boundaries

- Keep UI independent of other project modules. Use UI-owned requests and ports. Business Signals, inference, capture acquisition, device execution and persistence belong to their owners.
- Send typed requests to the business owner. Navigation, rendering, input and presentation facts belong here. A presentation receipt can be consumed once and describes only the work the renderer confirmed.
- Keep long-lived capabilities at the root. View appearance and layout manage local rendering and subscriptions. The business owner controls cross-module lifecycle.
- Put feature state beside the feature, reusable components in Components and reusable mechanisms in Shared. Keep Shared independent of concrete features. Root resolves registered page factories. Place feature layouts, menu entries and content-specific window renderers in their owning Action App. Keep manual navigation and input out of the Agent control registry. Keep module-level APIs and failures at the module root.
- Check session, generation and revision. Distinguish admission, presentation and completed animation. Keep English and Chinese state, errors and affordances consistent.

## Using the GUI SDK

Keep native navigation and forms in SwiftUI. Register only controls inside a Home business window for model-driven input. Bind each registered control to its existing handler. Register the public control ID and supported operations with the active surface. Use PresentationButton for activation, the typed modifiers for native fields, toggles and pickers, and PresentationZoomView for content zoom. Keep credential values and private drafts out of exported descriptors.

Use WindowState for shared focus, placement and size. Keep per-window content selection and drafts with the owning instance. Register a content renderer or a page factory for a new app. Let the host retire it after its instances close.

For example, the camera close control submits its typed request. The camera transaction owner decides media disposition and UI reports the actual result. Cover stale receipts, cleanup and operability after failure in the [UI tests](../../Tests/UI/README.md). Validate touch behavior on the native surface.

## Public State ownership

Expose ordinary typed native results and lifecycle/accounting values only. Do not add public Agent State schemas, context paths, generic State registries or model prompt serialization. Actions Apps own all public State projection. Internal observable/native state remains with its capability owner.
