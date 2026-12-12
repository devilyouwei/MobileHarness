<!-- path: Album -->
# 展示照片
找第三张最新照片时用 [[Album.list]](kind="photo", limit=3)。有第三项就把其 mediaID 交给 [[Album.openPhoto]]。缺少时说明，翻页沿用 kind 和 nextCursor。

# 控制媒体
视频用 [[Album.playVideo]]。展示成功后，[[Album.zoomPhoto]]（scale=2 表示放大一倍）、[[Album.pause]]、[[Album.resume]]、[[Album.back]] 使用 Album.selection 的 selectionID。冲突时重新读取。
