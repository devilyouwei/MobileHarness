<!-- path: Editor -->
# 开始或继续项目
创建前先搜索,以便继续已有作品而不是重复创建:
```xml
<Editor.searchWorkspaces query="{关键词}"/>
```
用 workspace ID 打开匹配项,或提供标题和入口文件新建,然后加载文件工具:
```xml
<Editor.createWorkspace title="示例" entry="main.swift"/>
<load path="Editor.Files"/>
```
操作报告占用或版本过期时,先重新读取当前状态再重试。

# 修改、检查与交付
有风险的成组编辑前先创建 savepoint,结果不对时比较或恢复。编辑后保存。可渲染的作品先渲染,读取诊断与可见页面,修复问题后再用简短摘要发布。完成后关闭工作区。仅在用户明确要求时删除作品。
