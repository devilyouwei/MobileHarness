<!-- path: History -->
# Locate and inspect a conversation
Start with a page of stored conversations:
```xml
<History.list offset="0" limit="5"/>
```
Wait for results and select an actual conversation ID, not its position or displayed title. Then read that record separately:
```xml
<History.read id="{conversationID}" offset="0" limit="2"/>
```
Follow the returned pagination information for longer records. History.presentation describes native presentation, not the complete contents or proof that a new query ran.

# Update the intended record
Use the exact selected ID for summarize or delete. Confirm the requested record and intended operation from the user's context before destructive changes; do not substitute another ID after a not-found failure. startNew creates a new conversation; clearLogs has a different scope from deleting one conversation. Report completed changes from receipts. Native history-page presentation is not a model Action.
