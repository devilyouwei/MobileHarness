import Foundation
import FunctionContracts
import UI

public final class HomeWindows: Sendable {
    private let controls: (any WindowControlCapability)?
    private let presentation: PresentationInteraction?
    public init(controls: (any WindowControlCapability)? = nil, presentation: PresentationInteraction? = nil) {
        self.controls = controls
        self.presentation = presentation
    }

    func supportsAction(_ name: String) -> Bool {
        let windowCommands: Set<String> = ["focus", "minimize", "maximize", "restore", "move", "close"]
        return windowCommands.contains(name) ? controls != nil : presentation != nil
    }
    var supportsState: Bool { presentation != nil }

    func windowList() async throws -> MultimodalContextSnapshot {
        guard let presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        return try await UIObservation.windowList(presentation)
    }

    func windowComponents() async throws -> MultimodalContextSnapshot {
        guard let presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        return try await UIObservation.windowComponents(presentation)
    }

    public func resize(invocation: any FunctionInput) async throws {
        guard let source = presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        let width = try args.requiredFiniteDouble("width", range: 120...Double.greatestFiniteMagnitude)
        let height = try args.requiredFiniteDouble("height", range: 96...Double.greatestFiniteMagnitude)
        try await source.windowExecution.resize(id, width: width, height: height)
    }

    public func operate(invocation: any FunctionInput) async throws
        -> String
    {
        guard let presentation = presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let snapshot = try args.requiredString("snapshotID", maximumUTF8Bytes: 64)
        let id = try args.requiredString("componentID", maximumUTF8Bytes: 256)
        let operation = try args.requiredEnum("operation", as: PresentationComponent.Operation.self)
        let value = invocation.call.parameters["value"]
        guard operation == .activate ? value == nil : value != nil, (value?.utf8.count ?? 0) <= 4096 else {
            throw ActionArguments.ValidationError.invalidValue("value")
        }
        return try await presentation.interact(
            snapshotID: snapshot, x: 0, y: 0, direction: nil,
            component: (id, operation, value), invocation: invocation)
    }

    public func focus(invocation: any FunctionInput) async throws {
        guard let windows = controls else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        try Task.checkCancellation()
        try await windows.performWindow(.focus, id: id, x: nil, y: nil, invocation: invocation)
    }

    public func minimize(invocation: any FunctionInput) async throws {
        guard let windows = controls else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        try Task.checkCancellation()
        try await windows.performWindow(.minimize, id: id, x: nil, y: nil, invocation: invocation)
    }

    public func maximize(invocation: any FunctionInput) async throws {
        guard let windows = controls else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        try Task.checkCancellation()
        try await windows.performWindow(.maximize, id: id, x: nil, y: nil, invocation: invocation)
    }

    public func restore(invocation: any FunctionInput) async throws {
        guard let windows = controls else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        try Task.checkCancellation()
        try await windows.performWindow(.restore, id: id, x: nil, y: nil, invocation: invocation)
    }

    public func move(invocation: any FunctionInput) async throws {
        guard let windows = controls else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        let x = try args.requiredFiniteDouble("x", range: 0...1)
        let y = try args.requiredFiniteDouble("y", range: 0...1)
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
            throw ActionArguments.ValidationError.invalidValue("position")
        }
        try Task.checkCancellation()
        try await windows.performWindow(.move, id: id, x: x, y: y, invocation: invocation)
    }

    public func close(invocation: any FunctionInput) async throws {
        guard let windows = controls else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        try Task.checkCancellation()
        try await windows.performWindow(.close, id: id, x: nil, y: nil, invocation: invocation)
    }

    public func snapshot(invocation: any FunctionInput) async throws
        -> String
    {
        guard let presentation = presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        let args = ActionArguments(invocation.call.parameters)

        let id = try windowID(args)
        return try await presentation.snapshot(window: id, invocation: invocation)
    }

    public func tap(invocation: any FunctionInput) async throws
        -> String
    {
        guard let presentation = presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        return try await PresentationInteraction.invokeInput(invocation, using: presentation, swipe: false)
    }

    public func swipe(invocation: any FunctionInput) async throws
        -> String
    {
        guard let presentation = presentation else { throw PresentationInteractionFailure(cause: .unavailable) }
        return try await PresentationInteraction.invokeInput(invocation, using: presentation, swipe: true)
    }

    public func inspectWindows(invocation: any FunctionInput) async throws -> String {
        try await UIObservation.describe(UIActionApp.windowsState.bound(to: UIActionApp(windows: self)))
    }

    private func windowID(_ arguments: ActionArguments) throws -> String {
        let id = try arguments.requiredString("windowID", maximumUTF8Bytes: 36)
        guard id.hasPrefix("window_"), let number = UInt64(id.dropFirst(7)), number > 0,
            id == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        return id
    }

}
