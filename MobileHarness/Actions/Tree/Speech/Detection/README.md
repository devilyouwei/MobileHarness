# Speech.Detection

The [Detection node](SpeechDetectionReadings.swift) publishes the read-only `status` State when the host binds a detection source. Sampling reads retained observations, including input level, direction, keyword and capture status. Sample age and freshness are derived at read time. Reading the State does not start microphone capture.

This directory owns [AudioDetectionError](AudioDetectionError.swift), [AudioDetectionReadiness](AudioDetectionReadiness.swift), [DetectionConnections](DetectionConnections.swift). These public contracts compile in FunctionContracts.

The [localization catalog](Resources/Speech.Detection.xcstrings) describes the State and its fields. The [session](AudioDetectionSession.swift) and [execution owner](AudioDetectionExecution.swift) coordinate diagnostic capture on the shared Speech endpoint.
