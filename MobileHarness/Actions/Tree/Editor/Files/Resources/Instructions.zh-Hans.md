<!-- path: Editor.Files -->
# 查看和修改源码
Editor.Files.openFile 激活文件，成功时不返回正文。显式分页查看源码，结果包含范围引用与下页偏移：
```xml
<Editor.Files.viewLines path="{path}"/>
```
用有效引用和准确原文做精确替换：
```xml
<Editor.Files.replaceText path="{path}" reference="{reference}" oldText="{oldText}" newText="{newText}"/>
```
findText 用于搜索，applyEdits 成组应用互不重叠的修改。文件变化后重新查看所需范围。Writer 通过 prepareEdit 准备自己的生成流；Assistant 通过 applyEdits 或 replaceText 直接提交文本。修改完成后保存工作区。
