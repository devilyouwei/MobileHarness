<!-- path: Task -->
# Track a multi-step goal
Read Task.current first. Begin with a concise goal; if an unfinished task exists, pass its summary as previousSummary:
```xml
<Task.begin goal="{goal}" previousSummary="{previous task summary}"/>
```
Do the real work with other Apps, then finish with a short result and reread Task.current to confirm:
```xml
<Task.finish summary="{completion summary}"/>
```
Begin and finish only track the lifecycle; they perform no work, and progress display is not proof of completion.
