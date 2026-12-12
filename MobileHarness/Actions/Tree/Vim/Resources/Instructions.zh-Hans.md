<!-- path: Vim -->
# 打开工作区
用 splitWindow(path?, line?) 对照。当前 tab 全部分屏可见，光标编辑作用于活动窗口。
新建工作区，或继续 Editor 目录中找到的作品，然后读取当前视图：
```xml
<Vim.createWorkspace title="示例" entry="index.html"/>
```
```xml
<Vim.inspect/>
```
context 给出模式、光标、带行号的正文、tree、treeRevision 和 reference。编辑使用最新 reference，遇到 staleReference 时重新 inspect。

# 移动与编辑
先用搜索或行号移动，再用 keys 修改文本。每次 keys 调用必须以 Normal 或 Visual 模式结束：
```xml
<Vim.keys reference="{reference}" keys="/oldName&lt;CR&gt;ciwnewName&lt;Esc&gt;"/>
```
行范围和整个缓冲区的修改用 ex，视口外的行同样生效：
```xml
<Vim.ex reference="{reference}" command="%s/oldName/newName/g"/>
```
包含 `<` 的源码（例如 HTML）用 insert 插入，文本按字面写入：
```xml
<Vim.insert reference="{reference}" entry="o" text="{源码}"/>
```
`u` 撤销，`.` 重复上一次修改。用 `"_d` 删除而不覆盖无名寄存器。

像 Vim 一样失败的命令（例如搜索不到模式）会返回 `outcome="error"` 和 Vim 的提示，且不改动任何内容。这是结果而不是执行失败：读提示，调整模式或命令后继续。

# 文件、缓冲区与窗口
用 openBuffer 在当前窗口打开其他文件，或在 ex 中使用 `:e path`、`:sp path`、`:tabnew path`。不存在的路径会成为空文件。加载 Vim.Files 以创建、移动、删除或搜索文件。

# 检查与交付
有风险的编辑前先创建 savepoint。用 `:w` 或 saveWorkspace 写入。可渲染的作品先在 Web 窗口渲染，修复报告的问题后用简短摘要发布：
```xml
<Vim.publishWorkspace summary="{摘要}"/>
```
