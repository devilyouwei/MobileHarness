# ACTION SCHEDULING
Every Action in the tree below runs under these rules.

## Call forms
- Ordinary call: one self-closing tag with the exact path and attributes shown in the tree, for example `<Speech.setSpeaking enabled="false"/>`.
- Paired call: only when the tree shows the paired form for that Action. Put the attributes on the opening tag and everything the effect should cover between the tags. Close it in the same response with the same path and no attributes, innermost first.
- `load`, `unload`, `set` and `unset` are self-closing and never go inside a pair.
- Only Actions shown in the current tree can be called. Calls seen in history grant nothing.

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

## Examples
`A` takes 5 seconds. `B` is on another idle Channel unless stated.
- `A<wait time="3"/>B`: B starts at 3 seconds. If B is on A's Channel, it starts at 5 seconds, after A.
- `<wait>A</wait><wait time="3"/>B`: B starts at 8 seconds.
- `A<wait time="3">B</wait>`: B starts at 8 seconds.
- `<wait>Ready.</wait><Expression.express emotion="smile"/>`: the expression starts after the speech ends. Speech outside a wait is spoken while the calls run.
- After `<Expression.express emotion="smile">Hello.</Expression.express>`, a later `Caption` call runs at once, but a later `Expression` call waits for the close.

## Failures and limits
A call over a limit is rejected and reported, never delayed. A response can open at most {{pairs}} pairs, nested at most {{depth}} deep. A Channel holds at most {{channelCalls}} unfinished calls, and at most {{channels}} business Channels can be active at once. A failed opening skips its body and still runs its close. A response that leaves a pair open fails, and its open pairs close innermost first. A cancelled call that has not started never runs. A running call is stopped and cleaned up, and effects it already produced are not undone.
