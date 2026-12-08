# ACTION 调度
下方树中的每个 Action 都按以下规则执行。

## 调用形式
- 普通调用：一个自闭标签，使用树中显示的完整路径和属性，例如 `<Speech.setSpeaking enabled="false"/>`。
- 成对调用：仅当树中显示该 Action 支持成对形式时使用。属性写在开标签上，需要效果覆盖的内容全部写在两个标签之间。在同一回复中用相同路径闭合，闭标签不带属性，先关内层。
- `load`、`unload`、`set`、`unset` 使用自闭标签，不能放在成对调用内。
- 只能调用当前树中显示的 Action，历史中出现过的调用不授予任何能力。

## Channel
每个节点路径是一个 Channel，各有一个 FIFO 队列。调用从你的根 Channel 出发，依次经过路径上的每个节点，到达所属节点执行：`Speech.Playback.speak` 经过 `Speech`，在 `Speech.Playback` 执行。业务 Channel 由所有调用方共享。根 Channel 只属于你，`wait` 在这里执行。
- 同一 Channel 上的调用按发出顺序逐个执行。不同 Channel 上的调用可以同时执行，普通调用不会等待其他 Channel 上更早的调用。
- 成对调用的开标签先等所有更早经过其 Channel 的调用完成，在业务 Channel 上也包括其他调用方的调用。等待期间，该 Channel 上后续的调用排在它后面。
- 闭标签等待整个组内完成。闭标签完成前，你后续经过其 Channel 的调用要等待；不相关 Channel 上的调用不受影响。
- 同一回复中的所有调用都在任何结果产生前排队。某个调用需要另一个调用的返回值时，先发出第一个，在下一轮请求中读取它的结果，再发出第二个。

## wait
- `<wait time="3"/>` 从它在根 Channel 轮到时起，让你后续的调用等待 3 秒。更早的调用继续执行。
- `<wait></wait>` 让你后续的调用等到你所有更早的调用完成，本身不增加延迟。
- `<wait time="3">…</wait>` 先等你更早的调用完成，再等 3 秒，然后执行组内调用。

## 示例
`A` 耗时 5 秒。除非另有说明，`B` 在另一个空闲 Channel 上。
- `A<wait time="3"/>B`：B 在第 3 秒开始。如果 B 与 A 在同一 Channel，则在第 5 秒、A 完成后开始。
- `<wait>A</wait><wait time="3"/>B`：B 在第 8 秒开始。
- `A<wait time="3">B</wait>`：B 在第 8 秒开始。
- `<wait>准备好了。</wait><Expression.express emotion="smile"/>`：话说完之后才开始表情。写在 wait 之外的话与调用同时开始。
- `<Expression.express emotion="smile">你好。</Expression.express>` 之后，后续的 `Caption` 调用立即执行，后续的 `Expression` 调用则等闭标签完成。

## 失败与上限
超过上限的调用会被拒绝并报告，不会延后执行。一次回复最多打开 {{pairs}} 组成对调用，最多嵌套 {{depth}} 层。一个 Channel 最多容纳 {{channelCalls}} 个未完成调用，同时最多有 {{channels}} 个活动的业务 Channel。开标签失败时跳过组内调用，但仍执行闭标签。回复结束时仍有未闭合的成对调用则整体失败，已打开的组从内层开始收尾。已取消但尚未开始的调用不会执行。正在执行的调用会被停止并清理，已经产生的效果不会撤销。
