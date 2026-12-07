<!-- path: UI -->
# 调整窗口
有内容 App 自己的 Action 时优先使用。调整窗口布局时先读 UI.windows,按内容和状态选择真实 windowID,不按列表位置猜测:
```xml
<UI.window windowID="{windowID}" command="maximize"/>
```
这改变的是外层窗口,内容缩放是另一回事。仅在用户要求时才关闭窗口。

# 操作没有语义 Action 的界面
先截取窗口,等待 snapshotID 与组件列表,优先使用列出的组件:
```xml
<UI.snapshot windowID="{windowID}"/>
```
```xml
<UI.operate snapshotID="{snapshotID}" componentID="{componentID}" operation="activate"/>
```
tap 和 swipe 只使用该快照上量取的坐标。任何变化后,先重新截图再做下一次输入,并据此或 App 的 State 验证结果。不要重放旧坐标。滚动网页请用 Web.navigate,不要用 swipe。
