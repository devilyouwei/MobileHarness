import Foundation
import FunctionContracts
import UI

public final class IslandActivities: Sendable {
    private let island: any IslandControlCapability
    private let ui: UIContainer?
    public init(island: any IslandControlCapability, ui: UIContainer? = nil) {
        self.island = island
        self.ui = ui
    }

    func current() async throws -> MultimodalContextSnapshot {
        try await MainActor.run {
            try Task.checkCancellation()
            guard let ui else { return try ActionStateProjection.snapshot(Optional<IslandFacts>.none) }
            let s = ui.island
            return try ActionStateProjection.snapshot(
                IslandFacts(
                    activities: s.activities.map {
                        IslandActivityFacts(
                            id: $0.reference,
                            title: $0.content.title, canExpand: $0.content.detail != nil,
                            expanded: s.isExpanded(id: $0.id))
                    },
                    selectedID: s.selected?.reference, expanded: s.expanded, canExpand: s.detailActivity != nil,
                    statusID: s.statusActivity?.reference, detailID: s.detailActivity?.reference,
                    available: s.available, localStatus: s.localStatus, systemStatus: s.systemStatus.rawValue,
                    systemError: s.systemError, message: s.message))
        }
    }

    public func present(invocation: any FunctionInput) async throws
        -> String
    {
        let command = try await command(.present, parameters: invocation.call.parameters)
        try Task.checkCancellation()
        return try await Self.execute(command, context: IslandActionContext(invocation: invocation), using: island)
            .json()
    }

    public func end(invocation: any FunctionInput) async throws
        -> String
    {
        let command = try await command(.end, parameters: invocation.call.parameters)
        try Task.checkCancellation()
        return try await Self.execute(command, context: IslandActionContext(invocation: invocation), using: island)
            .json()
    }

    public func setPresentation(invocation: any FunctionInput)
        async throws -> String
    {
        let command = try await command(.setPresentation, parameters: invocation.call.parameters)
        try Task.checkCancellation()
        return try await Self.execute(command, context: IslandActionContext(invocation: invocation), using: island)
            .json()
    }
    private func command(_ operation: IslandCommand.Operation, parameters: [String: String]) async throws
        -> IslandCommand
    {
        if let reference = parameters["activityID"], reference.hasPrefix("activity_") {
            let id = try await island.resolveActivity(reference)
            return try IslandCommand(operation: operation, parameters: parameters, resolvedID: id)
        }
        return try IslandCommand(operation: operation, parameters: parameters)
    }

    /// Both registered invocations and container-local calls share this typed execution boundary.
    public static func execute(
        _ command: IslandCommand, context: IslandActionContext, using island: any IslandControlCapability
    ) async throws -> IslandReceipt {
        try Task.checkCancellation()
        return try await island.performIsland(command, context: context)
    }

}

public enum IslandSize: String, Sendable { case compact, expanded }

public struct IslandCommand: Sendable {
    public enum Operation: String, Sendable { case present, end, setPresentation }
    public let operation: Operation
    public let id: UUID
    public let revision: UInt64
    public let content: IslandContent?
    public let size: IslandSize?
    public init(operation: Operation, parameters: [String: String]) throws {
        try self.init(operation: operation, parameters: parameters, resolvedID: nil)
    }

    fileprivate init(operation: Operation, parameters: [String: String], resolvedID: UUID?) throws {
        let args = ActionArguments(parameters)
        let allowed: Set<String> =
            operation == .setPresentation
            ? ["activityID", "size"]
            : operation == .end ? ["activityID", "revision"] : ["activityID", "revision", "content"]
        if operation == .setPresentation,
            parameters["animation"] != nil || parameters["width"] != nil || parameters["height"] != nil
                || parameters["size"] == "large" || parameters["size"] == "custom"
        {
            throw IslandError.systemControlled
        }
        try args.validateAllowedKeys(allowed)
        let id: UUID
        if let resolvedID {
            id = resolvedID
        } else if operation == .present, parameters["activityID"] == nil {
            id = UUID()
        } else {
            guard let existing = UUID(uuidString: try args.requiredString("activityID", maximumUTF8Bytes: 36)) else {
                throw IslandError.invalid
            }
            id = existing
        }
        if operation == .setPresentation {
            try self.init(operation: operation, id: id, size: args.requiredEnum("size", as: IslandSize.self))
        } else {
            guard let revision = UInt64(try args.requiredString("revision", maximumUTF8Bytes: 20)) else {
                throw IslandError.invalid
            }
            let content: IslandContent?
            if operation == .end {
                content = nil
            } else {
                let raw = try args.requiredString("content", maximumUTF8Bytes: 4096)
                content = try JSONDecoder().decode(IslandContent.self, from: Data(raw.utf8))
            }
            try self.init(operation: operation, id: id, revision: revision, content: content)
        }
    }
    public init(
        operation: Operation, id: UUID, revision: UInt64 = 0, content: IslandContent? = nil, size: IslandSize? = nil
    ) throws {
        switch operation {
        case .present:
            guard revision > 0, let content, size == nil else { throw IslandError.invalid }
            try content.validate()
            guard try JSONEncoder().encode(content).count <= 4096 else { throw IslandError.invalid }
        case .end:
            guard revision > 0, content == nil, size == nil else { throw IslandError.invalid }
        case .setPresentation:
            guard revision == 0, content == nil, size != nil else { throw IslandError.invalid }
        }
        self.operation = operation
        self.id = id
        self.revision = revision
        self.content = content
        self.size = size
    }

}
/// Trusted invocation identity; activity content never chooses its producer.
public struct IslandActionContext: Sendable {
    public let owner: String
    fileprivate init(invocation: any FunctionInput) {
        owner = invocation.context.source + ":" + invocation.context.sessionID
    }
}
public struct IslandReceipt: Codable, Sendable {
    public let activityID: String
    public let state: String
    public let presentation: String
    public let localStatus: String
    public let systemStatus: String
    public init(activityID: String, state: String, presentation: String, localStatus: String, systemStatus: String) {
        self.activityID = activityID
        self.state = state
        self.presentation = presentation
        self.localStatus = localStatus
        self.systemStatus = systemStatus
    }
    fileprivate func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}
public protocol IslandControlCapability: Sendable {
    func resolveActivity(_ reference: String) async throws -> UUID
    func performIsland(_ command: IslandCommand, context: IslandActionContext) async throws -> IslandReceipt
}
/// Display image ownership uses the same owner identifier as its published activity.
@MainActor public protocol IslandThumbnailPresenting: AnyObject {
    func registerThumbnail(_ data: Data, owner: String, generation: UUID) async throws -> IslandThumbnailID
    func releaseThumbnail(_ id: IslandThumbnailID, owner: String, generation: UUID) throws
}
/// Registered role calls share this execution service; UI owns presentation, not role policy.
@MainActor
public final class IslandPresentationService: IslandControlCapability, IslandThumbnailPresenting {
    private let state: IslandState
    private var stopped = false
    public init(state: IslandState) { self.state = state }
    public func resolveActivity(_ reference: String) throws -> UUID {
        try state.resolveActivity(reference)
    }

    public func performIsland(_ command: IslandCommand, context: IslandActionContext) async throws -> IslandReceipt {
        try Task.checkCancellation()
        guard !stopped else { throw IslandError.unavailable }
        let owner = context.owner
        let generation = state.generation
        switch command.operation {
        case .present:
            guard let content = command.content else { throw IslandError.invalid }
            try state.publish(
                id: command.id, owner: owner, revision: command.revision, content: content,
                generation: generation, creating: true)
        case .end:
            try await state.end(id: command.id, owner: owner, revision: command.revision)
        case .setPresentation:
            guard let size = command.size else { throw IslandError.invalid }
            guard state.activities.contains(where: { $0.id == command.id }) else {
                throw IslandError.missing
            }
            if size == .expanded {
                try await state.requestAttention(id: command.id)
            } else {
                try state.setExpanded(false, id: command.id)
            }
        }
        if command.operation == .present {
            try await state.flushSystem(expectedGeneration: generation)
        }
        guard let reference = state.reference(for: command.id) else { throw IslandError.missing }
        return IslandReceipt(
            activityID: reference, state: "submitted", presentation: "localAndSystem",
            localStatus: state.localStatus, systemStatus: state.systemStatus.rawValue)
    }
    public func registerThumbnail(_ data: Data, owner: String, generation: UUID) async throws -> IslandThumbnailID {
        guard !stopped else { throw IslandError.unavailable }
        return try await state.registerThumbnail(data, owner: owner, generation: generation)
    }
    public func releaseThumbnail(_ id: IslandThumbnailID, owner: String, generation: UUID) throws {
        guard !stopped else { throw IslandError.unavailable }
        try state.releaseThumbnail(id, owner: owner, generation: generation)
    }
    public func stop() { stopped = true }
}

@State(fields: .reflected)
struct IslandFacts: ActionStateReflecting {
    let activities: [IslandActivityFacts]
    let selectedID: String?
    let expanded: Bool
    let canExpand: Bool
    let statusID: String?
    let detailID: String?
    let available: Bool
    let localStatus: String
    let systemStatus: String
    let systemError: String?
    let message: String?
}

@State(fields: .reflected)
struct IslandActivityFacts: ActionStateReflecting {
    let id: String
    let title: String
    let canExpand: Bool
    let expanded: Bool
}
