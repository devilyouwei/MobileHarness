# Web tests

[WebWorkspaceTests.swift](WebWorkspaceTests.swift) exercises workspace operations, shared Web and Writer windows, screenshot ownership, cancellation and cleanup through production interfaces with explicit test doubles. Scroll receipt tests cover positive, negative and zero displacement, boundary reporting, screenshot invalidation and renderer errors. Native WebKit integration is covered by the [window tests](../../UI/Window/README.md).

The tap regression checks rejection of foreign IDs and replay after a successful activation.
