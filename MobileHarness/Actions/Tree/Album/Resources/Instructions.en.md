<!-- path: Album -->
# Show a photo
For the third newest photo, list three. Wait for the result. If item three is missing, say so. Otherwise use its mediaID.
```xml
<Album.list kind="photo" limit="3"/>
```
```xml
<Album.openPhoto mediaID="{mediaID}"/>
```
Use playVideo for videos. Confirm display after success. Page with nextCursor and the same kind.

# Control the selection
Read Album.selection. Pass its selectionID to zoomPhoto (scale 2 doubles size), pause, resume or back. Reread on conflict.
