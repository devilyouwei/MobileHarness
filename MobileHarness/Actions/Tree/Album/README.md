# Album actions

[Development guide](../../AGENTS.md)

## Public interface and ownership

AlbumActionApp owns the flat Album Node: list, open, openPhoto, zoomPhoto, playVideo, pause, resume and back, with catalog and selection States. Loading Album exposes all eight Actions and both States. Ordinary command/read services share the existing UI and AlbumWindowService owners. They publish no child Node. Optional bindings omit unavailable capabilities.

```mermaid
flowchart LR
    Caller[Mounted caller] --> App[AlbumActionApp]
    Host[Composition] -->|Existing owners| App
    App --> UI[UI capability]
    App --> Store[Storage media capability]
```

## Internal flow

```mermaid
flowchart TD
    Entry[Root Actions and States] --> Library[Catalog and library query services]
    Entry --> Window[Window command service]
    Window --> Owner[AlbumWindowService]
    Entry --> Context[Shared tree and Markdown reflection]
```

## Source layout and resources

[Presentation](Presentation/) owns the native Settings album page and collaborative Home window. AlbumAssembly registers both on the main actor. The page retains its own draft and detail selection. The window shares one AlbumBrowser with its semantic commands. AlbumActionApp.swift owns annotations and binding; AlbumCatalogReadings.swift observes catalog paging; AlbumLibraryCommands.swift queries the collected index; AlbumWindowCommands.swift wraps the window service and defines reflected selection fields. AlbumWindowService.swift retains native window/playback lifetime. [Resources](Resources/) holds Album.xcstrings with direct member keys; [Instructions](Resources/Instructions.en.md) teaches discovery and playback.

## Query and window contracts

The default tool response includes the query result and its continuation cursor. Album.list scans the collected MediaStore index in descending date and ID order. It filters before counting, returns ten items by default and at most twenty per page, and binds continuation to the media kind and last returned record. AlbumQuery reserves semantic text, keywords, a time interval and sort order; unsupported clauses fail validation.

Album.open opens the singleton Home window. openPhoto/playVideo select collected media by ID, opening or focusing that window. Reading originals and resolving video URLs require MediaStore membership. Presentation and playback acknowledgments precede success. Minimize pauses playback; closing releases selection. Unloading capabilities changes visibility independently of window lifetime. The settings album keeps its internal attachment-based capability.

Album.zoomPhoto accepts an absolute scale from 1 through 4 on the selected photo. A caller can pass the observed selectionID to zoomPhoto, pause, resume or back. Replacing a selection invalidates that ID. Focus operations recheck Home visibility and the selection after suspension. A hidden Home rejects control calls. Touch and semantic zoom share that scale. Grid, video, and closed selections cannot receive photo zoom.

Album.catalog projects catalog paging and operation facts. Album.selection observes the window reference, selected media ID, kind, playback status and photo magnification from the same service used by Actions; a closed window returns null. Readers never activate services. No startup loading policy is declared by this App.
