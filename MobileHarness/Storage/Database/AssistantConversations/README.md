# Assistant conversation headers

The conversation repository owns titles, revisions, creation and archive timestamps. A partial unique index permits one current conversation. List queries project message counts and recent input from the message rows.

Rotation checks for an active foreground task before archiving the current conversation. Deleting a conversation removes its Assistant-owned children. Writer maintains its own execution and message history. Diagnostic title requests use the separate [request log](../ModelRequestLog/README.md).
