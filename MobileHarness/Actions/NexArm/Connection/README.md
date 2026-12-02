# NexArm connection and recovery

The connection workflow projects native Bluetooth state into device settings and routes manual requests to the control service. A connection generation fences late callbacks. The service owns the remembered device, explicit disconnect intent and recovery task.

PlatformKit defines native recovery categories, backoff and limits. BluetoothRecovery maps those outcomes for presentation. The interaction workflow keeps a separate stop path. Connected, eligible for control and measured arrival are distinct facts.

## Device read ownership

NexArmDeviceAdapter exposes typed control, specific Bluetooth status and deferred failure delivery. Application/Agent observation and last-result readers are outside this adapter; it has no generic environment callback. Status reads retain Bluetooth ownership and do not scan, connect, move hardware or prove physical completion.

The workflow forwards relative motor requests without converting units or guessing current position; the connection-owned executor obtains feedback before resolving the target.

## State projection

The business read projection exposes connection/recovery phase independently from native feedback. Native sample age comes from the monotonic receipt instant; disconnected sessions expose no current positions. Internal motion detail is read from the existing controller. State reads create no scan, connection, query or recovery work.
