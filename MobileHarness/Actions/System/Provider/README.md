# Provider discovery and configuration

Provider actions receive a session-bound request ID. The private request stores hold endpoint and credential values while discovery or settings work is pending. The settings store persists credential references and delegates secret storage to Keychain.

```mermaid
flowchart LR
    Stage["Stage private request"] --> Claim["Check session and claim request"]
    Claim --> Prepare["Prepare model configuration"]
    Prepare --> Save["Persist settings and credential references"]
    Save --> Apply["Apply configuration"]
    Apply -->|failure| Rollback["Restore previous document and report errors"]
```

The settings request store admits 32 staged, executing or completed entries. Unclaimed requests expire after ten seconds. The discovery path filters and deduplicates bounded model lists. A discovered name is a candidate for selection. Actual compatibility is established when the provider handles a request.

Restore callers share a task. Save excludes a concurrent change, persists the document, then applies the prepared configuration. If application fails, the service waits for rollback and retains both failures when rollback also fails. Replacing credentials writes the new secret before committing its reference. Cleanup of unreferenced secrets is best effort.

Assistant, Writer and Decision retain separate selections over the shared provider list. A role change is validated against model capabilities and installation state. The welcome form uses the same transaction.

## Execution ownership and lifecycle

ProviderSettingsClient is an Actions-owned facade with coalesced restoration (at most 32 waiters) and joined shutdown. Provider draft/configuration and staging ports live in FunctionContracts; ApplicationControl owns cognitive authorization. UI SettingsFormController owns bounded discovery presentation workers and exposes joined shutdown, invoked by Actions cleanup.
