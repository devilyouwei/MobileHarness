# Writer input

WriterTaskInbox checks the sender and incarnation, records receipt and skips previously consumed messages. It admits up to eight pending inputs and drains them through one worker when Writer is running.

See [WriterTaskInbox.swift](WriterTaskInbox.swift).
