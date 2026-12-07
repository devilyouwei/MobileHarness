<!-- path: Settings.Bluetooth -->
# 查找并连接设备
先读状态;设备不在列表中时扫描,再用结果中的 ID 连接(扫描为空表示没有发现有名称的外设):
```xml
<Settings.Bluetooth.readStatus/>
```
```xml
<Settings.Bluetooth.control operation="scan"/>
```
```xml
<Settings.Bluetooth.control operation="connect" id="{deviceID}"/>
```
根据观测到的连接状态确认后,再报告成功或使用 NexArm。蓝牙关闭、缺少权限或设备不存在时,依据真实状态处理,不要循环重连。stopScan 结束发现;disconnect 与 forget 效果不同,卸载本节点不会断开设备。
