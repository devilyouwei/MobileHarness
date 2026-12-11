#if os(iOS)
    import ExecutionRuntime
    import FunctionContracts
    import PlatformKit
    import StorageMedia
    import UI

    @MainActor enum CameraAssembly {
        static func make(
            vision: VisionContainer, audio: AudioContainer, ui: UIContainer, photos: MediaStore,
            engine: @escaping @MainActor () throws -> ActionExecutionCoordinator,
            connectPerception: @escaping @MainActor (String, Bool, any CameraOutputHandling) async throws -> Void
        ) -> CameraCoordinator {
            CameraCoordinator(
                camera: vision.camera, presentation: ui.camera, photos: photos, photoCues: audio.cue(.camera),
                windows: ui.windows, island: ui.island,
                makeRuntime: { try CameraRuntimeDependencies(resources: CameraResourceBinding(engine: engine())) },
                connectPerception: connectPerception)
        }
    }
#endif
