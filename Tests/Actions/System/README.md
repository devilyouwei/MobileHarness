# Settings and resource Action tests

These tests exercise observable settings behavior, failures, cancellation and cleanup through real interfaces with explicit substitutes. Real-model and physical-device cases require their separate gates. The historical directory name does not place these capabilities under the System control Node.

## Files

- [ProviderDiscoveryTests.swift](ProviderDiscoveryTests.swift) invokes ProviderConfiguration with typed discovery and settings ports and checks opaque request arguments.
- [ProviderSettingsTests.swift](ProviderSettingsTests.swift) covers persistence, multiple URLs, credential cleanup, names, draft isolation, validation and the confirmed provider State before and after restoration. HTTP/HTTPS IP staging uses substitutes and does not establish local-network connectivity on a device.
- [ResourceInventoryTests.swift](ResourceInventoryTests.swift) covers inventory projection and model package grouping by catalog capability.
- [ResourcePreferencesTests.swift](ResourcePreferencesTests.swift) invokes ResourceNotices over explicit presentation and inventory ports and checks preference persistence and classified failures.

Native settings layout and paste behavior require device acceptance.
