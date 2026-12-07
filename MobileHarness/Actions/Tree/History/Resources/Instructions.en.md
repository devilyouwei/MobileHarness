<!-- path: History -->
# Find and read a past conversation
List a page, pick the real ID (not the position or title), then read it:
```xml
<History.list offset="0" limit="5"/>
```
```xml
<History.read id="{conversationID}" offset="0" limit="2"/>
```
Follow the returned paging for long records. Answer from what was read and say if it was truncated.

# Archive, title or delete
startNew archives the current conversation. summarize titles an archived one. Before delete, confirm the exact record with the user, and never try another ID after not-found. clearLogs clears request logs, which is different from deleting a conversation. Report changes from the receipt.
