<!-- path: Vim.Files -->
# 查看目录
路径相对于工作区。用 [[Vim.Files.listFiles]] 查看目录，用 [[Vim.Files.showTree]](depth=2) 查看层级。

# 更改目录
[[Vim.Files.createFile]]、[[Vim.Files.createDirectory]]、[[Vim.Files.moveFile]]、[[Vim.Files.moveDirectory]]、[[Vim.Files.deleteFile]] 和 [[Vim.Files.deleteTree]] 使用当前 treeRevision。遇 staleTree 重新 [[Vim.Files.listFiles]]。移动后修正引用，保护入口文件。

# 定位匹配
[[Vim.Files.findText]] 搜索内容，按文件名搜索用 type=filename 和 game*.js 等模式。把结果的 matchID 传给 [[Vim.Files.openMatch]] 定位光标。

# 读取并替换片段
用 [[Vim.Files.viewLines]](path="game.js", line=1, count=40) 读取区间。[[Vim.Files.replaceText]] 使用目标文件读取回执的 reference，以及区间内最短的唯一 oldText，省略行号。oldText 和 newText 均为字面文本，可跨行；版本变化后重新读取。
