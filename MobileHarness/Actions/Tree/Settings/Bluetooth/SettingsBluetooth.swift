import Foundation
import FunctionContracts
import StorageCore
import UI

@Node(path: "Settings.Bluetooth", doc: "Settings.Bluetooth")
public final class SettingsBluetooth: CapabilityModule {
    private let connectionSource: BluetoothConnection?
    private let indicatorSource: BluetoothIndicator?
    private let viewSource: BluetoothView?
    init(
        connection: BluetoothConnection? = nil,
        indicator: BluetoothIndicator? = nil,
        view: BluetoothView? = nil
    ) {
        self.connectionSource = connection
        self.indicatorSource = indicator
        self.viewSource = view
    }

    public var definitions: [ActionFunction] {
        nodeFunctions.filter { function in
            switch function.path.function {
            case "control", "readStatus": return connectionSource != nil
            case "showBluetoothHome": return indicatorSource != nil
            default: return false
            }
        }
    }

    public var appStates: [BoundAppState] {
        nodeStates.filter { state in
            switch state.declaration.path.function {
            case "connection": return viewSource != nil
            default: return false
            }
        }
    }

    @Action(
        name: "control",
        parameters: [
            .init("operation", values: ["scan", "stopScan", "connect", "reconnect", "disconnect", "forget"]),
            .init("id", required: false), .init("fence", required: false),
        ], timeout: .seconds(60))
    public func control(invocation: any FunctionInput) async throws -> String {
        guard let source = connectionSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.control(invocation: invocation)
    }

    @Action(name: "readStatus", parameters: [])
    public func readStatus(invocation: any FunctionInput) async throws -> String {
        guard let source = connectionSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.readStatus(invocation: invocation)
    }

    @State(name: "connection", type: BluetoothViewFacts.stateSchema)
    public func connection() async throws -> MultimodalContextSnapshot {
        guard let source = viewSource else { throw ActionExecutionError.invalidInvocation }
        return try await source.current()
    }

    @Action(
        name: "showBluetoothHome", parameters: [.init("phase"), .init("revision", type: .integer)], timeout: .seconds(5)
    )
    public func showBluetoothHome(invocation: any FunctionInput) async throws {
        guard let source = indicatorSource else { throw ActionExecutionError.invalidInvocation }
        try await source.showBluetoothHome(invocation: invocation)
    }
}
