<!-- path:  -->
# Discover capabilities
For documentation and State, use [[load]](path="Editor") and check the next prompt. Load Editor.Files separately if needed. Prefer a semantic action to screen input.

# Release context
[[unload]] normally releases one explicit load. Set recursive=true to release the dynamic branch. Windows and device connections have their own lifecycle.

# Remember a value
All agents and sessions share GlobalState. Use [[set]] for a shared key like selectedMedia and [[unset]] to remove it. Keep private data out.

# Delegate
[[send]] requires the actual peer identifier and the user’s request. A delivery receipt confirms delivery; completion comes from the peer.
