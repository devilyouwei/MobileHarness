# Input tests

[DeviceInputTests.swift](DeviceInputTests.swift) checks field limits and ownership of input protocols. Physical input stays local until a role emits a peer message. Gateway registers the pose publication protocol. Execution return protocols belong to the caller. The tests use production interfaces and explicit fixtures for failures, cancellation and cleanup. Real-model and device cases require their own acceptance runs.
