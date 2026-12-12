# Actions directory cleanup

## Objective

The original cleanup grouped domain-specific implementations with their owners and separated Actions-wide composition and shared mechanisms. The [Action App ownership design](../../completed/Action-App-Cohesion.md#tree-directory-convention) defines the current Tree convention and migration criteria.

## Placement

Keep the annotated App entry, module-wide interfaces and the App README at the App root. Group related services, workflows, native presentation and resources by responsibility as an App grows. Keep cross-App wiring in Composition and neutral execution contracts in Support. Merge small declarations when a single neighbor owns them.

## Earlier scope

The original proposal grouped Camera capture, video, perception, album, preview and runtime work, workspace storage and editing, conversation history and presentation, and Web page execution. It also covered speech detection types, runtime presentation, and English and Simplified Chinese documentation for 40 internal Actions. The current owners and public paths are listed in the [Tree inventory](../../../MobileHarness/Actions/Tree/README.md).

## Verification

Check project membership, SwiftPM resources and exclusions, boundary rules and the affected READMEs when moving files. Verify generated addresses and localization, run the engineering and simulator builds, and track device-only acceptance separately. The [current delivery record](../../validation/Action-App-Cohesion.md) records these results.
