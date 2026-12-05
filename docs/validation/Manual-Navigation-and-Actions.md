# Manual navigation and Actions validation

## Native input on the iOS simulator

The [capture probe](../../Tests/UI/Window/PresentationCaptureProbe.swift) ran on the dedicated iOS 27 simulator with the production PresentationCapture implementation. A coordinate tap dispatched the registered Home window button once. A tap inside an ordinary SwiftUI Settings button returned unsupported input and left its handler uncalled. Presenting a native modal made a new pane capture unavailable and rejected both input and screenshot capture through the old surface. The scroll test also rejected a stale receipt and reported the scroll boundary.

This fixture exercises native SwiftUI and UIKit dispatch. It uses a synthetic Home pane and does not exercise a physical Bluetooth radio.

## Capability inventory

The [Apps tree](../../MobileHarness/Actions/Apps/README.md#app-capability-tree) lists the annotated source members. The [catalog regression](../../Tests/Actions/Contracts/ActionDeclarationTests.swift) checks that the retired native-page operations are absent and that the Home Bluetooth indicator and history list remain available. The role and page tests exercise typed replies independently of model inference.

### Compiled host and Provider call paths

The production composition simulator exported 14 App roots and four child nodes, 130 reflected Actions (including six root commands), 42 States (including GlobalState) and four execution-only addresses. Comparing the fully qualified paths by kind against the Apps and System README diagrams found no missing or extra entries. The production root included `send`; the no-messenger unit fixture omitted it. The acceptance artifact is `build/CompositionAcceptanceDerivedData/composition-acceptance.json`.

With Settings.Provider expanded, the production mount rendered saveSettings and confirmed. The model output parser accepted a deterministic saveSettings tag carrying a requestID, and the compiled catalog included both call protocols. With the node unloaded, the native settings request changed writerThinking through ApplicationControl and read the changed value back. The host prompt stayed collapsed. A successful model-initiated save also requires a valid staged request for the calling session. This test exercises parsing and permission for the model route and executes the native save through the UI request channel. It uses no live model or physical tap.

The initial unsigned acceptance build reached the Provider handler but failed at the Keychain write with status -34018. The successful simulator build embedded an isolated application identifier in the acceptance App. The simulator boot, installation and launch allowances were extended for cold runs.

## Business request regressions

- Eleven Bluetooth checks passed using simulated peripherals and the production handler. They covered scan results through the Action and the perception Agent’s Tool, delayed discovery with the page closed, an empty result, native failure and one caller cancelling a shared scan. They also covered Home feedback and rejection of stale revisions.
- The settings and provider filter passed 190 tests. Separate reruns verified revision-checked rendering, observation after a failed inventory read, rollback failure codes and a committed save finishing after the page closes.
- Forty history checks passed across the integration and App workflow test bundles. They exercised list and mutation receipts, correlation, failure, pagination and a cancelled page rejecting a late snapshot.
- The source tree and the Apps README contain 124 annotated Actions and 41 annotated States. The README also identifies four host functions. The source inventory includes optional bindings. The 22 offline repository Python regressions passed.

## Production composition

The composition acceptance App built with Xcode 27 and passed on a fresh iOS 27 simulator. It restored provider settings, fetched a resource snapshot and verified that both requests left the native route at Home. It opened Settings through the UI navigation state, exercised foreground transitions and checked shutdown and post-shutdown request rejection. The standard runner timed out installing the App in 60 seconds on its first successful build. The same built App was installed and run on a new simulator with a longer install timeout and returned `{"result":"passed"}`.

These engineering checks use local configuration and simulated hardware. Real-model and physical-device experiments were not run.

## Repository checks and builds

The five simulator schemes built successfully on the shared checkout. The App resource verification passed for Action documentation, Agent packages, English and Simplified Chinese strings and the Live Activity extension.

The final check.sh run passed the architecture checks, format lint, 22 offline Python tests and plist validation. Its isolated LiveRuntimeTests phase passed all 223 tests. The parallel integration bundle reported 18 issues in seven tests covering listening and interruption, history cancellation, output overflow and diagnostic feedback. The same seven tests passed when rerun serially against the built integration bundle. The full check command returned exit status 1.
