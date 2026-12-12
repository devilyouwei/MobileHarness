# Cloud provider settings

`Settings.Provider.confirmed` reads the last confirmed assistant selection. It returns null until a restore or save succeeds, then publishes only `cloudEnabled` and `selectedCloudModel`. Reading the State never starts a restore. An unfinished form or a failed change leaves the published selection intact.

This directory owns [ProviderHostPorts](ProviderHostPorts.swift). These public contracts compile in FunctionContracts.

The expanded child exposes discoverModels, restoreSettings and saveSettings. Native callers bind the same operations to the existing request service. Credentials stay in the private staging and persistence path. See the [Settings contract](../README.md#provider-implementation) for transaction and rollback behavior.

Host maintenance callbacks bracket changes to model roles when supplied. The service still validates provider changes, persists preferences and rolls back failed runtime updates when used independently.
