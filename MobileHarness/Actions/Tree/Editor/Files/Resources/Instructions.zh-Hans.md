<!-- path: Editor.Files -->
# 先读后改
不要凭记忆编辑。先查看范围,再用最新引用编辑:
```xml
<Editor.Files.viewLines path="{path}"/>
```
```xml
<Editor.Files.replaceText path="{path}" reference="{reference}" oldText="{oldText}" newText="{newText}"/>
```
findText 用于跨文件定位代码。多处互不重叠的修改用 applyEdits 一次提交。文件变化后先重新查看再使用新引用。Writer 通过 prepareEdit 生成内容;Assistant 自己提供文本。编辑完成后保存工作区。

# 创建、移动与删除
创建文件时带上内容;移动和删除只能在读取所有受影响文件之后进行。入口文件不能删除。
