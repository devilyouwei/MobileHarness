# Settings, records and device views

Settings composes provider forms, role model selectors, speech resources, device controls, history and album views. Each feature owns its editable draft and presentation state. Injected controllers perform queries and mutations and return the confirmed values.

SettingsFormController merges a page's edits into the last confirmed configuration. Discovery results are keyed by provider and fenced by request identity. Assistant, Writer and Decision save their own selections. WelcomeProviderView uses the same provider form transaction. ModelResourcesView presents installation progress and validates changes against the supplied choices.

BluetoothSettingsView displays native connection and control facts projected by its controller. Submitting an operation and observing a new device state are separate. The settings album owns its navigation and selection. The Home window uses the [album browser](../Album/README.md) retained by UIAlbumContainer.

<a id="writer-记录与作品"></a>

## Writer records and workspaces

Assistant and Writer records use separate query ports. Lists retain loaded pages across detail navigation and use the supplied continuation cursor. The selected request supplies the displayed prompt, ordered images and generation metadata. Clearing diagnostic logs preserves business text and results. Writer details also expose workspace files through the preview and export port.

The App Language picker edits an injected preference binding independently of provider drafts or model settings. The selected locale refreshes the current view hierarchy. Resource labels and built-in status messages use the shared UI String Catalog, and provider names, model identifiers and stored history remain source data.

In Vision settings, RetinaFace and MediaPipe Hand have independent download and removal rows alongside YOLO Pose. The two MediaPipe components share a single row. The Actions host supplies status and applies the saved Hugging Face source to the new resources.

Settings routes directly to injected Assistant chat records and Writer workspace records through assistantHistory/writerHistory; there is no intermediate records hub. Original model requests remain the source of request rows. Assistant detail shows the retained response and structured interruption evidence separately. Prompts list the recorded attempts for the selected request. Each attempt shows its capture format and state and renders ordered message roles, recorded tool definitions and calls. Images appear under their original message and are decoded from that attempt's request body.

## Direct container contract

UI-owned typed request/reply capabilities have one consumer and at most 64 outstanding requests, including accepted work. Acceptance does not complete a request. Cancellation, consumer exit, root invalidation and late replies are generation-fenced. Foundation dependencies remain empty. Current cross-module ownership is defined by the [overall design](../../README.md).

## Agent-owned UI inputs

Settings, resource, device and history subcontainers own their typed request/reply sources and UI generations. Business consumers are constructor-injected owners outside UI; pages and local interaction facades submit through these sources. UI contains no business event subscriber or Gateway dependency. Actual query/effect failure remains a failed receipt, with late completion fenced by generation.

Implemented: Provider URL input is optional. Blank/whitespace input resolves to https://api.openai.com/v1 on modal confirmation, sharing the same URL identity as an explicit official endpoint. Keep name/key, duplicate checks, and nonempty HTTP/HTTPS validation. Cover default resolution and duplicate default providers.

## Execution ownership and lifecycle

SettingsFormController retains up to 32 active/cancelled discovery workers. Overflow reports an explicit UI error. Cancellation advances revision immediately, while shutdown closes new work and cancels/joins every retained worker. Actions invokes this UI-owned cleanup through its injected facade; UI imports no business module.

## Passive state observation

The owning stateSnapshot entry point reads current local business/capability values and runtime admission/work facts in the owner's isolation domain. It performs no action, acquisition or device activation. The module root composes the explicitly selected fields; unknown diagnostic coverage is not healthy evidence. Domain-specific completion and failure contracts above remain authoritative.

Album State includes content and operation alongside list facts. Device recovery machinery is Runtime; visible connection/scanning are Business.

Settings Business.enabled is the editable cloud switch, loading is provider/model discovery, and saving is a settings write. Resource itemCount counts presented catalog entries; saving is source/custom-speech preference persistence, not download activity. These meanings are included in descriptors. Form operation failures are typed Business problems and album load failure is Business.content=failed; UI engineering health remains unknown without actual presentation-health evidence.

The State operation attribute belongs to ui.album. ui.navigation reflects navigation-owned facts only; its State projection does not include the album operation. Existing typed UI context composition remains a page-rendering interface.

## Album video presentation

Album items carry MIME; video/quicktime shows a play badge and opens a local-file player using AlbumInput.video → AlbumReply.video(URL). Thumbnail requests remain image Data and are decoded by the existing thumbnail renderer. Export/delete share existing typed requests and busy/admission behavior, with media-aware labels. Leaving detail clears the URL/player. The photo picker still imports static photos only; video capture comes from Camera.

Workspace titles and Assistant conversation titles use the same HistoryRecordRow: a vertically centered 20pt icon in a 24pt column, body title with two-line tail truncation, 6pt gap, caption metadata and 12pt vertical padding. Assistant icons are blue; Writer icons are muted purple. Titles use primary text and separators begin at the text column. My Assistant keeps Current Conversation/Past Conversations and New Conversation; My Writer opens the workspace list directly. Assistant metadata shows actual turnCount (falling back to loaded turns only when absent) and createdAt, never an inferred last-active date. Writer metadata shows stable workspace ID, cumulative requestCount and updatedAt; a reusable workspace has no latest-execution status badge. Metadata and dates share a line where space permits and stack at narrow widths/large text sizes without dropping fields. HistoryListPresentation formats dates in the supplied/current calendar and time zone as MM/dd HH:mm or yyyy/MM/dd HH:mm across years. Workspace header combines a vertically centered purple icon with a text column: small secondary monospaced workspace ID above the full wrapping title. Start time, update time, total rounds and file browsing follow in that order. Workspace conversation export is an icon button in the top-right toolbar, retaining the existing share and failure flow. Request-row number badges use smaller subheadline digits and remain gray, red only for failed requests; titles, retries, timestamps and state capsules remain unchanged. WriterArtifactsControlling owns snapshot reads, native previews and source/ZIP/PDF export.

Swiping to delete a provider opens a native confirmation. Cancel preserves the draft. The save button stays busy until the receipt returns. The settings page submits save confirmations, save failures and restore errors to the root notice owner. Its single bottom Toast and expiry survive navigation. Model discovery failures retain their per-provider retry controls.

Writer's debug log keeps Prompts and generation metrics collapsed initially. Writer and Assistant use the same recorded-attempt view for application snapshots, Chat Completions, and Responses. Generation metrics use the recorded model, settings, timing, finish reason, usage and failure evidence when available.

Writer workspace records represent agent-owned workspaces; runtime delegation states are not task-level presentation fields. Delegation groups use local display ordinals, never UUID text. Internal delegateID remains available only in full evidence/export, while window/file controls use readable workspace_N and window_N references.

## Wake word

[WakeNameSettings.swift](WakeNameSettings.swift) opens with an editable name and separate interruption and wake switches. The microphone button starts a continuous three-take run. Its fixed-size circle contains the startup spinner and then the red stop control. The status area reserves space for the tallest localized label at the current width and text size. The take count stays directly below it through completion. Confirmed speech or an onset candidate activates a level-responsive halo with reduced-motion support. The progress ring distinguishes pending from accepted takes and rolls a rejected arc back. Each accepted transcription updates the editable name. Three accepted samples stop the microphone and show a checkmark. The checkmark resets the draft to idle. An existing profile opens without acquiring audio. Reset wake word reveals the idle control. Only Save commits changes.

## Speech models

The Speech page starts with sound source localization. Users can start or end capture while watching the direction update. The remaining sections configure voice activity detection, end-of-turn confirmation, noise suppression, keyword spotting, ASR and TTS. An explanation below each VAD slider describes the effect of changing the onset window count (1–16, default 8) or speech probability threshold (0.05–0.95, default 0.65). Keyword spotting provides separate editors for the acoustic wake word and the bilingual interruption list. The latter includes a continuous test using the selected model. The downloads area groups installation, progress, cancellation and removal by capability.

The wake-word sheet edits the reply text alongside the name and switches. Saving generates the audio when needed, and a legacy profile can save without recording again.

The wake-word sheet persists its quiet timeout independently of the name draft. The menu applies immediately, including before enrollment. The default is 60 seconds.
