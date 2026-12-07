<!-- path: Task -->
# 跟踪多步骤目标
先读 Task.current。用简明的目标开始;已有未完成任务时,把它的摘要作为 previousSummary 传入:
```xml
<Task.begin goal="{goal}" previousSummary="{上一任务摘要}"/>
```
用其他 App 完成实际工作,再用简短结果结束,并重读 Task.current 确认:
```xml
<Task.finish summary="{completion summary}"/>
```
begin 和 finish 只记录生命周期,不执行工作;进度展示不代表已完成。
