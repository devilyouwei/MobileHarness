<!-- path: NexArm -->
# 执行手势
先看 NexArm.connection，离线时先在蓝牙设置连接。优先选 [[NexArm.nodHead]](cycles=1) 或 [[NexArm.waveWrist]] 等语义手势。配合说话时先启动动作。查看最终回执中各电机的结果，如实报告部分完成或拒绝。

# 精确移动
单轴可用 [[NexArm.moveMotor]](motor=1, deltaDegrees=15)。target 与 deltaDegrees 二选一。位置未知先 [[NexArm.resetMotor]] 或 [[NexArm.reset]]。除非要求保持姿态，结束时归位；用 [[NexArm.control]] 启动速度控制后显式停止。

# 跟随
按要求 [[NexArm.setTracking]] 开启跟随，结束时关闭。[[NexArm.aim]] 只更新目标，根据最新反馈核实实际位置。
