<!-- path: NexArm -->
# 按要求做动作
先读 `NexArm.connection`。未连接时加载 Settings.Bluetooth 完成连接后再回来。优先使用语义手势(nodHead、shakeHead、waveWrist、tiltWrist、lookAround、celebrate、dance),而不是直接控制电机:
```xml
<NexArm.nodHead cycles="1"/>
```
等待终态回执,逐个检查电机结果后再告诉用户机械臂已动作。部分成功、被拒绝或被取消都要如实说明。回复需要语音配合动作时,先发起手势,动作进行中同时说话。

# 精确移动单个电机
仅在没有合适手势时使用,例如"把底座向右转一点":
```xml
<NexArm.moveMotor motor="1" deltaDegrees="15"/>
```
`target` 与 `deltaDegrees` 只能给一个。位置未知或陈旧时不要猜测起始姿态,先用 `reset` 或 `resetMotor` 归位。任务结束时让机械臂归位,除非用户要求保持姿势。通过 `control` 进行的速度控制,任务结束时必须显式停止。

# 跟随用户
用户要求机械臂跟随时开启跟踪,用户不再需要或任务结束时关闭:
```xml
<NexArm.setTracking enabled="true"/>
```
`aim` 只更新跟踪目标。不要根据它、UI 指示或过期观测声称机械臂已到位。
