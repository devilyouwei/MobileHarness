# Speech.Recognition

Native status reads return RecognitionStatus with the current phase, admitted duration, readiness and activity. The transcript remains outside the model directory.

[Speech](../README.md) binds one [recognition node](SpeechRecognitionNode.swift) to the live endpoint. Live operations use the same bound input grant as Detection. Native `start(detectionID, locale?)` reuses a compatible session or returns a new recognition ID. `stop(recognitionID, mode)` accepts `finish` to finalize the turn and `cancel` to discard it. `transcribe(fileID, locale?)` requires a matching SpeechRecordingAccess attachment and returns text for up to 30 seconds of 16 kHz mono audio. Input conversion and provider work stay in Speech.

`started` and `stopped` carry the recognition ID. `utteranceStarted` identifies a turn. `partial` and `final` provide full replacement text and a strictly increasing revision within that turn. Use Events.finalResult for the final path. `failed` carries a bounded error and identity. Ignore stale revisions after retirement. The native transcript snapshot is excluded from model State and cleared when the session closes. `status` reports phase, buffered duration, readiness and active state. [Detection](../Detection/README.md) owns the shared capture and the bounded buffer during model startup. Policy changes arrive on the Speech root.
