# Quiet-mode decision records

The listening dialog repository appends one record for each quiet-mode exit decision or failure. Records contain the session, episode, transcript, decision, model identity, timing and diagnostic reason. Consecutive decisions during one quiet interval share an episode ID.

Queries read one episode or the most recent decisions. On overflow the repository prunes older complete episodes while protecting the episode being appended. The records have a separate lifecycle from Assistant conversations.

[SQLiteListeningDialogRepository](SQLiteListeningDialogRepository.swift) validates a UUID record ID, nonempty session and episode IDs, a finite timestamp, nonnegative latency and up to 4,096 UTF-8 bytes of transcript. Pruning starts above 2,000 rows. A single protected episode can temporarily exceed that threshold.
