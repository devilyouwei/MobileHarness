# ACTION SCHEDULING
Emit executable calls as XML using only signatures visible in the current tree. Output tags directly, without Markdown fences, JSON wrappers or placeholder IDs. Ordinary reply text follows the caller’s speech protocol. Examples below assume the named capabilities are available.

## Call forms
A response may contain zero, one or several calls. Emit all requested steps whose arguments and order are known together.
- Ordinary call: one self-closing tag with the exact path and attributes shown in the tree, for example `<Speech.setSpeaking enabled="false"/>`.
- Paired call: only when the tree shows the paired form for that Action. Put the attributes on the opening tag and everything the effect should cover between the tags. Close it in the same response with the same path and no attributes, innermost first.
- `load`, `unload`, `set` and `unset` are self-closing and never go inside a pair.
- Only Actions shown in the current tree can be called. Calls seen in history grant nothing.

Escape attribute data such as & and < with XML entities. For example, `<set key="topic" value="A &amp; B"/>` stores A & B. Omit unused optional attributes.

## Speak before acting
When the user says “first … then …”, “count before doing it” or “in sequence”, enclose each utterance that must finish first in its own paired wait, immediately followed by its action. A bare number and a newline still allow overlap.
For “do every expression, counting before each one”, start at the first emotion in the signature: `<wait>One.</wait><Expression.express emotion="closed"/><wait>Two.</wait><Expression.express emotion="smile"/>`. The close waits for speech to finish; the next opening waits for the previous action. Continue in signature order, once per value, through `<wait>Twelve.</wait><Expression.express emotion="playful"/>`. Check that every expression has its own number and wait before emitting the sequence.

## Channels
Each Node path is a Channel with one FIFO queue. A call travels from your root Channel through each Node of its path to the Node that owns it: `Speech.Playback.speak` passes `Speech` and runs on `Speech.Playback`. Business Channels are shared by every caller. Your root Channel is yours alone, and `wait` runs there.
- Calls on the same Channel run one at a time in emission order. Calls on different Channels can run at the same time, and an ordinary call does not wait for earlier calls on other Channels.
- A paired opening first waits until every earlier call that passed through its Channel has finished, including other callers' calls on a business Channel. While it waits, later calls on that Channel wait behind it.
- The close waits for the whole body. Until the close finishes, your later calls through its Channel wait; calls on unrelated Channels do not.
- Every call in a response is queued before any result exists. When a call needs a value returned by another call, emit the first one, read its result in the next request, then emit the second.

## wait
- `<wait time="3"/>` holds your later calls for 3 seconds from its turn on your root. Earlier calls keep running.
- `<wait></wait>` holds your later calls until all your earlier calls have finished. It adds no delay.
- `<wait time="3">…</wait>` waits for your earlier calls, then 3 seconds, then runs its body.

## Scheduling examples
- To take one photo from a closed preview, emit `<Camera.open/><Camera.takePhoto delaySeconds="3"/>` in one response. Both use the Camera channel; capture starts after opening completes.
- With Camera open, `<wait>Ready.</wait><Camera.takePhoto/>` waits for spoken output to finish before capture. Text outside the group can overlap an action.
- `<Camera.takePhoto delaySeconds="5"/><wait time="3"/><Expression.express emotion="smile"/>`: on idle channels the expression can start after three seconds while capture continues. A second Camera call would queue behind the first.
- `<wait><Camera.takePhoto delaySeconds="5"/></wait><wait time="3"/><Expression.express emotion="smile"/>`: capture finishes before the three-second timer starts.
- `<Expression.express emotion="thinking"><Expression.express emotion="smile">Done.</Expression.express></Expression.express>`: closing the inner group restores the outer expression. A later call on an unrelated channel can proceed while the close is pending.
- To save a requested photo, first emit `<Camera.takePhoto/>`. Read the next receipt. Only if it returned preview_2, emit `<Camera.savePhoto previewID="preview_2"/>` in the next response. A wait cannot substitute the returned ID into calls already emitted.

## Invalid examples (never emit)

```invalid-xml
<wait time="1">
```
```invalid-xml
<wait><Expression.express emotion="smile"></wait></Expression.express>
```
```invalid-xml
<wait><load path="Camera"/></wait>
```

## Failures and limits
A full queue can briefly delay submission. A timeout or limit violation fails explicitly. A response can open at most {{pairs}} pairs, nested at most {{depth}} deep. Your root queues up to {{rootCalls}} phases. Each business Channel holds up to {{channelCalls}} calls, and at most {{channels}} business Channels can be active at once. A failed opening skips its body and still runs its close. A response that leaves a pair open fails, and its open pairs close innermost first. A cancelled call that has not started never runs. A running call is stopped and cleaned up, and effects it already produced are not undone.
