<!-- path: History -->
# 查找并阅读历史对话
先列出一页,选取真实 ID(不是位置或标题),再读取:
```xml
<History.list offset="0" limit="5"/>
```
```xml
<History.read id="{conversationID}" offset="0" limit="2"/>
```
长记录按返回的分页信息继续读取。依据已读内容回答,内容被截断时要说明。

# 归档、命名与删除
startNew 归档当前对话;summarize 为已归档对话生成标题。delete 前先与用户确认具体记录,未找到时不要换 ID 重试。clearLogs 清除请求日志,与删除对话不同。根据回执报告变更。
