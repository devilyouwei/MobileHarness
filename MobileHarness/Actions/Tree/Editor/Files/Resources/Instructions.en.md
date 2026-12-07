<!-- path: Editor.Files -->
# Read, then edit
Never edit from memory. View the range first, then edit with the fresh reference:
```xml
<Editor.Files.viewLines path="{path}"/>
```
```xml
<Editor.Files.replaceText path="{path}" reference="{reference}" oldText="{oldText}" newText="{newText}"/>
```
Use findText to locate code across files. Use applyEdits for several non-overlapping changes at once. After a file changes, view it again before using a new reference. Writer generates content through prepareEdit; Assistant supplies text itself. Save the workspace after editing.

# Create, move and delete
Create a file with its content, or move and delete only after reading every affected file. The entry file cannot be deleted.
