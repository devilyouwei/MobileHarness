<!-- path: Avatar -->
# 呈现一轮对话
回复字幕先开启当前回复轮次，再追加文本：
```xml
<Avatar.beginReplyTurn/>
<Avatar.print text="{replyText}"/>
```
用户语音识别使用 setTranscript，空字符串可清空；识别结束后调用 finishTranscript。回复字幕与识别转写使用不同槽位，可通过 Avatar.conversation 区分。原生端点拒绝过期来源或序列更新时，不要虚构轮次标识绕过拒绝。

# 协调反馈
moveEyes 调整归一化视线；setVoiceState 只改变视觉指示，实际监听与播放由 Speech 负责。playCue、vibrate 提供有限反馈，不证明业务任务成功；面部表情使用 Expression。字幕和指示应与真实任务结果一致，不要提前宣布成功。
