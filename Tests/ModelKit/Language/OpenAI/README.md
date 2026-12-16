# Cloud chat tests

## Responsibilities and boundaries

[OpenAIChatTests.swift](OpenAIChatTests.swift) uses URLProtocol fixtures to test OpenAI-compatible Responses requests, stream parsing and ModelManager lifecycle. Default tests need no credentials or network. Agent tasks, Gateway and UI have their own suites.

## Coverage

| Area | Contract |
| --- | --- |
| Configuration | URL and authorization, empty endpoints and credentials, discovery IDs, model replacement failure, store=false and optional token limits. |
| Messages and media | Preserve consecutive user messages, assistant output_text, JPEG/PNG bounds and ordered text, image and audio parts. Media-only inputs omit empty text. Unsupported audio deployments and formats fail locally. |
| Function calls | Preserve complete native pairs including retired tools, separate historical aliases from current definitions and output lookup, and encode strict=false with optional fields. |
| Streams and backpressure | Byte-split Unicode, CRLF, multiline SSE, slow or paused consumers, terminal usage, reuse and rejection after cancellation, unload or shutdown. |
| Failures | Safe HTTP classification, credit_balance_exhausted, missing, invalid or duplicate usage, refusal, truncation, unknown or oversized output and invalid configuration. |
| Reasoning | Validate Alibaba reasoning items, deltas and completion, filter private text and preserve native indices. Check non-thinking options and rejection of forced thinking. |
| Timing | Check first valid text or native argument delta, whichever arrives first. Ignore empty and private reasoning deltas. Publish calls only after terminal validation. |
| Cleanup | Check idempotent start, cleanup barriers, concurrent request rejection where applicable, shared handle replacement and unload. |

## Opt-in online probes

liveProviderPreservesConsecutiveUsers reads HARNESS_LIVE_CHAT_URL/KEY/MODEL from the calling process. It sends synthetic consecutive user messages, joins cleanup and issues one bounded redacted diagnostic request on failure. It logs no credentials, user history or private reasoning. Store findings in [validation](../../../../docs/validation/README.md).

liveOllamaResponsesReasoningCompatibility uses HARNESS_LIVE_OLLAMA=1 and HARNESS_LIVE_CHAT_URL/MODEL with no API key. Synthetic prompts and receipts verify text, one native call and a continuation without device effects. See [validation evidence](../../../../docs/validation/Provider-Management.md).

## Diagnostics and protocol regressions

Offline SSE fixtures verify missing or undeclared names, identity, ordering, inconsistent arguments or deltas, terminal events, usage and bounded redacted diagnostics. A synthetic Qwen fixture checks that an undeclared unsuffixed name fails at output_item.added without emitting a call. Cache read/write usage covers absent, zero, valid and invalid values and ranges.

providerAcceptsHTTPAndHTTPSIPAddressesWithoutChangingRequestScheme covers IPv4, IPv6, ports and paths, preserving HTTP and HTTPS and rejecting invalid schemes, URL credentials and queries. URLSession fixtures verify timeout values, DNS, TLS, offline, disconnect and cancellation categories, HTTP status, request IDs and sanitized provider details. Repeated heartbeats can outlive the idle timeout. The resource deadline remains independent.

Offline request JSON checks minimum and enabled reasoning, disabling reasoning, minimum supported effort, temperature compatibility, omission of unknown options and DashScope isolation. Summary tests check filtering, malformed parts and indices, truncation and preservation of native indices. Ordering tests keep policy, complete native groups and later system facts separate from user text.

Framing tests cover deltas and repeated terminal output above 64 KiB, Unicode boundaries, streams above 8 MiB and malformed protocol events. Large native arguments cross 4 KiB and 64 KiB, preserve terminal identity and serialize without truncation.

Twelve held URLProtocol requests share one OpenAIChat resource to verify independent cancellation, continued occupancy and joined shutdown. onDispatch runs exactly once before the first HTTP transportCapture event. These fixtures exercise client behavior without calling a live service.
