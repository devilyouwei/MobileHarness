<!-- path: UI -->
# Identify the Home window
Use a content App's semantic Action first. For generic window presentation, read UI.windows and select the live windowID by its App/content and current state, not by list position. For example, enlarge that containing window:
```xml
<UI.maximize windowID="{windowID}"/>
```
This changes the outer window; content zoom is a separate operation. resize uses scene points. Native navigation pages are not a model-control surface.

# Observe, interact and verify
When no semantic operation exists, capture the selected window:
```xml
<UI.snapshot windowID="{windowID}"/>
```
Wait for the returned snapshotID and component inventory. Use a componentID and supported operation from the same capture:
```xml
<UI.operate snapshotID="{snapshotID}" componentID="{componentID}" operation="activate"/>
```
For scrolling inside a Web page, use Web.navigate with the Web windowID and command down to read farther down, or up to read earlier content. A web_snapshot_ ID identifies the Web viewport.

Use tap/swipe only with coordinates from that snapshot. Refresh after a surface change or successful input; stale snapshots are not a basis for retrying an old click. Inspect the next visible or business State to verify the result. UI.screenshots supplies images separately from text.

# Finish presentation
Closing a window differs from minimizing or unloading a capability. Respect the requested lifetime. showToast returns an ID; dismissToast uses that ID and cannot dismiss an expired/replaced notice. A toast is feedback, not proof that the underlying business operation succeeded.
