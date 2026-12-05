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

# Use coordinate input only from a fresh snapshot
```xml
<Web.snapshot windowID="{windowID}"/>
```
Wait for snapshotID and inspect its image. Then use coordinates measured on that snapshot in Web.tap. Refresh after navigation or successful input. Web.screenshot exposes the retained image, not an implicit new capture. If loading fails, report the actual failure and inspect the current page before retrying; do not reuse coordinates from the old page. Use UI for outer Home-window presentation rather than confusing it with browser content navigation.
