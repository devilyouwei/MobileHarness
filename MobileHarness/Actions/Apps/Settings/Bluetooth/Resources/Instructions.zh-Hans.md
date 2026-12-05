<!-- path: Settings.Bluetooth -->
# 发现外设
先读取当前电源、连接及已发现设备 ID：
```xml
<Settings.Bluetooth.readStatus/>
```
需要发现设备时提交扫描：
```xml
<Settings.Bluetooth.control operation="scan"/>
```
扫描完成后，nearby 数组返回设备 ID 和名称，空数组表示本次未发现有名称的设备。从返回结果中选择 ID。

# 连接与交接
确定设备后单独调用：
```xml
<Settings.Bluetooth.control operation="connect" id="{deviceID}"/>
```
观测到连接结果后再报告成功或调用 NexArm 运动。蓝牙关闭、权限不可用、找不到设备或操作过期时，按真实状态与失败处理；重新检查观测，不要连续盲目重连。stopScan 释放调用方在当前会话与控制标识下的扫描请求，disconnect 与 forget 有不同效果。卸载本节点不会断开设备。原生设置页反馈不是模型 Action。
