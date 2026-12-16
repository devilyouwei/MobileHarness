# Web tests

[WebWorkspaceTests.swift](WebWorkspaceTests.swift) exercises workspace operations, shared Web and Writer windows, screenshot ownership, cancellation and cleanup through production interfaces with explicit test doubles. Scroll receipt tests cover positive, negative and zero displacement, boundary reporting, screenshot invalidation and renderer errors. Native WebKit integration is covered by the [window tests](../../UI/Window/README.md).

The screenshot projection test verifies that each request attaches the latest supported screenshot to current user text and puts its manifest in State. The tap regression checks rejection of foreign IDs and replay after a successful activation.

The syntax diagnostic regression checks a misplaced comma in a local classic dependency and verifies that valid code is parsed without execution. It also covers ignored module and commented script tags.
