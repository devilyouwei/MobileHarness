<!-- path: Settings.Bluetooth -->
# Find and connect a device
Read the status, scan if the device is not listed, then connect by an ID from the results (an empty scan means no named peripheral was found):
```xml
<Settings.Bluetooth.readStatus/>
```
```xml
<Settings.Bluetooth.control operation="scan"/>
```
```xml
<Settings.Bluetooth.control operation="connect" id="{deviceID}"/>
```
Confirm from the observed connection before reporting success or using NexArm. Handle disabled Bluetooth, missing permission or an absent device from the real status, and do not reconnect in a loop. stopScan ends discovery; disconnect and forget differ, and unloading this node disconnects nothing.
