<!-- path: Speech -->
# 安静模式与聆听
用户要求不要说话时关闭 speaking,聆听保持开启。可选的唤醒条件只能与 enabled="false" 同用:
```xml
<Speech.setSpeaking enabled="false" wakeCondition="{唤醒条件}"/>
```
用户要求恢复说话时再开启,读取 Speech.speaking 确认。麦克风聆听是独立的:用户想说话时才开启,说停止时关闭,并读 Speech.listening 确认:
```xml
<Speech.setListening enabled="true"/>
```
