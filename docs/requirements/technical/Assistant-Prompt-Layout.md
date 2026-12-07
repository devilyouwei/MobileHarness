# Assistant prompt structure

Technical descriptions: [Assistant](../../../MobileHarness/Agents/Assistant/README.md#prompt-ownership-and-localization), [Assistant input](../../../MobileHarness/Agents/Assistant/Input/README.md). Each topic has one owner. Text in one section must not restate another section or the Actions tree.

## Request layout

Every model request has one system message. It contains, in order:

| Order | Section | Source | Owns |
| --- | --- | --- | --- |
| 1 | `# ASSISTANT ROLE` | `Assistant.bundle/Instructions.md`; the user-given name comes from `Prompts.json` `assistantDisplayName` | Identity and name (in the first sentences), reply content and length, spoken-output formatting, when to track a Task or enter quiet mode, output language. |
| 2 | `# INPUT FORMAT` | `Assistant.bundle/Input/InputProtocol.json` (`instructions`) | Input sources and batch reading, interrupted-reply marker, whether speech is addressed to the Assistant, ASR error recovery. |
| 3 | `# OUTPUT FORMAT` | `Assistant.bundle/OutputProtocol.md` | Lexical rules the parser enforces: escaping, forbidden constructs, the call bound, rejection before execution. |
| 4 | `# ACTION SCHEDULING` | Actions `ActionShellPrompt` | Call forms, Channel scheduling, `wait`, failures and limits. It introduces the tree below. |
| 5 | Actions tree | Actions `ActionTreePrompt` (`markdown`) | Paths, argument docs, App Instructions (including load/unload/set/send in the System Instructions) and sampled State. |
| 6 | `# DELEGATABLE AGENTS` | `Assistant.bundle/Delegation.json` and each permitted role's public description | One introductory sentence and the peer list. Present only when `send` is available and at least one peer is permitted. |
| 7 | State media and peer facts | `StateMedia.json`, `Prompts.json` `taskQuestion` / `taskEvents*` | State image and audio manifests, a pending peer question, recent peer task events. |

Conversation history and the current user input follow as separate messages; the Observations data for the previous round is the last system message (`AssistantHistoryProjection`, `ExecutionFeedback.json`).

## Ownership rules

- The role prompt owns policy: when to act. App Instructions own how to operate an App. The role prompt names an App only to map a user intent to it, and does not repeat its Action sequence.
- Reply-content policy (lead with the answer, brevity, no repeats, report actual outcomes) lives only in `Instructions.md`. `InputProtocol` covers only how to read input.
- The Delegation section only lists the peers. How to use `send` belongs to the Actions root Instructions.
- The Assistant's name is part of the role section, never a trailing line.
- `InputProtocol` owns the addressee check: speech that is not for the Assistant (noise, other people talking, meaningless or unclear speech) gets only one expression that fits the content and no text, and repeated occurrences turn speaking off. It contains no XML examples; the Task, Speech and Expression App Instructions show the calls.
- `OutputProtocol.md` owns only lexical rules. Call forms and scheduling belong to `ActionShellPrompt`, and loading to the Actions System Instructions. See [Action call prompt ownership](Action-Call-Prompt-Ownership.md).
- Section headings use upper case, matching the other sections.
- English and Simplified Chinese resources have the same structure and meaning.

## 2026-12-07 cleanup: redundant and outdated text

Scope: Assistant bundle text only. No change to rendering code, template keys, Action contracts or directories.

| Resource | Change |
| --- | --- |
| `Instructions.md` | Group into Replies, Goals and quiet mode, and Language. Absorb the reply rules from `InputProtocol`. Remove the Task.current/begin/finish and Speech.setSpeaking procedures, which the Task and Speech App Instructions own. Move the send and peer-report rules to `Delegation.json`. Replace the outdated "current catalog" wording. |
| `Input/InputProtocol.json` | Remove the reply-content rule, now in `Instructions.md`. Name the User, User (ASR) and Agent sources once. Shorten the interrupted-reply explanation without changing its meaning. Align the Chinese structure with the English one. Replace "current catalog" with Expression Actions. |
| `OutputProtocol.md` | Heading `# OUTPUT FORMAT`. Split ordering from paired calls. Remove the load sentence (Actions root owns it) and the unclear "Agent policy defines natural-text interpretation". State the 120-call limit per response. |
| `Delegation.json` | The heading is one sentence introducing the list. It does not explain `send`. |
| `Prompts.json` and `Instructions.md` | The display name moves into the role section as "Your name is …" (rendered through `displayName`); it is no longer appended after the last section. |
| `InputProtocol.json` | The "inputs that do not need a reply" list becomes a short addressee check: speech not for the Assistant gets only one expression that fits the content and no text, and repeated occurrences turn speaking off. |
| `StateMedia.json` | English audio heading in upper case like the image heading; the Chinese image heading translated like the audio heading. |

Known remaining overlap, owned by the Actions module and tracked by [Actions prompt optimization](Actions-Prompt-Optimization.md) and [Action call prompt ownership](Action-Call-Prompt-Ownership.md): the Actions root Instructions repeat the self-closing/paired rule and attribute escaping that `OutputProtocol.md` owns. That plan moves the call semantics to Actions and leaves `OutputProtocol.md` with the lexical rules.

Tests that assert on this text: `PromptTemplateTests`, `ConversationHistoryTests`, `AssistantChatTests`, `GenerationRoundTests`. The asserted sentences are kept. Frozen experiment snapshots in `experiments/assistant` are not read from the bundle and stay unchanged.

Validation: `./scripts/check.sh`, the affected Swift tests, `./scripts/build-ios.sh`. Real-model regression of the Assistant prompt is a separate step and is recorded in `docs/validation/`.

Results (2026-12-07):

- Static Assistant prompt text (role, input, output and delegation templates) went from 6,099 to 5,545 characters in English and from 2,357 to 2,268 in Simplified Chinese.
- Affected suites (`PromptTemplateTests`, `ConversationHistoryTests`, `AssistantChatTests`, `GenerationRoundTests`, `AgentConfigurationTests`): passed, apart from `cancellationPersistsReceivedTextBeforeStoppingProducer`. That test fails the same way on the unchanged baseline under parallel load and passes when run alone. One `GenerationRoundTests` assertion now checks the batch reply rule's new wording.
- `./scripts/check.sh`: pre-commit, boundary checks, Python checks, strict `swift format` and the runtime phase passed. The parallel phase reported 27 issues in seven timing-sensitive tests (InputDecision, ListeningMode, Runtime, ActionsContainer, ConversationHistory), none of which read the changed text. All seven passed when rerun with `--no-parallel`.
- `./scripts/build-ios.sh`: all five schemes built; bilingual and Agent resource verification passed.
- Real-model regression was not run.

Next steps after this cleanup: reorder sections (B) and fix specific model behavior (C), each recorded here before implementation.

## Earlier layout change (2026-11-23)

That change ordered sections from stable to volatile and removed duplicated topics. It used the Skill and Control catalogs, which the Actions tree has since replaced. Validation: `./scripts/check.sh` stopped only at the existing AgentContainer State Value codec check; `./scripts/build-ios.sh` and the full Swift tests passed. Real model qwen3.8-flash passed 47 of 93 cases, against 49 and 48 in two runs before the change, with per-case movement in both directions (9 down, 7 up). Raw results: `experiments/assistant/results/prompt-layout-qwen3.8-flash-2026-11-23.json`. A single run is within variance and supports no model-quality conclusion.

## Bilingual interrupted-reply marker (2026-11-26)

The `replyInterrupted` marker for historical replies lives in the bilingual Assistant `Prompts.json`. The same resource renders the historical body and the queued tool attachment. Both language versions of `InputProtocol` reference the marker in the history-reading rules. They also explain that a marked body keeps only successfully completed Action fragments, and that Action Results carry return values or execution errors. The host emits the marker, and its key and value are identical in both languages. Validation: [bilingual interrupted-reply hint](../../validation/Full-Duplex-Playback-Admission.md#打断历史的双语提示).
