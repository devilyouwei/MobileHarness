# System actions

System groups device operations, model inventory and provider configuration. Each child binds its own functions to the Actions Shell. The caller's authorization comes from Agents, and Gateway transports the request.

## Device

[Device](Device/) validates fields for the selected operation before invoking the device port. A control acknowledgment reports admission. Reading status returns existing device facts. Connection state and motion results come from the device owner.

## Model resources and providers

[ModelResources](ModelResources/README.md) reads inventory, persists preferences and submits download, removal and configuration requests. Download admission and installation completion are separate. [Provider](Provider/README.md) stages credentials privately. Callable functions carry a request ID and return a bounded discovery result or configuration receipt.

## Diagnostics

[Diagnostics](Diagnostics/) drives explicit checks through injected capabilities. The debug chat check prepares the model and rejects an empty reply. The speech check owns synthesis and optional playback, waits for playback to drain and joins cleanup on stop.

[`Device/`](Device/)

[`Diagnostics/`](Diagnostics/)
