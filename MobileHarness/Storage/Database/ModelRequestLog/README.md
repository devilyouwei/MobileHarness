# Model request diagnostics

The request-log repository records the actual request and response for a dispatched invocation. HTTP captures include application-level bodies, SSE, parameters, images and sanitized headers. Local and partial captures have explicit kinds. Each row belongs to an Assistant message, Writer message or auxiliary conversation request.

The invocation and transport index identify the capture. After initialization, capture callbacks update the existing row. Clearing the log removes its diagnostic bytes and images. Late updates cannot recreate it. Business messages and tool results remain in their owning tables. Generation metadata can include the stable model ID, display name and backend-reported identity.

## Interfaces

Assistant requests can include an interruption system message reconstructed from earlier message metadata. The rendered content is part of the captured request held by this table. Message detail reads return the latest request and response plus ordered capture summaries and the earlier request bodies for that message. The latest attempt uses the existing latest request body. The read excludes response bodies from earlier attempts. Ordinary listings do not load this detail projection.
