<!-- path: Editor.Files -->
# Find and edit source
Locate code with [[Editor.Files.findText]]. [[Editor.Files.viewLines]] before [[Editor.Files.replaceText]]: use the returned reference and a unique literal fragment. Reread after a change. Use [[Editor.Files.applyEdits]] for several non-overlapping changes.

# Manage files
[[Editor.Files.createFile]] can include content. Before [[Editor.Files.moveFile]] or [[Editor.Files.deleteFile]] read each affected file. The entry file cannot be deleted.
