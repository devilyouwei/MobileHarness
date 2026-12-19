# Repository checks and batch tools

Run the commands from the repository root. The root scripts orchestrate the owning tools and report their exit status. Swift assertions belong in [Tests](../Tests/README.md). Experiment prompts, scoring, data and runner regressions belong in [experiments](../experiments/README.md). Invoke an experiment's own entry point when there is no batch command.

| Entry | Responsibility |
| --- | --- |
| [check.sh](check.sh) | Check boundaries and Swift formatting, run offline Python regressions and both Swift test phases, and validate plists. The engineering phase explicitly serializes Swift Testing cases with short fixture deadlines. Real-model runs are separate. |
| [build-ios.sh](build-ios.sh) | Build five simulator schemes with locked dependencies and verify packaged resources. Set MOBILEHARNESS_SIMULATOR_DERIVED_DATA to override DerivedData. |
| [build-device.sh](build-device.sh) | Build the signed MobileHarness scheme for iOS into build/DeviceDerivedData (override with MOBILEHARNESS_DEVICE_DERIVED_DATA), verify the code signature and packaged resources, and with `--install <device>` install through devicectl. Requires the ignored Config/Local.xcconfig. |

## Repository and tool checks

| File | Responsibility |
| --- | --- |
| [check-modelkit-boundaries.py](checks/check-modelkit-boundaries.py) | Verify compiled targets, retired storage targets, Speech provider ownership, acyclic dependencies, source ownership, direct Assistant lifecycle control, the shared Node call boundary, App-owned Tool policies in BehaviorAssembly, shared resource arbitration in Actions/Support/Execution and Actions ownership of the localization reader, Shell guide renderer and Support/Injection. Restrict StorageTasks in Actions to composition, AgentTask and History. Reject task repository access and retired mutation ports in Agents. Reject model artifacts, .build, .local, __pycache__ or nested packages in Tests. |
| [test_model_download.py](checks/test_model_download.py) | Exercise ZIP paths, hashes, symlinks and replacement safeguards offline. |

The [workspace SourceKit-LSP configuration](../.sourcekit-lsp/config.json) selects Swift Build for editor indexing. Its `scratchPath` keeps editor-index build output in `.build/sourcekit-lsp`, separate from command-line SwiftPM builds; the root .gitignore additionally covers stray compiler intermediates in the repository root. Restart an existing Swift language server to load changed workspace settings.

The [pre-commit check](checks/pre-commit) rejects tracked root files matched by the repository .gitignore, including Swift compiler intermediates. It runs in check.sh and CI. For a checkout using the default Git hooks with no existing pre-commit hook, run `ln -s "$(git rev-parse --show-toplevel)/scripts/checks/pre-commit" "$(git rev-parse --git-path hooks/pre-commit)"` to run it at commit time as well.

Add repository Python regressions under checks using the test_*.py naming convention for discovery by check.sh.

The source ownership check requires Writer’s Tool projection and routing. The installed Actions Nodes own all native declarations.

The UI boundary check keeps the listening wave on the native shader path and rejects a Canvas implementation. The guard distinguishes generated Speech.Synthesis and Speech.Recognition request construction from direct provider access. It checks that Speech.Detection owns microphone subscription and audio preparation. SpeechPerception consumes semantic results and keeps provider dependencies outside the role.

## App build resources

| File | Responsibility |
| --- | --- |
| [package-action-docs.py](resources/package-action-docs.py) | Validate app-owned string catalogs and emit localized Foundation strings tables. |
| [index-action-apps.py](resources/index-action-apps.py) | Generate the typed child app catalog, nested request namespaces under System, short aliases for all first-level Apps, the canonical path-to-namespace index, scoped instructions and Shell prompts. Reject duplicate namespace paths and missing parents. Find typed entries recursively in Actions/Tree. Index optional Node-owned Resources/Instructions.<language>.md by explicit path headers; reject unsuffixed, empty or duplicate guides. Index `<Name>Prompt.<language>.md` files from Actions/Support/Shell by name; reject empty or duplicate prompts. [Source-index tests](checks/test_action_app_index.py) cover relocation, malformed or duplicate registrations, bilingual discovery summaries for shipped Nodes, unique declared member paths, the workspace and settings examples, per-Node resource ownership, bilingual scenario references and named argument examples. For the private Speech.WakeName host directory, verify Detection ownership, native-only actions and bilingual member documentation. The build index rejects unresolved canonical references. |
| [clean-app-models.sh](resources/clean-app-models.sh) | Clean generated App models and obsolete build bundles before a scheme builds. Reject source directories. |
| [stage-voice-models.sh](resources/stage-voice-models.sh) | Package the model catalog and licenses in the existing Xcode build phase. Model weights are external. |
| [update-model-filelists.py](resources/update-model-filelists.py) | Regenerate the sandbox input and output lists in Config. |
| [verify-app-agent-resources.py](resources/verify-app-agent-resources.py) | Verify the role bundle inventory, localized asset bytes, prompt placeholders, and Action string tables against their sources. |
| [verify-app-island-resources.py](resources/verify-app-island-resources.py) | Verify Live Activity extension packaging, version and return URL. |
| [verify-app-localizations.py](resources/verify-app-localizations.py) | Verify compiled App, UI and extension localizations. |

The three verification scripts each accept an App path from build-ios.sh. Staging and cleanup run in the Xcode build environment. See [Agent resources](../MobileHarness/Agents/README.md#role-configuration) and [Action app resources](../MobileHarness/Actions/Tree/README.md#static-resources).

## Model artifacts and native adapters

| File | Responsibility |
| --- | --- |
| [model_download.py](models/model_download.py) | Download d3-edge, gemma4-e2b, nemotron, silero, moss-tts-nano or yolo26-pose. Supports --platform, --force and --endpoint. |
| [test-gemma4.sh](models/test-gemma4.sh) | Run Gemma engineering tests. HARNESS_TEST_GEMMA4=1 enables inference using Models/Gemma4 by default. |
| [test-nemotron.sh](models/test-nemotron.sh) | Exercise the ASR adapter with synthesized English and Chinese audio. |
| [test-silero.sh](models/test-silero.sh) | Exercise VAD on synthesized audio and optionally run Nemotron alongside it. |
| [test-kokoro.sh](models/test-kokoro.sh) | Exercise the TTS adapter with synthetic text. |
| [speech-fixture.sh](models/speech-fixture.sh) | Supply shared English WAV fixture functions to Nemotron and Silero. |
| [app_binary_parity.py](models/app_binary_parity.py) | Compare three Swift Vela readings with the reference Python adapter. |
| [laya_parity.py](models/laya_parity.py) | Compare tokenizer, graph and readout for three Laya reference cases. |
| [vela31_parity.py](models/vela31_parity.py) | Compare three Vela 3.1 reference cases using explicit --reference and --output paths. |

For example, run `python3 scripts/models/model_download.py gemma4-e2b --platform macos`. The downloader uses the production catalog and Mac profile, four workers, confined paths, hash and size checks, and atomic replacement. It reuses valid artifacts unless --force is set. ModelKit owns online model management inside the App.

Native reference tools require their respective models and Python SDKs and run separately from the default offline checks. The model scripts own their own adapters, manifests and data. laya_artifact_adapter.py owns the reference readout and laya-model.json describes the pinned artifact. Research runners are maintained and exercised in experiments.

## Simulator integration and UI automation

| File | Responsibility |
| --- | --- |
| [test-composition.sh](simulator/test-composition.sh) | Integration test of production App assembly, settings requests and shutdown on a dedicated simulator. |
| [test-webkit-simulator.sh](simulator/test-webkit-simulator.sh) | Link the minimal WebKit host in Tests/UI/Window against the simulator UI module and bundle, install it on WEBKIT_SIMULATOR_ID (default booted) and collect the result within 55 seconds. It reuses MOBILEHARNESS_SIMULATOR_DERIVED_DATA when available. |
| [test-writer-records-simulator.sh](simulator/test-writer-records-simulator.sh) | Run WriterRecordsUITests against synthetic SQLite and workspace fixtures and preserve xcresult screenshots. |

Writer requires WRITER_SIMULATOR_ID on an isolated simulator. Record-detail tests also require WRITER_SIMULATOR_SEED. The independent testAppOwnedSettingsPages case exercises Album and record navigation on a fresh installation. It refuses to overwrite an existing database. WRITER_UI_ONLY_TEST selects a test and MOBILEHARNESS_SIMULATOR_APP selects the App.

The composition script creates a fresh supported iPhone simulator, fails after 180 seconds without a result and deletes the simulator on exit. Its ad hoc simulator build supplies an isolated application identifier for the Provider Keychain save/readback. It builds with APP_COMPOSITION_ACCEPTANCE and writes composition-acceptance.json under build/CompositionAcceptanceDerivedData by default. Override the location with MOBILEHARNESS_COMPOSITION_DERIVED_DATA. This preserves normal startup and the regular build-ios.sh product.

Run simulator acceptance separately from check.sh because simulator initialization puts load on the host. Record engineering checks, builds, research runs, native UI and device acceptance separately in [validation](../docs/validation/README.md). Preserve timeouts and skips as such. Historical measurement JSON retains the paths used for the original run.
