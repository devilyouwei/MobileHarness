<!-- path: Artifacts -->
# 选择工作区与草稿
未知 ID 时先查找工作区：
```xml
<Artifacts.searchWorkspaces query="{query}"/>
```
使用结果中的真实 workspaceID。open 用于展示工作区，start 开始编辑会话，resume 恢复可继续的内容。根据用户任务与实际结果选择，不要认为打开窗口就已经建立可编辑草稿。
```xml
<Artifacts.start workspaceID="{workspaceID}"/>
```
收到成功回执后，加载文件节点进行查找与编辑：
```xml
<load path="Artifacts.Files"/>
```
文件操作共享这份草稿与编辑上下文。工作区不存在或会话忙时，根据真实失败处理，不要虚构另一个 ID。

# 验证与发布
风险较高的一组编辑前可创建 savepoint，保留返回的标识供 diff 或 restore 使用。文件变化可能使旧渲染失效。先渲染最新完整草稿，等待诊断并检查预览，再发布：
```xml
<Artifacts.render/>
```
验证通过后，另一次调用：
```xml
<Artifacts.publish summary="{summary}"/>
```
准确说明失败并保留已完成内容。rename/describe 修改工作区元数据。unload 只改变能力可见性，不会丢弃草稿、关闭窗口或撤销发布。
