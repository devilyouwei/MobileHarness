<!-- path: UI -->
# 排列窗口
从 UI.windows 按内容确定真实 windowID。[[UI.window]](windowID=windowID, command="maximize") 调整外层窗口。只在用户要求时关闭。

# 操作界面
优先使用内容 App 的业务操作。否则先 [[UI.snapshot]]，再以本次 snapshotID 和组件 componentID 调用 [[UI.operate]]。点击或滑动坐标从本次截图测量，每次变化后重新截图。
