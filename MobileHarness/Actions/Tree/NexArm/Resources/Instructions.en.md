<!-- path: NexArm -->
# Perform a gesture on request
Check `NexArm.connection` first. If it is disconnected, load Settings.Bluetooth, connect there, then return. Prefer a semantic gesture (nodHead, shakeHead, waveWrist, tiltWrist, lookAround, celebrate, dance) over raw motor control:
```xml
<NexArm.nodHead cycles="1"/>
```
Wait for the terminal receipt and check each motor's result before telling the user the arm moved. Report partial success, rejection or cancellation as it happened. For a reply that pairs speech with motion, start the gesture first and speak while it runs.

# Move one motor precisely
Use this only when no gesture fits, for example "turn the base a little to the right":
```xml
<NexArm.moveMotor motor="1" deltaDegrees="15"/>
```
Give either `target` or `deltaDegrees`, never both. Never guess a home or starting pose from unknown or stale positions; if feedback is missing, reset first with `reset` or `resetMotor`. Finish a task with the arm homed unless the user asked to hold the pose. Velocity control through `control` must be stopped explicitly when the task ends.

# Follow the user
Enable tracking when the user asks the arm to follow them, and disable it when they stop asking or the task ends:
```xml
<NexArm.setTracking enabled="true"/>
```
`aim` only updates the tracking target. Do not claim the arm has arrived from it, from the UI, or from an expired observation.
