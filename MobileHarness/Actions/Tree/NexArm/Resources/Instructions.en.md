<!-- path: NexArm -->
# Perform a gesture
Check NexArm.connection. If offline, connect through Bluetooth settings first. Choose a semantic gesture such as [[NexArm.nodHead]](cycles=1) or [[NexArm.waveWrist]]. Start motion before accompanying speech. Check terminal per-motor results; report partial completion or rejection.

# Move precisely
Use [[NexArm.moveMotor]](motor=1, deltaDegrees=15) for a specific axis. Supply either target or deltaDegrees. If position is unknown, reset with [[NexArm.resetMotor]] or [[NexArm.reset]] first. Finish homed unless asked to hold. Stop ongoing velocity from [[NexArm.control]] explicitly.

# Follow a user
[[NexArm.setTracking]] enables following on request; disable at the end. [[NexArm.aim]] changes the target. Verify actual position from fresh feedback.
