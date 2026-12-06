<!-- path:  -->
# 发现与加载能力
先从子节点简介选择 App。加载改变下一次请求可见的上下文，加载后先查看新展开的 Actions、States 和子节点。更深节点或单个成员使用完整点分路径。
```xml
<load path="Artifacts"/>
```
查看子节点简介后，再调用：
```xml
<load path="Artifacts.Files"/>
```
只使用声明中公开的 XML 属性。自闭标签调用普通 Action；只有声明支持成对调用时才使用开闭标签。属性中的 `&`、`"` 等字符分别写成 `&amp;`、`&quot;`。指南中的 `{name}` 是占位符，必须替换为用户实际输入或观测结果。

# 协调执行与保留上下文
定时 wait 延迟当前执行来源；空的成对 wait 等待此前任务完成；成对标签包裹的任务会在结束时汇合。这些形式不意味着业务一定成功。
```xml
<wait time="1"/>
<wait></wait>
```
用 set 将短字符串存入 GlobalState。下次请求会显示更新后的字典。用 unset 删除对应的键。
```xml
<set key="selectedMedia" value="{mediaID}"/>
```
之后不再需要该值时：
```xml
<unset key="selectedMedia"/>
```
使用接收方的实际标识向另一个 Agent 发送消息。成功回执只表示消息已送达：
```xml
<send agent_id="{Agent 标识}" text="{消息内容}"/>
```
unload 释放对指定路径的加载。传入 recursive="true" 会一并释放该路径下独立加载的后代。默认情况下，独立加载的子节点和由其他加载路径提供的成员仍然可见。关闭窗口或断开设备请调用所属 App 的相应操作。优先使用语义 Action，再考虑通用 GUI 输入；根据回执和当前 State 判断结果。
