#if os(iOS)
    import ExecutionRuntime
    import FunctionContracts
    import PlatformKit
    import StorageMedia
    import UI

    @MainActor public protocol ActionsCameraAccess: AnyObject {
        func pauseVisionForModelMaintenance() async
    }
    @available(iOS 27, *)
    extension CameraCoordinator: ActionsCameraAccess {}

    @MainActor enum CameraAssembly {
        static func binding(
            coordinator: CameraCoordinator, vision: VisionContainer, ui: UIContainer, controls: any CameraControlling,
            camera: any CameraControlCapability, pose: any PosePresentationCapability, photos: MediaStore
        ) -> ActionAppBinding {
            let album = PhotoAlbumService(
                photos: photos, export: { try await vision.savePhoto($0) },
                exportVideo: { try await vision.saveVideo($0) })
            return CameraActionApp.bind(
                vision: vision, ui: ui, cameraActivity: coordinator.activityState,
                cameraExecution: { coordinator.executionObservation() }, camera: camera, pose: pose, album: album
            ).installingSurfaces {
                try coordinator.installWindow(in: $0, camera: ui.camera.state, controls: controls, windows: ui.windows)
            }
        }

        static func captureResource(vision: VisionContainer) -> ResourceDefinition {
            ResourceDefinition(
                id: CameraCoordinator.captureResource, allowedOwners: [CameraCoordinator.resourceOwnerID],
                requiresLease: true, stop: { await vision.camera.stop() })
        }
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
