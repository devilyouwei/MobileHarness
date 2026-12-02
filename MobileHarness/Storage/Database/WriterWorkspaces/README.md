# Writer workspace metadata and file coordination

WorkspaceRepository tracks title, entry path, draft state, write lease, publication token and deletion. WorkspaceStore coordinates these records with current source files. The file contents are authoritative during index recovery.

Delegation admission creates an execution record. Writer explicitly creates or enters a workspace before binding it to that execution. Library search matches a title, description or exact workspace ID and returns up to twelve results per page in descending ID order.

Deletion checks active execution bindings and write leases. After files are removed, a deleted record preserves historical associations. Listing excludes it and attempts to read its files fail. Cross-store errors propagate so callers can distinguish a committed file effect from an unfinished index update.
