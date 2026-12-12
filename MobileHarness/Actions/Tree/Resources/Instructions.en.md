<!-- path:  -->
# Discover capabilities
Choose an App from the summaries. [[load]](path="Editor") exposes its members on the next request; then load Editor.Files if needed. Recheck visibility after idle eviction. Prefer a semantic action to screen input.

# Release context
[[unload]] normally releases one explicit load. Set recursive=true to release the dynamic branch. Windows and device connections have their own lifecycle.

# Remember a value
[[set]] stores a short string, e.g. the observed mediaID under selectedMedia. Check the next GlobalState; [[unset]] removes a finished item.

# Delegate
[[send]] requires the actual peer identifier and the user’s request. A delivery receipt confirms delivery; completion comes from the peer.
