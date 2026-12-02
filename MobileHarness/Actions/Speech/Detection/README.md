# Speech detection

AudioDetectionSession coordinates a diagnostic capture. The execution and presentation ports carry the request, measurements and final outcome back to the diagnostic view.

## Responsibilities and interfaces

Actions owns the native microphone scope and presentation task. SpeechPerception subscribes to PCM and computes diagnostic observations. Each request has its own capacity-one readiness signal. For localization, keyword tests and wake-word enrollment, the tool returns when the first microphone frame arrives. Actions retains the capture task. ApplicationControl keeps its readiness handle and can cancel and join the capture after the tool returns. Capture and cleanup failures preserve their original errors. Permission, format, capacity, contention and interruption use the corresponding diagnostic errors. A media services reset ends the session with its native failure.

## Files

| File | Responsibility |
| --- | --- |
| [AudioDetectionCapabilities.swift](AudioDetectionCapabilities.swift) | Execution ports and measurements produced by the role |
| [AudioDetectionPresentation.swift](AudioDetectionPresentation.swift) | Readiness, UI generation and completion |
| [AudioDetectionExecution.swift](AudioDetectionExecution.swift) | Preparation, capture facts and cleanup |
| [DetectionActions.swift](DetectionActions.swift) | Function arguments, execution and completion values |

The owning speech domain binds the standard function input. Agents supplies the authorization, Gateway transports the invocation and the Actions Shell schedules work and arbitrates resources. [Speech domain](../README.md) · [Actions module](../../README.md)

## Execution ownership and lifecycle

ApplicationControl requests `Speech.Detection.run` with a private readiness attachment that selects the diagnostic mode. AudioDetectionSession acquires the native scope and releases it on completion. DetectionConnections supplies the observation and perception ports. ActionsContainer retains pending cleanup.

Sound source localization publishes acoustic observations until stopped. The keyword test uses ordinary capture and publishes each match with a new sequence number, including successive matches of the same phrase. Wake-name enrollment uses ordinary capture and the injected recording consumer. Its readied scope spans three VAD-delimited takes and any retries. Completion, cancellation, backgrounding and capture failures release the scope.
