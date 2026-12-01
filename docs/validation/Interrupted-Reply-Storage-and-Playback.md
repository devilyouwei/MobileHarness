# Interrupted reply storage and playback validation

Validation used Swift 6.4.2 and Xcode 27.2 on December 1, 2026. See the [implementation plan](../requirements/technical/Interrupted-Reply-Storage-and-Playback.md).

## Engineering checks

Thirteen focused Swift cases passed. They cover mixed caption and speech playback outcomes, keyword and Decision interruption, localized context projection, loading prior interrupted history into a fresh Assistant, and opening new and upgraded SQLite stores. The storage tests confirm that Assistant message rows omit the marker while the model request log retains it. The upgrade preserves the reply, completed playback IDs, and logged request. The existing reset checks for unrecognized database versions also passed.

Changed Swift files passed format lint. The bilingual prompt resources parsed as JSON, diff whitespace checks passed, and eight offline engineering Python checks passed. The full check reached and failed the existing production model catalog assertion before its Swift phase. The expected set still omits three packages already declared in the catalog.

## Simulator builds

`./scripts/build-ios.sh` passed all five schemes. The main app's bundled Agent and Skill resources, Actions translations, Live Activity, and English and Simplified Chinese localizations passed their resource checks.

## Native acceptance

Physical-device playback and native conversation details remain pending. Interrupt during a sentence after a previous one has finished. Verify that the response retains only tokens whose Actions completed, the detail's response contains no marker, and the next logged model request contains it as a system message. Research-tool regressions and real-model experiments were not run.

## Function-token completion

Twelve focused Swift cases passed after updating the policy. They cover text with a single successful playback or caption receipt, a token interrupted before all call IDs are admitted, an Action receipt with a mismatched path, omission of an incomplete middle token, paired tag completion, and every UTF-8 split of a nested example. They also verify marker reconstruction and the message/log boundary. All five iOS Simulator schemes and the bundled resource checks passed. The full check continued to stop at the existing production model catalog assertion.
