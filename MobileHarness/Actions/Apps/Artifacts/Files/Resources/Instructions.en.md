<!-- path: Artifacts.Files -->
# Read before changing a file
Use list/search in the draft selected through Artifacts.start or Artifacts.resume. Read the relevant file first:
```xml
<Artifacts.Files.read path="{path}"/>
```
Wait for the read result. Keep its reference and version; a reference belongs to that file and observed range. To replace text, copy exact oldText from that read and require one unambiguous match:
```xml
<Artifacts.Files.replace path="{path}" reference="{reference}" oldText="{oldText}" newText="{newText}"/>
```
Use edit for an instruction-driven change; provide the fresh reference for a range edit. Reread after a stale-reference or conflict failure, then reassess rather than repeating the same mutation blindly.

# Finish the workspace task
move changes a path; removeTree removes a path tree. Do not delete more than the user's requested scope. References can become invalid after file changes. Render, preview and publish belong to the Artifacts parent and use the same draft; this child does not create its own workspace or session. Removing capability visibility does not undo an edit.
