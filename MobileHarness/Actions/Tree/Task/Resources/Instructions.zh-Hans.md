<!-- path: Task -->
# 跟踪多步目标
先读 Task.current。用 [[Task.begin]] 传入目标，有未完成任务时带上 previousSummary。通过对应能力完成实际工作，再 [[Task.finish]] 并复查 Task.current。任务登记本身不执行业务。
