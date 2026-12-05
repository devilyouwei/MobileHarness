<!-- path: Avatar -->
# Present a conversational turn
For reply captions, begin the current reply turn before appending text:
```xml
<Avatar.beginReplyTurn/>
<Avatar.print text="{replyText}"/>
```
Use setTranscript for recognized user speech, including an empty string to clear it, then finishTranscript when recognition is final. Do not mix reply captions with the transcript slot. Avatar.conversation helps distinguish the two. Native endpoints reject stale producers or sequence updates; do not bypass that rejection with a fabricated turn identity.

# Coordinate feedback
moveEyes changes normalized gaze. setVoiceState changes a visual indicator only: Speech owns actual listening/playback. playCue and vibrate provide finite feedback, not evidence that a business task succeeded. Load Expression for facial effects. Keep captions and indicators consistent with the real task result rather than announcing success early.
