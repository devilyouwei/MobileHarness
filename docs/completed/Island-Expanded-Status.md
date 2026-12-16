# Uniform Island corners and compact status

In UI/Components/Island/IslandHost.swift restore the shared 50 pt radius, capped to half the shorter side, for the surface, glass and hit region. Hide replacement system items before expansion, through consecutive details and interrupted transitions, until compact settlement. IslandStatusBar.swift should reserve no status items when expanded. Keep the native bar replacement lifecycle, compact layout, business header and glass unchanged. Update the Island and Tests/UI/Presentation READMEs and IslandStateTests. Check symmetric hit regions, expanded suppression and compact restoration, then run scripts/check.sh and scripts/build-ios.sh.

## Validation on 2026-12-16

The uniform shape and compact-only system items were verified using the production IslandHost with sample loading content on an iPhone 17 Pro simulator. The expanded view hid all three system items, and the compact view restored them. All 55 focused tests and five iOS simulator builds passed. The full engineering check failed requestObservesEveryPaneInTheVisibleTab, repairWithEarlierReadReferenceAfterVimError, multifileCounterThroughVim and bluetoothUnavailabilityIsPresentedAsStateWithoutFailureToast. All four passed on focused rerun. The serial phase passed. No physical device, research-tool or real-model validation was run.
