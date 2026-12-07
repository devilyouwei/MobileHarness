<!-- path: UI -->
# 确定 Home 窗口
优先使用内容 App 的语义 Action。需要通用窗口操作时读取 UI.windows，根据所属 App、内容和当前状态选择真实 windowID，不按数组位置猜测。例如放大外层窗口：
```xml
<UI.maximize windowID="{windowID}"/>
```
它改变外层窗口，内容缩放属于另一种操作；resize 使用场景点数。原生导航页面不是模型控制表面。

# 观察、操作与验证
缺少语义操作时，先截取选定窗口：
```xml
<UI.snapshot windowID="{windowID}"/>
```
等待返回 snapshotID 与组件清单，从同一次截取中选择 componentID 和支持的操作：
```xml
<UI.operate snapshotID="{snapshotID}" componentID="{componentID}" operation="activate"/>
```
滚动网页内容时，用网页的 windowID 调用 Web.navigate。查看下方内容用 command="down"，查看上方内容用 command="up"。web_snapshot_ 标识网页视口。

tap/swipe 只使用该截图上的坐标。表面变化或成功输入后重新截图；不要基于过期截图重试旧点击。查看下一次可见或业务 State 来验证结果。UI.screenshots 的图片与文本分开提供。

# 结束呈现
关闭窗口不同于最小化或卸载能力，应遵循用户要求的生命周期。showToast 返回通知 ID，dismissToast 使用该 ID，无法关闭已过期或被替换的通知。Toast 是反馈，不证明底层业务操作成功。
