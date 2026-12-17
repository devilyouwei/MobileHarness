<!-- path:  -->
# 发现能力
需要查看说明和状态时，用 [[load]](path="Editor") 在下一轮查看成员，需要时再加载 Editor.Files。优先使用业务操作。

# 释放上下文
[[unload]] 默认释放一次显式加载。recursive=true 释放动态分支；窗口与设备连接由各自的操作管理。

# 记住一个值
所有智能体和会话共享 GlobalState。用 [[set]] 写入 selectedMedia 等共享键，用 [[unset]] 移除。不要存入私密信息。

# 委托
[[send]] 使用对方真实标识和用户要求。送达回执只确认已送达，完成情况由对方报告。
