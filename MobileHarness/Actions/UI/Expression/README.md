# Expression Actions

Expression actions validate a requested expression and submit it to the injected presentation port. The UI owns the displayed state and any finite animation receipt.

Shell owns the source and business queues. Agents grants access and selects the binding. Presentation belongs to the UI conversation container.

| File | Responsibility |
| --- | --- |
| [ExpressionActions.swift](ExpressionActions.swift) | Validate emotion and apply, hold or restore an expression. |
| [ExpressionCapabilities.swift](ExpressionCapabilities.swift) | Presentation and loading-state ports. |
| [EyeExpression.swift](EyeExpression.swift) | Presentation value conversion. |
| [ExpressionTypes.swift](../../Support/Contracts/ExpressionTypes.swift) | Emotion vocabulary, errors and cleanup failures. |

A self-closing express joins presentation and restoration. A paired start joins the renderer transition and releases the Expression FIFO. End restores the parent overlay or the latest base after the body settles. Each invocation owns its overlay. Lexical children may temporarily cover their parent. Unrelated invocations receive busy. setExpression updates the persistent base while an overlay is visible. An old or duplicate end cannot remove another owner’s overlay.

Loading revisions and request-wait IDs have independent lifetimes. Presentation keeps primary and restoration failures and exposes a read-only snapshot to BasicInteraction. Reading State or loading a Skill has no display effect. [UI domain](../README.md) · [Actions](../../README.md)
