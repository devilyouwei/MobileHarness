<!-- path:  -->
# 发现能力
根据摘要选 App。[[load]](path="Editor") 后在下一轮查看成员，需要时再加载 Editor.Files。节点闲置收起后重新检查可见性。优先使用业务操作。

# 释放上下文
[[unload]] 默认释放一次显式加载。recursive=true 释放动态分支；窗口与设备连接由各自的操作管理。

# 记住一个值
用 [[set]] 将观察到的 mediaID 等短字符串存在 selectedMedia。下一轮看 GlobalState，用完通过 [[unset]] 移除。

# 委托
[[send]] 使用对方真实标识和用户要求。送达回执只确认已送达，完成情况由对方报告。
