<!-- path: Album -->
# 展示照片或播放视频
例如"打开倒数第三张照片":先列出足够多的项目并等待结果。不足三项时如实说明;否则取第三项真实的 mediaID:
```xml
<Album.list kind="photo" limit="3"/>
```
```xml
<Album.openPhoto mediaID="{mediaID}"/>
```
视频用 playVideo。调用成功后才能说已经展示;Album.selection 可区分网格、照片和视频。

# 浏览与缩放
继续翻页时把 nextCursor 作为 cursor 传回并保持 kind 不变。放大已打开的照片用 zoomPhoto("放大两倍"即 scale 2);back 返回网格。按语义、关键词或日期搜索尚未支持,不要承诺。已删除的项目需要重新 list。
