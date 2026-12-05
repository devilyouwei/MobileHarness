import Foundation
import Observation

#if os(iOS)
    import UIKit
    import SwiftUI
#endif

@MainActor
public final class UINavigationContainer {

    public let state = NavigationState()
    public var presentation: any NavigationPresenting { state }
    init(admission: UIPresentationAdmission) {
        state.presentationAdmission = admission
    }
}

public struct AppDestination: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String
    private init(_ id: String) { rawValue = id }
    public init?(rawValue: String) {
        guard Self.builtIns.contains(Self(rawValue)) || Self.validPageID(rawValue) else { return nil }
        self.init(rawValue)
    }
    private static func validPageID(_ id: String) -> Bool {
        guard id.hasPrefix("appPage:"), id.utf8.count <= 160 else { return false }
        let parts = id.dropFirst(8).split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2
            && parts.allSatisfy { part in
                !part.isEmpty
                    && part.utf8.allSatisfy {
                        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
                    }
            }
    }
    public var contributedID: String? { rawValue.hasPrefix("appPage:") ? String(rawValue.dropFirst(8)) : nil }
    public static let settings = Self("settings")
    public static let language = Self("language")
    public static let speech = Self("speech")
    public static let recognition = Self("recognition")
    public static let synthesis = Self("synthesis")
    public static let vision = Self("vision")
    public static let decision = Self("decision")
    public static let bluetooth = Self("bluetooth")
    public static let assistantHistory = Self("assistantHistory")
    public static let writerHistory = Self("writerHistory")
    public static let album = Self("album")
    public static let assistantBrain = Self("assistantBrain")
    public static let writerBrain = Self("writerBrain")
    private static let builtIns: Set<Self> = [
        .settings, .language, .speech, .recognition, .synthesis, .vision, .decision, .bluetooth, .assistantHistory,
        .writerHistory, .album, .assistantBrain, .writerBrain,
    ]
    var agentBrain: AgentBrain? {
        switch self {
        case .assistantBrain: .assistant
        case .writerBrain: .writer
        case .decision: .decision
        default: nil
        }
    }
}
@MainActor
@Observable
public final class NavigationState {
    #if os(iOS)
        @ObservationIgnored private var pageViews: [AppDestination: @MainActor () -> AnyView] = [:]

        /// Register a source-built page before navigating to its returned route.
        public func registerPage<Content: View>(
            app: String, page: String, @ViewBuilder content: @escaping @MainActor () -> Content
        ) throws -> AppDestination {
            guard presentationAdmission?.stopped != true,
                let route = AppDestination(rawValue: "appPage:" + app + "." + page),
                pageViews[route] == nil
            else { throw PresentationCaptureError.unsupportedTarget }
            pageViews[route] = { AnyView(content()) }
            return route
        }
        public func unregisterPage(_ route: AppDestination) throws {
            guard !path.contains(route) else { throw PresentationCaptureError.busy }
            pageViews.removeValue(forKey: route)
        }
        func removePageRenderers() { pageViews.removeAll() }
        func registeredPage(_ route: AppDestination) -> AnyView? { pageViews[route]?() }

    #endif
    @ObservationIgnored var presentationAdmission: UIPresentationAdmission?
    @ObservationIgnored var onHomeVisibilityChanged: ((Bool) -> Void)?
    public var isHomePresented: Bool { phase == .settled && current?.page == .home }
    public var isPresentationAvailable: Bool { presentationAdmission.map { $0.started && !$0.stopped } ?? true }

    public internal(set) var path: [AppDestination] = [] {
        didSet {
            generation = UUID()
            phase = .transitioning
            overlay = nil
            content = .idle
            if oldValue.isEmpty != path.isEmpty { onHomeVisibilityChanged?(path.isEmpty) }
        }
    }
    public enum Phase: String, Encodable, Sendable { case transitioning, settled }
    public struct ContextSnapshot: Encodable, Sendable, Equatable {
        public let path: [AppDestination]
        public let phase: Phase
        public let current: NavigationLocation?
        public let overlay: PageOverlay?
        public let content: PageContent
        public let operation: PageOperation?
        private enum CodingKeys: String, CodingKey { case path, phase, current, overlay, content, operation }
        public func encode(to encoder: any Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(path, forKey: .path)
            try fields.encode(phase, forKey: .phase)
            try fields.encode(current, forKey: .current)
            try fields.encode(overlay, forKey: .overlay)
            try fields.encode(content, forKey: .content)
            try fields.encode(operation, forKey: .operation)
        }
    }
    public private(set) var generation = UUID()
    private var phase: Phase = .transitioning
    private var current: NavigationLocation?
    private var overlay: PageOverlay?
    private var content: PageContent = .idle
    @discardableResult
    public func confirm(
        _ location: NavigationLocation, content: PageContent = .ready, overlay: PageOverlay? = nil,
        generation: UUID
    ) -> Bool {
        guard generation == self.generation, isPresentationAvailable else { return false }
        let destination = path.last?.rawValue ?? "home"
        let allowed =
            (location.page == .appPage && location.itemID.map { "appPage:" + $0 } == destination)
            || location.page.rawValue == destination
            || (destination == "album" && location.page == .albumPhoto)
            || (["assistantHistory", "writerHistory"].contains(destination)
                && [.agentRecords, .conversation, .turn].contains(location.page))
        guard allowed else { return false }
        self.current = location
        self.content = content
        self.overlay = overlay
        phase = .settled
        return true
    }
    public func updateContext(
        _ location: NavigationLocation, content: PageContent, overlay: PageOverlay?, generation: UUID
    ) {
        guard current == location else { return }
        confirm(location, content: content, overlay: overlay, generation: generation)
    }
    public func contextSnapshot(album: UIAlbumContainer.ContextSnapshot? = nil) -> ContextSnapshot {
        let isAlbum = phase == .settled && current.map { [.album, .albumPhoto].contains($0.page) } == true
        return ContextSnapshot(
            path: path, phase: phase, current: current, overlay: overlay,
            content: isAlbum && current?.page == .album ? album?.content ?? content : content,
            operation: isAlbum ? album?.operation : nil)
    }
    public init() {}
    public func show(_ destination: AppDestination?) {
        guard presentationAdmission?.acceptsRetained() ?? true else { return }
        guard let destination else {
            path = []
            return
        }
        if destination.contributedID != nil {
            #if os(iOS)
                guard pageViews[destination] != nil else { return }
            #endif
            path = [destination]
        } else if destination.agentBrain != nil {
            path = [.settings, .language, destination]
        } else {
            path = destination == .settings ? [.settings] : [.settings, destination]
        }
    }

    @discardableResult
    public func present(_ update: NavigationUpdate) -> Bool {
        guard presentationAdmission?.acceptsRetained() ?? true else { return false }
        apply(update)
        return true
    }
    func apply(_ update: NavigationUpdate) {
        switch update {
        case .path(let value): path = value
        }
    }
}

public enum NavigationUpdate {
    case path([AppDestination])
}

@MainActor
public protocol NavigationPresenting: UIPresentationAccess {
    var path: [AppDestination] { get }
    @discardableResult
    func present(_ update: NavigationUpdate) -> Bool
    func show(_ destination: AppDestination?)
}

extension NavigationState: NavigationPresenting {}
