<!-- path: Speech -->
# 设置语音输出策略
修改策略前先读取 `Speech.speaking`。关闭语音输出会进入静默模式，同时保持监听。可选唤醒条件仅在 speaking 关闭时有效：
```xml
<Speech.setSpeaking enabled="false" wakeCondition="{唤醒条件}"/>
```
启用语音输出以退出静默模式：
```xml
<Speech.setSpeaking enabled="true"/>
```
再次读取 `Speech.speaking`，确认已保存的策略。此策略不会启动或停止麦克风监听；监听需要调用对应的显式 Action。

# 根据用户明确意图监听
用户希望说话时开始监听，要求停止时停止：
```xml
<Speech.setListening enabled="true"/>
```
用 `<Speech.setListening enabled="false"/>` 关闭聆听。读取 `Speech.listening` 检查已应用的策略。
