# Assistant foreground tasks

The task repository stores one active foreground scope. Messages retain their task IDs after completion. Clearing the task checks the current scope and its source messages, writes the end time, reason and summary, and releases the active slot in one transaction.

Summary reads check terminal state and source revision before folding messages. Raw messages remain available. Later evidence for a fixed member updates its source version. MemoryAssistantTaskRepository supplies the in-memory implementation for explicitly constructed contexts.
