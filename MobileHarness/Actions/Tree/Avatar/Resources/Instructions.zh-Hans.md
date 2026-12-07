<!-- path: Avatar -->
# 用字幕展示语音回复
先开始回复轮次再输出文字;回复字幕不要写入转写位:
```xml
<Avatar.beginReplyTurn/>
<Avatar.print text="{replyText}"/>
```
用户语音识别结果在聆听时用 setTranscript(空文本清除),识别结束后用 finishTranscript。更新被拒绝时不要伪造轮次标识来绕过。

# 提供反馈
moveEyes 让视线看向某处,setVoiceState 只改变指示器(真实聆听与播放归 Speech),playCue 和 vibrate 提供简短反馈。反馈不代表任务成功;拿到真实结果后再展示成功。面部情绪请加载 Expression。
