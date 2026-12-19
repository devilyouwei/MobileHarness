# Actions prompt optimization

Reduce the size of the reflected Actions prompt without weakening the model's ability to discover a collapsed Node, form valid calls and interpret results. Related contracts: [Action localization](Action-Localization.md), [capability tree](../../../MobileHarness/Actions/Support/Contracts/CapabilityTree/README.md), [Actions open items](../../../MobileHarness/Actions/TODO.md).

## Baseline (static rendering, English, no State samples)

Rendered from `CapabilityModules.tree` with the test fixture assembly. The System root costs about 4.7K characters. Per-App expanded size:

| App | Total | Signatures | Parameters | Instructions |
| --- | ---: | ---: | ---: | ---: |
| NexArm | 9.3K | 1.8K | 4.7K | 1.9K |
| Camera | 7.4K | 3.4K | 1.2K | 2.4K |
| UI | 5.5K | 1.4K | 1.2K | 1.6K |
| Editor | 5.3K | 1.5K | 1.4K | 1.8K |
| Web | 4.7K | 0.9K | 0.8K | 1.5K |

A real device conversation showed UI at 9.5K of a 24.1K tree, so sampled State values are not in the table above and add roughly 4K for UI. The fixture has no State readers, so State cost must be measured with live or stubbed readers.

## Principles

1. **Instructions are a Node's manual, similar to a skill.** Each focuses on the business the Node can do: the standard and recommended flow, example scenarios, combinations of Actions and States, rules and anti-patterns. Example flow: open the camera, take a photo, describe it, ask the user, close.
2. **Instructions do not restate declarations.** Do not repeat what an Action, State or parameter already says in its string catalog doc. Do not hold generic mechanics; the root Instructions own load/unload/wait/set/send once.
3. **Cover scenarios, not just one happy path.** For example Web: open a page, weather, address and news queries, using screenshots, scrolling and tapping together.
4. **Parameter and State docs stay short.** A self-explanatory name needs no description. Constraints are kept only when they add a range, unit or literal. State docs describe the meaning of the value only when the value is not obvious; the sampled value is what matters. Remove duplicated `doc`/`constraints` pairs, placeholder docs and per-gesture repetition of shared parameters.
5. **Merge near-identical Actions** where the model gains nothing from the split. UI window operations (focus, minimize, maximize, restore, close, move, resize) are the first candidate.
6. English and Simplified Chinese Instructions stay semantically equal.

## Work items

| Item | Owner and verification |
| --- | --- |
| Rendered-size measurement per Node and section, with a budget per Node | Test under `Tests/Actions`; it needs the Swift renderer, so it cannot live in `experiments`. |
| Review and rewrite every Node's `Instructions.{en,zh-Hans}.md` | Each Node resource directory; check examples still parse through the existing guide tests. |
| Trim parameter and State docs in each `*.xcstrings` | Node `Resources`; bilingual key parity validation. |
| Merge UI window Actions | `Tree/UI`; update UI README, tests and any Agent references. |
| Model-side validation: discovery of a collapsed Node, valid call formation, result interpretation | Python task under `experiments/assistant`; report in `docs/validation/`. |
| Optional `hidden` on `@Action` and `@State` | [Model visibility](Actions-Owner-State-and-Visibility.md#model-visibility) governs discovery, reflection, sampling, native Tools and XML. Verify zero hidden reads independently of byte savings. |

## Order

1. Measurement test and baseline, including State samples.
2. Node-by-node Instructions and doc rewrite with before/after sizes, starting with the largest (NexArm, Camera, UI, Editor, Web).
3. UI window Action merge.
4. Model-side validation, then reconcile Actions READMEs.

## Progress

Static bytes added by loading each App (English), before and after the rewrite of Instructions and string-catalog docs, with budgets enforced by `loadingEachAppStaysWithinItsStaticPromptBudget`:

| App | Before | After |
| --- | ---: | ---: |
| NexArm | 8,341 | 6,286 |
| Camera | 6,154 | 4,095 |
| UI | 4,217 | 2,619 |
| Editor | 4,076 | 3,243 |
| Web | 3,374 | 2,347 |
| Expression | 2,735 | 2,498 |
| Avatar | 2,613 | 2,184 |
| History | 2,527 | 1,640 |
| Album | 2,150 | 1,547 |
| Speech | 1,547 | 1,118 |
| Task | 1,320 | 852 |

UI window Actions focus, minimize, maximize, restore and close are merged into `UI.window` (windowID, command); `move` and `resize` stay separate. UI went from 2,619 to 2,547 bytes, so the gain is mostly fewer Actions rather than size. The ApplicationControl Agent dispatches `UI.window` with its command.

Hidden Actions and States are excluded before reflection. The [visibility regression](../../validation/Hidden-Prompt-State.md) checks zero hidden reads in a synthetic directory. No new prompt size baseline is claimed.

Remaining work includes State sample measurement, trimming Settings/Diagnostics/Device State docs, rewriting System root guide, and model-side validation.
