# Application root and navigation

ApplicationRootView mounts the persistent Home surface, navigation, window host and scene overlays. App injects the session and presentation ports used by routed pages.

## Responsibilities and interfaces

NavigationState.registerPage installs a view factory under appPage:App.Page and returns its destination. The normal navigation stack renders and confirms that identity. An active stack entry prevents unregistering its renderer. Existing built-in destinations keep their raw strings.

Root composes the feature states created by UIContainer, reusable components and the ApplicationRootProviding and ApplicationSessionProviding interfaces injected by App. It owns page routing, persistent home mounting, the Window and Island hosts, and global transient notices. The injected owners supply business operations, devices and models.

| File | Responsibility |
| --- | --- |
| ApplicationRootPorts.swift | Root configuration, notices and session content interfaces |
| ApplicationRootView.swift | Page composition, routes and attachment of global overlays |
| RootToastHost.swift | One noninteractive scene window for the current notification, above navigation and sheets |
| PersistentHomeNavigation.swift | Transparent navigation with stable Face identity |
| NavigationState.swift | Navigation container, path, presentation and state |
| NavigationContext.swift | Page, item and overlay identity and presentation confirmation |

UIContainer assembles navigation. A path change advances its generation and enters transitioning. The destination confirms its own appearance before the route settles. Late confirmations are rejected. Album context consumes the existing UIAlbumContainer snapshot.

## Home and scene overlays

Face and navigation are stable siblings. WindowHost occupies the persistent home content above Face. Navigation covers home and its windows and blocks their touches and accessibility. Crossing the home boundary updates window visibility while root listening and camera authorization retain their own lifetimes. UIContainer and the component owners manage background rendering and root teardown.

IslandHost uses a dedicated scene window outside navigation. Its state and expansion preferences persist across settings, records and detail pages. Root reads replacesSystemStatusBar and forwards the bottom of IslandState.localFrame to WindowHost as topBoundary. The maximized window fills the viewport around the Island. A system Live Activity tap activates the scene. Returning preserves navigation and window preferences, and cold launch uses the normal home route.

ApplicationRootView mounts one bottom Toast for the active scene, 56 points above the bottom safe area. RootToastHost uses a transparent window above navigation and app sheets, leaves the key window untouched and passes input through. HomeNoticeState owns the current text, severity, replacement and expiry. Classified errors and settings notifications use the same display. A model being prepared appears in the expanded Island. The home retry control and waiting eyes use the preparation state independently.

Home and the startup placeholder share a background gradient from RGB(0.08, 0.20, 0.32) to black. It extends beyond the safe area and ignores touch and accessibility. Camera, Face and overlays retain their order. The home runtime log uses UI's root log state. Its overlay aligns to the trailing edge during an active voice session to leave the bottom center clear for the listening wave. [Runtime log](../Components/RuntimeLog/README.md)

## Routes and settings

Native controls call NavigationState.show directly to update the stack. The Home settings gear, native page controls and credential sheets accept manual input. Home windows provide the surfaces used by model-driven capture and input. NavigationState.isHomePresented confirms that Home has settled before window input can proceed.

WindowHost mounts the registered renderer for the window kind. Web selects its WebPageView by instance UUID and supplies the subtitle. Camera registers its own preview and controls. Camera sizing uses zero reserved control height because its controls overlay live video.

Settings routes assistantHistory and writerHistory directly to the supplied records view with the matching recordContextID. Conversation and turn pages confirm their own navigation identity. The Speech, recognition and synthesis destinations open the combined speech settings page. Assistant, Writer and Decision configuration open their respective child pages under Agent Models.

Home hosts windows opened by model-generated Actions during conversation. The [Album window](../Album/README.md) appears alongside Camera and accepts grid taps once open. Album registers the separate native page with its Settings menu entry and stable route ID.

The App installs the Settings and History page factories at startup. Root resolves registered destinations; Settings retains the provider draft while the Agent Models path is present. Each child owns its editable draft. After normal startup, SettingsControlling.restore determines whether to display WelcomeProviderView. Diagnostics skip onboarding. A restore failure allows retry or dismissal. Successful setup closes the sheet and opens model selection. The Settings App owns the form, sheet, retry and dismissal state. Root mounts the startup overlay and reports successful preparation.

[UI module](../README.md) · [Shared mechanisms](../Shared/README.md) · [Components](../Components/README.md)
