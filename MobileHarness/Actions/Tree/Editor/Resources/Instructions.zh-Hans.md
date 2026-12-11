<!-- path: Editor -->
# 开始或继续项目
workspaceCatalog 状态列出最新作品，并给出作品总数和页码信息。没有目标时再搜索,以便继续已有作品而不是重复创建,然后在同一结果中换页:
```xml
<Editor.searchWorkspaceCatalog query="{关键词}" order="openedAtDesc" type="html"/>
```
```xml
<Editor.pageWorkspaceCatalog number="2"/>
```
用 workspace ID 继续匹配项,或提供标题和入口文件新建,然后加载文件工具:
```xml
<Editor.createWorkspace title="示例" entry="main.swift"/>
<load path="Editor.Files"/>
```
操作报告占用或版本过期时,先重新读取当前状态再重试。

# 修改与交付
有风险的成组编辑前先创建 savepoint,结果不对时比较或恢复。编辑后保存。可渲染的作品先在 Web 窗口渲染,修复报告的问题后再用简短摘要发布。离开工作区会保留其窗口,完成后也可以关闭。仅在用户明确要求时删除作品。
