<!-- path: UI -->
# Arrange windows
Use a content App's own Action when one exists. For window layout, read UI.windows and pick the live windowID by its content and state, not by list position:
```xml
<UI.window windowID="{windowID}" command="maximize"/>
```
This changes the outer window; content zoom is separate. Close a window only when the user asks.

# Operate a screen that has no semantic Action
Capture the window, wait for the snapshotID and its components, and prefer a listed component:
```xml
<UI.snapshot windowID="{windowID}"/>
```
```xml
<UI.operate snapshotID="{snapshotID}" componentID="{componentID}" operation="activate"/>
```
Use tap or swipe only with coordinates measured on that snapshot. After any change, take a new snapshot before the next input and verify the result from it or from the App's State. Never replay old coordinates. To scroll a Web page, use Web.navigate instead of swipe.
