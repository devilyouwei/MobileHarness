import Foundation
import FunctionContracts
import UI

public struct PresentationInteractionFailure: LocalizedError, ActionExecutionFailureProviding {
    let cause: PresentationCaptureError
    public var errorDescription: String? { cause.rawValue }
    public var executionFailureCode: ActionExecutionFailureCode { .init(rawValue: "uiCapture." + cause.rawValue) }
}

@MainActor
public final class PresentationInteraction {
    struct Receipt: Encodable {
        let snapshotID: String
        let targetID: String
        let capturedAt: Date
        let width: Int
        let height: Int
        let components: [PresentationComponent]
    }

    #if os(iOS)
        private struct Capture {
            let target: String
            let navigationGeneration: UUID
            let sceneGeneration: UUID
            let windowRevision: UInt64
            let receipt: Receipt
            let image: PresentationImage
            let expiresAt: ContinuousClock.Instant
        }

        private var snapshotNumber: UInt64 = 0
        private var captures: [Capture] = []
        private var inFlight = false
        private var stopped = false
        private var revision: UInt64 = 0
    #endif

    let windowExecution: WindowExecutionService
    let windows: WindowState
    let navigation: NavigationState
    let notices: HomeNoticeState?

    public init(
        windows: WindowState, navigation: NavigationState, windowExecution: WindowExecutionService,
        notices: HomeNoticeState? = nil
    ) {
        self.windows = windows
        self.navigation = navigation
        self.notices = notices
        self.windowExecution = windowExecution
    }

    func snapshot(window reference: String, invocation: any FunctionInput) async throws -> String {
        #if os(iOS)
            guard !stopped else { throw PresentationInteractionFailure(cause: .unavailable) }
            guard !inFlight else { throw PresentationInteractionFailure(cause: .busy) }
            inFlight = true
            defer { inFlight = false }
            do {
                guard windows.available else { throw PresentationCaptureError.unavailable }
                let sceneGeneration = windows.generation
                guard windows.isHostVisible, navigation.isHomePresented else {
                    throw PresentationCaptureError.unavailable
                }
                let homeGeneration = navigation.generation
                let windowID = try windows.resolve(reference: reference)
                if try windows.find(windowID).mode == .minimized {
                    try await windowExecution.performWindow(
                        .restore, id: reference, x: nil, y: nil, invocation: invocation)
                }
                guard navigation.generation == homeGeneration, windows.generation == sceneGeneration,
                    windows.isHostVisible, !stopped
                else { throw PresentationCaptureError.staleSnapshot }
                if windows.focusedID != windowID {
                    try await windowExecution.performWindow(
                        .focus, id: reference, x: nil, y: nil, invocation: invocation)
                }
                let source = try await presented(
                    id: windowID, generation: homeGeneration, sceneGeneration: sceneGeneration)
                let image = try source.screenshot()
                try Task.checkCancellation()
                guard snapshotNumber < UInt64.max else { throw PresentationCaptureError.unavailable }
                snapshotNumber += 1
                let receipt = Receipt(
                    snapshotID: "ui_snapshot_\(snapshotNumber)", targetID: reference, capturedAt: .now,
                    width: image.width, height: image.height, components: image.visibleComponents)
                let windowRevision = try windows.find(windowID).revision
                let capture = Capture(
                    target: reference, navigationGeneration: homeGeneration,
                    sceneGeneration: sceneGeneration,
                    windowRevision: windowRevision,
                    receipt: receipt, image: image, expiresAt: ContinuousClock.now + .seconds(90))
                for previous in captures where previous.target == reference {
                    invalidated.insert(previous.receipt.snapshotID)
                }
                captures.removeAll { $0.target == reference }
                captures.append(capture)
                invalidated.formIntersection(captures.map(\.receipt.snapshotID))
                revision += 1
                return try Self.json(receipt)
            } catch let error as PresentationCaptureError {
                throw PresentationInteractionFailure(cause: error)
            }
        #else
            throw PresentationInteractionFailure(cause: .unavailable)
        #endif
    }

    func interact(
        snapshotID: String, x: Double, y: Double, direction: PresentationSwipeDirection?,
        component: (id: String, operation: PresentationComponent.Operation, value: String?)? = nil,
        invocation: any FunctionInput
    ) async throws -> String {
        #if os(iOS)
            guard !stopped else { throw PresentationInteractionFailure(cause: .unavailable) }
            guard !inFlight else { throw PresentationInteractionFailure(cause: .busy) }
            inFlight = true
            defer { inFlight = false }
            do {
                guard
                    let capture = captures.last(where: {
                        $0.receipt.snapshotID == snapshotID
                    }), capture.navigationGeneration == navigation.generation,
                    capture.sceneGeneration == windows.generation, windows.available,
                    !invalidated.contains(snapshotID),
                    ContinuousClock.now < capture.expiresAt
                else { throw PresentationCaptureError.staleSnapshot }
                let id = try windows.resolve(reference: capture.target)
                guard try windows.find(id).revision == capture.windowRevision else {
                    throw PresentationCaptureError.staleSnapshot
                }
                guard windows.isHostVisible, navigation.isHomePresented,
                    let surface = windows.captureSurface(id: id)
                else { throw PresentationCaptureError.staleSnapshot }
                if let component {
                    try surface.operate(
                        capture.image, id: component.id, operation: component.operation, value: component.value)
                    invalidateInput(for: capture)
                    return try Self.json([
                        "status": "dispatched", "componentID": component.id, "snapshotID": snapshotID,
                    ])
                }
                if let direction {
                    let moved = try surface.swipe(capture.image, x: x, y: y, direction: direction)
                    invalidateInput(for: capture)
                    if moved {
                        try await Task.sleep(for: .milliseconds(35))
                    }
                    return try Self.json(["status": moved ? "scrolled" : "boundary", "snapshotID": snapshotID])
                }
                try surface.tap(capture.image, x: x, y: y)
                invalidateInput(for: capture)
                return try Self.json(["status": "activated", "snapshotID": snapshotID])
            } catch let error as PresentationCaptureError {
                throw PresentationInteractionFailure(cause: error)
            }
        #else
            throw PresentationInteractionFailure(cause: .unavailable)
        #endif
    }

    public func snapshots() throws -> MultimodalContextSnapshot {
        #if os(iOS)
            let selected = captures.filter {
                ContinuousClock.now < $0.expiresAt
            }
            return .init(
                facts: try JSONEncoder().encode(selected.map(\.receipt)), revision: revision,
                images: selected.map {
                    ContextImage(
                        id: $0.receipt.snapshotID, width: $0.image.width, height: $0.image.height,
                        data: $0.image.data)
                })
        #else
            return .init(facts: Data("[]".utf8))
        #endif
    }

    func stop() {
        #if os(iOS)
            stopped = true
            captures.removeAll()
            invalidated.removeAll()
        #endif
    }

    #if os(iOS)
        private var invalidated: Set<String> = []

        private func invalidateInput(for capture: Capture) {
            invalidated.formIntersection(captures.map(\.receipt.snapshotID))
            for prior in captures where prior.target == capture.target {
                invalidated.insert(prior.receipt.snapshotID)
            }
        }

        private func presented(id: UUID, generation: UUID, sceneGeneration: UUID) async throws
            -> PresentationSurface
        {
            let deadline = ContinuousClock.now + .seconds(8)
            while ContinuousClock.now < deadline {
                try Task.checkCancellation()
                guard !stopped, navigation.generation == generation, windows.generation == sceneGeneration,
                    windows.available
                else { throw PresentationCaptureError.staleSnapshot }
                guard windows.isHostVisible, navigation.isHomePresented else {
                    throw PresentationCaptureError.unavailable
                }
                _ = try windows.find(id)
                if let surface = windows.captureSurface(id: id) {
                    try await Task.sleep(for: .milliseconds(35))
                    guard !stopped, navigation.generation == generation, windows.generation == sceneGeneration,
                        windows.available
                    else { throw PresentationCaptureError.staleSnapshot }
                    if let confirmed = windows.captureSurface(id: id), confirmed.identity == surface.identity {
                        return confirmed
                    }
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw PresentationCaptureError.timedOut
        }
    #endif

    private static func json(_ value: some Encodable) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}

extension PresentationInteraction {
    static func invokeInput(
        _ invocation: any FunctionInput, using presentation: PresentationInteraction, swipe: Bool
    ) async throws -> String {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(swipe ? ["snapshotID", "x", "y", "direction"] : ["snapshotID", "x", "y"])
        let id = try args.requiredString("snapshotID", maximumUTF8Bytes: 64)
        let x = try args.requiredFiniteDouble("x", range: 0...1)
        let y = try args.requiredFiniteDouble("y", range: 0...1)
        guard x < 1, y < 1 else { throw ActionArguments.ValidationError.invalidValue("position") }
        let direction: PresentationSwipeDirection?
        if swipe {
            let value = try args.requiredString("direction", maximumUTF8Bytes: 4)
            guard let parsed = PresentationSwipeDirection(rawValue: value) else {
                throw ActionArguments.ValidationError.invalidValue("direction")
            }
            direction = parsed
        } else {
            direction = nil
        }
        try Task.checkCancellation()
        if id.hasPrefix("web_snapshot_") {
            let action = swipe ? "Web.navigate for page scrolling" : "Web.tap for a link or button"
            throw ActionExecutionFailure(
                code: .init(rawValue: "uiCapture.wrongSnapshotSource"),
                message:
                    "This image is a Web viewport. Use \(action). For Home window controls use the snapshotID and coordinates from UI.snapshot."
            )
        }
        return try await presentation.interact(
            snapshotID: id, x: x, y: y, direction: direction, invocation: invocation)
    }
}
