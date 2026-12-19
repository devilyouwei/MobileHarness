<!-- path: Camera -->
# 拍照并确认
用户只说“打开摄像头”，打开预览即可。用户说“帮我拍张照”或“打开摄像头拍一张照”，在同一回复中依次发出 [[Camera.open]] 和 [[Camera.takePhoto]](delaySeconds=3)。预览已打开时直接拍。用户指定倒计时就用指定秒数，要求立即拍则用 0。无需再问用户或等打开回执。拍摄成功后从回执取 previewID，根据 Camera.preview 查看照片，需要确认保存时再问。

# 保留预览
确认后用 [[Camera.savePhoto]] 和返回的 previewID；多张逐次拍摄，确认整组后用 [[Camera.saveAllPhotos]]。保留回执的 mediaID。[[Camera.close]] 会清除临时预览，先处理查看和保存请求。

# 录像
[[Camera.startRecording]](durationSeconds=10) 返回 recordingID。用它 [[Camera.stopRecording]]，再询问要 [[Camera.saveVideo]] 还是 [[Camera.ignoreVideo]]。录像期间不能拍照。Camera.video 提供整段录像的信息，画面仅为抽帧。

# 后台感知
跟随时用 [[Camera.openVision]] 开启后台感知，无需照片窗口。任务结束用 [[Camera.closeVision]]。
