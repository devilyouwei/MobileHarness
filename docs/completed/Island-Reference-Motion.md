# Island motion and material from the screen recording

Match the top-anchored rounded search surface visible around 5.35–5.85 and 6.35–6.85 seconds. Keep Island status and loading indicators, activity arbitration and the existing handoff. The reference supplies motion and material, not search behavior.

In UI/Components/Island/IslandHost.swift use clear UIKit glass under a black gradient. Protect the camera, keep the upper half dark, and reveal refracted background near the lower rim. Give short details capsule ends. Expand in about 0.45 seconds and contract in about 0.26 seconds with a faster finish than the current spring. Keep text at its destination width and bring it into focus during opening. Skip the full-width black flash for a compact-only arrival. Clip the detail host to the moving backdrop so a departing label stays inside the edge. In IslandStatusBar.swift increase the preferred inset for the rounded expanded ends while retaining the existing compression rules. Keep Reduce Motion and Reduce Transparency alternatives. Update the Island and presentation test READMEs, verify geometry and transitions in IslandStateTests, run repository checks, and inspect a native simulator rendering against a patterned background.

## Validation on 2026-12-16

The five simulator scheme builds passed. The final content clipping and status inset changes were separately compiled with the iOS UI sources and recorded on an iPhone 17 Pro simulator. The preview used synthetic status values and icons behind the glass. Physical sensor alignment and device performance remain unverified.

The repository check returned failure because its first UI binary still asserted exact half-height corners for a 100.67-point row with a 50-point cap. After correcting the assertion, all 227 UI cases passed in the rebuilt suite. Other repository suites, including 224 live runtime cases, passed. Formatting and plist checks passed. Research regressions and real models were not run.
