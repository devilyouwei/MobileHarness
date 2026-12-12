# Vim.Files

[Vim App](../README.md) · [Development guide](../../../AGENTS.md)

Vim.Files owns the workspace directory tree and cross-file search for Vim. It is declared by [VimFiles.swift](VimFiles.swift) and forwards every Action to the shared VimService, whose Files dispatch lives in [VimFileTree.swift](VimFileTree.swift). [VimFileSearch.swift](VimFileSearch.swift) implements bounded search. [Resources](Resources/) owns Vim.Files.xcstrings with `Files.`-prefixed keys and the bilingual guides.

## Tree model

The workspace root is `.`. Paths are workspace-relative POSIX paths whose components use ASCII letters, digits, `.`, `_` and `-` and do not start with a dot. Files must also pass the workspace file-name rule. The tree combines text files, binary files and directories reported by Storage, including empty directories.

Each session keeps a tree root, expanded directories, a selected path and `treeRevision`. The revision advances when the set of files or directories changes, including changes made by another client. Rows list directories before files, each in path order. Listings and tree pages hold up to 100 entries and 8 KiB; `next` is the last path of the page.

| Action | Behavior |
| --- | --- |
| listFiles | Direct children of a directory with kind and byte size. |
| showTree | Set the tree root, expand directories to `depth` levels (1–8, default 2) and return visible rows. |
| setDirectoryExpanded | Expand or collapse one directory. Requires the current `treeRevision`. |
| createFile | Create an empty text file. Parent directories appear with it. |
| createDirectory | Create a directory, which may stay empty. |
| moveFile | Move a text file. Open buffers and the entry follow the new path. The destination must not exist. |
| moveDirectory | Move a directory, its files and its empty subdirectories in one draft commit followed by one directory change. |
| deleteFile | Delete a text file and unload its buffer. The entry file is protected. |
| deleteTree | Delete a directory and everything below it, then remove the directory itself. Fails if it contains the entry. |
| findText | With `type: filename`, a case-insensitive glob (`*`, `?`) over file names (full paths when the glob holds `/`), optionally below a path, returning `files`, `total` and `next`. Otherwise literal search across text files, optionally below a path and case-insensitive. Returns match IDs, locations and 120-character excerpts; `after` is the offset of the next page. |
| openMatch | Open the match's file in the active window and move the cursor to it. |
| viewLines | Read up to 200 numbered lines (default 120; a larger `count` reads 200; at most 12 KiB, lines over 400 characters cut) of a text file, including unsaved buffer text, without moving the cursor or needing a reference. Returns `path`, `firstLine`, `lastLine`, `lineCount`, the file's `revision`, `reference`, `next` and `text`. |
| `replaceText(path,reference,oldText,newText)` | Replaces a unique literal within the visible source spans from that read. An empty new string deletes the match. The receipt gives the target path, changed ranges and resulting revision. |

Deleting or moving a file leaves its parent directory in place, as in a POSIX file system. Binary files are listed but cannot be moved or deleted through Vim. Directories that contain them cannot be moved or deleted either.

## Consistency

File changes commit through the shared draft at the generation the session read. Directory creation and removal go through `changeDirectories` after the file commit, so a removed directory no longer holds indexed files. A move or deletion interrupted between the two steps leaves the files committed and a directory that a later `deleteTree` or `createDirectory` can complete.

Match IDs record the file's buffer revision or a digest of its text. Opening a match after the file changed fails with `staleMatch`. Structural Actions with an outdated `treeRevision` fail with `staleTree`.

Read references belong to one session and file. The last 64 reads are retained in FIFO order. Source changes invalidate references for the changed file. A cursor reference or expired read returns staleReference. Missing and duplicate literals return notFound and ambiguousMatch. Replacement keeps the active window and adds one undo unit in the target buffer only when text changes.
