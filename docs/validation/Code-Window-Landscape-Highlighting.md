# Landscape code windows and syntax highlighting validation

Covers [Landscape Code Windows and Syntax Highlighting](../requirements/technical/Code-Window-Landscape-Highlighting.md). Run on macOS with Xcode on 2026-12-11.

| Check | Result |
| --- | --- |
| Tokenizer tests (`CodeHighlightingTests`): a grammar for every accepted code extension and none for plain files; HTML with embedded CSS and JavaScript; JavaScript, Python, C, shell, SQL and Lua; JSON, YAML and TOML; Markdown blocks, inline marks and fenced code; the size limit | 6 passed. |
| `vimHighlightsVisibleLinesInCharacterColumnsWithContextFromTheBufferStart`: a comment opened above the viewport and non-ASCII character columns | Passed. |
| `python3 scripts/checks/check-modelkit-boundaries.py` | Passed. |
| `./scripts/check.sh` | Phase 1: 1,298 tests, 4 failed. Phase 2: 223 passed. |
| `./scripts/build-ios.sh` | All five simulator builds succeeded. |
| `swift format lint --strict` on changed Swift files | Clean. |

The four phase 1 failures are outside the changed code. `gatewaySendTimeoutCancelsReceiverAndReleasesCapacity`, `isolatedWakeAcknowledgementDispatchesAsSoonAsInterruptionCleanupSettles` and `wakeNameOrEditedKeywordInterruptsTheReplyAlreadyInProgressOnce` are timing tests that passed when run alone. `cancellationPersistsReceivedTextBeforeStoppingProducer` is the known Assistant failure.

## Not run

The rotated layout, touch, text selection and keyboard input inside rotated Editor and Vim windows, and the on-screen colors, need simulator and device checks. `LandscapeContent` and the color mapping are iOS-only views and were only compiled.
