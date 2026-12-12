# Action App ownership verification

The [technical requirements](../completed/Action-App-Cohesion.md#delivery-milestones) define the exit criteria. The [Actions checklist](../../MobileHarness/Actions/TODO.md#action-app-ownership-and-ui-integration) tracks delivery.

## Evidence on 2026-12-12

| Area | Evidence | Scope |
| --- | --- | --- |
| Source layout | The index regression suite passed 16 cases after the initial moves. | Generated App discovery, bilingual instructions, resource ownership and canonical declarations. |
| Assembly | The production path consumes App bindings keyed by compiled metatype. Editor, Vim and Web share the connected workspace through explicit ports. | The public compatibility constructor still supports external hosts. |
| Collaborative input | Album exposes a selection identity checked again after window focus. The cross-input regression switches the selected photo before replaying the previous command. | The tests cover shared selection, stale identity and a window hidden during asynchronous focus. Native page navigation has a separate UI test. |
| Simulator compilation | All five schemes passed after the final native record layouts moved to History. The app scheme verified resources and localized guides. | Debug simulator build for both supported architectures. |
| Engineering suite | The final `./scripts/check.sh` run passed. Swift Testing reported 2,311 tests across 20 runs. All 26 Python checks passed. | Includes boundary checks, formatting, the 1,304-test integration group, the separate 223-test runtime group and project/plist validation. |
| Signed iPhone build | The physical-device scheme compiled, linked and signed. Resource checks verified 52 Action documentation tables, 58 Agent assets, the embedded Live Activity and both languages. | After the paired iPhone 17 Pro was unlocked, codesign verified the build and devicectl installed it over the existing app. The installed and incoming versions both reported 0.1.0 (1). |
| Physical devices and real models | On the installed iPhone build, the operator reported live feedback during sound-source detection and the return of the Start detection button after stopping. | The operator also confirmed that closing the camera preview cleared the green camera indicator and reopening restored a responsive live preview. The final operator confirmations are recorded below. Real-model experiments were not run. |

A clean source copy compiled the Notes fixture, its child and two localized guides. A subsequent private method rename and guide edit rebuilt incrementally. Removing the App and rebuilding removed its metatype and guide from the generated index. The final independent simulator composition run passed and confirmed 25 Nodes, 176 Actions, 51 States and five host-only entries, the Album and record Settings rows, the active page removal guard, provider persistence and repeated shutdown.

The Notes fixture installed its nested Action and State through the same document instance. The test rejected missing, repeated and unused connected bindings and accepted an explicitly disabled App. An intermediate engineering run reported 21 issues across five tests. Both language variants passed the static prompt budget after the Album guide edit. Three timing-sensitive groups passed in the focused run. The history cancellation case first passed in isolation, then passed in the full suite with the main engineering phase running serially.

The simulator also exercised partial installation with an existing renderer, rollback of the new page and menu, busy retirement, successful retirement and reinstallation. The [production composition probe](../../Tests/App/Composition/ProductionCompositionAcceptance.swift) runs these assertions.

On a fresh iPhone 17 Pro simulator running iOS 27.0, XCUITest tapped the Settings gear, checked menu order and accessibility labels, opened Album, verified its import control, returned to Settings, and opened Assistant and Writer records. After moving the final record layouts, the first runner terminated before establishing a test connection. The isolated repeat passed in 25.883 seconds with zero failures or skips. The final result bundle at `build/ActionAppHistoryPages-20261212.xcresult` includes screenshots and the event trace. Reproduce the test with `WRITER_UI_ONLY_TEST=testAppOwnedSettingsPages` and the [simulator runner](../../scripts/simulator/test-writer-records-simulator.sh).

The research-tool regression suite and real-model experiments were not run for this change.

## Final source audit

The [Support and Composition audit](Actions-Support-Composition-Audit.md) traces the feature contracts selected from Tree into FunctionContracts and the connected host ports. A further review found three remaining points where private changes could escape an App or a read-only observer had unnecessary authority. The Tool binder now reads policies from compiled App metadata. Camera, Web, Editor and Vim attach their surface installers at their local binding sites. The navigation observer accepts only a snapshot of approved facts. Production composition still owns explicit cross-App connections, startup, rollback and shutdown. On the revised worktree, the engineering command exited successfully with 26 Python checks and 2,312 tests reported by Swift Testing across 20 runs, including conditionally skipped cases. The final five simulator schemes and the signed iPhone build succeeded. The production composition simulator passed with 25 Nodes, 176 Actions, 51 States and five host-only entries. It also verified registration of the Camera, Web, artifact, Editor and Vim window kinds and that a disabled connected binding contributed no surface. Device observations in this record apply to the installed 0.1.0 (1) build.

## Device resource handoff

The engineering fixtures exercise recording preparation cancellation and release of the prior audio session, scheduled speech under contention, and Bluetooth cancellation and motor-resource cleanup. See [camera handoff](../../Tests/Actions/Camera/CameraEnhancementTests.swift), [speech playback](../../Tests/Actions/Speech/SpeechPlaybackTests.swift) and [Bluetooth handoff](../../Tests/Actions/NexArm/NexArmBluetoothIntegrationTests.swift). The signed build is installed on the iPhone 17 Pro running iOS 27.2.1. On 2026-12-13, the operator confirmed both remaining checks passed: the microphone indicator cleared after cancellation with other listeners stopped, and NexArm connected, cancelled motion and shut down successfully. This closed P5.5. The [native camera procedure](../../Tests/UI/Camera/ManualAcceptance.md) covers permissions, capture, scene transitions and media disposition.

## Reproduce the App addition check

1. Use a disposable source copy with the original Package.resolved, project, resources, license files and build scripts. Copy the [Notes source](../../Tests/Actions/Contracts/NotesActionApp.swift) into `MobileHarness/Actions/Tree/Notes/NotesActionApp.swift`. Its test-target import of Actions can be removed when compiling in Actions.
2. Add `Resources/Instructions.en.md` and `Resources/Instructions.zh-Hans.md` in Notes. Begin each with `<!-- path: Notes.Document -->` and follow it with a different localized sentence.
3. Build MobileHarnessSimulator for the iOS simulator with an empty derived data directory. Check that the generated CompiledAppIndex.swift contains one NotesActionApp entry and both Notes.Document guides. Rename the private Swift method while preserving its annotated Action name, edit one guide and rebuild with the same derived data. Check the updated text in the generated file.
4. Remove only the fixture App from that copy and rebuild with the same derived data. Verify that both its entry and its documentation disappear. The [runtime test](../../Tests/Actions/Contracts/ActionAuthoringTests.swift) independently exercises its bound Tool and State reader.
