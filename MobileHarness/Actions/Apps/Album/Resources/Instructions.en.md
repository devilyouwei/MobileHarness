<!-- path: Album -->
# Find and open collected media
For a request such as “open the third most recent photo”, list enough photos first:
```xml
<Album.list kind="photo" limit="3"/>
```
Wait for the result. If it contains three items, take the third item's real mediaID; otherwise report that there are too few matches. Then make a separate call:
```xml
<Album.openPhoto mediaID="{mediaID}"/>
```
A known ID can be opened directly. For video use Album.playVideo. Either opens or focuses the Home album window and selects the item. Use Album.selection to distinguish the grid, a photo and video playback; a closed window returns null. Report presentation only after success.

# Continue browsing
Carry nextCursor into cursor with the same kind. Pause/resume control the selected video; back returns to the grid. These operations differ from resizing the containing window through UI. Missing/deleted media require a fresh query. Semantic, keyword and time filtering are not implemented; do not promise those searches.

Use the selected photo’s content zoom for a request such as “make this twice as large”. Read Album.selection.zoom for the applied scale.
```xml
<Album.zoomPhoto scale="2"/>
```
