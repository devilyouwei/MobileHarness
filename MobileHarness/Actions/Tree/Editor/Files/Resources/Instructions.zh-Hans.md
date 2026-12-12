<!-- path: Editor.Files -->
# 定位并编辑源码
[[Editor.Files.findText]] 定位代码，[[Editor.Files.viewLines]] 读取后再 [[Editor.Files.replaceText]]，传入返回的 reference 和唯一原文。内容变化后重新读取。多处不重叠改动用 [[Editor.Files.applyEdits]]。

# 管理文件
[[Editor.Files.createFile]] 可带文件内容。[[Editor.Files.moveFile]] 或 [[Editor.Files.deleteFile]] 前先读受影响的文件。入口文件不能删除。
