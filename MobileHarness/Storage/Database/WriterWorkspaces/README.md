# Writer workspace metadata and file coordination

WorkspaceRepository tracks title, entry path, draft state, write lease, publication token and deletion. WorkspaceStore coordinates these records with current source files. The file contents are authoritative during index recovery.

Delegation admission creates an execution record. Writer explicitly creates or enters a workspace before binding it to that execution. Library search matches a title, description or exact workspace ID and returns up to twelve results per page in descending ID order.

Deletion checks active execution bindings and write leases. After files are removed, a deleted record preserves historical associations. Listing excludes it and attempts to read its files fail. Cross-store errors propagate so callers can distinguish a committed file effect from an unfinished index update.

The workspace directory is a POSIX-like tree. Removing or moving a file leaves its parent directories in place. `directories` lists every directory below the workspace root, including empty ones, and `changeDirectories` creates directories and removes directory trees. A removed tree must not hold indexed files, so callers commit file removals first. Directories are not indexed; the directory listing is authoritative.

Editor can allocate a workspace directly using the same SQLite identity sequence as Writer. Saving a plain source project advances its revision without rendering. WorkspaceStore indexes binary assets alongside text by size and fingerprint. Source saves preserve those bytes and reject a text path that collides with a binary asset.
