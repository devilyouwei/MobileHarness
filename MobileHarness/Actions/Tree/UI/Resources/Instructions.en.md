<!-- path: UI -->
# Arrange windows
Read UI.windows and choose the live windowID by content. [[UI.window]](windowID=windowID, command="maximize") changes the outer window. Close only when asked.

# Interact with a screen
Prefer the content App’s semantic operation. Otherwise [[UI.snapshot]], then [[UI.operate]] using its snapshotID and a listed componentID. Use tap/swipe coordinates measured on that snapshot only. Capture a fresh snapshot after each change.
