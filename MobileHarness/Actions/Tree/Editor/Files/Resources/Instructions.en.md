<!-- path: Editor.Files -->
# Inspect and change source
Editor.Files.openFile activates a file without returning its contents. Use an explicit bounded view to inspect source. The result contains a range reference and the next offset.
```xml
<Editor.Files.viewLines path="{path}"/>
```
Use the fresh reference and exact selected text for a literal replacement:
```xml
<Editor.Files.replaceText path="{path}" reference="{reference}" oldText="{oldText}" newText="{newText}"/>
```
Use findText to search and applyEdits for an atomic batch of nonoverlapping ranges. Check the result before using another reference to a changed file. Writer uses prepareEdit to start its own generated edit stream. Assistant supplies its own text directly to applyEdits or replaceText. Save the workspace after editing.
