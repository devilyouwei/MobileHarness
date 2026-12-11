<!-- path: Album -->
# 展示照片
要看最新的第三张照片，先列出三张。等结果返回；不足三张就说明，否则使用第三项的 mediaID。
```xml
<Album.list kind="photo" limit="3"/>
```
```xml
<Album.openPhoto mediaID="{mediaID}"/>
```
视频用 playVideo。成功后再确认展示。翻页用 nextCursor，保持 kind 不变。

# 操作选中项
读取 Album.selection，将 selectionID 传给 zoomPhoto（scale 2 为两倍）、pause、resume 或 back。遇到冲突后重新读取。
