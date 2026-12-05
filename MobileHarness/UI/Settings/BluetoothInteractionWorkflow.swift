import Foundation

/// Root-owned bounded intent adapter. Native recovery and accepted manual workers outlive pages.
@MainActor public final class BluetoothInteractionWorkflow: BluetoothControlling {
    private let state: any DeviceSettingsPresenting
    private let perform: ([String: String]) async throws -> DeviceReply
    private let fenceStop: () -> String
    private var fence: String
    private var pending: [[String: String]] = []
    private var motors: [Int: Double] = [:]
    private var worker: Task<Void, Never>?
    private var controlWorker: Task<Void, Never>?
    private var closed = false
    public init(
        state: any DeviceSettingsPresenting, initialFence: String, fenceStop: @escaping () -> String,
        perform: @escaping ([String: String]) async throws -> DeviceReply
    ) {
        self.state = state
        self.fence = initialFence
        self.fenceStop = fenceStop
        self.perform = perform
    }
    public func waitUntilIdle() async {
        await worker?.value
        await controlWorker?.value
    }
    public func shutdown() async {
        closed = true
        replaceMotion()
        pending.removeAll()
        let task = worker
        let control = controlWorker
        task?.cancel()
        control?.cancel()
        await task?.value
        await control?.value
    }
    public func reconnect(_ id: String) { submit(["operation": "reconnect", "id": id]) }
    public func refreshDevice() async {
        submit(["operation": "refresh"])
        await worker?.value
    }
    public func tryAction(_ action: BluetoothArmAction) {
        replaceMotion()
        submit(["operation": "preset", "action": action.rawValue], priority: action == .reset)
    }
    public func setMotorVelocity(id: Int, value: Double) {
        guard !closed else {
            state.present(.error("Device controls are closed"))
            return
        }
        guard (1...6).contains(id), value.isFinite, (-1...1).contains(value) else {
            state.present(.error("Invalid motor controls"))
            return
        }
        motors[id] = value
        drain()
    }
    public func stopMotorControl() {
        replaceMotion()
    }
    public func scan() async throws -> [BluetoothDeviceRow] {
        guard !closed else { throw UIRequestError.unavailable }
        let reply = try await perform(["operation": "scan", "fence": fence])
        guard case .nearby(let devices) = reply else { throw UIRequestError.stale }
        return devices
    }
    public func connect(_ id: String) { submit(["operation": "connect", "id": id]) }
    public func disconnect() {
        replaceMotion()
        submit(["operation": "disconnect"], priority: true)
    }
    public func forget() {
        replaceMotion()
        submit(["operation": "forget"], priority: true)
    }
    private func replaceMotion() {
        fence = fenceStop()
        motors.removeAll()
        pending.removeAll { $0["operation"] == "preset" || $0["operation"] == "motorVelocity" }
    }
    private func submit(_ request: [String: String], priority: Bool = false) {
        guard !closed else {
            state.present(.error("Device controls are closed"))
            return
        }
        var request = request
        request["fence"] = fence
        if ["stopScan", "disconnect", "forget"].contains(request["operation"] ?? "") {
            guard controlWorker == nil else {
                state.present(.error("Device controls are busy. Try again."))
                return
            }
            controlWorker = Task {
                defer { controlWorker = nil }
                do { _ = try await perform(request) } catch {
                    if request["fence"] == fence {
                        state.present(.error("Device operation failed: " + error.localizedDescription))
                    }
                }
            }
            return
        }
        if pending.contains(request) { return }
        guard pending.count < 16 else {
            state.present(.error("Too many device operations. Try again."))
            return
        }
        if priority { pending.insert(request, at: 0) } else { pending.append(request) }
        drain()
    }
    private func drain() {
        guard worker == nil else { return }
        worker = Task {
            defer { worker = nil }
            while !closed, !Task.isCancelled, !pending.isEmpty || !motors.isEmpty {
                let request: [String: String]
                if !pending.isEmpty {
                    request = pending.removeFirst()
                } else if let id = motors.keys.min(), let value = motors.removeValue(forKey: id) {
                    request = [
                        "operation": "motorVelocity", "id": String(id), "value": String(value),
                        "fence": fence,
                    ]
                } else {
                    break
                }
                do { _ = try await perform(request) } catch {
                    if request["fence"] == fence {
                        state.present(.error("Device operation failed: " + error.localizedDescription))
                    }
                }
            }
        }
    }
}
