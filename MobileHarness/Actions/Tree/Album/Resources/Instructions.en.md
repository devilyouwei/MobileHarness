<!-- path: Album -->
# Show a photo
For the third newest photo use [[Album.list]](kind="photo", limit=3). If present pass its mediaID to [[Album.openPhoto]]. Report a missing third item; page with nextCursor and the same kind.

# Play and control media
Use [[Album.playVideo]] for video. After successful display use Album.selection.selectionID for [[Album.zoomPhoto]] (scale=2 doubles size), [[Album.pause]], [[Album.resume]] or [[Album.back]]. Refresh on conflict.
