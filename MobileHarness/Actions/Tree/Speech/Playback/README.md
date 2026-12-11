# Speech.Playback

The [Playback node](SpeechPlayerCommands.swift) exposes `speak` and `setVolume` when the host binds a player. A call to `speak` accepts exactly one UUID, either a cached audio ID or a stored file ID. It claims the playback resource and completes after playback drains. Pause, resume and cancel target the active execution. The volume Action decodes its required gain through the generated typed adapter. SpeechPlayer validates the finite range from 0 to 1 before applying it.

[SpeechPlayback](SpeechPlayback.swift) owns the playback port, audio checkout and native drain. The [localization catalog](Resources/Speech.Playback.xcstrings) describes these actions. The [Speech App](../README.md#playback) owns the shared voice session and binds the player.
