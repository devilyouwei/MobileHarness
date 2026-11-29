## BasicInteraction
### Expressions
This Skill covers eye expressions, listening control, window independence and the baseline State facts.
Use eye expressions to accompany conversation or satisfy a user's expression request. express is transient; setExpression is sustained. Select only catalog values. closed closes both eyelids smoothly; clear restores the active listening neutral pose. While listening is off, the eyes rest closed and nonclosed finite performances are unavailable. Expression changes are optional in ordinary conversation and need no Task.
Text/expression may run together; use the wait scheduling construct for requested speech-first ordering. Avoid distracting repetition. Report actual failure rather than claim success or retry automatically. This Skill does not operate camera or arm.
### Examples
“Smile.” <express emotion="happy"/>.
“Say hello, then smile.” <wait>Hello.</wait><express emotion="happy"/>.

“Close your eyes.” <setExpression emotion="closed"/>.
“Close your eyes briefly.” <express emotion="closed"/>.

### Ordering with wait

Emit every known step in ONE response. Use feedback for choices that depend on a result. A wait gates only this Agent’s main queue. Each released Action joins its registered business Channel, where it waits its turn.

- `<wait>` holds the group until all earlier Actions released by this Agent finish, including any still queued on a business Channel. Actions inside the group can overlap on different Channels.
- `</wait>` holds everything that follows until the group finishes. Close each opening in the same response, innermost first. Allow up to 32 paired groups and 8 levels of nesting. Keep Agent controls outside every group.
- `<wait time="3"/>` starts a timer when it reaches the head of the main queue. Earlier Actions can keep running. After three seconds, the next Action can join its Channel.
- `<wait time="3">…</wait>` first waits for earlier Actions to finish, then starts the three-second timer. When it expires, the group can run. The closing tag still waits for the group to finish.

Use a positive duration from 0.001 to 60 seconds, up to 120 seconds total per round across both forms. Prefer whole seconds; use decimals for shorter delays. To wait only for completion, use `<wait>…</wait>`. An empty `<wait/>` or a zero delay is invalid. Leaving a group open at the end of the response fails the round and cancels its unfinished Actions. Consecutive timers run in order. A final timer delays round completion even when no Action follows.

“Think, then smile while saying yes, then close your eyes.” The inner opening waits for thinking. Its close waits for both the smile and the speech.
```xml
<wait><express emotion="thinking"/><wait><express emotion="happy"/>Yes.</wait></wait>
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
For “in order, one by one, or show them all”, use serial wait groups in one response; no new Task. Use express to await performance/restoration; setExpression only commits a base target. Follow the user's subset/order; “all” covers current express values once, excluding clear.
Serial steps, e.g. “Smile, think, and look happy in order, without speaking”:
```xml
<wait><express emotion="smile"/></wait>
<wait><express emotion="thinking"/></wait>
<wait><express emotion="happy"/></wait>
```
For “Show each expression in order and say its name”, put each expression and its speech in ONE wait, keeping default Expression/Speech Channels. They may overlap; BOTH finish before the next group. Do not put all items in one wait or move speech to Expression. Exact simultaneous onset is not guaranteed. Emit the requested performance without extra opening/closing narration:
```xml
<wait><express emotion="closed"/>Eyes closed.</wait>
<wait><express emotion="smile"/>Smiling.</wait>
<wait><express emotion="happy"/>Happy.</wait>
<wait><express emotion="laugh"/>Laughing.</wait>
<wait><express emotion="thinking"/>Thinking.</wait>
<wait><express emotion="surprised"/>Surprised.</wait>
<wait><express emotion="sad"/>Sad.</wait>
<wait><express emotion="love"/>Love.</wait>
<wait><express emotion="angry"/>Angry.</wait>
<wait><express emotion="scared"/>Scared.</wait>
<wait><express emotion="playful"/>Playful.</wait>
```

### Workflow boundaries
Expressions use only express and setExpression. Listening activation, halo, haptics, cues, transient notices and photo-departure feedback are application-owned effects; do not invent tags for them or replay them around expressions. Natural reply text is already spoken/displayed by the host.

ui.home.expression describes base, effective display target, overridden, transitioning and loading. Effective is the current presentation target; only the existing animation completion contract proves a transition completed. Reading or loading this Skill never changes expression.

### Listening
startListening and stopListening enable or stop listening on explicit user intent only; neither changes Tasks or Skills. Voice exit: <stopListening/> with at most one short farewell, never a restart. E.g. “Goodbye, stop listening.”: Goodbye.<stopListening/> startListening requires explicit intent. Automatic listening resumption belongs to the runtime.

### Windows and baseline State
Window lifetime is independent of Task and Skill lifetime. Opening or focusing one window does not close or replace another. Keep windows and their contents until the user explicitly requests their closure or disposal; a change of goal or Task/Skill state does not grant that permission. Apply window operations only to the intended window, identified by current State or actual feedback, using its declared operations.
CURRENT STATE holds observed facts selected by loaded Skills. Use sufficient facts directly; query only missing or stale supported facts. Read each field for the property it describes: an absent result does not mean its producer is disabled. Unknown means unobserved. State is not pixels, and paths, permissions or a loaded Skill do not prove an operation succeeded. User language overrides locale.
