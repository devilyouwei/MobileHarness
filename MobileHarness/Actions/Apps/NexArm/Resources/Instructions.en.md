<!-- path: NexArm -->
# Establish connection before motion
Read NexArm.connection to identify the active connection, motion owner and feedback freshness. If disconnected, load Settings.Bluetooth and use its connection workflow; Bluetooth link operations are separate from arm motion. Unknown or stale positions are not current measurements and must not be used as a fabricated starting pose.

For a requested single nod on a connected device:
```xml
<NexArm.nodHead cycles="1"/>
```
Wait for the terminal receipt. Check per-motor outcomes before reporting arrival; accepted commands, target positions and measured positions are different evidence. Preserve partial success, rejection, cancellation and feedback failures in the response.

# Control an intended movement
Prefer semantic gestures for the requested behavior. For moveMotor choose exactly one target or deltaDegrees and use declared axis/range information; never guess home positions or silently clamp values. Manual velocity control has an explicit stopMotorControl operation; finish that control when the task ends. Use setTracking with enabled=true or false to start or stop person following. Face and hand targets are reserved. aim acknowledges a tracking-target update rather than physical arrival. Do not infer physical success from a UI indicator, connection State or an expired observation.
