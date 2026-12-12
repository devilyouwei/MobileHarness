<!-- path: Vim -->
# 查看会话
用 [[Vim.resumeWorkspace]] 或 [[Vim.createWorkspace]] 进入后 [[Vim.inspect]]，查看模式、带行号的分屏、目录版本和光标引用。

# 光标编辑
[[Vim.keys]] 使用当前光标 reference，结束时须为普通或可视模式。按键示例：/oldName<CR>ciwnewName<Esc>。[[Vim.ex]] 支持视口外的行范围，如 %s/oldName/newName/g。[[Vim.insert]] 写入字面源码。u 撤销，点号重复改动。遇编辑错误先读消息，再修正命令。

# 对照区域
[[Vim.openBuffer]] 切换文件，[[Vim.splitWindow]] 可传 path 和从 1 开始的 line，同时观察两个区域。光标编辑作用于活动分屏，切换用 [[Vim.focusWindow]]。

# 保存修复
高风险编辑前 [[Vim.createSavepoint]]，[[Vim.compareWithSavepoint]] 检查，[[Vim.restoreSavepoint]] 恢复，用 [[Vim.saveWorkspace]] 或 :w 保存。

# 发布
验证渲染效果后用 [[Vim.publishWorkspace]] 并附简短摘要。
