# FunctionContracts — Neutral execution and host interfaces

## Dependency and consumers

This target imports Foundation and Synchronization only, with no project-target dependency. Actions, Agents/AgentCore and App consume its values without importing one another's implementation. Values describe facts and capability ports; they do not perform role authorization, device orchestration or lifecycle lookup.

## Contract groups

| Contracts | Responsibility |
| --- | --- |
| ActionIdentifier / FunctionRequest / ActionArguments | Canonical three-part address, string arguments and pure decoding/constraints. |
| ActionDeclaration / ActionParameter / ActionFunction | One canonical metadata source, implementation, pure input validator, dynamic resources and budget. |
| FunctionInput / FunctionInvocation / ActionExecutionContext | Invocation identity, source/session/input and opaque correlation, reporting and optional Sendable attachment. Cognitive Task/decision strings are opaque correlation, never permission. |
| ActionExecutionDescriptor / ActionCatalogSnapshot | Immutable descriptions, call protocols and execution/return policies; no handler or mutation API. |
| PreparedAction / ActionsExecutionPort | Effect-free prepare, one-use revision-bound credential, resources/budget, execute and discard. Root instances retain actual invocations privately. |
| ActionExecutionEngine / ActionSignalBinding / ScheduledAction / ExecutionStart / ExecutionResult / ActionSchedulingError | Neutral Agent → Action invocation and Action → Agent feedback boundary: Agents binds the Actions receiver and caller result handlers on startup. The Actions Shell owns execution and provides the management interface. |
| ActionCallSignal / ToolCallSignal / CallReply / CallResultSignal | Per-lane call and round messages share an acknowledgment shape. Their terminal payloads select separate contracts, `action.call.result.v1` and `tool.call.result.v1`. |
| CallRoundBoundary / CallLane / CallRoundSettlement | A round boundary belongs to one call lane and carries the Assistant-issued round ID and start or end scope. The End acknowledgement returns a settlement handle for that lane. |
| ActionControl / ActionPauseControl / ActionControlReceipt / ActionExecutionStateChange | Discoverable instance lifecycle commands, optional pause/resume hooks, and independently correlated feedback. The scheduler owns single-instance cancel. Domain settings use ordinary Action calls. Execution identity, control identity, command order and state version remain separate. |
| ActionExecutionRecord / ActionExecutionSnapshot | Read-only scheduling observation with canonical path, bounded parameter previews and actual completion evidence. The argument preview formatter is also used for Agent-owned execution logs. |
| ActionCompletion / ActionReport / ActionFailure | Real completion/value/activity/report, per-leaf partial effects and independent failure. |
| ExecutionOwner / ResourceDefinition / ResourceLease / ResourceExecutionPermit | Opaque endpoint owner, configured resource mechanisms and live revocable authority. No Agent identity or role lookup. |
| ActionRequestSlot | Per-request typed attachment/result, session/input admission, single completion/take and explicit close; not a global table or role authorization gate. |
| ActionAssemblyRequest / ActionMaintenancePorts / ActionUIFacades | Generic App-bound collaboration and UI-owned interfaces without foundation imports. |
| Provider, camera, voice, detection ports | Narrow host collaboration; execution services cannot retain/search upstream containers. |
| ContainerContextValue / native fact values | Bounded encoded read-only observations supplied by their actual owners. |

Action/Tool requests and response encoding are protocol-neutral values. ActionNamespaces.swift declares the shared Camera/Speech/UI namespace names only; domain files supply callable definitions. ToolResponse.swift owns response values and completion/report encoding. ActionReport.swift owns the shared exception-to-report normalization. ActionExecutionContext.swift owns opaque execution and conversation-turn correlation. Native business service implementations remain in Actions.

## Validation and bounds

Address segments are ASCII identifiers, at most 64 UTF-8 bytes; first character is a letter/underscore, later characters may include digits, underscore and hyphen. Resource names may include dots. Construction alone does not mean validation has occurred.

Declarations require a valid address, nonempty description up to 2,048 bytes, at most 32 distinct parameters and bounded descriptions/constraints. Enum lists have at most 32 unique entries. Native schemas encode transport arguments as strings while retaining required/enumerated constraints; semantic integer/number/boolean parsing remains explicit. Function display name is nonempty up to 256 bytes, completion description up to 512 bytes, resource sets at most eight and timeout in (0, 86,400] seconds. CapabilityCatalog accepts at most 32 modules and 256 canonical functions and rejects duplicates.

validateInput checks path, at most 32 arguments, keys up to 64 bytes, without a generic argument-value byte ceiling. Declared parameters enforce allowed keys, required values, enumerations and scalar types. Definitions without declared parameters rely on their pure validator for domain decoding. Macro-generated validators reuse the leading pure argument-validation block; authors keep effects after injected capability use. The same validator runs during preparation and execution.

Budget resolution validates the definition and uses dynamicTimeout before static/default timeout. The default is 30 seconds; expected duration is nonnegative and timeout positive, at least expected and at most 86,400 seconds. Serial budgets sum; parallel budgets take maxima; empty composition uses zero expected and a 100-ms timeout. Budget values do not themselves stop work.

## Completion, failure and ownership

`ActionSchedulingScope` identifies the group for execution, sealing and cancellation. Model rounds, Tasks and inputs remain distinct even if their ID strings match. The execution envelope derives its round ID from the round scope and carries the individual call ID separately. `ScheduledAction` reads its execution ID from the contained `FunctionInvocation`.

`CallResultSignal` carries an `ExecutionResult` from the scheduled ledger or a `ToolExecutionResult` with the actual value or execution error. Both retain the execution ID and owner. Result delivery acknowledgment and execution status are separate. `ActionExecutionEventSignal` carries starts and instance control events through a separate contract.

ActionReport holds at most 256 entries. Paths are nonempty up to 128 bytes; details hold at most 16 pairs, keys up to 64 bytes and values up to 512 bytes. Entry states are succeeded, failed, cancelled and notStarted. Independent execution failure is retained alongside prior child results. Producer failure codes are nonempty up to 64 bytes and some value initializers enforce preconditions; callers must provide valid identifiers.

A dependencyFailed leaf is notStarted because an earlier prerequisite failed; the earlier failure retains its original code and details. Successful stored child evidence does not replace a finite value receipt; failed/cancelled evidence takes precedence.

Failure classification prefers actual producer/report failure over pure cancellation. Real failures with successes are partialFailure; real failure without success is failed; cancellation-only is cancelled. ExecutionFailurePreserving prevents resource/scheduling cancellation checks from replacing a real failed report. NativeCleanupFailure retains original errors. Execution reports preserve unconfirmed cleanup, and owner-scoped cancel returns whether its selected work finished native cleanup.

ActionRequestSlot admits only matching request/session once. Completion is rejected before admission, after closure or after a prior result. take consumes the result/failure and closes; close releases retained content. Role permission is checked before Gateway, independently of this attachment's business scope.

Prepared credentials are opaque to callers even though they travel as value types: only the owning root can resolve the retained UUID/catalog revision, and execution consumes it once. Cancellation/rejection/stop discards retained data. Actions uses resource descriptors for arbitration and rechecks live permits and business conditions. Result retries never reuse execution credentials.

[Support algorithms](../README.md) · [Actions root](../../README.md) · [overall chain](../../../README.md)

Connection and recovery fact enums expose stable raw values and finite cases for State metadata. Connection facts describe link workflow, independently from physical motion outcomes.

VoicePerceptionHandling.setListening 接收明确 enabled 与会话，返回 SpeechActions.ListeningPolicy 的 enabled/paused/revision。感知 owner 只更新许可并返回快照，调用方负责原生应用；此路径不再次排队 Action。默认实现明确抛出 listeningUnavailable。VoiceOutputHandling.setListening 是原生执行控制端口，完成语义由 Actions/Speech/Listening 定义；旧的 stopListening(sessionID:) 保持仅撤销并发布内部策略的生命周期契约。

WindowCapabilities defines neutral WindowOperation and WindowControlCapability. CameraCommandReceipt includes optional windowID; CameraControlCapability exposes an asynchronous identity read with nil default for hosts without window presentation. Native lifecycle ownership stays in Actions, not these value contracts.

CameraControlCapability distinguishes photo setEnabled/flip from setPerceptionEnabled/flipPerception; each Action binds a fixed branch without accepting a caller-provided authority field. lensNotOwned reports a denied switch. CameraCommandReceipt still describes the requested completed branch operation; actual native facts belong to PlatformKit.

## Capture configuration and movie receipts

CameraCaptureSettings is a complete validated settings value (photo/video mode, countdown, flash, zoom, duration). CameraCaptureSettings.Update carries only provided fields. CameraControlCapability includes partial configure/cancel, takePhoto(delaySeconds:invocation:) with an optional per-shot 0…30-second override (nil preserves the configured countdown), and typed recording start/wait/stop/save/ignore. Photo capture does not open the window or persist the override; setEnabled owns opening independently. Start accepts an optional validated duration override; its domain owner prepares video mode and otherwise preserves current capture preferences. CameraVideoReceipt separates recording, ready, saved and ignored, carrying recordingID, optional mediaID/duration/stopReason/fileName (a display basename, never a file URL). These values contain no native device or UI implementation. Defaults on capability test adapters reject unavailable operations rather than fabricating a recording.


ArtifactStreaming 是已接纳编辑的宿主续写端口，streamID 与 delegateID 必须匹配；追加施加背压，complete 结束单次写入，snapshot 返回实际渲染图片。revoke 关闭普通准入并请求取消，不等待清理；已开始的 abort 不被它再次取消。abort 保存中断草稿并关闭流，release 是合并并发调用的会话清理屏障：加入在途操作后释放编辑资源，失败保留。恢复必须经工具重新接纳，旧流身份无效。它不包含模型或角色实现；服务容量和根关闭契约见 [Artifacts](../../Artifacts/README.md#执行与续写生命周期)。

ArtifactEditPreparation 是 edit 接纳回执的 Codable 值，包含续写流身份、路径、原始指令、选区与相邻文本或项目文件列表，以及带版本和范围的关联片段。Writer 按自身请求格式呈现这些事实。

ProviderSettings.writerThinking为私有布尔配置，默认false，跨暂存/呈现端口传递，不携带模型枚举或凭据序列化。生产Writer租约策略由Actions业务装配选择。

VoicePresentationHandling 分别接收语音转写和回复呈现。setTranscript/finishTranscript 更新转写槽，beginReplyTurn 以可信调用上下文开启回复槽。

ToolResponse preserves complete value results without a generic payload-length rejection. Source/round identity, return policy and completion/report validity remain independent checks.

WindowControlCapability takes a readable window_N string. The owning UI WindowState maps it to native identity inside the Window execution service; generic contracts do not allocate or interpret UI identities.

MultimodalContextSnapshot carries facts, revision and immutable ContextImage attachments separately from ordinary Codable inspection. Images carry identity/source/MIME/dimensions/bytes. PreviewImageID is temporary; photo receipts use previewID, with a distinct mediaID only after persistent save. CameraControlCapability returns preview metadata on single or batch load and completes unload with Void. Batch save reports committed photos and per-photo failures. The current selection is available in State.

PreviewImageID validates canonical positive numeric preview_N values for live calls and State. History decodes images exclusively from model request logs and does not resolve preview identifiers through live caches.

MultimodalContextSnapshot.resourceBindings and ContextImage.resourceScope are private ownership metadata, distinct from model-facing facts/IDs. ActionExecutionContext carries resource bindings unchanged for domain validation. Camera live photo calls require a matching window-session scope; short preview labels alone are not authorization.

CameraPhotoCommandReceipt represents a saved preview and optional feedback issues; CameraControlCapability exposes photo saving, with session expiry owned by Camera.

ArtifactFilePath 统一 Writer 创建与 Artifacts 文件操作的路径校验。入口仅接受 HTML、Markdown 和纯文本文件路径。

ProviderSettings 的 decisionUsesLocal、decisionProviderID 和 decisionModel 通过私有设置端口共同传输。Decision 云端绑定共享 Provider 稳定身份和凭据，nil ID 与空模型表示云端未配置。旧文档的 nil 模式在恢复时由 Provider 设置服务解析为有效模式。

CameraControlCapability 不承担网页图片读取；Actions.Web 通过同一 MultimodalContextSnapshot 契约提供当前截图，不暴露历史媒体加载接口。

ProviderSettings 的 writerUsesLocal 显式区分 Writer 本地选择与未配置；Decision 模式及本地 ID 与云端 Provider/Model 在使用时互斥。字段只描述私有配置，安装验证及运行策略归 Provider 服务与 Agent。

ActionInvocationSnapshot in FunctionRequest.swift captures the canonical function and original arguments before effects. It validates at most 128 arguments and 4 MiB encoded input. Snapshots above 128 KiB are archived through an injected Storage port before dispatch; encoding stores the immutable reference while live execution retains raw arguments. Archived replay verifies function and encoded byte count. No attachment bytes, credentials objects or service handles are added. Legacy missing snapshots remain nil.
