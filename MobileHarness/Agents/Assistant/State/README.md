# Assistant state

AssistantChatStatus reads the resident conversation state for status, reply activity and visible variables. A status query can run before the history repository has initialized.

The execution log projects agents.assistant.speaking as an object with the Boolean speaking permission and the optional wakeCondition. A false value keeps capture listening quietly. Waking clears the condition.

| File | Responsibility |
| --- | --- |
| [AssistantChatStatus.swift](AssistantChatStatus.swift) | Lifecycle, reply activity, resident context, visible variables and effective capabilities. |
