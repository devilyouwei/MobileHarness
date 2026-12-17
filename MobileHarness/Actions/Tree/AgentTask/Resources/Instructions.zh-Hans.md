<!-- path: AgentTask -->
# 跟踪自己的任务
用 [[AgentTask.update]] 登记自己承担的多步任务并追加修订。单纯转交无需登记。每轮决策前和修改后核对 AgentTask.list 中自己的要求，以最新修订为准。确认全部完成并汇报后用 [[AgentTask.finish]]。明确放弃任务才用 [[AgentTask.cancel]]。通过 send 请求其他 Agent 停止。回复被打断时保留任务。
