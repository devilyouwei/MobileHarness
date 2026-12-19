<!-- path: Camera -->
# Take and review a photo
For “open the camera” alone, open the preview and stop. For “take a photo” or “open the camera and take a photo”, issue [[Camera.open]] followed by [[Camera.takePhoto]](delaySeconds=3) in the same response. If the preview is already open, issue only the capture. Use the requested countdown when specified (0 for an immediate shot). Proceed directly without asking the user or waiting for an opening receipt. A successful capture returns previewID; then review Camera.preview and ask about saving if needed.

# Keep a preview
Use [[Camera.savePhoto]] with the returned previewID, or [[Camera.saveAllPhotos]] for an accepted series. Capture one shot at a time. Keep the returned mediaID. [[Camera.close]] clears temporary previews; settle review and saving first.

# Record video
[[Camera.startRecording]](durationSeconds=10) returns a recordingID. Use it with [[Camera.stopRecording]]. Ask whether to [[Camera.saveVideo]] or [[Camera.ignoreVideo]]. Recording blocks photos. Camera.video describes the clip with sampled stills only.

# Background perception
[[Camera.openVision]] starts background perception for following without opening the photo window. [[Camera.closeVision]] when the task ends.
