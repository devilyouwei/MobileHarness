<!-- path: Editor -->
# Start or continue a project
The workspaceCatalog State shows the newest works with the total count and page numbers. Search when it lacks the target, so existing work continues instead of being duplicated, then move between pages of the same results:
```xml
<Editor.searchWorkspaceCatalog query="{keyword}" order="openedAtDesc" type="html"/>
```
```xml
<Editor.pageWorkspaceCatalog number="2"/>
```
Resume a match with its workspace ID, or create a new one with a title and entry file, then load the file tools:
```xml
<Editor.createWorkspace title="Example" entry="main.swift"/>
<load path="Editor.Files"/>
```
If an operation reports busy or stale, re-read the current state before retrying.

# Change and deliver
Create a savepoint before a risky group of edits; compare or restore it if the result is wrong. Save after editing. Render a renderable work in its Web window and fix reported problems before publishing with a short summary. Leave the workspace to keep its windows open, or close it when finished. Delete a work only on explicit request.
