<!-- path: Editor -->
# 打开编辑工作区
用 Editor.searchWorkspaces 查找项目，使用实际 ID 调用 Editor.openWorkspace。新建项目时提供标题和相对入口路径：
```xml
<Editor.createWorkspace title="示例" entry="main.swift"/>
<load path="Editor.Files"/>
```
用 Files 查询源码。查看工作区时其他参与方可以继续编辑。遇到占用或版本冲突后先核对当前版本。

# 保存与发布
Editor.saveWorkspace 可直接保存普通源码。成组编辑前可调用 Editor.createSavepoint，并用返回值比较或恢复。可预览的作品经 Editor.renderWorkspace 验证后再调用 Editor.publishWorkspace。Editor.closeWorkspace 释放编辑会话；卸载仅改变能力可见性。
