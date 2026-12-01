# Skill configuration and authoring

Each Skill has one structured Skill.json. Description.md is the public discovery text. Instructions.md teaches the loaded workflow. Both have a Simplified Chinese sibling. In both languages, use the registered aliases, parameter names, result fields and ordering for the same operation. Assistant controls belong to Assistant. Writer uses its native tools.

## Responsibilities and boundaries

The ActionCall root supplies XML Action catalogs and workflow text to Assistant. The ToolCall root supplies native tool schemas and workflow text to Writer. Both roots reject a per-function protocol field and cross-root dependencies. This layer owns loading and resource schemas. Skill.json registers functions and dependencies, and Instructions.md teaches their workflow.

A reusable Skill contributes capabilities and instructions. A Task owns its goal, state and context and can use several Skills. Keep code, executable scripts, credentials and user data outside Skills. [Actions implementation](../../Actions/README.md) · [Agent configuration](AgentAuthoring.md)

## Files and index

| File | Purpose |
| --- | --- |
| ../Catalog.json | Version 1 maps each Skill ID explicitly to `Skills/{ActionCall,ToolCall}/<SkillName>/Skill.json`. Runtime loads by ID. |
| <code>&lt;SkillName&gt;/Skill.json</code> | Required v5 resource declaring canonical bindings. |
| Description.md and Description.zh-Hans.md | Public descriptions available before loading. |
| Instructions.md | Required UTF-8 runtime instructions stored alongside Skill.json. The model receives them after loading. |

Use UpperCamelCase directories such as Photography and stable kebab-case IDs such as camera-and-vision or history-query. Use the exact Catalog key. Paths are relative to Resources. Reject absolute paths, backslashes and dot segments. Refer to other Skills by ID.

## Skill.json fields

Each field is required unless marked optional. Use an empty array for an empty list. Resources hold static declarations.

| Field | Type | Validation |
| --- | --- | --- |
| version | integer | Schema version 5. |
| id | string | Stable identifier matching the Catalog key. |
| revision | integer | Positive content revision. Increment for semantic workflow, binding or dependency changes so history can identify the configuration. |
| owner | string | ToolCall packages declare `writer`. ActionCall packages omit the owner and appear in Assistant discovery. |
| dependencies | string array | Up to 16 unique, loadable IDs. Dependencies load first. Cycles and self-dependencies fail. |
| functions | object array | Up to 128 bindings with unique canonical paths. The merged catalog also validates capacity and function eligibility. |
| useInstructions | string array | Load the specified files in order. An empty array loads none. |
| useStates | string array | Up to 16 public names. Duplicate names and invalid namespaces fail. An unknown source returns a diagnostic for that path. |

### Function bindings

| Field | Contract |
| --- | --- |
| path | The canonical Domain.Module.function path must have an owning declaration and execution route. Agents/Support/Communication owns communication declarations. |
| `alias` | Unique model-visible name in the composed catalog. The owning declaration specifies single or paired forms. |
| `channel` | Optional for Actions. Omission, JSON `null`, `""` and the exact string `"*"` select the calling instance’s main track. A named value, including `"main"`, selects a global business FIFO. Tool Skills reject this field. |

Loading grants the valid bindings. Entries for one path merge only when their effective bindings match. Conflicting types, aliases or Action Channels reject the entire load. Aliases must be unique across paths. One catalog cannot offer the same function as both Action and Tool. Assistant owns its self controls and peer send control. Controls.json and Controls.md declare and teach them. A Skill containing useControls fails decoding. [Agent controls](../Support/Core/Capability/README.md#agent-controls)

Role-owned runtime code calls internal UI.Island tools for presentation. Skills register model-visible business capabilities.

The owning @Action declares documentation, parameters, requirements, constraints and completion. Put business examples in Instructions.md using current aliases and declared parameters.

[WriterWorkspace](Skills/ToolCall/WriterWorkspace/Skill.json) supplies Writer's base library tools. It distinguishes direct open or entry by known ID from searching by name. [WriterFileEditing](Skills/ToolCall/WriterFileEditing/Skill.json) depends on the library Skill and activates automatically in the editing domain. Both toolsets and instructions are available there. [Writer domains](../Writer/README.md#作品库与工作区分域)

BasicInteraction teaches one-shot performances on the Expression FIFO, paired expressions around speech, and explicit persistent base changes. One pair can cover a whole count. Consecutive pairs associate each utterance with its own expression and restore the parent or current base on close. It expands “all expressions” using the current `express` enumeration, excluding `clear`. Speech and Expression use independent business Channels. BasicInteraction grants `Shell.Scheduler.wait` on the source main and owns examples for nested groups, timed openings and self-closing delays. The Actions declaration owns its signature and duration validation. Prefer whole seconds unless the request needs a fractional interval.

### useStates and current facts

BasicInteraction selects expression, application, writer, navigation, windows and eight platform sources. Photography selects camera, vision and album facts. RobotInteraction selects robot facts. Runtime merges, sorts and samples the selected paths at each actual request. CURRENT STATE carries availability and value. Private Task and Skill snapshots supply AGENT CONTEXT.

A declaration selects observations. Loading leaves device startup to its owner, and unloading preserves the container. Composition supplies sources with producer-maintained snapshot schemas. [State capacity, lifecycle and failures](../Support/Context/README.md)

## Loading instructions

The shared template loader renders static Instructions.md with an empty variable set. Runtime supplies request and state data separately. [Authoring and review](../AGENTS.md#skill-编写与评审)

Photography reads camera facts, opens or switches as needed, captures and uses the returned previewID. Keep the task while awaiting save or retake. A retake captures directly and earlier images remain cached. Confirmed save or close can finish the goal. Ordinary camera control can finish when its effect is confirmed. Assistant owns the conversation.

## Loading, unloading and Task lifetime

Assistant [Controls.md](Agents/Assistant/Controls/Controls.md) teaches context, decisions, effects, lifecycle and failure. A Skill supplies instructions, functions, State selection and dependencies. The task variable records a continuing goal. Multiple model requests can serve a single operation without creating a task. state.set/clear/get manage role variables, skill.load/unload apply to future requests, and send delegates text to a peer. Clearing task records the outcome and summary. Delivery, peer acceptance and completion have distinct receipts.

Explicit unload removes an eligible recent non-base root. Base Skills, non-root dependencies and roots required by another root reject unload. Task ownership and Skill lifetime are independent. Loading and unloading commit atomically. Goal replacement first closes the old goal. If creating the replacement then fails, the old goal has already closed.

Before declaring an operation unavailable, compare the goal with the public AVAILABLE SKILLS and DELEGATABLE AGENTS descriptions. Answer from sufficient facts, use loaded functions, or load a matching Skill and use it on the next request. Report the specific load or execution error when one occurs. Controls.md teaches this general procedure and the owner Skill teaches business examples.

Each Agent's skills initialize its base capabilities. Assistant handles skill.load and skill.unload locally. Use Agent.Skill canonical metadata for parameter and array encoding.

Inspect CURRENT STATE first. Load a missing capability for a single operation and set task for an explicit continuing goal with a verifiable completion condition. Keep it while waiting for the user. Complete, cancel or replace it with an accurate note based on the actual outcome. Recoverable Action failure can leave a goal active. Decision failure records failed and restart records interrupted. One-off history reads and multistep filtering illustrate different lifetimes.

Loading expands dependencies, validates resources, canonical functions, aliases and Channels, then commits. Limits are eight dependency levels, 16 expanded Skills, 128 effective functions including internal functions, and 16 business Channels.

A model request freezes its Skill and function snapshot. Successful changes enter subsequent ReACT requests through settlement. Loading or valid use resets a recent Skill to five idle user decisions. Internal ReACT steps do not decrement that count. Clearing task preserves Skills and base Skills stay available. Skill files hold static configuration and cannot restore or replay effects.

Send background requests as send(agent_id,text). The recipient owns its capabilities, context, acceptance and reporting.

## Packaged Skills

| ID / directory | Responsibility |
| --- | --- |
| basic-interaction / BasicInteraction | Default expression and listening Actions, independent window lifetime and baseline State. Assistant owns Task and Skill controls. |
| robot-interaction / RobotInteraction | On-demand robot Actions and state observations. |
| camera-and-vision / [Photography](Skills/ActionCall/Photography/Skill.json) | Background vision, tracking, lens, capture, recording and preview disposition. |
| history-query / HistoryQuery | Read-only history queries. |
| application-control / ApplicationControl | App settings, resources, devices and UI. |
| web-browsing / WebBrowsing | Remote windows, cross-site navigation, page content, screenshots and viewport navigation. |
| writer-workspace / WriterWorkspace | Private library search and entry. |
| writer-file-editing / WriterFileEditing | Private file reads, writes, rendering and completion. |

The App packages all resources. Changes ship with the App.

[Resources](README.md) · [Agent configuration](AgentAuthoring.md) · [Skill composition](../Support/AgentSkillLoader.swift) · [Task and Context](../Support/Context/README.md)

## Workflow rules

A confirmed photo save or video disposition can finish the corresponding goal while keeping the window. Explicit close or discard authorizes closeCamera, which clears temporary unsaved photos. Pending video first requires save or ignore. A successful close returns no value. On failure or cancellation, retain the task and confirmed save results. Task cancellation, replacement and new windows confer no close authorization. The capture window and background vision have separate lifetimes. Standalone capture or save needs no task. Retake retains the current task, window and cached photos.

Use AGENT STATE to match the goal. Answer after a single step if no task exists. An explicit change can release unrelated recent non-base Skills. Ask when the user leaves the fate of an active goal ambiguous. continueDecision handles the remainder of the same input. Unloading a Skill preserves device and photo state. [Assistant controls](Agents/Assistant/Controls/Controls.md)

In full duplex, a successful task clear with a note records a foreground terminal and history summary. After interruption inspect the current goal and receipt before issuing more controls. Keep a goal during a short digression and clear it on a clear change of direction. Agent controls and presentation Actions execute independently.

For history reads use the full dialog_number returned by list. After notFound, one fresh list and one corrected read using an actual ID are permitted. Obtain media_N and other business references from feedback. Core defines syntax and Actions owns scheduling and resource arbitration.

## Public State boundary

Each request samples the merged useStates selection of loaded Skills and dependencies. Unloading changes subsequent requests.

[Container context contract](../Support/Context/README.md)

Assistant Controls.md owns Skill selection, tasks and failure handling. BasicInteraction teaches expressions, listening and window rules. Photography teaches settings, background vision and capture. Use focused examples for major branches. Public State arrives as its own per-request system data message.

Controls.md documents the six XML controls, exclusive load/unload responses and next-request use. A query digression preserves the task and recent Skills. Photography covers busy and needsSettings, actual preview IDs, confirmed saves and retake. RobotInteraction requires both connected and controlAvailable. ApplicationControl and HistoryQuery use their own aliases, Channels and cross-request results.

Use queries already in the catalog. Distinguish a capture request from confirmed success. When displayedMediaID is absent, omit the reference. Keep execution validation intact.

Runtime owns private idle counts, capacity and ownership. Teach availability, reuse across turns, explicit unloading and idle expiry. Device cleanup requires its own operation.

## Call protocol

Choose a named channel for Actions that serialize access to the same surface or session. Independent surfaces have separate lanes. Camera capture and recording use Camera, and cancellation uses CameraCancel. Vision, Window, Web, Device, ModelResources, History, Provider, Robot, ListeningControl, Speech, Caption, Expression and Listening have separate queues. Repeated bindings for one path across Skills must agree. Resource permits apply independently. WriterWorkspace and WriterFileEditing use direct native Tools.

## App album contract

Photography saves media to the App album. The album interface handles system export and deletion.

## Opening the album from conversation

The application-control Skill can navigate to the App album. This grants page navigation only.

## Container context

Schema v5 declares functions, useStates and useInstructions. Instruction paths must point to Markdown inside the Skill directory. The loader follows explicit list order. An empty list loads no instructions. An unknown selected source produces a per-path diagnostic. The source owner creates and starts the actual capability.

## Basic native State selection

BasicInteraction selects agents.applicationcontrol, agents.writer, ui.navigation and ui.windows plus platform.system.time/power/thermal/network/permissions/audio/locale/accessibility. PlatformKit owns the native facts; AgentStateBindings projects the complete producer-owned Business dictionary and wraps bounded JSON for CURRENT STATE on each actual request. BasicInteraction teaches sampled time, unknown data, path-versus-endpoint and permission-versus-execution boundaries without adding functions or authority. There is no location/motion/depth/proximity/magnetic-attachment collection in this selection. [Source contracts](../Support/Context/README.md#container-context-read-path) own details.

## Prefer current facts before query selection

BasicInteraction answers questions directly from sufficient CURRENT STATE facts before selecting functions or loading Skills. It does not reload facts through a query merely because the user asks a state question. Only missing or stale facts justify a query that actually provides them; unknown/unavailable values are not readiness. Requested effects still require registered execution and real feedback. agents.applicationcontrol provides the role-owned application summary; specific status/resource/history queries supply details under their own contracts. No generic environment query is registered.

RobotInteraction teaches six-axis anatomy, absolute counts versus relative degrees, base-left/right viewpoint, native speed/acceleration units, per-axis limits and ordered compound examples. Relative motor requests use fresh executor feedback; undefined absolute angle origins require clarification. Its revision identifies this teaching contract.

## Exact State selection

useStates declares exact canonical paths.

| Skill | `useStates` |
| --- | --- |
| BasicInteraction | agents.applicationcontrol, agents.writer, ui.navigation, ui.windows, ui.home.expression and the eight platform.system.* paths above |
| RobotInteraction | actions.robot, actions.robot.motion |
| Camera and Vision | actions.camera, actions.camera.preview, ui.camera, ui.album, ui.windows, platform.vision.camera |
| ApplicationControl | ui.windows |
| WebBrowsing | ui.web, ui.windows, actions.web.screenshot |
| HistoryQuery, WriterWorkspace, WriterFileEditing | Empty |

Each actual request samples only those nodes and uses the producer-owned complete Business dictionary. Child indices are not recursively expanded or injected. Runtime, health/issues and diagnostic history stay outside Assistant State. Internal engineering callers can explicitly inspect a tree independently of Skills. Loading/release changes future disclosure only; no loadState, automatic wakeup, device action or changed execution authority is introduced.

BasicInteraction grants Speech.Listening.startListening and stopListening on ListeningControl using their canonical function names as aliases. For a request to stop, emit stopListening alone. Starting requires explicit user intent. A listening change preserves the business task. [Listening Actions](../../Actions/Speech/Listening/README.md)

The Camera and Vision and ApplicationControl Skills share six Window.* aliases and select ui.windows. BasicInteraction selects the window summary. Camera.Capture.open creates the photo window. Camera and Vision instructions emit known open/settings/capture steps in one response; result-dependent disposition remains a later request within the existing prompt budget.

Camera and Vision binds Vision.open/close/flip/retry to Camera.Perception on the Vision Channel. Capture and recording use their own Camera Channel. The Skill reads platform.vision.camera for native facts and actions.camera for the active lensOwner. Only the applicable visible owner can switch the lens. Minimizing the capture window retains capture and hands lens authority to visible enabled background vision.

camera-and-vision uses Vision.open for background vision, tracking and following, and Capture Actions for photography. An explicit combined request can enable both. ApplicationControl openPage vision opens vision settings.

## Photo/video workflow

Camera and Vision exposes Capture.configure/cancelCapture plus Video.startRecording/stopRecording/saveVideo/ignoreVideo using the existing Camera channel (cancelCapture alone uses CameraCancel so it is not queued behind the pending countdown) and stable aliases. configureCamera updates supplied settings and preserves omitted fields. A native countdown belongs to takePhoto; video startup, file completion and App album inclusion remain distinct. takePhoto requires an already open visible Camera window and selects photo mode; optional delaySeconds overrides only this shot, with no configureCamera step. openCamera and takePhoto can be generated together and execute in order on Camera. Spoken preparation can sit between them in the same response: separate wait groups join open and then speech before capture, because speech uses a different Channel. startRecording internally opens/restores the Camera window and selects video mode. openCamera waits for a ready preview and completes without a business value. Same-channel lens or settings preparation can follow it in one response; window commands use ui.windows. startRecording accepts optional durationSeconds for timed recording. Photo and video have parallel start/disposition/Task-cleanup examples. startRecording defaults to awaiting the ready file before model feedback; VisionPerception's fixed interactive Tool requests startup-only acknowledgement. Ready feedback supplies actual media identity, fileName and duration, and requires an authorized save/ignore decision rather than reporting recording in progress. The Skill gives spoken preparation before recording, then relies on the stop button or configured duration while listening is paused. Failed/uncertain work is not automatically replayed. Confirmed photo save or video save/ignore can complete the matching Task while retaining its window; explicit close/discard intent is independent, as is background Vision.

## Web skills

Assistant exposes state.set/clear/get, skill.load/unload and send(agent_id,text). Delegate goals, supplements and stop requests in the message body. The recipient decides what to do. The public catalog describes each role, and Writer owns its private tools and artifact workflow. [Controls](Agents/Assistant/Controls/Controls.md)

Treat peer reports as evidence. Runtime resumes listening after playback drains. [Assistant controls](Agents/Assistant/Controls/Controls.md)

Public descriptions let the model discover Skills before loading. BasicInteraction observes window summaries, web-browsing provides remote content, screenshots and navigation, and application-control provides general window controls. Route cross-domain goals using the owner descriptions. Distinguish summary data from page or screenshot evidence.

Camera and Vision selects actions.camera.preview and exposes loadPreviewImage/unloadPreviewImage. Teaching distinguishes temporary previewID from persistent mediaID, default latest from explicit selections, and actual image attachments from metadata. Skill absence stops transmission without disposing of cached photos.

Camera and Vision teaches actual numeric preview_N references and system-State attachment-order mapping for images merged into the current user input.

Camera and Vision describes the20-image FIFO window session, stable local preview_N labels, retained pending/saved entries, reload and close expiry. A single load appends a selection. A batch load sets up to five explicit photos, with the latest photo filling a free slot. saveAllPhotos saves all pending photos, and closing clears temporary previews without a photo prompt.

BasicInteraction owns general window lifetime teaching. Windows survive Task or Skill transitions. Operating one window leaves others alone. Closing or discarding requires explicit intent. Photography, ApplicationControl and WebBrowsing teach only their own operations and completion. Increment the content revision when changing instructions.

Assistant Controls.md teaches foreground tasks, delegation, supplementary input, cancellation, Skill lifetime and feedback. BasicInteraction teaches Wait ordering and delays, expressions, listening, window independence and baseline State. [Shared output protocol](Agents/Shared/OutputProtocol.md) · [Assistant presentation](Agents/Assistant/Instructions.md)

WebBrowsing selects actions.web.screenshot, ui.web and ui.windows. Instructions cover replacement and invalidation of the one current viewport image. A returned screenshotID is evidence for that call.
