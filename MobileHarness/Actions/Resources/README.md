# Actions/Resources — Action resources

Static resources owned by the [Actions](../README.md) module. Actions code stays Swift-only; resources that Action functions need ship here, mirroring the Actions directory layout where applicable. The Actions SwiftPM target copies `Resources/Localization` with `.copy("Resources/Localization")` into `HarnessKit_Actions.bundle` as `Localization/`; the signature loader and domain presentation code read it through `Bundle.module`. This README is excluded from the bundle and the directory contains no Swift.

## Localization

Default-language text (`doc`, parameter `description`, `constraints`) is written in each function's `@Action` declaration and is the fallback. Translations are `Localization/<Domain>/<Module>.<language>.json`, where `<Domain>` and `<Module>` are the declared domain and module names:

```json
{ "entries": { "<title>": { "description": "…", "parameters": { "<name>": { "description": "…", "constraints": "…" } } } } }
```

- A missing language file, function or parameter keeps the `@Action` text. `constraints` is optional.
- Names, value types, required flags and enum values are not translated.
- `ActionLocalization.translations(for:)` decodes every file and rejects malformed JSON, entries for functions that are not declared, and parameters a function does not declare. App passes the result to Agents with the declarations; Agents applies the table for the active prompt language.
- Adding a language adds files only. Flow teaching and examples stay in Skill `Instructions` resources.
- Agent-owned native tools (`Agent.Writer.*`) are not Action declarations; their translations are `Agents/Writer/Tools.<language>.json`.

## Domain presentation strings

Each first-level localization directory has the same name and capitalization as its owning Actions domain. Function signatures use JSON files as described above. User-facing text produced by a domain uses a separate Foundation table named `Presentation.<language>.strings` in that directory. The packaged layout preserves both filenames and their domain.

[Artifacts](Localization/Artifacts/) owns the default project title, draft progress text, save summary and preview restoration error. Its lookup selects the table for the requested app language and uses the English source key as the fallback. The preview error inserts the original reason after localization. The UI catalog also translates the independent Writer history status “Project saved”.
