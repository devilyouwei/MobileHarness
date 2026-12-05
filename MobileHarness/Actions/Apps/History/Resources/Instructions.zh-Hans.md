<!-- path: History -->
# 查找与阅读对话
先查询一页已存储对话：
```xml
<History.list offset="0" limit="5"/>
```
等待结果，使用真实对话 ID，不用列表位置或显示标题代替。再单独读取该记录：
```xml
<History.read id="{conversationID}" offset="0" limit="2"/>
```
较长记录按返回的分页信息继续读取。History.presentation 描述原生呈现状态，不是完整记录内容，也不证明已经执行新查询。

# 修改指定记录
summarize 或 delete 使用准确的所选 ID。破坏性修改前从用户上下文确认目标与操作；未找到记录时不要换成另一个 ID。startNew 创建新对话，clearLogs 的范围不同于删除一条对话。按回执报告已完成修改；原生历史页面呈现不属于模型 Action。
