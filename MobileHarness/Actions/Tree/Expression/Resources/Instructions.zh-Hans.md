<!-- path: Expression -->
# 表达情绪
短暂反应用 express,结束后会恢复基础表情。需要持续的情绪用 setExpression,用完清除:
```xml
<Expression.express emotion="smile"/>
```
要在其他工作进行时保持情绪,用成对调用包住这些工作,结束后自动恢复:
```xml
<Expression.express emotion="thinking">
  <wait time="1"/>
</Expression.express>
```
嵌套调用会覆盖外层,结束后外层恢复。clear 仅对 setExpression 有效。

# 加载与等待指示
setLoading 和 setReplyWaiting 只表示进度而非完成。要与真实任务进度配合,任务结束后关闭。读 Expression.current 可查看基础、有效和覆盖状态。
