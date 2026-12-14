import FunctionContracts
import Synchronization

/// Shared admission gate for scheduled and direct execution. Closing admission does not assert native completion; cleanup is joined by
/// the engine lifecycle.
public final class ActionsAdmission: Sendable {
    private let available = Mutex(false)
    public init() {}
    public var isOpen: Bool { available.withLock { $0 } }
    func setOpen(_ value: Bool) { available.withLock { $0 = value } }
    public func check() throws { guard isOpen else { throw ActionSchedulingError.unavailable } }
}
