<!-- path: Settings.Bluetooth -->
# 查找并连接设备
先 [[Settings.Bluetooth.readStatus]]。没有目标时用 [[Settings.Bluetooth.control]](operation="scan")；空结果表示未发现具名设备。用返回的设备 ID 连接，确认连接后再使用。报告蓝牙关闭、缺少权限或设备缺失，避免循环重连。stopScan 停止扫描，区分断开和忘记设备。
