<!-- path: Avatar -->
# Show a spoken reply as captions
Begin the reply turn, then print the text; keep reply captions out of the transcript slot:
```xml
<Avatar.beginReplyTurn/>
<Avatar.print text="{replyText}"/>
```
For recognized user speech use setTranscript while listening (empty text clears it), then finishTranscript when recognition is final. Never fabricate a turn identity to get past a rejected update.

# Give feedback
moveEyes looks toward something, setVoiceState only changes the indicator (Speech owns real listening and playback), and playCue or vibrate give brief feedback. Feedback is not proof a task succeeded; show success only after the real result. Load Expression for facial emotion.
