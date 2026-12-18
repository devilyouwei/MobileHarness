# Assistant interruption intent

Completed on 2026-12-18. The localized provider questions and bounded reply snapshot are covered by [engineering and model validation](../validation/Assistant-Interrupt-Intent.md). Physical playback remains an independent acceptance check.

## Reproduction and scope

During an active reply, the Decision log showed successful cloud classifications of false for three explicit speech stops. Trace final ASR and typed input from AssistantChatInput through InputDecisionSnapshot, ChatDecision, AssistantDecisionQueue and the shared interruption admission. Check the request seen by the provider, the raw Boolean and the resulting interruption separately.

## Changes and verification

Use the Assistant-owned InputDecision.json and InputDecision.zh-Hans.json templates to classify the latest user utterance against an active reply. Distinguish direct stops, repeated requests, unpunctuated corrections with a pause and requests for the floor from ordinary corrections, negation, quotations, background speech and instructions to delay another action. The reply may still be empty. Keep the latest input intact. Bound the reply context in AssistantInputDecision.swift so long output cannot crowd out that input. Preserve quiet wake, model selection, strict Boolean decoding, target validation, cleanup and normal input admission. No cross-module interface change is planned.

Exercise the packaged prompts and cloud adapter in Tests/Agents/Assistant/InputDecisionTests.swift and the separate quiet prompt in ListeningModeTests.swift. Verify both Boolean outcomes and target-bound cancellation. Update the Assistant, Input and Assistant test READMEs. Run focused tests, scripts/check.sh, scripts/build-ios.sh and offline research regressions. Use independent Python Decision probes with fixed synthetic reply context and short utterances to compare prompts where available. Record cloud, local, automated and physical-device evidence separately.

## Native model check

The expanded Chat policy reduced Vela 3 recall in the initial comparison. Compare shorter questions using the same labels and contexts. If a compact native question improves the result, select the wording when the existing route resolves a native Decision provider in AssistantInputDecision.swift. Keep reply and input evidence, the Boolean interface and the selected provider unchanged. Verify both paths and ensure QuietExitJudge retains its separate request.

Use the compact question with explicit exclusions for native Boolean requests and the refined instructions for Chat. The request builder receives the resolved provider kind. QuietExitJudge.swift ignores this parameter. Both styles share the same localized context with at most the latest 128 Unicode scalars of the reply and the entire admitted user utterance.
