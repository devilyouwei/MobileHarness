<!-- path: Vim.Files -->
# Explore the workspace
The workspace directory is the whole file system. Paths are relative to its root. List a directory or expand the tree:
```xml
<Vim.Files.showTree depth="2"/>
```
Structural changes need the current treeRevision from context or the last tree result. If one reports staleTree, list again.
```xml
<Vim.Files.createDirectory path="assets" treeRevision="{treeRevision}"/>
```
```xml
<Vim.Files.moveFile path="app.js" destination="assets/main.js" treeRevision="{treeRevision}"/>
```
After a move, fix references in other files, for example with `:%s` in each affected buffer. The entry file cannot be deleted.

# Find across files
Search, wait for the matches, then open one to place the cursor on it:
```xml
<Vim.Files.findText query="{text}"/>
```
```xml
<Vim.Files.openMatch matchID="{matchID}"/>
```
To find a file by name, search with a glob:
```xml
<Vim.Files.findText query="game*.js" type="filename"/>
```

# Read code
Read larger ranges instead of paging the cursor view. Results stay valid while the file's revision is unchanged, so read each region once and edit:
```xml
<Vim.Files.viewLines path="game.js" line="1" count="200"/>
```

For a literal edit, pass this read reference and the shortest unique source fragment to replaceText. Omit the displayed line numbers.
