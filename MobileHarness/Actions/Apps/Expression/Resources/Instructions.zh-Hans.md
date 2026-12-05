<!-- path: Expression -->
# 选择临时或持久表情
setExpression 修改持久基础表情；express 短暂呈现覆盖表情并在完成后恢复。需要在一组任务执行期间保持表情时，使用声明支持的成对形式：
```xml
<Expression.express emotion="smile">
  <wait time="1"/>
</Expression.express>
```
嵌套 express 暂时覆盖外层，内层结束后恢复父级的有效表情。Expression.current 区分基础表情、有效覆盖与过渡状态。clear 只能通过基础表情操作使用，临时 express 不接受它。

# 完成与恢复
保持中的表情随 Action 生命周期结束，不随 load/unload 改变。取消会等待恢复完成；恢复失败仍应作为真实失败保留。请求等待与本地加载指示有各自标识和版本，不需要字幕。按实际任务进度协调指示，不要把指示本身视为任务完成。
