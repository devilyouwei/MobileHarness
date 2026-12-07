<!-- path: Web -->
# Open and read the intended page
Open a URL, then wait for its returned windowID:
```xml
<Web.browse url="{url}"/>
```
Retain that actual identity for later calls, especially with several browser windows. Inspect the same window before deciding what to do:
```xml
<Web.inspect windowID="{windowID}"/>
```
Use Web.pages to disambiguate windows. Browsing an existing window or navigating changes its content, so verify the destination from the next observation rather than assuming a clicked link succeeded.

# Scroll the document
To see content farther down the page (a finger swipe up), use the windowID from Web.screenshot or the last Web receipt:
```xml
<Web.navigate windowID="{windowID}" command="down"/>
```
Use up for earlier content, or top/bottom for an edge. Scrolling needs only the windowID and command. Check scroll.deltaY and scroll.atBoundary before scrolling again. Call Web.snapshot on the same window for updated pixels.

# Use coordinate input only from a fresh snapshot
```xml
<Web.snapshot windowID="{windowID}"/>
```
Wait for snapshotID and inspect its image. Then use coordinates measured on that snapshot in Web.tap. Refresh after navigation or successful input. Web.screenshot exposes the retained image, not an implicit new capture. If loading fails, report the actual failure and inspect the current page before retrying; do not reuse coordinates from the old page. Use UI for outer Home-window presentation rather than confusing it with browser content navigation.
