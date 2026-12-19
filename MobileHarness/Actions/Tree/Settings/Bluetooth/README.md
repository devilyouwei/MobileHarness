# Bluetooth settings Node

[App design](../README.md) · [Development guide](../../../AGENTS.md)

Loading `Settings.Bluetooth` exposes `control`, `readStatus`, `showBluetoothHome` and the `connection` State when bound. `control(operation: "scan")` returns a completed JSON object with an operation, status and up to 32 nearby device IDs and names. An empty array is a successful scan. The caller can use a returned business ID to request a connection. Other connection commands return acceptance and expose their outcome through device facts.

The device service admits up to 16 simultaneous scan requests. They share the radio and its three-second discovery window after scanning starts. Radio readiness has an eight-second deadline. Caller cancellation releases one request. Explicit `stopScan` releases the matching source, session and fence. Connecting, backgrounding or disconnecting interrupts outstanding discovery. The final release stops the native scan. Native admission, power and storage failures propagate to the caller.

`readStatus` and `connection` read service-owned facts independently of page visibility. `showBluetoothHome` requires a live Actions invocation and updates the Home indicator only when the presentation accepts the revision. ApplicationControl supplies live connection facts and typed scan results to the native page, which owns display and navigation.

[Instructions](Resources/Instructions.en.md) describe discovery and connection. Unloading the Node leaves the connection under the device service's lifecycle.
