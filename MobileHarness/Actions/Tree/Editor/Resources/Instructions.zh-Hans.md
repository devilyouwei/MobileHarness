<!-- path: Editor -->
# 查找工作区
先看 workspaceCatalog。可见页没有目标时用 [[Editor.searchWorkspaceCatalog]] 搜索标题或关键词，用 [[Editor.pageWorkspaceCatalog]](number=2) 翻到同一组结果的下一页。

# 进入工作区
用匹配的 ID 调用 [[Editor.resumeWorkspace]]。新作品用 [[Editor.createWorkspace]] 传入标题和入口文件。忙碌或状态过期时先核实当前选择。

# 保存改动
高风险编辑前 [[Editor.createSavepoint]]。用 [[Editor.compareWithSavepoint]] 检查或 [[Editor.restoreSavepoint]] 恢复，再 [[Editor.saveWorkspace]] 保存。

# 交付和退出
可渲染作品先在 Web 窗口验证，再 [[Editor.publishWorkspace]]。[[Editor.deselectWorkspace]] 保留窗口，[[Editor.closeWorkspace]] 关闭工作区。仅按明确要求删除。
