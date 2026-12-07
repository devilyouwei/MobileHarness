<!-- path: Editor -->
# Start or continue a project
Search before creating, so existing work is continued instead of duplicated:
```xml
<Editor.searchWorkspaces query="{keyword}"/>
```
Open a match with its workspace ID, or create a new one with a title and entry file, then load the file tools:
```xml
<Editor.createWorkspace title="Example" entry="main.swift"/>
<load path="Editor.Files"/>
```
If an operation reports busy or stale, re-read the current state before retrying.

# Change, check and deliver
Create a savepoint before a risky group of edits; compare or restore it if the result is wrong. Save after editing. For a renderable work, render, read the diagnostics and visible page, fix problems, and only then publish with a short summary. Close the workspace when finished. Delete a work only on explicit request.
