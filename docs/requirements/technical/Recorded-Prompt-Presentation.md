# Recorded prompt presentation

## Behavior

Assistant and Writer details display each captured attempt for the selected model invocation. Each attempt displays its recorded transport and capture state. Prompts preserve message order, roles, tool calls and tool results. Images from the original captured request appear inside the message that contains them. Missing or unsupported request payloads display an unavailable state. Clearing logs removes every attempt and its images from the detail view.

## Implementation

- The ModelRequestLog repository reads attempt summaries and request bodies for one selected message in the same SQLite read as the latest request and response. Earlier response bodies are excluded from the detail projection. Assistant and Writer record stores attach this diagnostic data to detail reads only. The SQLite schema and existing clear operations stay in place.
- UI Settings uses one shared Prompts view for Assistant and Writer. It parses local, Chat Completions and Responses message payloads, and resolves images from the body of their own attempt. Preserve the existing image preview and decoding limits. The latest request body is shared with the existing request detail payload.
- Update the Storage log and message READMEs and the UI Settings presentation contract. Test two recorded attempts, capture states, per-message image assignment, and deletion while business data remains available.

See the [validation record](../../validation/Recorded-Prompt-Presentation.md).
