<!-- path: Camera -->
# 拍摄、查看与保存照片
先打开 Camera，等待可用预览和呈现状态：
```xml
<Camera.open/>
```
例如三秒倒计时，打开成功后再拍摄：
```xml
<Camera.takePhoto delaySeconds="3"/>
```
使用回执中的真实 previewID。通过 Camera.preview 查看图像，必要时用 loadPreviewImage 将已有拍摄结果载入该 State。预览是临时图片，不是已保存的相册项；用户要求保存时再调用：
```xml
<Camera.savePhoto previewID="{previewID}"/>
```
之后使用返回的 mediaID 操作 Album。unloadPreviewImage 将临时预览从模型可见选择中移除，不表示删除已保存照片。关闭 Camera 会清除预览图，因此关闭前完成用户要求的查看或保存。

# 录制与结束视频
configure 修改持续生效的拍摄偏好，单次倒计时覆盖只作用于该次拍摄。startRecording 返回录制标识，stopRecording、saveVideo、ignoreVideo 使用其真实 recordingID。停止或录制完成后再保存；开始录制的回执不代表视频已经保存。录像启动后立即返回；录像期间拍照会返回资源占用错误。Vision 操作管理独立感知分支，不能代替拍照或录像。
