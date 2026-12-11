import Foundation
import StorageCore

/// Current file index only. No source bodies or historical versions are persisted here.
public struct WorkspaceFile: Sendable, Equatable {
    public let path: String
    public let bytes: Int
    public let fingerprint: String
    public init(path: String, bytes: Int, fingerprint: String) {
        self.path = path
        self.bytes = bytes
        self.fingerprint = fingerprint
    }
}
public struct WorkspaceSummary: Sendable {
    public let id: WorkspaceID
    public let title: String
    public let entry: String
    /// Invalidation token for current content; never an addressable historical version.
    public let revision: UUID?
    public let hasDraft: Bool
    public let deleting: Bool
    public let files: [WorkspaceFile]
    public let needsIndexRecovery: Bool
    public init(
        id: WorkspaceID, title: String, entry: String, revision: UUID?, hasDraft: Bool, deleting: Bool,
        files: [WorkspaceFile] = [], needsIndexRecovery: Bool = false
    ) {
        self.id = id
        self.title = title
        self.entry = entry
        self.revision = revision
        self.hasDraft = hasDraft
        self.deleting = deleting
        self.files = files
        self.needsIndexRecovery = needsIndexRecovery
    }
}
/// Ordering of a catalog page. Equal timestamps fall back to the workspace ID in the same direction.
public enum WorkspaceCatalogOrder: String, Sendable, CaseIterable, Codable {
    case createdAtDesc, createdAtAsc, updatedAtDesc, updatedAtAsc, openedAtDesc, openedAtAsc

    public var descending: Bool { [.createdAtDesc, .updatedAtDesc, .openedAtDesc].contains(self) }
}

/// The kind of work a workspace holds, derived from its entry file.
public enum WorkspaceType: String, Sendable, CaseIterable, Codable {
    case html, markdown, text, source, other

    public init(entry: String) {
        let name = (entry as NSString).lastPathComponent
        switch (name as NSString).pathExtension.lowercased() {
        case "html", "htm": self = .html
        case "md", "markdown": self = .markdown
        case "txt", "csv": self = .text
        case "": self = .other
        default: self = .source
        }
    }
}

/// One numbered catalog page. `from` is inclusive and `to` exclusive; both bound the ordered timestamp.
public struct WorkspaceCatalogQuery: Sendable, Equatable {
    public static let pageSize = 12
    public var text: String
    public var order: WorkspaceCatalogOrder
    public var type: WorkspaceType?
    public var from: Date?
    public var to: Date?
    public var page: Int
    public init(
        text: String = "", order: WorkspaceCatalogOrder = .createdAtDesc, type: WorkspaceType? = nil, from: Date? = nil,
        to: Date? = nil, page: Int = 1
    ) {
        self.text = text
        self.order = order
        self.type = type
        self.from = from
        self.to = to
        self.page = page
    }
}

/// Catalog metadata of a ready workspace. A nil content time is unknown and sorts last.
public struct WorkspaceCatalogEntry: Sendable, Equatable {
    public let id: WorkspaceID
    public let title: String
    public let description: String
    public let entry: String
    public let createdAt: Date
    public let contentUpdatedAt: Date?
    public let openedAt: Date?
    public let hasDraft: Bool
    public init(
        id: WorkspaceID, title: String, description: String, entry: String, createdAt: Date,
        contentUpdatedAt: Date?, openedAt: Date?, hasDraft: Bool
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.entry = entry
        self.createdAt = createdAt
        self.contentUpdatedAt = contentUpdatedAt
        self.openedAt = openedAt
        self.hasDraft = hasDraft
    }
}

/// One page with the counts read in the same transaction, so the three numbers always agree.
public struct WorkspaceCatalogPage: Sendable, Equatable {
    public let entries: [WorkspaceCatalogEntry]
    public let page: Int
    /// Ready workspaces matching the query, across all pages.
    public let totalItems: Int
    /// Every ready workspace, independent of the query.
    public let totalWorkspaces: Int
    public init(entries: [WorkspaceCatalogEntry], page: Int, totalItems: Int, totalWorkspaces: Int) {
        self.entries = entries
        self.page = page
        self.totalItems = totalItems
        self.totalWorkspaces = totalWorkspaces
    }
    public var totalPages: Int {
        (totalItems + WorkspaceCatalogQuery.pageSize - 1) / WorkspaceCatalogQuery.pageSize
    }
    public var hasNext: Bool { page < totalPages }
}

public protocol WorkspaceRepository: Sendable {
    func allocateWorkspace(title: String) async throws -> WorkspaceID
    func directory() async throws -> [WorkspaceSummary]
    /// Reads one page of ready workspaces; rejects a nonpositive page or an inverted interval.
    func catalogPage(_ query: WorkspaceCatalogQuery) async throws -> WorkspaceCatalogPage
    func catalogEntry(_ id: WorkspaceID) async throws -> WorkspaceCatalogEntry?
    /// The ready workspace with the latest open or content time, if any has one.
    func latestOpened() async throws -> WorkspaceCatalogEntry?
    func latestEdited() async throws -> WorkspaceCatalogEntry?
    /// Replaces searchable metadata without changing content time.
    func updateDescription(_ id: WorkspaceID, description: String) async throws
    func markOpened(_ id: WorkspaceID, at date: Date) async throws
    func workspace(_ id: WorkspaceID) async throws -> WorkspaceSummary?
    /// Claim fences simultaneous file writers; a crash leaves index recovery required.
    func claim(_ id: WorkspaceID, expecting: UUID?, lease: UUID) async throws
    func commit(_ value: WorkspaceSummary, lease: UUID) async throws
    func release(_ id: WorkspaceID, lease: UUID) async throws
    func markDeleting(_ id: WorkspaceID) async throws
    func finishDeleting(_ id: WorkspaceID) async throws
}
