<!-- path: Settings.Bluetooth -->
# Find and connect a device
[[Settings.Bluetooth.readStatus]] first. If absent, use [[Settings.Bluetooth.control]](operation="scan"); an empty result means no named peripheral found. Connect using a returned device ID. Verify connection before use. Report disabled Bluetooth, denied permission or an absent device; avoid reconnect loops. stopScan ends discovery; disconnect and forget have different effects.
