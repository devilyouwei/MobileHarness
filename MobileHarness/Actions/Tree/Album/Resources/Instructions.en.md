<!-- path: Album -->
# Show a photo or play a video
For "open the third most recent photo", list enough items and wait for the result. If there are fewer than three, say so; otherwise take the real mediaID of the third:
```xml
<Album.list kind="photo" limit="3"/>
```
```xml
<Album.openPhoto mediaID="{mediaID}"/>
```
Use playVideo for a video. Report that something is showing only after the call succeeds; Album.selection tells grid, photo or video apart.

# Browse and zoom
Pass nextCursor back as cursor with the same kind to continue. Zoom the open photo with zoomPhoto (for "twice as large", scale 2); back returns to the grid. Search by meaning, keyword or date is not available, so do not promise it. A deleted item needs a fresh list.
