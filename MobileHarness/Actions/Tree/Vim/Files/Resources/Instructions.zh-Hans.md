<!-- path: Vim.Files -->
# 浏览工作区
工作区目录就是完整的文件系统，路径相对于其根目录。列出目录或展开目录树：
```xml
<Vim.Files.showTree depth="2"/>
```
结构性修改需要 context 或上次目录结果中的当前 treeRevision；报告 staleTree 时重新列出。
```xml
<Vim.Files.createDirectory path="assets" treeRevision="{treeRevision}"/>
```
```xml
<Vim.Files.moveFile path="app.js" destination="assets/main.js" treeRevision="{treeRevision}"/>
```
移动后修正其他文件中的引用，例如在每个受影响的缓冲区中使用 `:%s`。入口文件不能删除。

# 跨文件查找
先搜索并等待匹配结果，再打开其中一项把光标放到该处：
```xml
<Vim.Files.findText query="{文本}"/>
```
```xml
<Vim.Files.openMatch matchID="{matchID}"/>
```
按文件名查找时使用通配符：
```xml
<Vim.Files.findText query="game*.js" type="filename"/>
```

# 阅读代码
需要看较大范围时直接读取，不要靠移动光标逐页翻看。文件 revision 不变时结果一直有效，每个区域读一次即可开始修改：
```xml
<Vim.Files.viewLines path="game.js" line="1" count="200"/>
```

字面替换时，将本次读取的 reference 和唯一原文传给 replaceText。原文不含显示用的行号。
