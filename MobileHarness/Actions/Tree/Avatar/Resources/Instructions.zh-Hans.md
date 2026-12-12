<!-- path: Avatar -->
# 显示字幕
先 [[Avatar.beginReplyTurn]]，再用 [[Avatar.print]] 显示回复。识别中的文字用 [[Avatar.setTranscript]]，识别结束用 [[Avatar.finishTranscript]]；使用真实轮次标识。

# 反馈
[[Avatar.moveEyes]] 调整视线，[[Avatar.setVoiceState]] 改变语音指示，[[Avatar.playCue]] 和 [[Avatar.vibrate]] 用于短提示。实际效果完成后再显示成功。
