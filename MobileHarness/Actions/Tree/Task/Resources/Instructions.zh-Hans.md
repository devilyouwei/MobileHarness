<!-- path: Task -->
# 跟踪前台目标
修改当前目标前先读取 `Task.current`。使用简洁描述开始一个目标：
```xml
<Task.begin goal="{目标}"/>
```
如果 `Task.current` 中已有未完成任务，先总结前一个任务，并在开始新任务时通过 `previousSummary` 提供该总结：
```xml
<Task.begin goal="{新目标}" previousSummary="{前一个任务的总结}"/>
```
根据 Action 回执并重新读取 `Task.current`，确认新任务已成为当前任务。任务状态也会驱动进度呈现；不能仅凭界面显示就声称任务已完成。

目标完成后，提供简洁的结果总结：
```xml
<Task.finish summary="{完成总结}"/>
```
等待回执并检查 `Task.current`，再确认任务生命周期已经结束。开始或结束跟踪任务本身不会执行其底层工作。
