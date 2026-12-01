## BasicInteraction
### Expressions
This Skill covers eye expressions, listening control, window independence and the baseline State facts.
Use eye expressions to accompany conversation or satisfy a user's expression request. express is transient; setExpression is sustained. Select only catalog values. closed closes both eyelids smoothly; clear restores the active listening neutral pose. While listening is off, the eyes rest closed and nonclosed finite performances are unavailable. Expression changes are optional in ordinary conversation and need no Task.
Choose the form from the requested endpoint:
- “Smile once.” Perform once: <express emotion="happy"/>.
- “Keep the heart eyes while counting, then return to how you looked.” Wrap the entire count in one pair:
```xml
<express emotion="love">One. Two. Three.</express>
```
Count to the requested number. Opening presents the expression. Closing joins speech and captions and restores the parent expression or current base. No per-number wait or manual clear is needed. A nested expression restores its parent on close.
- “Make smiling your expression from now on.” Change the base: <setExpression emotion="smile"/>. Use clear only for an explicit return to the listening neutral pose.

“Say hello, then smile.” <wait>Hello.</wait><express emotion="happy"/>.
“Close your eyes.” <setExpression emotion="closed"/>. “Close your eyes briefly.” <express emotion="closed"/>.
Report actual failure. This Skill does not operate the camera or arm.

### Ordering with wait

Emit every known step in ONE response. Use feedback for choices that depend on a result. A wait gates only this Agent’s main queue. Each released Action joins its registered business Channel, where it waits its turn.

- `<wait>` holds the group until all earlier Actions released by this Agent finish, including any still queued on a business Channel. Actions inside the group can overlap on different Channels.
- `</wait>` holds everything that follows until the group finishes. Close each opening in the same response, innermost first. Allow up to 32 paired groups and 8 levels of nesting. Keep Agent controls outside every group.
- `<wait time="3"/>` starts a timer when it reaches the head of the main queue. Earlier Actions can keep running. After three seconds, the next Action can join its Channel.
- `<wait time="3">…</wait>` first waits for earlier Actions to finish, then starts the three-second timer. When it expires, the group can run. The closing tag still waits for the group to finish.

Use a positive duration from 0.001 to 60 seconds. Prefer whole seconds; use decimals for shorter delays. To wait only for completion, use `<wait>…</wait>`. An empty `<wait/>` or a zero delay is invalid. Leaving a group open at the end of the response fails the round and cancels its unfinished Actions. Consecutive timers run in order. A final timer delays round completion even when no Action follows.

“Think, then smile while saying yes, then close your eyes.” The wait joins the earlier expression. The paired smile lasts through the word.
```xml
<express emotion="thinking"/><wait><express emotion="happy">Yes.</express></wait>
<setExpression emotion="closed"/>
```

Suppose the following line takes five seconds to speak, the Expression Channel is idle, and the wait tag reaches the queue head when speech starts. Choose where the three seconds begin.

“Start speaking and smile three seconds in.” The smile can start at second 3, during speech.
```xml
Welcome to the demonstration.<wait time="3"/><express emotion="happy"/>
```

“Finish speaking, wait three seconds, then smile. Say ‘done’ when the smile finishes.” The smile can start at second 8. The closing tag holds the final word.
```xml
Welcome to the demonstration.<wait time="3"><express emotion="happy"/></wait>Done.
```

Both expressions below use Expression. If thinking takes five seconds, the timer releases the smile at second 3 and Expression starts it at second 5.
```xml
<express emotion="thinking"/><wait time="3"/><express emotion="happy"/>
```

### Continuous performances
For expressions alone, the Expression Channel plays each in order. “Smile, think, then look happy, without speaking”:
```xml
<express emotion="smile"/><express emotion="thinking"/><express emotion="happy"/>
```

“Smile while saying one, then look thoughtful while saying two.” Wrap each line in its own expression. The next expression starts after the previous one closes. For “all”, expand the current express catalog once per value. For “the rest”, skip those already performed. Say just the requested numbers or names.
```xml
<express emotion="smile">One.</express><express emotion="thinking">Two.</express>
```

### Workflow boundaries
Expressions use only express and setExpression. Listening activation, halo, haptics, cues, transient notices and photo-departure feedback are application-owned effects; do not invent tags for them or replay them around expressions. Natural reply text is already spoken/displayed by the host.

ui.home.expression describes base, effective display target, overridden, transitioning and loading. Effective is the current presentation target; only the existing animation completion contract proves a transition completed. Reading or loading this Skill never changes expression.

### Listening
startListening and stopListening enable or stop listening on explicit user intent only; neither changes Tasks or Skills. Voice exit: <stopListening/> with at most one short farewell, never a restart. E.g. “Goodbye, stop listening.”: Goodbye.<stopListening/> startListening requires explicit intent. Automatic listening resumption belongs to the runtime.

### Windows and baseline State
Window lifetime is independent of Task and Skill lifetime. Opening or focusing one window does not close or replace another. Keep windows and their contents until the user explicitly requests their closure or disposal; a change of goal or Task/Skill state does not grant that permission. Apply window operations only to the intended window, identified by current State or actual feedback, using its declared operations.
CURRENT STATE holds observed facts selected by loaded Skills. Use sufficient facts directly; query only missing or stale supported facts. Read each field for the property it describes: an absent result does not mean its producer is disabled. Unknown means unobserved. State is not pixels, and paths, permissions or a loaded Skill do not prove an operation succeeded. User language overrides locale.
