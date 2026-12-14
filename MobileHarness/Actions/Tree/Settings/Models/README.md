# Model resources

Preference writes compare the expected storage revision and propagate failures. Restore can read earlier saved speech selections. The caller consumes validated preferences, leaving revision ownership with storage.

Load `Settings.Models` to read `inventory`. Each group uses the artifact catalog’s capability string and lists its packages, installation phase, downloaded bytes, size and failure. Groups and package IDs sort deterministically. The snapshot also includes installed capability groups and the available language and speech choices. An unclassified source package appears under `unspecified`. The reader queries the model manager independently of the native settings page and propagates inventory failures.

The `resources` State describes presentation activity. The expanded Node exposes the same annotated operations the host uses for download, cancellation, removal and preference transactions. The page consumes a typed snapshot or error and applies it at its current refresh generation. ResourceModels shares its inventory query between the native handler and the State reader. Read the [Settings contract](../README.md) for execution and cleanup rules.

ModelResourcePreferences supplies the keyword and voice-activity detection thresholds for both restored settings and default host bindings. Preference saves validate and persist with or without host maintenance callbacks. When the host supplies them, changed model roles enter maintenance before the transaction and leave it after completion or persistence failure.
