<!-- path: Album -->
# 查找与打开已收录媒体
例如“打开最近第三张照片”，先查询足够的照片：
```xml
<Album.list kind="photo" limit="3"/>
```
等待结果；有三项时取第三项真实的 mediaID，不足三项就说明数量不足。再单独调用：
```xml
<Album.openPhoto mediaID="{mediaID}"/>
```
已有真实 ID 时可直接打开；视频使用 Album.playVideo。两者都会打开或聚焦 Home 相册窗口并选择该项。通过 Album.selection 区分网格、照片与视频播放状态；窗口关闭时为 null。成功后再报告已显示。

# 继续浏览
翻页时将 nextCursor 传入 cursor，并保持相同 kind。pause/resume 控制选中的视频，back 返回网格；这些操作与通过 UI 调整外层窗口大小不同。媒体缺失或已删除时重新查询。语义、关键词、时间筛选尚未实现，不要承诺这些搜索。

用户说“把这张照片放大到两倍”时，调用照片缩放，再从 Album.selection.zoom 读取实际倍率。
```xml
<Album.zoomPhoto scale="2"/>
```
