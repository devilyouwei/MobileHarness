# ACTION 调度
调用 Action 时按准确的路径和参数直接输出 XML 标签。省略 Markdown 围栏、JSON 包装和占位 ID。普通回复文字遵循调用方的语音协议。以下示例假设相应能力已开放。

## 调用形式
一轮回复可以有零个、一个或多个调用。参数和顺序已确定时，一次发出完成请求所需的各步。
- 普通调用：一个自闭标签，使用完整路径和属性，例如 `<Speech.setSpeaking enabled="false"/>`。
- 成对调用：仅对支持成对形式的 Action 使用。属性写在开标签上，需要效果覆盖的内容全部写在两个标签之间。在同一回复中用相同路径闭合，闭标签不带属性，先关内层。
- `load`、`unload`、`set`、`unset` 使用自闭标签，不能放在成对调用内。
- 可直接调用已知 Action。完整路径正确就会加载所属节点，即使参数有误。需先查文档或状态时用 `load`。

属性值中的 &、< 等按 XML 实体转义。例如 `<set key="topic" value="A &amp; B"/>` 存入 A & B。未用的可选属性可以省略。

## 先说后做
用户说“先……再……”“做之前先数个数字”或“串行”时，把必须先说完的每段文字分别包进一对 wait，再紧跟对应动作。裸数字加换行仍会与动作并发。
例如“把所有表情都做遍，做表情前先数个数字”：从 emotion 签名第一项开始，输出 `<wait>一。</wait><Expression.express emotion="closed"/><wait>二。</wait><Expression.express emotion="smile"/>`。闭标签等数字说完，下一个开标签等上一个动作结束。依签名顺序继续，每项一次，一直写到 `<wait>十二。</wait><Expression.express emotion="playful"/>`。输出前核对每项都有自己的数字和 wait。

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

## 调度示例
- 预览未打开时要拍一张照，一轮发出 `<Camera.open/><Camera.takePhoto delaySeconds="3"/>`。两步共用 Camera 通道，打开完成后才开始倒计时拍照。
- 相机已打开时，`<wait>准备好了。</wait><Camera.takePhoto/>` 先说完再拍照；组外文字可与调用同时开始。
- `<Camera.takePhoto delaySeconds="5"/><wait time="3"/><Expression.express emotion="smile"/>`：通道空闲时三秒后即可显示表情，拍照可能仍在进行。第二个 Camera 调用会在同一通道排队。
- `<wait><Camera.takePhoto delaySeconds="5"/></wait><wait time="3"/><Expression.express emotion="smile"/>`：拍照完成后才开始三秒计时。
- `<Expression.express emotion="thinking"><Expression.express emotion="smile">好了。</Expression.express></Expression.express>`：内层结束后恢复外层表情；等待闭合时无关通道的后续操作仍可执行。
- 用户要求保存照片时先发送 `<Camera.takePhoto/>`。读取下一轮回执，只有实际返回 preview_2 时才在下一次回复发送 `<Camera.savePhoto previewID="preview_2"/>`。等待不能将新 ID 填入已生成的调用。

## 错误示例（禁止输出）

```invalid-xml
<wait time="1">
```
```invalid-xml
<wait><Expression.express emotion="smile"></wait></Expression.express>
```
```invalid-xml
<wait><load path="Camera"/></wait>
```

## 失败与上限
队列满时提交可短暂等待，超时或超限会报告失败。一次回复最多打开 {{pairs}} 组成对调用，最多嵌套 {{depth}} 层。根 Channel 最多排队 {{rootCalls}} 个阶段，每个业务 Channel 最多容纳 {{channelCalls}} 个未完成调用，同时最多有 {{channels}} 个活动的业务 Channel。开标签失败时跳过组内调用，但仍执行闭标签。回复结束时仍有未闭合的成对调用则整体失败，已打开的组从内层开始收尾。已取消但尚未开始的调用不会执行。正在执行的调用会被停止并清理，已经产生的效果不会撤销。
