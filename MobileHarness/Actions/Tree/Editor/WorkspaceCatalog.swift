import Foundation
import FunctionContracts
import StorageCore
import StorageDatabase

/// The directory view a caller selected through `searchWorkspaceCatalog`. A caller without one sees the default.
struct WorkspaceCatalogView: Equatable, Sendable {
    var query = WorkspaceCatalogQuery()
    /// Local calendar dates as requested, echoed by the State and receipts.
    var from: String?
    var to: String?

    var isDefault: Bool {
        query.text.isEmpty && query.order == .createdAtDesc && query.type == nil && from == nil && to == nil
    }

    /// The same filter on another page.
    func page(_ number: Int) throws -> Self {
        guard (1...100_000).contains(number) else { throw WorkspaceCatalogError.invalidArgument("number") }
        var view = self
        view.query.page = number
        return view
    }

    /// Validates the arguments without effects. Dates are local `yyyy-MM-dd` in `timeZone`; `to` is exclusive.
    static func parse(_ args: [String: String], timeZone: TimeZone) throws -> Self {
        var view = Self()
        view.query.text = (args["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard view.query.text.utf8.count <= 256 else { throw WorkspaceCatalogError.invalidArgument("query") }
        if let raw = args["page"] {
            guard let page = Int(raw), page >= 1, page <= 100_000 else {
                throw WorkspaceCatalogError.invalidArgument("page")
            }
            view.query.page = page
        }
        if let raw = args["order"] {
            guard let order = WorkspaceCatalogOrder(rawValue: raw) else {
                throw WorkspaceCatalogError.invalidArgument("order")
            }
            view.query.order = order
        }
        if let raw = args["type"] {
            guard let type = WorkspaceType(rawValue: raw) else { throw WorkspaceCatalogError.invalidArgument("type") }
            view.query.type = type
        }
        view.from = args["from"]
        view.to = args["to"]
        view.query.from = try args["from"].map { try Self.startOfDay($0, timeZone: timeZone, field: "from") }
        view.query.to = try args["to"].map { try Self.startOfDay($0, timeZone: timeZone, field: "to") }
        if let from = view.query.from, let to = view.query.to, from >= to {
            throw WorkspaceCatalogError.invalidArgument("interval")
        }
        return view
    }

    /// Each boundary converts separately so daylight-saving transitions keep whole local days.
    private static func startOfDay(_ text: String, timeZone: TimeZone, field: String) throws -> Date {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
            let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { throw WorkspaceCatalogError.invalidArgument(field) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar), let date = calendar.date(from: components) else {
            throw WorkspaceCatalogError.invalidArgument(field)
        }
        return calendar.startOfDay(for: date)
    }
}

enum WorkspaceCatalogError: Error, Sendable, CustomStringConvertible {
    case invalidArgument(String)
    case capacity
    var description: String {
        switch self {
        case .invalidArgument(let field):
            "invalidArgument: \(field). Use query, page >= 1, order createdAtDesc|createdAtAsc|updatedAtDesc|updatedAtAsc|openedAtDesc|openedAtAsc, type html|markdown|text|source|other and yyyy-MM-dd dates with from before to. The current view is unchanged."
        case .capacity: "catalogCapacity: too many directory views are active."
        }
    }
}

/// Receipt of a search. Row details belong to the `workspaceCatalog` State, except for native window callers.
struct WorkspaceCatalogReceipt: Encodable {
    let status: String
    let page: Int
    let totalPages: Int
    let totalItems: Int
    let resultCount: Int
    var items: [WorkspaceCatalogItem]?
}

@State(fields: .reflected)
struct WorkspaceCatalogItem: ActionStateReflecting, Codable, Equatable {
    let workspaceID: String
    let title: String
    let description: String
    let type: String
    let createdAt: String
    let updatedAt: String?
    let openedAt: String?
    let hasDraft: Bool
    /// `busy` while another session holds the write lease; omitted when the workspace is available.
    let availability: String?
}

@State(fields: .reflected)
struct WorkspaceCatalogPageFacts: ActionStateReflecting, Codable, Equatable {
    let current: Int
    let size: Int
    let totalPages: Int
    let totalItems: Int
}

/// The active filter. Empty query, type and date bounds are omitted.
@State(fields: .reflected)
struct WorkspaceCatalogFilterFacts: ActionStateReflecting, Codable, Equatable {
    let query: String?
    let order: String
    let type: String?
    let from: String?
    let to: String?
}

@State(fields: .reflected)
struct WorkspaceCatalogFacts: ActionStateReflecting, Codable, Equatable {
    let status: String
    let error: String?
    let totalWorkspaces: Int?
    let page: WorkspaceCatalogPageFacts?
    let filter: WorkspaceCatalogFilterFacts
    let items: [WorkspaceCatalogItem]
}

@State(fields: .reflected)
struct WorkspaceReference: ActionStateReflecting, Codable, Equatable {
    let workspaceID: String
    let title: String
}

@State(fields: .reflected)
struct WorkspaceContextFacts: ActionStateReflecting, Codable, Equatable {
    let currentTime: String
    let timeZone: String
    let lastOpened: WorkspaceReference?
    let lastEdited: WorkspaceReference?
    let error: String?
}

/// The workspace a caller has selected for editing, or nil. Several workspaces may stay open.
@State(fields: .reflected)
struct SelectedWorkspaceFacts: ActionStateReflecting, Codable, Equatable {
    let workspaceID: String
    let title: String
    let entry: String
    let entryExists: Bool
    let entryEmpty: Bool
    let fingerprint: String
    let hasDraft: Bool
    let streaming: Bool
}

/// One open workspace: an editing session that keeps its editor state while another workspace is selected.
@State(fields: .reflected)
struct OpenWorkspaceItem: ActionStateReflecting, Codable, Equatable {
    let workspaceID: String
    let title: String
    let entry: String
    let selected: Bool
    let hasDraft: Bool
    let sourceWindowID: String?
}

/// Every workspace open for a caller and the selected one. UI window focus is reported separately by UI.
@State(fields: .reflected)
struct OpenWorkspacesFacts: ActionStateReflecting, Codable, Equatable {
    let selectedWorkspaceID: String?
    let count: Int
    let limit: Int
    let items: [OpenWorkspaceItem]
}

enum WorkspaceCatalogFormat {
    static let titleLimit = 160
    static let descriptionLimit = 320

    static func timestamp(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func item(_ entry: WorkspaceCatalogEntry, timeZone: TimeZone, busy: Bool = false) -> WorkspaceCatalogItem {
        .init(
            workspaceID: entry.id.rawValue, title: bounded(entry.title, titleLimit),
            description: bounded(entry.description, descriptionLimit),
            type: WorkspaceType(entry: entry.entry).rawValue,
            createdAt: timestamp(entry.createdAt, timeZone: timeZone),
            updatedAt: entry.contentUpdatedAt.map { timestamp($0, timeZone: timeZone) },
            openedAt: entry.openedAt.map { timestamp($0, timeZone: timeZone) }, hasDraft: entry.hasDraft,
            availability: busy ? "busy" : nil)
    }

    static func filter(_ view: WorkspaceCatalogView) -> WorkspaceCatalogFilterFacts {
        .init(
            query: view.query.text.isEmpty ? nil : view.query.text, order: view.query.order.rawValue,
            type: view.query.type?.rawValue, from: view.from, to: view.to)
    }

    /// Truncates at a character boundary, which is always a valid UTF-8 boundary.
    static func bounded(_ text: String, _ limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var result = ""
        for character in text {
            guard result.utf8.count + String(character).utf8.count <= limit - 3 else { break }
            result.append(character)
        }
        return result + "…"
    }
}
