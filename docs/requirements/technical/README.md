# 技术需求


- [ModelKit 模型目录与请求元数据](ModelKit-Model-Identity.md)：统一 Chat、Decision 选模事实与请求记录。

- [Writer 文件读取参数兼容](Writer-Read-Integer-Arguments.md)：处理模型将文件读取范围输出为 JSON 整数后反复重试的问题。

- [Writer context history](Writer-Context-History.md): earlier delegations as labelled projections of their persisted results, per-workspace conversations in a delegation, and the dynamic State kept separate from tool history.
- [Speech recognition notices](Speech-Recognition-Notices.md): show a "did not catch that" toast and a confused face instead of errors when the recognizer rejects an utterance.
- [Writer Vim reading loop](Writer-Vim-Reading-Loop.md): give the Vim backend a line-range read, keep longer history and stop editing rounds that make no progress.
- [Writer workspace tree and search](Writer-Workspace-Tree-Search.md): show a bounded Explorer overview in the Vim State and add filename search to both editing backends.
- [Writer runtime messages](Writer-Runtime-Messages.md): move Writer's own runtime notices out of the conversation into a per-request `Writer.runtime` System block.
- [Landscape code windows and syntax highlighting](Code-Window-Landscape-Highlighting.md): rotate Editor and Vim content to landscape on portrait windows and highlight every supported code file type.
- [Assistant prompt structure](Assistant-Prompt-Layout.md): current system-prompt sections and their single owners; removal of redundant and outdated Assistant prompt text.
- [Action call prompt ownership](Action-Call-Prompt-Ownership.md): move the call-scheduling description from the Assistant to Actions, with the Shell algorithm, boundary examples, and separate interfaces for the Shell guide and the capability tree.
- [Shell Channel Tree scheduling](Shell-Channel-Tree-Scheduling.md): route every phase through the Channel Tree in emission order, evaluate pair readiness with an explicit frame stack at the destination, and split the Shell scheduler by responsibility.
- [Actions prompt optimization](Actions-Prompt-Optimization.md): shrink the reflected capability-tree prompt by rewriting Node Instructions as scenario manuals, trimming parameter and State docs, and merging UI window Actions.
- [Action 多语言说明内聚](Action-Localization.md)：默认文案留在 `@Action`，翻译放入 `Actions/Resources` 镜像目录并由 Actions 暴露本地化接口，替换 Agents 的 FunctionCopy。
- [Actions 目录整理](Actions-Directory-Cleanup.md)：模块根只保留入口与契约，装配文件归入 Composition，平铺域按能力分子目录，合并微型文件，补齐内部 Action 英文说明与 Skill 绑定翻译覆盖测试。
- [资源跟随所属模块](Module-Owned-Resources.md)：Actions 翻译与 Agent/Skill 资源搬入各自模块的 `Resources/` 子目录，由各自 target 的 `Bundle.module` 读取，根 `Resources/` 只留 App 资源。

- [Action 多轨道调度与 Wait](Action-Multi-Channel-Wait.md)：主轨道有序分发、Channel 子轨道并行/串行、嵌套屏障及全局 wait 的自闭定时形式。
- [Assistant 内部函数标记](Assistant-Internal-Function-Tokens.md)：非 Action 函数标记的定义、解析、调度与执行链路，函数库内聚于 Assistant；`task.send` 归属待定。
- [Writer 内聚与 Assistant 解耦重构](Writer-Cohesion-Refactor.md)：通用任务事件协议、删除旧契约与停止短语、Writer 内部文件拆分；WriterAgent 状态聚合待完成。
- [Signal 核心架构重设计](Signal-Architecture-Redesign.md)：外部 SignalListener 直接监听、App 内部 Gateway 订阅与定向通信、未来 IPC 进程间信道；生产消费边界、生命周期及分阶段验收。

已完成：[Tests 分层与维护优化](../../completed/Tests-Optimization-Plan.md)，保留模块目录，明确单元/集成/UI 测试、整理混合文件与命名，并通过工程检查及五个 Simulator 构建。

- [全双工播放期间的语音接纳优化](Full-Duplex-Playback-Admission.md)：动态起声门槛、起播 ASR 保护窗口、采样时间对齐与真机误触发/打断延迟验收。
- [Action 执行反馈、生命周期控制与续说等待](Action-Execution-Lifecycle.md) 覆盖起止反馈、打断后 VAD 窗口观测，以及独立控制通道和 Speech 暂停／继续接入。
- [空转写的语音端点](Speech-No-Transcript-Endpoint.md)：按已送达 ASR 的音频窗口封口，重置 VAD 和识别轮，并等待重新起声。

- [拍照倒计时与显式打开相机](Photo-Countdown-And-Explicit-Open.md)：单次倒计时、独立打开、同轮多 Action 与验证。

已完成：[删除 Channel 覆盖与照片忽略](../../completed/Remove-Channel-Override-And-Photo-Ignore.md)，包括配置、教学、UI和专用音效清理，以及固定路由、重拍保留与完整检查。

- [状态机泛化与 Task 的去处](State-Generalization-Task-Removal.md)：以 `state.set/clear` 取代 `task.start/end`，状态每轮注入模型；`task.send` 独立为 `send`，同伴委托重命名为 Delegation。
- [聆听模式 `listening` 状态变量](Listening-Mode-State.md)：以 `listening`（half/full/quiet）取代 `quiet`，Trigger 切换聆听行为；quiet 为唤醒模式，由独立轻量通道判定退出并写入新表。
- [Assistant 拥有聆听判断，感知事实改用 Signal](Assistant-Listening-Signals.md)：`quiet` 退出判定迁入 Assistant；SpeechPerception 以 publish/subscribe Signal 报告起声、起声确认与采集事实，不再持有 Assistant。
- [语音感知到认知的单向通信](One-Way-Speech-Perception.md)：Assistant 布尔聆听状态、原生播放事实，以及关键词与 VAD 进度由 Perception 单向上报给 Cognition。

- [BasicSkill 控制教学](BasicSkill-Control-Teaching.md)：Task / Skill 概念、上下文、动作效果、生效时机和失败语义的通用教学重组。

- [按意图发现 Skill](Skill-Discovery-Before-Denial.md)：避免将未加载的浏览等能力误判为不支持，覆盖加载前教学与模型回归。

[原生音视频故障诊断](Native-Media-Failure-Diagnosis.md)：空间音频错误保真、原生通知回归及媒体服务重置的设备调查。

本目录收录原范围尚未全部完成的架构、接口和运行机制需求。用户场景为主的需求归 [产品需求](../product/README.md)，无法独立拆分的交叉需求归 [requirements 根目录](../README.md#技术与产品交叉需求)。

| 需求文档 | 待实现范围 |
| --- | --- |
| [四项核心架构改进](Core-Architecture-Improvement-Plan.md) | 资源状态接入（通用 State 已实现）；错误分类及用户文案/开发日志分层；App 独立端到端/设备验收。App 结构迁移和存储抽象接口子项已完成，整份需求仍未完成。 |
| [Storage 生命周期边界](Storage-Lifecycle-Boundary-Plan.md) | 实现与专项回归完成；全量集成与 Simulator 限制保留，见验证记录。 |
| [App 宿主职责与目录调整方案](App-Host-Boundaries-Plan.md) | 核心架构第 3 项的纯组合根重构已实现；保留全量感知回归、Simulator 依赖与真实模型/原生 UI/物理设备验收。 |

共享State方案已由Container上下文方案替代，当前状态读取与后续验收见下方迁移需求；旧需求保留历史范围。已完成的存储接口与后端分离记录在 [Storage 实施历史](../../completed/Storage-Repository-Plan.md)，不再列为未实现需求。

部分完成时保留整份需求并更新状态；原范围全部完成后整份迁入 completed，更新当前设计和验证记录。分类及维护规则见 [需求总索引](../README.md)。

[Storage 四类容器与 State](Storage-Containers-Plan.md)：代码与专项验证已完成；全量声源回归和 Simulator 限制保留；公开事实/useState 的当前实现与后续验收见 [公开 State 计划](../Resource-State-Plan.md)。

- [PlatformKit 容器与 Gateway 设备接入](PlatformKit-Containers-Plan.md)：代码已实现，保留全量回归、Simulator 与设备验收缺口。

- [Direct container inputs](Direct-Container-Input-Plan.md): implementation and automated/build validation; native/device and comparable performance acceptance remain tracked.

- [语音完成文本的 Agent 输入](ASR-User-Input-Plan.md) 规划 ASR 订阅、感知内部收尾和播放控制。
- [Assistant 按执行轮次结算](Assistant-Channel-Settlement.md) 记录下一批推理的结算条件及用户输入缓冲。
- [Agent containers](Agent-Containers-Plan.md): root, seven roles and unified lifecycle implemented; validation and native acceptance tracked separately.

- [Container 状态与模型上下文](Container-State-Context.md)：替代共享Storage State，迁移到容器快照和Skill v3；验收见专项记录。

Completed scope: [Actions container and one-way execution](../../completed/Actions-Container.md); current independent limitations remain in the follow-up document below.

- [Container architecture follow-ups](Container-Architecture-Followups.md): inherited limitations and identified corrective work, including the current execution-policy routing discrepancy.

Completed scope: [Execution layer cleanup](../../completed/Execution-Layers-Cleanup.md), including redundant source consolidation and Xcode ownership reconciliation.

Completed scope: [Platform system facts](../../completed/Platform-System-State.md), including eight native sources, App injection, BasicSkill context and required automated checks. Native acceptance limits remain in the validation record.

Completed scope: [Prefer current facts](../../completed/Current-State-First.md): BasicSkill uses sufficient CURRENT STATE before Skill/function selection; model-adherence limits remain explicit.

Completed scope: [State summaries and explicit queries](../../completed/State-And-Query-Responsibilities.md): role-owned application summary, generic environment-query removal and preserved specific detail queries.

[Device.control 声明一致性修复](Device-Control-Declaration-Fix.md)：修复手机连接／忽略携带 fence 被执行声明拒绝的问题，自动化和手机复验结果见该记录。

已完成的 [NexArm 位置跟踪恢复](../../completed/NexArm-Position-Tracking-Restore.md) 已归档；真实硬件配置与动作验收独立记录，不将软件检查作为物理安全证明。

Completed scope: [NexArm 位置跟随平滑与设备约束](../../completed/NexArm-Smooth-Position-Tracking.md)。软件验证完成，物理平滑与硬件保护仍需独立验收。

Completed scope: [NexArm 通用设备反馈与连接错误归属](../../completed/NexArm-Device-Feedback-Ownership.md)。

Completed scope: [NexArm motor teaching and regression](../../completed/NexArm-Robot-Skill-Teaching.md): parameter/Skill teaching, relative motion and bounded model validation; residual model failures remain documented.

- [Container reflexivity](Container-Reflexivity.md): local state ownership, internal recursive reads and Skill-selected disclosure.

- [Camera preview orientation](Camera-Preview-Orientation.md): separate gravity-based capture from interface-based preview, crop, skeleton and gaze geometry.
- [眼睛直接跟随视线目标](Direct-Eye-Gaze.md) 记录视线位置直接提交及真机验收。

Completed scope: [可读预览编号与合并图片输入](../../completed/Readable-Preview-Context.md)：递增短编号、历史兼容及原始 user 消息内的图片附件；原生／设备验收限制见验证记录。

- [Camera 会话缓存与多图浏览](Camera-Session-Gallery.md)：20张FIFO、临时编号、按需State及叠图／缩放界面。

- [Assistant / Writer 任务入口与作品归属](Assistant-Writer-Task-Routing.md)：平级入口教学、移除 Writing Skill、Writer 作品库与只读完成回归。

- [提示词所有权与 Agent 自描述](Prompt-Ownership-Plan.md)：Agent 自描述、实际权限目录和 Writer 私有模板已实现；真实模型/手机验收另行记录。

- [Writer 提示词优化](Writer-Prompt-Optimization-Plan.md)：两模型、JSON 场景、真实工作区与窗口状态证据；只调整 Writer 提示词，Swift 评估适配改动已先告知。
- [Writer 提示词与续写上下文整理](Writer-Resource-Organization.md) 记录资源归属、内部续写事实与消息通行核对。

已完成并归档：[Writer 请求与作品选择内聚](../../completed/Writer-Execution-Cohesion.md)，包含同请求作品选择、无文件完成、发布恢复及验证。

已完成并归档：[前台任务启动加载 Skill](../../completed/Task-Start-Initial-Skills.md)，包含初始 Skill 教学、示例及回归验证。

已完成并归档：[Writer 记录分页](../../completed/Writer-Record-Pagination.md)，包含准确末页、详情返回保留与回归验证。

- [Writer 委托与 Workspace 解耦](Writer-Workspace-Separation.md)：统一消息、独立 workspace、开发重置及验收。
- [Writer Workspace Entry](Writer-Workspace-Entry.md): the outer layer that selects, creates, opens or enters workspaces, the reflected catalog and context States, the Writer restructuring and grouping records by delegation.
- [Workspace Rendering in Web](Workspace-Render-Web.md): move rendering from Editor and Vim into Web, and open separate source and render windows during editing.

- [Writer 消息倒序与底部自动加载](Writer-Records-Descending-Scroll.md)。分页实现和定向测试已完成，模拟器原生交互待验证。

- [Assistant 内聚语音合成](Assistant-Owned-Speech.md)：语音生产所有权、旧角色移除及后续输入协调边界。

- [Agents Support responsibility audit and consolidation](Agents-Support-Cleanup.md): file ownership, adjacent-contract consolidation, obsolete error cleanup and localized runtime-log presentation; validation evidence tracks toolchain limitations separately.

- [Agents responsibility boundaries](Agents-Responsibility-Boundaries.md): Assistant orchestration ownership, injected local-tool declarations and module-level host/Gateway contracts.

- [Agents Assistant and Writer structure cleanup](Agents-Assistant-Writer-Cleanup.md): dead-code removal, file/type naming, concern-based file splits and prompt key cleanup without behavior change.

- [Agents root contract placement](Agents-Root-Contracts.md): root file audit, state snapshot extraction and relocation of reusable catalog/implementation types to Support.

- [模型下载源交互](Model-Download-Source.md)：统一即时选择与系统语言默认源。

- [Apple system LLM](Apple-System-LLM.md)：独立 FoundationModels ChatCapability 适配器与验证边界。

- [Decision 执行日志修复](Decision-Log-Presentation.md)：模型身份、模型结果与最终采用结果的独立展示及验证。
- [打断决策记录与对话历史本地化](Interrupt-Decision-Presentation.md)：以布尔 interrupt 取代字符串决策、被打断请求状态及历史页文案本地化。

- [D3 iOS AOT delivery](D3-iOS-AOT-Delivery.md): compiled artifact publishing and architecture-aware acquisition.

- [Settings user-facing copy](Settings-User-Copy.md): concise settings labels and help in English and Simplified Chinese.

- [ModelKit 制品所有权与 D3 Lite 移除](ModelKit-Artifact-Ownership.md)

[Zipformer 流式打断](Zipformer-Interrupt.md)记录双层判断、启动预热和真机默认启用条件。

[语音模型选择与资源分组](Speech-Model-Selection.md)覆盖能力菜单、旧偏好迁移和下载分组。

- [Smart Turn 语句结束确认](Smart-Turn-Endpoint.md)

- [首页模型加载与设置生效](Home-Model-Reload.md)
