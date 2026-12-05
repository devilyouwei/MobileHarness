import FunctionContracts

public final class BluetoothIndicator: Sendable {
    private let presentation: (any BluetoothStatusPresentationCapability)?
    public init(presentation: (any BluetoothStatusPresentationCapability)? = nil) {
        self.presentation = presentation
    }

    private func bluetoothStatus(_ invocation: any FunctionInput) throws -> (BluetoothPresentationPhase, UInt64) {
        guard Set(invocation.call.parameters.keys) == ["phase", "revision"],
            let raw = invocation.call.parameters["phase"], let phase = BluetoothPresentationPhase(rawValue: raw),
            let rawRevision = invocation.call.parameters["revision"], let revision = UInt64(rawRevision), revision > 0
        else { throw UIActions.PresentationError.invalidCall }
        return (phase, revision)
    }

    public func showBluetoothHome(invocation: any FunctionInput) async throws {
        guard let presentation else { throw UIActions.PresentationError.invalidCall }
        try Task.checkCancellation()
        let (phase, revision) = try bluetoothStatus(invocation)
        try await presentation.presentBluetoothHome(phase, revision: revision, invocation: invocation)
    }
}
