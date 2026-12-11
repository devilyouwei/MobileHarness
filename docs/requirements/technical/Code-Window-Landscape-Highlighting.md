# Landscape Code Windows and Syntax Highlighting

The Editor and Vim source windows show code in landscape and highlight every code file type the workspace accepts.

## Status

Implemented. Engineering results are in the [validation report](../../validation/Code-Window-Landscape-Highlighting.md); rotation, touch and color checks on a simulator or device have not been run.

## Requirements

- **Landscape.** The iPhone app runs in portrait only, so the Home window is taller than it is wide. When a window's content area is taller than wide, the Editor and Vim content is laid out at the swapped size and rotated 90° clockwise. The user turns the phone to the left (landscape left) to read it, gaining about twice the line width. A content area that is already wider than tall, such as an iPad in landscape or a resized window, is not rotated. The window chrome (title bar, controls and card) stays upright and is owned by WindowState. Text input still uses the system keyboard in portrait.
- **Highlighting.** The Editor text view and every Vim pane color keywords, strings, numbers, comments, tags, attributes, headings and emphasis. The language follows the file extension or file name that `ArtifactFilePath.isFile` accepts:

| Family | Files |
| --- | --- |
| Markup, with `<script>` as JavaScript and `<style>` as CSS | html, xml, svg, plist |
| CSS | css |
| C-like | js, jsx, ts, tsx, java, kt, gradle, swift, c, h, cpp, hpp, cxx, m, mm, rs, go |
| Hash-comment scripts | py, rb, sh, bash, zsh, fish, Makefile, Dockerfile, Gemfile, Rakefile |
| Data | json, jsonl, yaml, yml, toml, ini, properties |
| Query and Lua | sql, lua |
| Markdown, with fenced code highlighted by its info string | md |
| Plain | txt, csv, README, LICENSE |

- Highlighting is presentation only: it never changes text, references or Vim sequences, and a file above 200,000 UTF-16 units is shown without color. Vim colors its viewport using the tokens of the text from the start of the buffer, so comments and strings that begin above the viewport keep their color.

## Ownership and files

| File | Change |
| --- | --- |
| [CodeHighlighting.swift](../../../MobileHarness/UI/Components/CodeHighlighting.swift) | New: the UI-owned language table, tokenizer and token colors. |
| [LandscapeContent.swift](../../../MobileHarness/UI/Components/LandscapeContent.swift) | New: rotates content laid out at the swapped size when its area is taller than wide. |
| [EditorWindow.swift](../../../MobileHarness/Actions/Tree/Editor/Presentation/EditorWindow.swift) | Uses both; replaces the previous regex rules. |
| [VimSurfaceModel.swift](../../../MobileHarness/Actions/Tree/Vim/Presentation/VimSurfaceModel.swift), [VimWindow.swift](../../../MobileHarness/Actions/Tree/Vim/Presentation/VimWindow.swift) | Pane snapshots carry per-line highlight spans; the window uses the landscape container. |

## Acceptance

- Tokenizer tests cover each family, embedded script and style, fenced Markdown code and the size limit.
- `./scripts/check.sh` and `./scripts/build-ios.sh` pass. Rotation and touch on the native window need simulator or device checks, which are reported separately.
