# Shared UI mechanisms

Shared supplies request sources, presentation admission, signals and capture utilities for UI features. PresentationCapture uses UIKit and SwiftUI on supported platforms.

## Responsibilities and relationships

Shared provides nonvisual mechanisms for the UI root, components and feature containers within one Swift target.

| File | Responsibility |
| --- | --- |
| [UIRequests.swift](UIRequests.swift) | Typed requests and receipts, ordinary and control queue capacities, single-consumer admission and cancellation. |
| UIPresentation.swift | Presentation admission, availability and generation tokens. |
| ExecutionIssue.swift | Structured failures and display values supplied by callers. |
| AppLanguage.swift and Localizable.xcstrings | Preferences, locale resolution and application presentation copy. |

[UIFailure](../UIFailure.swift) declare module-wide failure and callback contracts. Input and response types belong to their feature owners. Presentation tokens authorize UI updates. Invalidation retires live tokens and stop closes admission. Failures preserve both the original and cleanup errors for their owner.

## Direct container contract

UI-owned typed request/reply capabilities have one consumer and at most 64 outstanding requests, including accepted work. The optional onAccept callback receives the ID and value once after the current consumer accepts a live receipt. Home text uses this boundary to display an accepted user turn. Execution completes separately. Cancellation, consumer exit, root invalidation and late replies are generation-fenced. No other project module is imported. Current cross-module ownership is defined by the [overall design](../README.md).

Control requests use a separate single-slot stream under the same consumer lifetime. They can execute while ordinary work awaits completion. Both request lanes share their own capacity between the actual buffer, listener metadata and outstanding receipt checks. Overflow rejects explicitly.

## Agent-owned UI inputs

UI subcontainers expose typed request sources. The injected business consumer owns listening and processing; UI retains receipt identity, capacity and generation only. Home text uses the ordinary request source; home listening has a control-only single-slot source and cannot enlarge the ordinary 64-request bound. Both sources share root availability/stop. UI keeps no Agent identity or business execution authority.

Consumer tokens fence subscription closure. Resume joins the old consumer task. A paused source admits only validated local retirement and cancellation cleanup.

## Direct inputs and measurements

Pages submit voice and detection requests to their container. The business consumer owns detection and routes presentation through Actions. The explicit -direct-input-measurements launch flag records UI queue and completion timing and PCM and camera admission age. It excludes content and raw media and is off by default.

## Request cancellation ownership

A request owns one cancellation callback bound to its Agent-owned processing task. Page cancellation, root invalidation and consumer closure cancel admitted work as well as ending the receipt. The Agent joins its task before consuming replacement ordinary work; the source and unrelated requests remain available. The common consumer owns the existing 120-second deadline, removing role-specific deadline wrappers. No event bus or media buffer is added.

## Localization and issues

ExecutionIssue supplies a common value for logs and home notices. App injects the failure reporting port. Each producer supplies correlation identity and a structured failure code. The catalog covers Agent and execution log status, completion and formatted issues. Agents supplies AppLanguage during projection. Format strings preserve item numbers, motor identity and target and observed values as arguments. Raw diagnostics remain in the log and toast messages use localized user-facing copy.

The UI catalog provides the workspace activity, last outcome and modification labels for My Writer. Model settings share the translated role names Assistant, Writer and Decision. Settings section names include Cloud Providers & Models, Agent Models and Local Models. Chat and Decision are separate use labels. Model selection, download notices and typed Decision failures have English and Simplified Chinese copy. Download prompts use the current localized page name. Gemma 4 E2B and D3 Edge retain their model names in both languages.

## UI-owned SignalListener

SignalListener.swift provides RequestSignalListener<Value,Reply> and StateSignalListener<Value>. UIRequests.listen/listenControls expose one typed request consumer with source-owned accept/complete/cancellation. Request capacity is 64 and control capacity is one. Camera facts use a generation-bound state listener. Iterators are single-consumer across copied handles. cancel/join close the matching source token and outstanding receipts; the business owner separately joins processing. Source producer labels are supplied by the owning UI subcontainer. The contract depends only on Foundation/Synchronization and imports no other project module.

## Presentation capture and input

Component metadata comes from mounted markers in the active native controller. A capture retains the description, identity and geometry of each registered control. ID-based input checks the operation, current component, enabled state, bounds and overlap before dispatch. The renderer masks native secure-field regions. Live component reads do not render pixels.

`PresentationSurface` captures the mounted App window and its App-owned overlay windows within the target bounds. It renders on the main actor, uses bounded image dimensions and returns an incomplete-capture error if UIKit reports missing content. A smaller target captures only its visible rectangle. `PresentationImage` carries the image and the geometry used to interpret its coordinates.

A presented native sheet makes its underlying window unavailable for capture and input. Home window controls opt into model-driven activation with `presentationTap`, using the same handler as their visible control. The surface confirms the recorded control identity and frame before activation. Vertical swipes resolve the live UIKit hit view and its nearest eligible scroll container. They preserve the horizontal offset, report the boundary, and disallow input into excluded WebKit content. Window input is scoped to the mounted pane and its current Home scene.
