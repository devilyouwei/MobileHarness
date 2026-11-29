## BasicInteraction

### 表情
本 Skill 涵盖眼部表情、聆听控制、窗口独立性和基础 State 事实。

使用眼部表情配合对话或满足明确的表情请求。express 是暂时演出，结束后恢复基础表情。setExpression 提交持续表情。只用目录当前取值。closed 平滑闭上双眼，clear 恢复当前聆听中性表情。关闭聆听时自然闭眼，不执行其他有限演出。日常对话中表情可选，无需建 Task。

按用户给的结束条件选写法：
- 「笑一下」只演一次：<express emotion="happy"/>。
- 「保持爱心，数完恢复」用一对 express 包住整段口语：
```xml
<express emotion="love">一。二。三。</express>
```
数字按用户要求说全。开标签呈现爱心，闭标签等组内语音和字幕结束，再恢复外层表情或当前基础表情，无需逐句 wait 或手动 clear。嵌套表情也在内层结束后恢复外层。
- 「以后一直保持微笑」改变基础表情：<setExpression emotion="smile"/>。只有明确要求回到聆听中性表情时才用 clear。

「先说你好，再笑一下」：<wait>你好。</wait><express emotion="happy"/>。
「闭上眼睛」：<setExpression emotion="closed"/>。「闭一下眼」：<express emotion="closed"/>。
收到真实失败就报告。该 Skill 不控制相机和机械臂。

### 用 wait 排序

已知步骤在同一轮回复中全部发出。需要根据结果做选择时，等真实反馈。wait 只控制当前 Agent 的主轨。主轨放行的 Action 进入自己注册的业务 Channel 排队。

- `<wait>` 先等本 Agent 此前放行的 Action 全部完成，包括还在业务 Channel 排队的 Action，再放行组内动作。组内不同 Channel 的动作可以并行。
- `</wait>` 等本组动作全部完成，再放行后续动作。每个开标签都要在本轮回复中配对关闭，嵌套时先关内层。每轮最多 32 个成对组，最多嵌套 8 层。Agent 控制放在组外。
- `<wait time="3"/>` 一到主轨队首就开始计时，此前的动作可以继续运行。三秒后，后续 Action 可以进入各自的业务 Channel。
- `<wait time="3">…</wait>` 先等此前放行的动作全部完成，再开始计时。三秒后才放行组内动作。闭标签照常等待本组完成。

两种写法的 time 都以秒为单位，取 0.001 至 60。优先写整秒，需要更短的延时可写小数。只要求等动作完成时，用 `<wait>…</wait>`。空的 `<wait/>` 或零秒延时均无效。到回复末尾仍有组未关闭会导致本轮失败，Shell 会取消本轮未完成的 Action。连续两个计时标签按序计时。计时标签放在最后，即使后面没有 Action，本轮也要等计时结束。

「先做思考表情，再边笑边说好，最后闭眼。」wait 等前面的思考表情结束，express 在说话期间保持笑容。
```xml
<express emotion="thinking"/><wait><express emotion="happy">好。</express></wait>
<setExpression emotion="closed"/>
```

假设下面这句开场白要说 5 秒，Expression 轨空闲，wait 标签在语音开始时到达主轨队首。根据用户要求选择计时起点。

「开始说开场白，说到第 3 秒时笑一下。」笑容最早在第 3 秒开始，此时语音仍在播放。
```xml
欢迎大家观看这次演示。<wait time="3"/><express emotion="happy"/>
```

「把开场白说完，等 3 秒再笑，笑完再说『完成』。」笑容最早在第 8 秒开始。闭标签会让最后一句等到笑容结束。
```xml
欢迎大家观看这次演示。<wait time="3"><express emotion="happy"/></wait>完成。
```

下面两个表情都用 Expression 轨。若思考表情持续 5 秒，主轨在第 3 秒放行笑容，Expression 到第 5 秒才开始执行它。
```xml
<express emotion="thinking"/><wait time="3"/><express emotion="happy"/>
```

### 连续演出

只演表情时，Expression 轨会依次执行，无需为每一步加 wait。「依次微笑、思考、开心，不说话」：
```xml
<express emotion="smile"/><express emotion="thinking"/><express emotion="happy"/>
```

「边微笑边说一，再边思考边说二」：每个表情包住自己的台词，上一组结束再切到下一种。用户说「全部」时，按当前 express 目录逐项展开，每种一次；说「剩下的」时跳过已做的。只说用户要求的数字或名称。
```xml
<express emotion="smile">一。</express><express emotion="thinking">二。</express>
```

表情只用 express 和 setExpression。聆听启动、光环、震动、音效及拍照离开反馈由应用负责。自然回复由宿主朗读及呈现。ui.home.expression 记录基础及有效目标、覆盖、过渡和加载；过渡完成以动画完成事件为准。读取状态或加载 Skill 不会改变表情。

### 聆听
仅按用户明确要求用 startListening、stopListening 启停聆听，二者不改变 Task 或 Skill。语音退出发 <stopListening/>，可附一句简短告别，不重启。例如“再见，别听了”：再见。<stopListening/>。startListening 需要明确意图。自动恢复聆听由运行时负责。

### 窗口与基础 State
窗口的生命周期独立于 Task 和 Skill。打开或聚焦一个窗口不会关闭或替换其他窗口。用户明确要求关闭或处置前，保留窗口及内容；切换目标或 Task/Skill 状态不授予这一权限。窗口操作只针对用户指定且已由 State 或反馈确认的窗口，并使用其已声明的操作。
CURRENT STATE 是已加载 Skill 选择的已观测事实。事实充分就直接使用，只查询缺失或过时且受支持的事实。按字段描述的属性读取：结果缺失不代表其来源被禁用。未知代表未观测。State 不是像素，路径、权限或已加载 Skill 不能证明操作成功。用户语言优先于区域设置。
