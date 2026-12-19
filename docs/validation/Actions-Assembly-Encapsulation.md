# Actions assembly encapsulation validation

2026-10-31: `./scripts/check.sh` completed with exit 0, including architecture checks, formatting, package tests, the final 225-test native runtime phase and plist checks. New `appRegistryRetainsExplicitActionsRoot` passed, verifying identity reuse and stopped-state preservation. Architecture checks reject App references to the private business assembly, Bluetooth workflow and camera storage factory.

`./scripts/build-ios.sh` passed, including the iOS-only root factory and host adapters. `git diff --check` passed. No new directories or dependencies were introduced.

This revision was not installed on the phone. Automated fixture results and simulator compilation do not establish real-model quality, native-device startup or physical-device acceptance. The earlier device installation predates this encapsulation change.

## Installation without an Agent runtime

The [installation cutover](../requirements/technical/Actions-Owner-State-and-Visibility.md#installation-cutover) was checked against the changes following commit `64afbe04`.

- `./scripts/simulator/test-composition.sh` passed. The isolated factory scope had cold Agent objects with the Agent host detached. The production Actions group started, accepted a native Speech.setSpeaking call, returned the updated State and stopped with Gateway still cold. The full App scope then passed startup, inventory, Provider, foreground and shutdown checks. The simulator result is in `build/CompositionAcceptanceDerivedData/composition-acceptance.json`.
- `./scripts/check.sh` exited 0. Its 29 Python checks passed. Ordinary Swift summaries reported 2,173 tests including 39 skips. LiveRuntimeTests reported 224 including 12 skips. The final nested call lifetime guard and standalone shutdown adjustment were added during the run. Ten focused Swift tests, the composition acceptance, source boundary checks and formatting checks passed on the final changes.
- The native presentation run stopped reporting at cameraNativeMetalDrawStopAndLayerHandoff. The other 13 cases passed separately with complete xUnit output. Isolated Metal runs returned exit 0 with incomplete XML and no terminal test event. The Metal case remains unverified.
- All five simulator builds in `./scripts/build-ios.sh` passed. The offline Assistant experiment runner passed 54 regression tests. No real-model experiment or physical-device acceptance was performed.
