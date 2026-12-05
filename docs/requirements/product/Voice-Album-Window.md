# Voice album window

The Assistant opens a single home Album window alongside Camera, lists saved media by kind and stable cursor, shows a chosen photo, or starts a chosen video. Pause, resume and return-to-grid commands work by voice. Basic grid taps share the same presentation state. The Settings album retains its own navigation and management operations.

UI/Album owns selection, scroll position and playback. UI/Root mounts the window. Actions/Apps/Album registers bounded library reads and window commands using the existing MediaStore. Agents/Resources/Skills/ActionCall/Album teaches selection from real IDs in both languages. A typed query reserves keyword, semantic, date and ordering fields. Unsupported clauses fail explicitly. Window close and scene retirement stop playback. A successful media command requires presentation or actual playback. Update the owning guides and verify paging, filtering, invalid selections, window identity and packaged resources separately from microphone and physical playback acceptance.

Home window creation starts with a conversational request and a model-generated Action. ApplicationRootView hosts the resulting Album window without a Home launcher. Manual selection starts inside the open grid. Verify the Home surface and the Album Action entry point independently. The UI/Root README owns the presentation contract.

[Engineering and native verification](../../validation/Voice-Album-Window.md)
