import Foundation
import FunctionContracts

public enum WindowActions {
    @Action(
        domain: "UI", module: "Window", title: "focus",
        doc:
            "Focus window; await presentation and required lifecycle.",
        parameters: [
            .init(
                "windowID", type: .string, required: true,
                description: "Actual ID from ui.windows.")
        ], timeout: .seconds(60))
    public static func focus(invocation: any FunctionInput, using windows: any WindowControlCapability) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID"])
        let raw = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        let id = raw
        guard raw.hasPrefix("window_"), let number = UInt64(raw.dropFirst(7)), number > 0, raw == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        try Task.checkCancellation()
        try await windows.performWindow(.focus, id: id, x: nil, y: nil, invocation: invocation)
    }
    @Action(
        domain: "UI", module: "Window", title: "minimize",
        doc:
            "Minimize window; await presentation and required lifecycle.",
        parameters: [
            .init(
                "windowID", type: .string, required: true,
                description: "Actual ID from ui.windows.")
        ], timeout: .seconds(60))
    public static func minimize(invocation: any FunctionInput, using windows: any WindowControlCapability) async throws
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID"])
        let raw = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        let id = raw
        guard raw.hasPrefix("window_"), let number = UInt64(raw.dropFirst(7)), number > 0, raw == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        try Task.checkCancellation()
        try await windows.performWindow(.minimize, id: id, x: nil, y: nil, invocation: invocation)
    }
    @Action(
        domain: "UI", module: "Window", title: "maximize",
        doc:
            "Maximize window; await presentation and required lifecycle.",
        parameters: [
            .init(
                "windowID", type: .string, required: true,
                description: "Actual ID from ui.windows.")
        ], timeout: .seconds(60))
    public static func maximize(invocation: any FunctionInput, using windows: any WindowControlCapability) async throws
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID"])
        let raw = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        let id = raw
        guard raw.hasPrefix("window_"), let number = UInt64(raw.dropFirst(7)), number > 0, raw == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        try Task.checkCancellation()
        try await windows.performWindow(.maximize, id: id, x: nil, y: nil, invocation: invocation)
    }
    @Action(
        domain: "UI", module: "Window", title: "restore",
        doc:
            "Restore window; await presentation and required lifecycle.",
        parameters: [
            .init(
                "windowID", type: .string, required: true,
                description: "Actual ID from ui.windows.")
        ], timeout: .seconds(60))
    public static func restore(invocation: any FunctionInput, using windows: any WindowControlCapability) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID"])
        let raw = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        let id = raw
        guard raw.hasPrefix("window_"), let number = UInt64(raw.dropFirst(7)), number > 0, raw == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        try Task.checkCancellation()
        try await windows.performWindow(.restore, id: id, x: nil, y: nil, invocation: invocation)
    }
    @Action(
        domain: "UI", module: "Window", title: "move",
        doc:
            "Move window; await presentation and required lifecycle.",
        parameters: [
            .init(
                "windowID", type: .string, required: true,
                description: "Actual ID from ui.windows."),
            .init("x", type: .number, required: true, description: "Horizontal safe-area position, 0...1."),
            .init("y", type: .number, required: true, description: "Vertical safe-area position, 0...1."),
        ], timeout: .seconds(60))
    public static func move(invocation: any FunctionInput, using windows: any WindowControlCapability) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID", "x", "y"])
        let raw = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        let id = raw
        guard raw.hasPrefix("window_"), let number = UInt64(raw.dropFirst(7)), number > 0, raw == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        let x = try args.requiredFiniteDouble("x", range: 0...1)
        let y = try args.requiredFiniteDouble("y", range: 0...1)
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
            throw ActionArguments.ValidationError.invalidValue("position")
        }
        try Task.checkCancellation()
        try await windows.performWindow(.move, id: id, x: x, y: y, invocation: invocation)
    }
    @Action(
        domain: "UI", module: "Window", title: "close",
        doc:
            "Close window; await presentation and required lifecycle.",
        parameters: [
            .init(
                "windowID", type: .string, required: true,
                description: "Actual ID from ui.windows.")
        ], timeout: .seconds(60))
    public static func close(invocation: any FunctionInput, using windows: any WindowControlCapability) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID"])
        let raw = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        let id = raw
        guard raw.hasPrefix("window_"), let number = UInt64(raw.dropFirst(7)), number > 0, raw == "window_\(number)"
        else { throw ActionArguments.ValidationError.invalidValue("windowID") }
        try Task.checkCancellation()
        try await windows.performWindow(.close, id: id, x: nil, y: nil, invocation: invocation)
    }

    @Action(
        domain: "UI", module: "Window", title: "snapshot",
        doc: "Capture the visible App window after bringing it forward.",
        parameters: [
            .init("windowID", type: .string, required: true, description: "Actual window_N from ui.windows.")
        ], timeout: .seconds(30))
    static func snapshot(invocation: any FunctionInput, using presentation: PresentationInteraction) async throws
        -> String
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["windowID"])
        let id = try args.requiredString("windowID", maximumUTF8Bytes: 36)
        guard id.hasPrefix("window_"), let value = UInt64(id.dropFirst(7)), value > 0, id == "window_\(value)" else {
            throw ActionArguments.ValidationError.invalidValue("windowID")
        }
        return try await presentation.snapshot(target: .window(id), invocation: invocation)
    }

    @Action(
        domain: "UI", module: "Window", title: "tap",
        doc: "Activate an App-owned control at a point in the identified screenshot.",
        parameters: [
            .init(
                "snapshotID", type: .string, required: true,
                description: "ui_snapshot_ ID returned by Window.snapshot for this target."),
            .init("x", type: .number, required: true, description: "Horizontal fraction of the image."),
            .init("y", type: .number, required: true, description: "Vertical fraction of the image."),
        ], timeout: .seconds(30))
    static func tap(invocation: any FunctionInput, using presentation: PresentationInteraction) async throws
        -> String
    {
        try await PresentationInteraction.invokeInput(invocation, using: presentation, window: true, swipe: false)
    }

    @Action(
        domain: "UI", module: "Window", title: "swipe",
        doc: "Scroll the App-owned region under a point in the screenshot. Direction is the motion of the finger.",
        parameters: [
            .init(
                "snapshotID", type: .string, required: true,
                description: "ui_snapshot_ ID returned by Window.snapshot for this target."),
            .init("x", type: .number, required: true, description: "Horizontal fraction of the image."),
            .init("y", type: .number, required: true, description: "Vertical fraction of the image."),
            .init("direction", type: .string, required: true, description: "up or down."),
        ], timeout: .seconds(30))
    static func swipe(invocation: any FunctionInput, using presentation: PresentationInteraction) async throws
        -> String
    {
        try await PresentationInteraction.invokeInput(invocation, using: presentation, window: true, swipe: true)
    }
}
