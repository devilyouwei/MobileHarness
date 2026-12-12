<!-- path: Vim.Files -->
# Explore the directory
Paths are workspace-relative. Use [[Vim.Files.listFiles]] for one directory or [[Vim.Files.showTree]](depth=2) for its hierarchy.

# Change the tree
[[Vim.Files.createFile]], [[Vim.Files.createDirectory]], [[Vim.Files.moveFile]], [[Vim.Files.moveDirectory]], [[Vim.Files.deleteFile]] and [[Vim.Files.deleteTree]] need the current treeRevision. On staleTree, [[Vim.Files.listFiles]] again. Fix references after moves. Protect the entry file.

# Locate a match
[[Vim.Files.findText]] searches content, or filenames with type=filename and a glob such as game*.js. Pass a returned matchID to [[Vim.Files.openMatch]] to position the cursor.

# Read and replace a fragment
Use [[Vim.Files.viewLines]](path="game.js", line=1, count=40) for a range. For [[Vim.Files.replaceText]] use the target file’s read reference and the shortest unique oldText within that range, without line labels. Both oldText and newText are literal and may span lines. Read again after the revision changes.
