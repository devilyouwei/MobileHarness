import Foundation
import ModelKit
import ModelKitD3
import ModelKitMediaPipeHand
import ModelKitRetinaFace
@_spi(ModelAssembly) import ModelKitRuntime
import ModelKitYOLOPose

extension DefaultModelAssembly {
    @available(iOS 27, macOS 27, *)
    static func registerDecision(manager: ModelManager, resources: URL) async throws {
        try await manager.register(
            ModelRegistration(
                id: ModelID("d3-edge"), capabilities: [.decision], memoryPolicy: .retain, artifactID: "d3-edge",
                selectableModel: .init(modelID: "d3-edge")
            ) { context in
                ProvidedCapabilities(
                    decision: try D3Decision(context: context, artifacts: resources.appendingPathComponent("D3Edge")))
            }, defaults: [.decision])
        try await manager.register(
            ModelRegistration(
                id: ModelID("vela3-fast"), capabilities: [.decision], memoryPolicy: .retain,
                artifactID: "vela3-fast", selectableModel: .init(modelID: "vela3-fast")
            ) { context in
                ProvidedCapabilities(
                    decision: try VelaDecision(
                        context: context,
                        artifacts: resources.appendingPathComponent("Vela3Fast")))
            })
        try await manager.register(
            ModelRegistration(
                id: ModelID("vela3.1-fast"), capabilities: [.decision], memoryPolicy: .retain,
                artifactID: "vela3.1-fast", selectableModel: .init(modelID: "vela3.1-fast")
            ) { context in
                ProvidedCapabilities(
                    decision: try Vela31Decision(
                        context: context, artifacts: resources.appendingPathComponent("Vela31Fast")))
            })
        try await manager.register(
            ModelRegistration(
                id: ModelID("laya-multilingual"), capabilities: [.decision], memoryPolicy: .retain,
                artifactID: "laya-multilingual", selectableModel: .init(modelID: "laya-multilingual")
            ) { context in
                ProvidedCapabilities(
                    decision: try LayaDecision(
                        context: context, artifacts: resources.appendingPathComponent("LayaMultilingual")))
            })
    }
    static func registerVision(manager: ModelManager, resources: URL) async throws {
        try await manager.register(
            ModelRegistration(
                id: ModelID("yolo26n-pose"), capabilities: [.pose], memoryPolicy: .releaseWhenIdle,
                artifactID: "yolo26n-pose"
            ) {
                context in
                ProvidedCapabilities(
                    pose: try YOLOPose(context: context, artifacts: resources.appendingPathComponent("YOLOPose")))
            }, defaults: [.pose])
        try await manager.register(
            ModelRegistration(
                id: ModelID("retinaface"), capabilities: [.face], memoryPolicy: .releaseWhenIdle,
                artifactID: "retinaface"
            ) { context in
                ProvidedCapabilities(
                    face: try RetinaFace(context: context, artifacts: resources.appendingPathComponent("RetinaFace")))
            }, defaults: [.face])
        try await manager.register(
            ModelRegistration(
                id: ModelID("mediapipe-hand"), capabilities: [.hand], memoryPolicy: .releaseWhenIdle,
                artifactID: "mediapipe-hand"
            ) { context in
                ProvidedCapabilities(
                    hand: try MediaPipeHand(
                        context: context, artifacts: resources.appendingPathComponent("MediaPipeHand")))
            }, defaults: [.hand])
    }
}
