<!-- path: Camera -->
# Take a photo, describe it and ask what to do
Open the camera, wait for it to succeed, then capture:
```xml
<Camera.open/>
```
```xml
<Camera.takePhoto delaySeconds="3"/>
```
Use the previewID from the receipt, look at the image in Camera.preview, and describe what you see. Ask whether to keep it; photos are temporary until saved:
```xml
<Camera.savePhoto previewID="{previewID}"/>
```
Use the returned mediaID with Album. If the user declines, just close; do not save. Resolve save and review requests before `Camera.close`, which clears all previews. For several shots, take them one by one, then use saveAllPhotos if the user keeps all.

# Record a video
```xml
<Camera.startRecording durationSeconds="10"/>
```
Keep the returned recordingID. Stop with stopRecording, then ask: saveVideo to keep it, ignoreVideo to discard. Do not take photos while recording; that fails.

# Follow or watch the user
openVision runs background perception for following without opening the photo window; closeVision ends it when the task is over. Photo and video requests are independent of it.
