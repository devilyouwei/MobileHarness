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
    enum Target: Equatable {
        case window(String)
        case page(String)
        var reference: String {
            switch self {
            case .window(let id), .page(let id): id
            }
        }
    }

    struct Receipt: Encodable {
        let snapshotID: String
        let targetID: String
        let capturedAt: Date
        let width: Int
        let height: Int
    }

    #if os(iOS)
        private struct Capture {
            let target: Target
            let scope: String
            let navigationGeneration: UUID
            let sceneGeneration: UUID
            let windowRevision: UInt64?
            let receipt: Receipt
            let image: PresentationImage
            let expiresAt: ContinuousClock.Instant
        }

        private let windows: WindowState
        private let navigation: NavigationState
        private let windowExecution: WindowExecutionService
        private var captures: [Capture] = []
        private var inFlight = false
        private var stopped = false
        private var revision: UInt64 = 0
    #endif

    public init(windows: WindowState, navigation: NavigationState, windowExecution: WindowExecutionService) {
        #if os(iOS)
            self.windows = windows
            self.navigation = navigation
            self.windowExecution = windowExecution
        #endif
    }

    func snapshot(target: Target, invocation: any FunctionInput) async throws -> String {
        #if os(iOS)
            guard !stopped else { throw PresentationInteractionFailure(cause: .unavailable) }
            guard !inFlight else { throw PresentationInteractionFailure(cause: .busy) }
            inFlight = true
            defer { inFlight = false }
            do {
                guard windows.available else { throw PresentationCaptureError.unavailable }
                let sceneGeneration = windows.generation
                let id: UUID?
                switch target {
                case .window(let reference):
                    guard windows.isHostVisible, navigation.presentedPageID == "home" else {
                        throw PresentationCaptureError.unavailable
                    }
                    let homeGeneration = navigation.generation
                    let windowID = try windows.resolve(reference: reference)
                    id = windowID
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
                case .page(let reference):
                    id = nil
                    try navigation.showCapturePage(id: reference)
                }
                let generation = navigation.generation
                let source = try await presented(
                    target: target, id: id, generation: generation, sceneGeneration: sceneGeneration)
                let image = try source.screenshot()
                try Task.checkCancellation()
                let scope = invocation.context.sessionID
                let receipt = Receipt(
                    snapshotID: "ui_snapshot_" + UUID().uuidString, targetID: target.reference, capturedAt: .now,
                    width: image.width, height: image.height)
                let windowRevision = try id.map { try windows.find($0).revision }
                let capture = Capture(
                    target: target, scope: scope, navigationGeneration: generation, sceneGeneration: sceneGeneration,
                    windowRevision: windowRevision,
                    receipt: receipt, image: image, expiresAt: ContinuousClock.now + .seconds(90))
                captures.append(capture)
                if captures.count > 2 { captures.removeFirst() }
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
        window: Bool, snapshotID: String, x: Double, y: Double, direction: PresentationSwipeDirection?,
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
                        $0.scope == invocation.context.sessionID && $0.receipt.snapshotID == snapshotID
                    }), capture.navigationGeneration == navigation.generation,
                    capture.sceneGeneration == windows.generation, windows.available,
                    !invalidated.contains(snapshotID),
                    ContinuousClock.now < capture.expiresAt
                else { throw PresentationCaptureError.staleSnapshot }
                let surface: PresentationSurface?
                switch capture.target {
                case .window(let reference) where window:
                    let id = try windows.resolve(reference: reference)
                    guard try windows.find(id).revision == capture.windowRevision else {
                        throw PresentationCaptureError.staleSnapshot
                    }
                    surface = windows.captureSurface(id: id)
                case .page(let reference) where !window:
                    surface = navigation.captureSurface(pageID: reference)
                default:
                    throw PresentationCaptureError.staleSnapshot
                }
                guard let surface else { throw PresentationCaptureError.staleSnapshot }
                if let direction {
                    let moved = try surface.swipe(capture.image, x: x, y: y, direction: direction)
                    if moved {
                        invalidateInput(for: capture)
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

    public func snapshots(scope: String) throws -> MultimodalContextSnapshot {
        #if os(iOS)
            let selected = captures.filter {
                $0.scope == scope && ContinuousClock.now < $0.expiresAt
            }
            return .init(
                facts: try JSONEncoder().encode(selected.map(\.receipt)), revision: revision,
                images: selected.map {
                    ContextImage(
                        id: $0.receipt.snapshotID, width: $0.image.width, height: $0.image.height,
                        data: $0.image.data, resourceScope: scope)
                }, resourceScope: scope)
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
            invalidated.insert(capture.receipt.snapshotID)
        }

        private func presented(target: Target, id: UUID?, generation: UUID, sceneGeneration: UUID) async throws
            -> PresentationSurface
        {
            let deadline = ContinuousClock.now + .seconds(8)
            while ContinuousClock.now < deadline {
                try Task.checkCancellation()
                guard !stopped, navigation.generation == generation, windows.generation == sceneGeneration,
                    windows.available
                else { throw PresentationCaptureError.staleSnapshot }
                let surface: PresentationSurface?
                if let id {
                    guard windows.available, windows.isHostVisible else { throw PresentationCaptureError.unavailable }
                    _ = try windows.find(id)
                    surface = windows.captureSurface(id: id)
                } else {
                    surface = navigation.captureSurface(pageID: target.reference)
                }
                if let surface {
                    try await Task.sleep(for: .milliseconds(35))
                    guard !stopped, navigation.generation == generation, windows.generation == sceneGeneration,
                        windows.available
                    else { throw PresentationCaptureError.staleSnapshot }
                    let confirmed: PresentationSurface?
                    if let id {
                        confirmed = windows.captureSurface(id: id)
                    } else {
                        confirmed = navigation.captureSurface(pageID: target.reference)
                    }
                    if let confirmed, confirmed.identity == surface.identity { return confirmed }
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
        _ invocation: any FunctionInput, using presentation: PresentationInteraction, window: Bool, swipe: Bool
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
            let source = window ? "Window.snapshot" : "AppPage.snapshot"
            let action = swipe ? "Web.navigate for page scrolling" : "Web.tap for a link or button"
            throw ActionExecutionFailure(
                code: .init(rawValue: "uiCapture.wrongSnapshotSource"),
                message:
                    "This image is a Web viewport. Use \(action). For App controls use the snapshotID and coordinates from \(source)."
            )
        }
        return try await presentation.interact(
            window: window, snapshotID: id, x: x, y: y, direction: direction, invocation: invocation)
    }
}
