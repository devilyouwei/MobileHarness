import FunctionContracts

/// Background visual/following controls. No photo window is created by these functions.
public final class CameraPerception: Sendable {
    private let camera: any CameraControlCapability
    public init(camera: any CameraControlCapability) { self.camera = camera }

    public func openVision(invocation: any FunctionInput) async throws {
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try await camera.setPerceptionEnabled(true, invocation: invocation)
    }

    public func closeVision(invocation: any FunctionInput)
        async throws
    {
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try await camera.setPerceptionEnabled(false, invocation: invocation)
    }

    public func retryVision(invocation: any FunctionInput)
        async throws
    {
        try ActionArguments(invocation.call.parameters).validateAllowedKeys([])
        try await camera.setPerceptionEnabled(true, invocation: invocation)
    }

    public func flipVision(invocation: any FunctionInput) async throws {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["facing"])
        let facing = try args.requiredEnum("facing", as: CameraActions.Facing.self)
        try Task.checkCancellation()
        try await camera.flipPerception(facing, invocation: invocation)
    }
}
