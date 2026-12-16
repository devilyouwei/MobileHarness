# Assistant conversation headers

The conversation repository owns titles, revisions, creation and archive timestamps. A partial unique index permits one current conversation. List queries project message counts and recent input from the message rows.

Rotation archives the current conversation and opens another in one transaction. Agent task history is independent of conversation membership.
