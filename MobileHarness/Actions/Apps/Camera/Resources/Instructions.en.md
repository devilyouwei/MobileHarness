<!-- path: Camera -->
# Capture, review and save a photo
Open Camera and wait for a usable preview/presentation before capture:
```xml
<Camera.open/>
```
For a three-second countdown, make the capture call after opening succeeds:
```xml
<Camera.takePhoto delaySeconds="3"/>
```
Use the actual previewID from its receipt. Review the image through Camera.preview; loadPreviewImage makes a held capture available there when needed. A preview is temporary, not a saved Album item. Save the selected capture only when requested:
```xml
<Camera.savePhoto previewID="{previewID}"/>
```
Use the resulting mediaID for Album. unloadPreviewImage removes a held preview from model-visible selection; do not treat it as deleting a saved photo. Closing Camera clears its preview images, so resolve requested review/save work before closing.

# Record and finish a video
Use configure for persistent capture preferences; a capture countdown override applies to that shot. startRecording returns a recording identity; stopRecording, saveVideo and ignoreVideo must use that actual recordingID. Wait for stop/completion before saving; a recording-start receipt is not a saved-video receipt. Start returns once recording begins. A photo request during recording fails with a resource conflict. Vision operations manage a separate perception branch and do not replace a photo/video operation.
