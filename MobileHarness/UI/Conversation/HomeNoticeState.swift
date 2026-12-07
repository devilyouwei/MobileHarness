import Foundation
import Observation

@MainActor
@Observable
public final class HomeNoticeState {
    @ObservationIgnored var presentationAdmission: UIPresentationAdmission?

    public init() {}

    public private(set) var visibleNotice: HomeNotice?
    public var errorToast: ExecutionIssue? { visibleNotice?.issue }
    @ObservationIgnored var toastDuration = Duration.seconds(8)
    @ObservationIgnored private var toastExpiry: Task<Void, Never>?
    @ObservationIgnored private var toastNumber: UInt64 = 0
    private var toastKeys: [String] = []
    public func dismissToast(id: String) { if visibleNotice?.id == id { visibleNotice = nil } }
    public func offerToast(_ issue: ExecutionIssue, now: Date = Date()) {
        // Stale and repeated evidence remains available in the log.
        guard presentationAdmission?.active ?? true, issue.context?.callID == nil,
            (-5...15).contains(now.timeIntervalSince(issue.time))
        else { return }
        let key = "\(issue.source)|\(issue.inputID ?? issue.id)|\(issue.message)"
        guard !toastKeys.contains(key) else { return }
        toastKeys.append(key)
        toastKeys = Array(toastKeys.suffix(100))
        toastNumber += 1
        present(
            HomeNotice(
                id: issue.id, reference: "toast_\(toastNumber)",
                text: issue.userMessage ?? issue.message.replacingOccurrences(of: "agent.error: ", with: ""),
                tone: .error, issue: issue), duration: toastDuration)
    }
    public func notify(_ text: String, tone: HomeNotice.Tone) {
        guard presentationAdmission?.active ?? true, !text.isEmpty else { return }
        toastNumber += 1
        let reference = "toast_\(toastNumber)"
        present(
            HomeNotice(id: reference, reference: reference, text: text, tone: tone, issue: nil),
            duration: tone == .info ? .seconds(3) : toastDuration)
    }
    private func present(_ notice: HomeNotice, duration: Duration) {
        visibleNotice = notice
        let previous = toastExpiry
        previous?.cancel()
        toastExpiry = Task { [weak self] in
            await previous?.value
            do { try await Task.sleep(for: duration) } catch { return }
            self?.dismissToast(id: notice.id)
        }
    }
    deinit { toastExpiry?.cancel() }
    func stopPresentation() async {
        toastExpiry?.cancel()
        await toastExpiry?.value
        toastExpiry = nil
        visibleNotice = nil
    }
}

/// One transient notification in the root's bottom overlay.
public struct HomeNotice: Sendable, Equatable {
    public enum Tone: Sendable { case info, error }
    public let id: String
    public let reference: String
    public let text: String
    public let tone: Tone
    fileprivate let issue: ExecutionIssue?
}
