<!-- path: Camera -->
# 拍照、描述并询问下一步
先打开相机,成功后再拍摄:
```xml
<Camera.open/>
```
```xml
<Camera.takePhoto delaySeconds="3"/>
```
使用回执中的 previewID,在 Camera.preview 中查看图像并描述内容。询问用户是否保留;照片保存前都是临时的:
```xml
<Camera.savePhoto previewID="{previewID}"/>
```
返回的 mediaID 供 Album 使用。用户不要时直接关闭,不保存。`Camera.close` 会清除所有预览,关闭前先处理完保存和查看。连拍多张时逐张拍摄,用户全部保留则用 saveAllPhotos。

# 录制视频
```xml
<Camera.startRecording durationSeconds="10"/>
```
记住返回的 recordingID。用 stopRecording 停止后询问:保留用 saveVideo,丢弃用 ignoreVideo。录制期间不能拍照,否则失败。

# 跟随或观察用户
openVision 在不打开拍照窗口的情况下运行后台感知用于跟随;任务结束时用 closeVision 关闭。拍照和录像与它互相独立。
