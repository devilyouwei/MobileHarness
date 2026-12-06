<!-- path: Artifacts.Files -->
# 修改前先读取文件
在 Artifacts.start 或 Artifacts.resume 选定的草稿中使用 list/search 查找文件，然后读取相关内容：
```xml
<Artifacts.Files.read path="{path}"/>
```
等待结果，保留 reference 和版本；引用属于该文件及已观测范围。替换文本时从读取结果复制准确的 oldText，要求只有一个明确匹配：
```xml
<Artifacts.Files.replace path="{path}" reference="{reference}" oldText="{oldText}" newText="{newText}"/>
```
按修改指令编辑时使用 edit；范围编辑应带上新鲜引用。引用失效或发生冲突后先重读并重新判断，不要盲目重复同一次修改。

# 完成工作区任务
move 改变路径，removeTree 删除路径树；删除范围不得超出用户请求。文件变化可能使旧引用失效。渲染、预览、发布属于 Artifacts 父节点并使用同一草稿；本节点不创建独立工作区或会话。卸载能力不会撤销编辑。
