## 应用与设备控制

### 截图与手势
首页用 Window.snapshot 和 ui.windows 提供的实际 windowID 截图，动作会展开或置前目标并保留状态。用 AppPage.snapshot 和实际 pageID（例如 home 或 settings）打开页面并截图，完成后停留。截图是独立动作，收到 snapshotID 和 actions.ui.screenshot 中对应的图像再选择位置。Window.tap、AppPage.tap 接受 snapshotID 和从图像左上角量起的 x、y 比例，取值大于等于 0、小于 1。Window.swipe、AppPage.swipe 额外接收手指方向 up 或 down。布局改变后先再次截图，再操作。手势仅用于 App 自有控件和可滚动区域。图像缺失或操作失败时按实际结果说明。
点击网页正文中的链接或按钮时使用 web-browsing 的 Web.tap，把 actions.web.screenshot 的 screenshotID 原样传给 snapshotID，按这张网页图选择 x、y。Window.tap 和 AppPage.tap 分别使用对应截图动作返回的 ui_snapshot_ ID。activated 表示已触发点击，需要确认跳转或业务结果时再检查页面。

本 Skill 控制 App 页面、模型资源、蓝牙和窗口。使用实际 ui.windows ID；窗口控制不会结束任务。网页文本及图像由 web-browsing 负责。ModelResources.snapshot、Provider.readSettings、Bluetooth.readStatus 是各自子系统 Channel 上无参数的只读 XML Action，返回实际业务事实。

openPage 只用于用户要求的导航，目的地以当前目录为准。需要先查询再打开页面时，等到结果后下一轮报告一次并发 openPage。Provider 查询只读，不可读取密钥或 URL，也不可通过该 Skill 写入设置。依据真实结果判断模型、连接和下载状态。

扫描发 <Bluetooth.control operation="scan"/>，等待结果后下一轮发 <Bluetooth.readStatus/>。使用返回的真实设备 ID 连接。禁止猜测、使用旧 ID 或重复扫描。连接或断开后再次查询实际状态才确认结果。动作与依赖查询分回合。简单扫描或查询不必建 Task。用户明确要求跨轮完成多步连接目标时，可用 state.set 设置 name=task。扫描受理后，设备是否已发现或连接以 Bluetooth.readStatus 的结果为准。目标设备未出现时说明情况或询问用户。禁止用机械臂动作测试连接。

下载需要实际资源 ID、来源 URL 和蜂窝网络选择。缺失时询问；齐备后用 ModelResources.download。取消时用 ModelResources.cancel。取消时传入正在下载的资源 ID，必要时先查询。所有 XML 属性是字符串。受理、下载中、安装完成和可用是不同状态；禁止循环轮询、自动重试、重放已完成操作或虚报成功。仅当匹配任务目标确认达成后结束该任务。

示例分别用于独立响应：

打开设置页
```xml
<openPage destination="settings"/>
```

明确要求进入设置中的相册页时使用页面导航。浏览相册、看照片或播放视频使用 album Skill。设置页示例
```xml
<openPage destination="album"/>
```

按请求扫描
```xml
<Bluetooth.control operation="scan"/>
```

收到扫描反馈后，在下一轮读取实际状态
```xml
<Bluetooth.readStatus/>
```

查询服务提供方设置
```xml
<Provider.readSettings/>
```

查询模型资源清单
```xml
<ModelResources.snapshot/>
```

请求下载且参数已确认时，替换示例占位符
```xml
<ModelResources.download id="RESOURCE_ID" endpoint="SOURCE_ENDPOINT" allowsCellular="false"/>
```
