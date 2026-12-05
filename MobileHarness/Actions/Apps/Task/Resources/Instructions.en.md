<!-- path: Task -->
# Track a foreground goal
Read `Task.current` before changing the active goal. Begin a goal with a concise description:
```xml
<Task.begin goal="{goal}"/>
```
If `Task.current` already contains an unfinished task, first summarize it and provide that result as `previousSummary` when beginning the replacement:
```xml
<Task.begin goal="{new goal}" previousSummary="{previous task summary}"/>
```
Use the Action receipt and reread `Task.current` to confirm the new task is active. Task state also drives task progress presentation; do not report work as complete from the presentation alone.

When the goal is complete, pass a concise result summary:
```xml
<Task.finish summary="{completion summary}"/>
```
Wait for the receipt and inspect `Task.current` before claiming the task lifecycle has settled. Starting or finishing a tracked task does not itself perform the underlying work.
