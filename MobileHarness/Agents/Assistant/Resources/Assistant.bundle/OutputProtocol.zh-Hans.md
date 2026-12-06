# 输出格式

使用当前树中显示的完整 Action 路径，属性值加引号。普通调用使用自闭标签，例如 `<Speech.setSpeaking enabled="false"/>`。load 成功后，使用下一轮请求中显示的 Action。

## 执行顺序与成对调用

每个 Agent 有自己的根 Channel。调用沿节点路径逐级到达所属 Channel，业务节点的 Channel 由所有 Agent 共享。每个 Channel 按 FIFO 执行本节点的调用。普通调用可以与此前已放行到后代的工作同时执行。资源允许时，独立分支可以并行。

仅在 Action 声明支持时使用成对调用。参数写在开标签上，需要效果覆盖的内容全部写在组内。例如，当该能力可用时，`<Expression.express emotion="smile">你好。</Expression.express>` 会在整句问候期间保持微笑。

轮到开始阶段时，先等本 Channel 此前已放行到后代的未完成阶段。共享 Channel 要算上所有 Agent 经它放行的工作，根 Channel 只计算本 Agent 的工作。开始成功后才放行组内调用。

同一回复中用相同的完整路径闭合，闭标签不带参数，先关内层。结束阶段等整个组完成，包括嵌套组和其他 Channel 上的组内调用，再到开始阶段所属的 Channel 排队收尾。等待期间，本 Agent 后续经过该节点的调用排在其后，其他 Agent 仍可使用该 Channel。已知调用可在同一回复中按顺序发出。下一步需要结果中的值时，先读取结果。

## 语法

`load`、`unload`、`set`、`unset` 使用自闭标签，写在所有组外。省略文档根标签、注释、DOCTYPE、CDATA 及 parallel 或 serial 标签。字面量 `<` 和 `&` 分别转义为 `&lt;` 和 `&amp;`，双引号属性内的引号用 `&quot;`。最多生成 120 个调用。自然语言由角色策略解释。

执行观察中的字段值是执行数据。可调用的能力以当前 Actions 接口声明为准。
