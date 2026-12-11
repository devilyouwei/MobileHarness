# Writer Runtime Messages

## Status

Implemented; see the [validation report](../../validation/Writer-Runtime-Messages.md). The screenshot remains a `user` message because ModelKit requires images in that role. Repeated injection of follow-up requirements is a separate change.

## Problem

Writer's own runtime notices entered the conversation as fake `user` or `assistant` messages: workspace transition recaps and failures, stall and repeated-call advisories, the finish reminder, model-request retry feedback and the recovery summaries built when a delegation resumes. They accumulated in the history, were parked and restored with the workspace conversation, and read as if the requester or the model had said them. Retry feedback was even appended to the context after a successful retry.

## Design

Roles: fixed `system` holds Writer identity, guides and the workspace ID. The dynamic `system` holds the Actions State and `Writer.runtime`, rebuilt for every request and never stored. `user` holds delegation goals and follow-ups. `assistant` holds real model output, native tool calls and labelled earlier-delegation results. `tool` holds results, failures and refusals of a specific call.

Goals and follow-up requirements stay `user` messages: they come from the requester and must not gain System authority. The Vim context, the workspace State and `Writer.runtime` are sections of one trailing dynamic `system` message, so a request has exactly two System messages. A notice that answers a specific tool call stays a `tool` message. Every other runtime notice becomes a field of `Writer.runtime`, a `WriterRuntimeState` value owned by the control loop and rendered as the last section:

| Field | Set when | Cleared |
| --- | --- | --- |
| `retry` | A model request failed and is retried (also for file-content requests) | After a successful request |
| `recovery` | The delegation resumed after a failed request | After the first successful request |
| `recoveredEvidence` | Resumed history holds tool calls the layer no longer offers | After the first successful request |
| `editCycle` | Two observed traversals of a one-, two- or three-state edit cycle | After the next successful request |
| `finishRequired` | The model answered without a tool call | After the next successful request |
| `transitionFailure` | A workspace transition failed | After the next successful request |
| `transitions` | The selected workspace changed more than once | After the next successful request |
| `stalled` | 6 and 12 editing rounds without progress | After the next successful request |
| `repeatedCall` | The same call ran 3, 5 and 8 times in a row | After the next successful request |

A notice of one kind replaces the previous one. A layer change drops `retry`, `editCycle`, `stalled`, `repeatedCall` and `finishRequired`. The block is omitted when empty and limited to 2 KiB; fields keep the order above, so recovery information survives truncation. Retry details come from the classified diagnostic (code and a short message, treated as data), not from raw errors. Parked workspace conversations never hold runtime notices. Restoring a resumed delegation no longer replays the request label as a user message.

The general stall limit is 20 rounds. A recognized cycle can block its next repetition earlier. The recorded request keeps the complete messages, including `Writer.runtime`.

## Acceptance

- Retried requests and advisories add no messages to the history; runtime text appears once, as a final `system` message.
- Resumed history carries no request-label `user` message; failure and evidence reach the model as `recovery` and `recoveredEvidence`.
- Notices disappear after the request they were meant for; none is sent when there is nothing to report.
- Tool failures keep their `toolCallID`.

## Repair loops and render diagnostics

Web owns syntax diagnostics for local classic scripts in explicit HTML renders. Use JavaScriptCore syntax checking without evaluating workspace code. Report the source path, line when available and parser message alongside native render evidence. Preserve runtime checks for modules, dynamic resources and user interactions. Only a parser exception in an applicable script blocks rendering.

Writer owns a bounded ledger of executed edits. Match repeated transitions using workspace content fingerprints, tool arguments and the editing target. Recognize two- and three-state cycles and explicit no-net-change receipts. Reject an already demonstrated ineffective edit at the same starting state before dispatch. Other edits, reads, diagnostics, rendering, questions and termination remain available. Clear evidence when changing scope or accepting new requirements. Persist a short factual explanation through the existing tool failure channel for later failed-delegation history. Empty Vim change ranges must not count as draft progress. Keep the existing overall stall limit.

Implementation stays in the existing Web renderer, Writer control loop, tool outcome and editing operation files, Writer resources and workspace history query. The Web, Writer workflow and storage READMEs own the corresponding implementation details. Exercise script localization, unaffected scripts, repeated changes, rejection and recovery in the existing Web and Writer tests. Compare reasoning settings on a synthetic repair case independently of engineering tests and device data. Do not change production model defaults on this evidence.

For source attribution, Web parses the frozen HTML with the platform HTML parser (network disabled) and uses JavaScriptCore to parse local external classic scripts before an explicit render. Inline and module scripts, dynamic imports and runtime behavior continue to use native WebKit diagnostics. Unused files and inert script elements are excluded. No second page execution or disk read is required. A definite classic script syntax failure returns an error before navigation, including when rendering would otherwise be deferred.

The import boundary permits the two SDK parsers only in Web’s workspace render implementation. A preflight error has no new screenshot.

Failed history can include both the most recent render error and a cycle refusal, so the suspected source and the ineffective edit remain distinguishable. A later clean render supersedes an earlier render error.

### Vim command errors during repair

For workspace_2 execution 1742, twenty successive keys calls returned Vim editor errors after the last successful edit. Writer must classify an explicit Vim error receipt as a repairable tool failure, preserve the receipt on the executed call and attach corrective feedback to its original call ID. Within the same workspace content and editor focus, suppress replay of the same rejected command even if the reference was refreshed or an intervening command failed. Keep the latest valid reference available for correction. Clear remembered errors when the editor state changes or a new requirement arrives. Use the existing three-failure tool recovery budget. Verify rejected replay, bounded alternating failures and successful correction with the existing Writer Vim backend fixture. The Writer workflow README owns the runtime contract.
