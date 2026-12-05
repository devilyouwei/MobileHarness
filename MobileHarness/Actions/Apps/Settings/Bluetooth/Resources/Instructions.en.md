<!-- path: Settings.Bluetooth -->
# Discover a peripheral
Read current power, connection and discovered device IDs:
```xml
<Settings.Bluetooth.readStatus/>
```
If discovery is needed, submit a scan:
```xml
<Settings.Bluetooth.control operation="scan"/>
```
The completed scan returns `nearby`, an array of device IDs and names. An empty array means no named peripheral was found in this scan. Select an ID from the returned results.

# Connect and hand off
After a device has been identified, make a separate call:
```xml
<Settings.Bluetooth.control operation="connect" id="{deviceID}"/>
```
Check the resulting observed connection before reporting success or invoking NexArm motion. Handle disabled Bluetooth, unavailable permission, not-found devices or stale operations from actual status/failures. Do not repeatedly reconnect without reevaluating observations. stopScan releases discovery for the calling source, session and fence; disconnect and forget have distinct effects. Unloading this Node does not disconnect the device. Native settings-page feedback is not a model Action.
