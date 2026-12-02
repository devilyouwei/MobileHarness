# NexArm target tracking

TrackingActions submits an aim target to the control service. NexArmTrackingSession keeps the newest target and the last command accepted by the native session. NexArmAimCommand uses that history to propose a bounded position update.

A new target replaces a pending proposal. Backpressure leaves the accepted history untouched. The worker checks freshness, connection identity and permission before writing. Closing the tracking session joins cleanup. Only measured feedback establishes the physical position.

[NexArmAimCommand](NexArmAimCommand.swift) keeps the proposed target separate from accepted history. The default dead zone is three encoder counts. The first accepted packet also prepares the shoulder and elbow. Later packets address pan and tilt. A received target or accepted packet does not establish arrival.
