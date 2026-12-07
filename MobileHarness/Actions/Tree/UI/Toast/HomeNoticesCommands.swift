import Foundation
import FunctionContracts
import UI

public final class HomeNotices: Sendable {
    private let source: PresentationInteraction
    public init(source: PresentationInteraction) { self.source = source }

    @MainActor func visible() async throws
        -> MultimodalContextSnapshot
    {
        guard let notices = source.notices else { throw PresentationInteractionFailure(cause: .unavailable) }
        let value = notices.visibleNotice.map { ToastInfo(id: $0.reference, tone: $0.tone == .info ? "info" : "error") }
        return .init(facts: try JSONEncoder().encode(value))
    }

    @MainActor

    public func showToast(invocation: any FunctionInput) async throws -> String {
        let args = ActionArguments(invocation.call.parameters)

        let text = try args.requiredString("text", maximumUTF8Bytes: 512)
        guard let notices = source.notices, source.windows.available else {
            throw PresentationInteractionFailure(cause: .unavailable)
        }
        let previous = notices.visibleNotice?.reference
        notices.notify(text, tone: .info)
        guard let id = notices.visibleNotice?.reference, id != previous else {
            throw PresentationInteractionFailure(cause: .unavailable)
        }
        return id
    }

    @MainActor

    public func dismissToast(invocation: any FunctionInput) async throws {
        let args = ActionArguments(invocation.call.parameters)

        let id = try args.requiredString("id", maximumUTF8Bytes: 256)
        guard let notices = source.notices, source.windows.available else {
            throw PresentationInteractionFailure(cause: .unavailable)
        }
        guard let notice = notices.visibleNotice, notice.reference == id else {
            throw PresentationInteractionFailure(cause: .staleSnapshot)
        }
        notices.dismissToast(id: notice.id)
    }

    public func inspectToast(invocation: any FunctionInput) async throws -> String {
        try await UIObservation.describe(UIToast.visibleState.bound(to: UIToast(notices: self)))
    }
}

@State(fields: .reflected)
struct ToastInfo: ActionStateReflecting {
    let id: String
    let tone: String
}
