# Writer — 私有流式创作工作流

本角色的静态类别由资源 Agent.json 声明并传入 Descriptor，归类与语义见 [Agents 分类](../README.md#agent-categories)。

WriterWorkflow 消费独立注入的 ModelKit.ChatCapability，要求原生工具支持。控制请求选择工具、短编辑意图或经过读取校验的短literal补丁；edit返回运行时流身份后，单独无工具请求输出原始文件内容，逐个增量等待宿主追加，避免源码 JSON/XML 转义和丢失。WriterTools 由宿主绑定身份和范围，模型不能创建授权。

控制历史按完整调用/结果组裁剪，保留本次目标及最新配对；不设置固定创作轮数或整任务期限；委托统一通过显式 finish 结束。控制轮只返回正文时，运行时在恢复预算内要求补交工具调用。编辑任务通过 Actions Shell发布校验，纯作品库任务核对实际成功库操作，显式 outcome=explanation 在尚无文件操作时完成无产物说明，成功后直接结束，不额外要求一轮模型调用。控制响应文本与源码流均不设额外字节截断，模型采用 Provider 默认输出预算；原生参数与完整观察不设置单项字节拒绝，源码响应不受历史层256KiB累积上限限制。取消会取消模型会话并中止写入；中止失败与原始错误同时保留。未正常结束的流不得完成事务。每个检查点读取追加要求，文件流期间不切换目标。

WriterAgent 是独立 AgentCore 角色，WriterContainer 随 Agents 根注册、暂停、恢复和关闭。来自 Assistant 的 `agent.task.v1` 正文通过 Agents 的通信适配认证。Writer 和 Assistant 共用 [Agents 执行适配](../Support/README.md#interfaces-and-flow)。工作区工具通过 `tool.call.v1` 交给 Actions 直接执行，结果经 Gateway 回到等待中的原请求，由 Writer 使用原生 `toolCallID` 写回模型工具观察。单任务准入（等待补充、暂停和取消清理也占用），每任务通过 ModelKit ChatModel 获取固定模型配置的能力句柄，暂停或补充期间保留。SDK 统一管理并发、本地排队和资源回收。Writer 保留独立的创作工作流、提示词和历史。

工作区工具与内容续写共享同一个委托所有者，但完成边界不同：Actions 的 edit 结果仅创建编辑流；append/complete/abort 经宿主 ArtifactStreaming 直接进入已接纳会话，单次 complete 只完成文件写入。取消、根暂停和停止先取消已捕获的生成 worker 并 revoke 续写准入，再加入这些 worker；worker 负责加入模型、预览和 release 后才提交终态或允许恢复。revoke 不取消已开始的 abort；release 等待全部在途效果，不因取消者自身退出而提前释放。恢复经 Gateway start/resume 重新接纳，旧 streamID 无效。Actions 根另有 shutdown 兜底。普通 Scene 隐藏不撤销创作会话。服务的互斥、容量与失败契约见 [Artifacts 生命周期](../../Actions/Artifacts/README.md#执行与续写生命周期)。

Assistant 不参与创作循环或通过聆听/对话关闭终止 Writer；应用根拥有角色暂停/关闭，显式cancel在清理完成后确认。任务输入队列上限八项，满时拒绝；追加要求在文件检查点取出，写入恢复上下文。ask 工具发送带 interactionID 的 waitingUser 进度，结束当前推理并释放编辑租约；匹配输入后重新读取草稿继续。显式取消加入执行清理；根的显式暂停保存未完成内容并中止请求，恢复重建工作区和私有上下文；普通Scene隐藏不触发该暂停链路。窗口生命周期不决定任务生命周期。终态发送简短文本和可选工作区 ID。纯库查询可以无绑定，终态回报不携带源文件。模型与文件清理完成即释放创作占用，执行终态保存到 Writer 自有的 writer_executions；终态回报的发布、回复或播报不影响下一次委托。

控制工具失败以有界观察反馈供下一轮修正；同一规范化参数的失败调用在草稿未改变时只执行一次，再次生成只返回原错误及修复建议，不重复执行效果。未推进草稿的恢复阶段最多接纳三次失败修正，耗尽才结束。成功编辑/移动/删除/恢复草稿后清除失败屏障，读取/查询不清除。成功的作品查询清除依赖搜索结果的失败缓存；成功 render 只清除因 renderRequired 拒绝的 finish 缓存，重试仍经过发布校验，不重置恢复次数。可恢复请求进入 Writer 自有有限恢复；取消、提交不确定或清理失败立即终止。无效结束批次整体不执行并反馈修正；批次异常保留当前调用原始错误并为未执行兄弟调用补齐结果。完整配对后才添加截图或重复调用提醒。截图最多保留当前一张，不支持视觉的模型继续使用渲染文本和诊断。

## 文件职责

根目录保留 Agent 入口与容器；职责目录为 [Input](Input/README.md)、[Output](Output/README.md)、[Workflow](Workflow/README.md) 与 [State](State/README.md)。

| 文件 | 职责 |
| --- | --- |
| [WriterAgent.swift](WriterAgent.swift) | 角色入口、依赖、注册及生命周期。任务接纳归 [Input](Input/README.md)，任务执行归 [Workflow](Workflow/README.md)，工具派发与回报队列归 [Output](Output/README.md)。 |
| [WriterWorkflow.swift](Workflow/WriterWorkflow.swift) | 控制/内容模型循环、收件意图判定（inboxIntent）及 WriterBudget 字节预算。 |
| [WriterTools.swift](Workflow/WriterTools.swift) | 宿主绑定的 WriterTools 端口、工具结果、控制域和本地工具声明，以及共享的 WriterToolGroup 工具分组。 |
| [WriterContainer.swift](WriterContainer.swift) | 根拥有的注册、暂停、恢复、关闭与存储装配。 |
| [WriterRecordQueries.swift](Output/WriterRecordQueries.swift) | 设置页记录读模型：委托、工作区、请求详情与导出。 |
| [WriterRequestPresentation.swift](Output/WriterRequestPresentation.swift) | 请求行标题与状态推导。 |
| [WriterRequestHistory.swift](Workflow/WriterRequestHistory.swift) / [WriterRecovery.swift](Workflow/WriterRecovery.swift) / [WriterFailureRecording.swift](Workflow/WriterFailureRecording.swift) | 请求历史与恢复上下文、有界恢复、失败分类。 |
| [WriterPreview.swift](Output/WriterPreview.swift) / [WriterIslandPresentation.swift](Output/WriterIslandPresentation.swift) / [WriterTaskReports.swift](Output/WriterTaskReports.swift) | 预览刷新、自有灵动岛、终态持久投递。 |

对等 Agent 通过 `agent.task.v1` 提交委派，通过 `agent.task.events.v1` 接收回报。作品导出端口 WriterArtifactsControlling 由宿主经 AgentContainer.writerArtifacts 直接提供给设置页，Writer 不持有 UI 导出能力。

## 创作执行流程

本目录拥有 WriterAgent/WriterContainer 的业务工作流。Assistant 发起委托的通用认证与调度链路见[总体委托流程](../../README.md#assistant-agent-delegation)；下图只展开 Writer 接纳后的执行、文件、呈现和通知边界。

```mermaid
flowchart TD
    Request["认证后台委派"] --> Admission["WriterAgent：单任务准入<br/>建立委托入口消息"]
    Admission --> Model["取得固定配置 ChatModel"]
    Model --> Library["作品库控制域 · 关键词搜索与分页"]
    Library -->|"enter / create"| Prepare["Artifacts.start → 恢复已有作品或创建空目录<br/>请求入口窗口呈现"]
    Library -->|"open"| View["呈现已有作品 · 只读汇报域"]
    Prepare --> Control["工作区控制域 · 目标与已绑定元数据<br/>新的 system 提示词和工具目录"]
    Control --> Route{"工作区控制响应"}
    Route -->|"读取 / 查询 / 短 replace"| Tools["Actions Shell direct → Artifacts<br/>校验引用、执行确定性操作"]
    Route -->|"新文件 / 大段 edit"| Begin["建立编辑事务与内容上下文"]
    Begin --> Content["独立无工具内容请求<br/>原始源码背压追加并保存草稿"]
    Content --> Commit["完成文件提交<br/>持久化父工具结果"]
    Content -.-> Preview["WriterPreview 最新值 worker<br/>安全预览禁用脚本"]
    Commit --> Step["加入最新预览<br/>发送已完成步骤事实"]
    Tools --> Step
    Step --> Control
    Library -->|"ask"| Wait
    View -->|"ask"| Wait
    Route -->|"ask"| Wait["结束推理 / 释放编辑租约<br/>waitingUser 与匹配问题身份"]
    Wait -->|"恢复当前控制域与已接纳补充"| Model
    Route -->|"显式 finish / 自然终止"| Publish["共享发布校验<br/>显式 render 证据 + 当前令牌校验"]
    Publish --> Cleanup["加入模型与文件清理"]
    Library -->|"库操作完成 / 无文件 explanation"| Cleanup
    View -->|"汇报实际呈现结果"| Cleanup
    Control -->|"请求失败"| Recovery["WriterRecovery：分类与有限恢复<br/>中止失败流后才能重试"]
    Content -->|"请求失败"| Recovery
    Recovery -->|"控制请求可恢复"| Control
    Recovery -->|"内容请求可恢复，abort 后新建流"| Begin
    Recovery -->|"终止 / 提交不确定 / 清理失败"| Cleanup
    Cancel["显式 cancel / 根停止"] --> Cleanup
    Cleanup --> Terminal["completeRequest：保存终态（task_state）<br/>创作占用不等待回报"]
    Terminal --> Notification["agent.task.events.v1<br/>发布一次，失败记入 deliveryFailure"]
    Notification --> Retirement["retireTask 一次<br/>retireRequest 记录退休结果"]
```

图中的恢复边返回所属控制/内容请求；内容重试必须先加入 abort，并创建新流，不能重复追加旧前缀。预览是独立 worker，源码接收不等待页面重载；步骤汇报才加入已安排的最新预览。完整渲染与发布失败保留实际证据，不能用通知接纳替代文件或清理成功。各队列、恢复次数、暂停/停止及补偿契约见下文对应章节和 [Artifacts](../../Actions/Artifacts/README.md)。

## 编辑工作流与格式 Instruction

工作区读取通过 [WriterTools](Workflow/README.md) 声明范围参数兼容。Responses 将指定的整数参数转换为宿主工具所需的字符串，再由 Actions 校验实际范围。

Writer 的 workspace 工具声明参数约束，文件编辑 Skill 教学操作顺序和失败修复。控制模型按需列出/查询文件、按行读取相关片段，用 contextReferences 将实际关联内容送入独立内容请求；新建/大段源码不进入工具参数，replace仅携带短精确旧/新文本。后续用户修订同时进入控制历史和内容请求目标。HTML/CSS/JS、Markdown、JSON、SVG 和纯文本的生成规则由 Writer 按目标扩展名选择。

工作区内的文件操作使用独立控制提示和工具目录。进入后携带原始目标、已接受补充、绑定的工作区身份与入口呈现状态。已有文件先读再改。新目录先创建声明的入口文件。最后一次修改后使用 render 检查再 finish 发布。内容请求使用 ContentPrompts.json 的输出规则、格式字段和编辑上下文模板。

WriterPreview拥有默认安全预览：源码追加或确定性修改只唤醒一个latest-value worker，经Actions Shell direct内部preview读取最新词法检查点，约750ms合并，一个在途加一个最新待呈现状态。页面重载不阻塞源码接收。相同快照跳过。显式关闭结束该窗口的预览。最小化期间更新最新快照，用户恢复窗口后继续渲染。Scene 隐藏加入并取消当前预览 worker，保留最新刷新意图。render/finalize/abort先取消并加入预览，根生命周期加入worker；run独立实例和加入屏障防止迟到帧。完整render执行脚本并提供诊断，截图缺失不宣称视觉验证。

工具支持目录前缀列举、按行/字符范围读取、带总数与继续位置的字面搜索、读取引用局部编辑、文件/目录移动与删除、savepoint/diff/restore。移动后模型负责修复链接/import。savepoint 是编辑会话内的多文件撤销点，随会话释放。保存使用当前令牌防止过期写入，不保留文件版本。相关业务和存储规则见 [Artifacts](../../Actions/Artifacts/README.md)。

## SQLite 历史与设置页

WriterHistory 为每个真实控制/内容请求建立独立输入和模型请求记录，由本侧 WriterHistoryStore 与 WriterRecordStore 保存。生产装配显式注入 WriterMessageRepository、WriterExecutionRepository、AgentMessageRepository 和 ModelRequestLogRepository；无记录器仅用于显式测试实例，不是生产存储回退。完整文本/native pairs、工具定义、工具输出、用量、完成原因与失败/取消收尾保存到 SQLite。temperature 来自实际请求，控制与内容请求均不指定输出 token 上限，由 Provider 使用模型默认值；模型身份由 ModelKit 在实际发出时提供，执行元数据在加入会话清理后保存。未知字段留空。流增量先按既有 Chat 契约累积，结束边界提交；中断按现有 SQLite 恢复语义标记 interrupted，不重放操作。

委托 ID、工作区 ID 与目标保留在 decisionMetadata/请求上下文，不加入 Assistant 的 Task message-source 集合。Writer 任务保持独立输入/请求身份，复用有界历史仓库写门。工具结果在独立内容请求结束后更新原控制记录，并显式 checkpoint。SQLite 保存失败会终止本次请求并保留原始/清理错误，不能报告虚构持久化成功。

WriterHistory 将实际 ChatRequest.tools 的完整声明写入本轮 decisionMetadata.catalogJSON，数量和字节上限由 ChatRequest 校验；工具集合随 Writer 消息业务保存，不额外写入输入级定义数组。详情直接投影本轮目录，并独立呈现模型工具调用/结果。

WriterHistory 在每次请求准入时截取最后一个 assistant 之后的 user/tool 输入，保存 WriterInputMessage 文本、工具名和关联 ID；完整历史和系统提示仍只属日志。WriterMessageRepository 将本轮输入存入 user_input_json.messages，清空日志后详情仍能展示，容量计入 Writer 历史窗口。

模型输入截图字节只在 model_request_log 保存，历史页读取 HTTP 或 local 请求中的实际图片，清日志后不回退相册。独立媒体库不参与聊天图片关联。

WriterRecords（由 WriterContainer 在存储配置后创建并随根关闭）实现 UI 自有 WriterRecordsControlling，提供分页委托、工作区消息、请求详情及完整记录分享。列表每次读取 21 条并返回前 20 条，存在第 21 条时游标指向已返回的第 20 条。工作区消息按消息位置从新到旧，委托按入口主键从新到旧。工作区的增量状态刷新按锚点之后的消息顺序读取，导出仍按原始消息顺序遍历。空页及恰好整页的末页均无下一游标，UI 不自行猜测。请求详情按稳定记录 ID 返回 WriterRequestDetails，聚合轮次标题、所选模型调用、已核实的工具来源及历史宿主收尾。App 组合记录接口与 Actions.Artifacts 的文件预览和导出能力。

WriterWorkflow 为控制/内容的每次实际请求创建独立 ChatTiming，并将同一请求及采样器交给模型；成功、失败和取消收尾均把已有Provider采样写入WriterHistory。未知Provider计时保持未知，不由文本消费时刻补造。请求完成时间由Storage记录，工具执行不改变模型完成边界。WriterContainer 投影工作区开始时间、更新时间和累计轮数，标题与工作区身份跨委托保留；不再遍历委托累计时长或提供任务级最新状态。执行轮次仍保留自己的运行状态与失败证据。

生成指标使用所选调用的日志证据，缺少参数或耗时可独立呈现。新委托的完成结果归属显式 finish 工具调用。历史宿主收尾按模型调用 ID 读取。

WriterRequestNaming（[WriterRequestPresentation.swift](Output/WriterRequestPresentation.swift)）只识别规范英文阶段名，从工具与控制域派生请求行标题，包括作品查询、进入、创建、呈现、文件编辑与保存。文件内容阶段按目标路径命名，多工具按顺序去重合并，过长/含源码标记的instruction不作标题。没有操作事实时使用中性描述，不请求模型生成标题。请求失败/取消/中断优先保留，其后才判断工具失败、取消和在途状态；模型结束不等同工具操作成功。完整证据始终在请求详情。

## 委托与主动事件

Writer 经认证的 agent.task.events.v1 发送接纳、追问及两类精选里程碑。首批文件改动完成检查点和工具记录后发送 draftUpdated，首次模型/写入重试或渲染检查异常发送 recovering。两种里程碑各保留一次，跨暂停和补充续作去重。逐轮进度、临时预览和普通读写观察由 Writer 自身呈现。投递队列每个事件类别最多保留一项待送达事实，另有一个不可变在途事件；每项只发布一次。终态释放过期的待送达进度，单独发布一次。

Writer 通过 send(agent_id=writer,text) 接收认证正文，收件队列最多八项，满时拒绝。收件 worker 串行处理，暂停时保留待处理输入。空闲的新目标由 Writer 申请内部授权并建立任务。活跃期间每条消息都由 Writer 自己的模型（inboxIntent）区分当前目标的补充、停止和无关新目标，不做关键词匹配。可信追问关联必须匹配当前任务和问题，迟到答复回报拒绝。判定为停止的请求进入取消清理。

AgentTaskContent.event 携带通用 AgentTaskEvent（版本 1）：UUID eventID、递增 sequence、kind、当前目标、可选窗口身份和失败诊断。工作区身份（workspace_N）经 AgentTaskContent.artifactID 传递，正文不再拼接工作区前缀。运行阶段由 reportWorker 投递 started、draftUpdated、recovering、userInput 和 inputAccepted，通过 AgentMessaging.publish 按需发布 agent.task.events.v1，Agent.json 的 publications 声明该生产能力，启动校验声明与代码及订阅配对；调用方不初始化业务发布会话。只等待 Gateway 接纳；不查询订阅、接收方状态或消费结果，不能触发对方订阅。进度、终态和拒绝回报均只发布一次，不补发、不重试、无回退，失败只记入运行时快照 deliveryFailure；Writer 不把事件或拒绝写入 agent_messages。completed、declined、failed 和 cancelled 在终态保存后经 agent.task.events.v1 发布。

Database 根目录拥有连接、schema 装配与生命周期；Shared 只保存编码、ID 与分页机制。Assistant 和 Writer 分别拥有消息/任务接口、历史 DTO、窗口及 SQL 实现。日志和 Agent 通信通过独立共享端口注入，不经统一 Chat/Task 门面。详见 [Database](../../Storage/Database/README.md)。

暂停/关闭加入创作和投递 worker。终态先经 completeRequest 写入 writer_executions 的 task_state（Agent state 与 task state 是两层：暂停只属于 Agent，委托只会取消或自然结束），随后发布一次完成回报，再调用一次 consumer.retireTask，并由 retireRequest 记录 retirement；退休失败记为 failed 并作为交付失败记录，不再触发第二次完成。执行授权不跨进程保留，重启恢复把遗留 running/cancelling 委托记为 interrupted 并把未完成的退役转为 done，不重发回报、不重跑创作，也不重建旧执行权限。对用户的通知不是任务释放条件。

Writer 私有控制提示只教本角色的选择、文件操作、追问与完成；ask/finish 由宿主发送回报，Writer 不生成 XML 调度或自行拼接跨 Agent 消息。独立内容请求只处理格式与文件编写，不承担角色协调。

### Assistant 接收与用户汇报

Writer 单任务准入覆盖等待、暂停及清理。无关新请求或过期关联先把 Writer 自有的已接收请求记录标记为已消费，再通过 agent.task.events.v1 发布一次拒绝，发布 scope 为 content.replyTo ?? content.id。任务清理完成后可接纳下一目标，终态回报单独发布一次。

Writer 自有灵动岛显示接纳、补充、取消、进度、追问和终态。普通进度也更新窗口副标题和 State。Assistant 验证接纳、精选里程碑、追问和终态后更新委托视图。在全双工模式下，这些语义摘要保留 Agent 身份进入统一 Q，不经过 Decision；下一批 LLM 综合选择性呈现，不强制逐条播报。同步轮次兼容模式仍使用直接通知播报。追问保存 interactionID，补充必须匹配当前委托及追问。终态经 agent.task.events.v1 发布一次，未收到即错过；Assistant 收到后写入追踪记录，记录不参与处理判断。

Writer 接收 agent.task.v1，验证关联后以原子事务接纳停止请求，随后加入模型与文件操作清理、保留草稿并提交终态。agent.task.events.v1 使用身份绑定的 AgentMessaging.publish，仅确认本地发布准入。消息拒绝和任务终态直接发布一次；进度沿用有界队列。

## Writer 自有任务与纯通信

Writer 私有模型可在选择工作区前用 finish(outcome=declined,summary) 拒绝无法完成的目标。拒绝理由进入持久 agent.task.events.v1。纯库操作可以完成而不创建 workspace。

create 和 enter 的触发请求保留发起时的历史归属。Writer 在历史写门内 checkpoint 后绑定编辑工作区。后续读取、编辑与发布使用该目标，模型消息携带 workspace_id。open 展示指定作品并保持当前阶段，同一轮可顺序执行最多八个 open。

writer_workspaces 保存 workspace 及文件 fence；writer_executions 保存委托入口和执行状态，writer_messages 只保存已发出的模型请求及完整消息。前序与 workspace 消息由字段区分，来源从持久化关联读取，不从当前请求兜底。Assistant 前台任务与 Writer 执行独立。

Artifacts 使用 WorkspaceID(workspace_N)。显式 create 建立空目录并准备入口窗口，enter 复用已有目录并打开或聚焦窗口，open 只呈现已有作品。窗口隐藏时记录 deferred。会话内暂停或追问恢复使用 resume 并尊重关闭或最小化。旧回调仍校验委托范围。

## 失败诊断

WriterFailureRecording.swift 分类模型网络、HTTP、响应协议、模型配置、工具、存储、工作流、取消和清理错误。每次控制/内容请求保留阶段、模型、输入ID、尝试次数和单调耗时；WriterDiagnosticCapture保存最新未恢复请求失败，成功请求清除过期原因，不拥有重试。工具失败附实际命令/路径并区分读取、编辑、渲染和发布。清理失败独立保留原始原因及清理原因，不覆盖主错误。

通信使用通用 AgentTaskFailure；Writer目录显式投影为 StorageChat.ModelFailureDiagnostic，存入请求/工具 evidence，另将分类摘要保存到任务 failure。失败经 Gateway control 输出 AgentFailureDiagnostic，同时通过 AgentTaskEvent.failure 传给 Assistant。首页显示简短摘要，请求历史展示结构化分类/阶段/字段；无法从过去仅有 transport 字符串的记录反推已丢失的 URLError。

## 自有任务岛

WriterIslandPresentation 根据 Writer 自身生命周期发布开始、真实步骤、等待补充、暂停恢复和取消清理。通过角色内部 UI.Island.present/end 工具经 Actions Shell direct 执行，不进入 ChannelScheduler，也不加入模型工具定义，不调用 Assistant 前台 startTask/finishTask。清理及终态持久化完成后展示结果、拒绝理由或失败摘要约 15 秒。Writer 拥有单个可取消的撤下定时器，新委派覆盖旧活动内容。收尾失败也显示失败摘要。诊断和独立通知保留错误证据。关闭活动不会关闭作品窗口，不影响语音或其他生产者。

独立呈现 session、稳定活动 UUID 和递增 revision 与 Assistant 会话及执行权限分离；同一根后续任务复用活动，新委托、等待和终态改变 expansionID。旧委托 和终态后的迟到进度被域内围栏拒绝。发布机制复用 [AgentIslandPublication](../Support/README.md)，只有一个在途和一个最新待发命令，结束命令参与同一 revision 围栏。失败通过 presentationFailure 公开，暂不可用每500ms重试最新事实，不影响创作、SQLite终态、新委托或 Assistant 通知。根停止先取消并加入 worker，再通过仍有效的权限尝试撤下并加入最后一次 end；失败保留证据，不启动无限清理重试。Scene隐藏保留域内容，由 UI 决定本地隐藏和系统摘要。

Writer 只构造简短目标/步骤、紫色图标、语义优先级和详情阶段；显示投影不会截断模型输出或持久历史。动画、几何、优先级仲裁、手动收起及语音顶部并存由通用 Island 组件统一拥有。Assistant/Task 日志不参与此链路。

## Bounded recovery

Writer progress uses the delegation's prompt language. New request phases are recorded in English. The history adapter recognizes legacy phase labels when rebuilding control context and localizes the visible phase and tool summary for the application language when loading a record. Error stages and evidence remain in English for new records.

WriterRecovery permits at most three attempts for a model request, with cancellable500ms/1000ms backoff. Transient transport/HTTP and recoverable response failures retry; authentication/configuration, TLS, cancellation, storage and cleanup failures do not blindly retry. Natural terminal responses enter the shared publication check; missing publication prerequisites receive runtime correction; failed tools and invalid batches have a bounded correction episode. Repeated successful calls receive advisory context at3/5/8 repetitions without imposing a total creative-step budget.

Failed content generation joins abort before a fresh stream starts; no prefix is appended twice. Uncertain commit and abort failure stop without replay, preserving original and cleanup causes. Every actual attempt and paired tool outcome remains in SQLite. WriterRecoveryFailure retains phase, attempt count and last classified cause. Writer presents detailed recovery progress and sends one concise exception notice per delegation. Assistant never redelegates to implement retries.

Control retries append a structured runtime failure observation with category/code/stage/details, attempt, known effects and recovery guidance to the next request; successful retry carries that observation into subsequent steps. Unsuccessful control responses execute no workspace effects. Content retries add the actual cause only after abort/cleanup succeeds; uncertain commits and cleanup failures remain terminal. Tool failures retain original call/result pairing and structured diagnosis. Native argument payloads have no per-call byte ceiling and are excluded from the text-selection budget; provider token constraints remain explicit.

### 恢复上下文与完整证据

Resume reconstructs delegation-local user/reply and settled native call/result groups from the bounded recent business request window, retaining the last failed-request diagnosis. It does not depend on deletable debug prompt snapshots. Old system instructions are rebuilt; old read/stream/savepoint identities require fresh reads. Selection retains complete native groups under existing message/text budgets; complete historical evidence remains in SQLite.

Accepted user revisions also update the pinned current goal before context selection, so removing an older group cannot silently lose an accepted requirement.

Complete tool observations are checkpointed before model projection. Only model-visible oversized results are reduced to explicit UTF-8-safe head/tail excerpts under the existing text budget, with a notice that complete evidence is recorded and omitted content can be paged. This does not alter actual files/results or turn an executed operation into failure.

## Raw source and bounded correction

Code-format content streams (HTML/CSS/JS/JSON/SVG) validate the initial prefix across deltas. An outer Markdown code fence fails with writer.content.markdownWrapper before commit; abort joins, a fresh stream is allocated, and the existing bounded retry includes explicit raw-source feedback. Markdown and text keep legitimate fences. This checks source packaging, not language validity; WebKit render remains the execution check.

Each workspace tool has its own parameter schema projected from the registered function. The Writer runtime exposes its own control tools and authorizes internal preview and publication separately. Character ranges are decimal offsets inside a fresh read reference. Omitting offsets replaces that read range. A positive read count selects the requested number of lines or characters. Edit instructions and related reads pass through to the content request without Writer-specific length or item quotas. Pre-dispatch invalidParameters becomes a repairable WriterToolFailure with validationCode and executed=false; undeclared fields are rejected rather than ignored. The common capability registry and Gateway remain unchanged. Instructions require the smallest goal-complete artifact and finish after successful checks, without unsolicited cosmetic rewriting.

`replace(path,reference,oldText,newText)` 校验当前文件读取引用、版本与范围，并要求oldText在范围内唯一匹配；失败不改草稿，空newText删除匹配。所有范围外字节保持原样，文件修改使原引用失效。此短补丁直接经 Actions Shell执行，不启动第二次内容请求；成功后需要重新render。新建和大段改写继续使用edit源码流，不扩展原生参数边界。

## 请求可见性与快速收尾

每个实际模型attempt在SQLite建立身份和producerMetadata后，调用模型前只更新Writer自己的任务岛，包含inputID、跨run累计number、phase、attempt和path。本地进度对应已经结束的模型生成及其实际步骤：控制请求成功准备编辑后汇报准备结果，再进入独立内容模型；内容提交及父工具结果持久化后汇报文件修改；普通控制轮在工具结果后汇报。进入下一模型请求前先加入已安排的最新预览，未改源码不额外重载。请求ID去重，同一请求不会因多个工具重复汇报；最终请求用终态，取消后迟到步骤不会覆盖取消状态。首画面与失败恢复仍报告实际事实，追问独立投递。收尾前处理已接纳补充，finish 的结果保存在该轮的工具调用和结果中。历史目录保存每个工具的真实地址和参数。恢复只向模型提供当前工具集可识别的调用配对，旧工具调用以历史事实的形式提供。

指令要求最小满足目标、尽早产生可见主体，不添加未请求动画/图纸信息，不反复读取刚生成文件；窗口不可见记录验证受限并收尾。Provider输出默认值及现有有限恢复不变。WriterRecords提供轻量WriterRequestItem分页，完整内容按消息ID按需读取；任务摘要以受控对话创建时间和中立timelineCount查询计算总轮次，不以已加载页数计数。

请求累计计数不等于已经完成的文件数。

云端Writer新委托/续作模型选择默认关闭或最低思考；设置页可显式开启。模型选择与思考策略在句柄取得时确定，当前执行及其恢复沿用原快照，不因表单编辑重启创作。

控制/内容请求统一经 InferenceSession.withCleanup 消费，解析、写入异常及取消均加入该请求原生清理；任务终态保留清理屏障。固定 ChatModel 跨暂停和补充保持选择，资源卸载与本地排队归 SDK。

## 窗口命名、操作副标题与场景

Writer 新项目使用 create 的显式简洁标题。指令要求使用“软件工程流程图”“星轨动画”“项目总结文档”等作品名；续作默认保留标题，rename(title)用于明确改名。标题由Artifacts随草稿/发布持久化，HTML document.title不覆盖业务窗口名。

灰色栏先使用原始目标，随后更新实际控制/文件生成/工具操作、轮完成摘要、等待补充与保存/异常事实，不呈现源码或思维。Writer通过Actions Shell direct的内部workspace.describe更新，运行时subtitle不进入模型工具schema；展示失败单独记录，不改变创作结果。模型编辑和命名仍通过workspace工具执行。

AgentContainer.setSceneActive只通知Writer预览可见性，不pause/resume创作；根的显式暂停/停止仍拥有取消/检查点/加入语义。模型、文件、报告和生命周期由Writer继续运行，UI隐藏仅影响渲染。后台render返回deferred，文件可以发布，但结果明确未进行视觉验证；指令禁止为此反复render或要求用户切回前台。系统是否继续分配CPU由iOS决定，本契约不保证无限后台运行。

App 为前台用户委托及追问答复注入可选的 WriterBackgroundExecution。每个执行段使用独立身份，实际完成的回合推进系统进度。Writer 写入终态或保存追问并清理后释放执行时间。系统过期回调只作用于匹配的活跃执行段，取消并加入推理与文件流，已落盘草稿保留。发布与终态清理由原有屏障完成。提交拒绝记录在 Writer 的 runtime 诊断，前台任务可以继续。原生调度由 [App Lifecycle](../../App/Lifecycle/README.md) 管理。

Writer history is request-scoped. Workspace selection changes only the target for newly admitted messages; the existing journal and invocation IDs remain unchanged. Workspace files remain owned by Storage Files and WorkspaceStore.

## Model request recording

Agents 的 AgentModelRequestRecording 将 ModelKit 中立 HTTP 采集回调桥接到共享 model_request_log，记录实际请求、响应/SSE、图片和 generation meta。非 HTTP 调用标 local。业务输入、回复和工具结果分别在 assistant_messages / writer_messages；清日志不会删除业务消息，图片与生成信息随日志删除。后续采集仅 UPDATE，不重建已清除日志。

Request admission checks durable requestStatus before creating an entry message. Requested communications are accepted without a preallocated workspace; terminal duplicates are ignored, while storage failures propagate instead of being treated as an absent request. beginRequest/workspace/requests/completeRequest describe Writer-owned state; the wire delegateID remains a communication correlation, not an externally assigned workspace identity.

Writer灵动岛使用 Actions Shell的内部完成模式执行：权限、资源、结果失败仍由原执行链校验，结果
由呈现调用方直接消费，不向Writer或Assistant的输入通道发送ToolResult，也不触发创作续轮。

Writer history uses the shared full recorder; screenshot files are not separately published merely for logs. Records detail reads Base64 from request logs. Its clear operation delegates to StorageChat: one request_N or the shared entire log library; task, workspace, replies and execution records remain. Late updates cannot recreate cleared logs.

Writer续写从保留的业务请求input、response和已完成native call/result组重建上下文，最多24条／32000字节，按整组裁剪。它不读取可删除的完整请求日志，清空日志不改变续写或工作区。失败诊断独立保留；未完成工具组不会被恢复成孤立tool消息。

回报发布不补发；暂停保留尚未发布的进度，恢复后继续逐项发布一次，不重做创作。权限退休在完成回报发布后执行一次，结果单独记录。

历史 Prompts 图片由日志独占；本目录不提供相册或预览缓存的历史图片回退接口。实时相机和独立相册的读取不受日志清理影响。

Database 根目录拥有连接、schema 装配与生命周期；Shared 只保存编码、ID 与分页机制。Assistant 和 Writer 分别拥有消息/任务接口、历史 DTO、窗口及 SQL 实现。日志和 Agent 通信通过独立共享端口注入，不经统一 Chat/Task 门面。详见 [Database](../../Storage/Database/README.md)。
WriterContainer 和 WriterAgent 在接纳前核对消息、任务、通信和日志的 storageScope；不同数据库实例的端口不能混装。WriterHistoryStore 的 scope 与其消息仓库一致，显式无历史记录器只用于测试。

## 作品库与工作区分域

workspace.search(query,before?) 在 SQLite 内匹配标题、描述或明确工作区 ID。每页最多十二项，回传真实 title、workspaceID、entry、state 与可选 nextBefore。空查询用于用户明确要求浏览时的分页。已知精确 ID 时可直接 enter 或 open，Writer 按 ID 查询已就绪的工作区。按名称定位时先搜索，目标不清楚时使用 ask。delete 要求用户明确授权和当前委托的搜索命中。

workspace.create(title,entry) 直接处理明确新建请求。入口路径在分配前校验。该工具初始化工作区并在草稿中创建缺失的空入口文件，临时占位由窗口呈现层拥有。同一委托按标题和入口路径复用创建分配，已进入的重复创建返回工作区编号及纠正提示。编辑上下文携带进入时的真实 entryExists 和 entryEmpty。入口缺失的读取返回 edit 补写建议，重复误调用适用既有恢复预算。enter 打开已有编辑目标。两个动作成功后切到编辑域，下一请求自动使用文件编辑 Skill。open 返回实际窗口结果并保持当前阶段。模型根据用户意图选择 open 或 enter。编辑阶段可通过 enter 切换到另一件作品，也可按用户授权创建并切换。Writer 加入旧预览、释放会话、保留草稿，然后准备新目标并替换 SQLite 活动绑定。失败时恢复旧编辑会话并要求重新读取；取消或恢复失败进入委托清理。finish 以单独调用结束委托，发布当前作品。文件编辑使用 render 与 publish 校验。

作品库域加载 [writer-workspace](../Resources/Skills/ToolCall/WriterWorkspace/Skill.json)。编辑域加载 [writer-file-editing](../Resources/Skills/ToolCall/WriterFileEditing/Skill.json)，通过 Skill 依赖保留作品库教学和工具。Writer loads both packages from the ToolCall root. Each control request carries the effective workflow instructions in its system context and the native schemas in its tools field.工作区操作使用 workspace. 前缀，文件操作使用短别名。Action 声明提供参数语义，共享注册表生成 native schema。enter、create、ask 和 finish 由 Writer 本地执行，其他工具经 Gateway 送达 Actions；执行前按当前域校验已声明的工具与参数。ask 使用 question，finish 使用 summary。原始文件内容使用独立的无工具请求。

## 私有指令与公开介绍

Agents/Resources/Agents/Writer/Description.md 提供公开用途。Instructions.md 保存私有控制身份及通用追问和完成规则。Prompts.json 的 control.library 和 control.workspace 管理作品库和编辑两个控制域。已加载 Skill 的教学标题由共用 [SkillCatalog.json](../Resources/Agents/Shared/SkillCatalog.json) 提供。每个控制请求持久化域标识，恢复加载当前域的调用与结果配对。

## 请求与恢复模板

Prompts.json 包含控制请求的目标、追问回答、追加要求、状态标签和轮次提示。ContentPrompts.json 管理无工具内容请求的系统规则、格式、重试和输入包装。Recovery.json 保存失败恢复和历史回放指引。WorkspaceFeedback.json 保存工作区操作反馈。Writer 本地工具描述与 ActionDeclaration 一起维护。

Actions 的 edit 接纳回执返回 ArtifactEditPreparation，包含流身份、原始指令、已验证路径、选区或项目文件以及关联文件片段。Writer 从路径选择格式、检查外层代码围栏并记录请求路径，再用 ContentPrompts.json 呈现选区和上下文。模型失败后先清理旧流，重试从重新接纳的流获取准备值。资源读取错误直接传播，恢复、取消、清理和提交由 Writer 工作流管理。

## Local tool declaration boundary

WriterLocalTools owns the native ask/finish/enter/create declarations and WriterControlDomain selects the corresponding role-owned Skills. Root AgentContracts passes these declarations with owner=writer to AgentConfigurations during immutable catalog installation. Shared loading and registry projection require the matching owner and tool protocol; external/local declaration conflicts are rejected. CapabilityCoverage receives exact local-tool paths explicitly from composition and does not reference Writer implementation types. Writer remains the executor of these tools; catalog presence does not grant Gateway execution authority.

Writer 模型由显式本地/云端选择决定：本地使用所选的工具型 Chat，云端使用所选 Provider/Model；未配置报错。Gemma 提供原生工具适配；完整工具声明与历史超出本地窗口时明确失败，不自动选择云端。其他缺少原生工具的模型仍沿 unsupportedModel 路径结束。

Task admission authenticates the original requester rather than an Assistant/Writer sender pair. Follow-up and cancellation must match the original sender and task association; the live role additionally verifies session ownership. Progress, terminal and rejection reports are published once to that requester. Assistant is the current user-facing caller, not protocol-level authority.

容器快照的 `business.lifecyclePhase` 公开本角色生命周期，取值见[角色 State 契约](../README.md#reflexive-state-reads-and-disclosure)。
