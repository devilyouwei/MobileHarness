import Foundation

/// A host-bound continuation of an admitted artifact edit, not a model-callable filesystem interface.
public protocol ArtifactStreaming: Sendable {
    /// Close ordinary admission and request cancellation; `settle` or `release` is the joined cleanup barrier.
    func revoke(editorID: String) async
    func append(streamID: String, editorID: String, text: String) async throws
    func complete(streamID: String, editorID: String) async throws -> String
    func abort(streamID: String, editorID: String) async throws
    /// Join revoked work and abort an open stream, keeping the caller's focused workspace session.
    func settle(editorID: String) async throws
    /// Join work and close the caller's session.
    func release(editorID: String) async throws
}

/// Facts returned when an edit stream has been admitted.
public struct ArtifactEditPreparation: Codable, Sendable {
    public struct Selection: Codable, Sendable {
        public let start: Int
        public let end: Int
        public let before: String
        public let selected: String
        public let after: String
        public init(start: Int, end: Int, before: String, selected: String, after: String) {
            self.start = start
            self.end = end
            self.before = before
            self.selected = selected
            self.after = after
        }
    }

    public struct RelatedFile: Codable, Sendable {
        public let path: String
        public let version: UInt64
        public let start: Int
        public let end: Int
        public let text: String
        public init(path: String, version: UInt64, start: Int, end: Int, text: String) {
            self.path = path
            self.version = version
            self.start = start
            self.end = end
            self.text = text
        }
    }

    public let streamID: String
    public let path: String
    public let instruction: String
    public let selection: Selection?
    public let projectFiles: [String]
    public let relatedFiles: [RelatedFile]

    public init(
        streamID: String, path: String, instruction: String, selection: Selection? = nil,
        projectFiles: [String] = [], relatedFiles: [RelatedFile] = []
    ) {
        self.streamID = streamID
        self.path = path
        self.instruction = instruction
        self.selection = selection
        self.projectFiles = projectFiles
        self.relatedFiles = relatedFiles
    }
}

/// Shared lexical rules for Writer entry validation and the artifact filesystem boundary.
public enum ArtifactFilePath {
    public static func isFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let supportedName = ["Makefile", "Dockerfile", "Gemfile", "Rakefile", "LICENSE", "README"].contains(name)
        return !path.isEmpty
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
                !part.isEmpty && !part.hasPrefix(".")
                    && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
            }
            && (supportedName
                || [
                    "html", "css", "js", "svg", "json", "txt", "md", "swift", "ts", "py", "yaml", "yml", "sh", "c", "h",
                    "cpp", "rs", "go", "hpp", "m", "mm", "tsx", "jsx", "java", "kt", "rb", "toml", "ini", "xml",
                    "sql", "csv", "plist", "cxx", "lua", "zsh", "fish", "bash", "jsonl", "gradle", "properties",
                ].contains(pathExtension(path)))
    }

    public static func isEntry(_ path: String) -> Bool {
        isFile(path) && ["html", "md", "txt"].contains(pathExtension(path))
    }

    private static func pathExtension(_ path: String) -> String {
        (path as NSString).pathExtension.lowercased()
    }
}

/// One user-reviewed source transaction. A missing base denotes a new file.
public struct EditorSaveRequest: Sendable {
    public struct Change: Codable, Equatable, Sendable {
        public let path: String
        public let original: String?
        public let text: String
        public init(path: String, original: String?, text: String) {
            self.path = path
            self.original = original
            self.text = text
        }
    }
    public let workspaceID: String
    public let changes: [Change]
    public let recoveryOnly: Bool
    public init(workspaceID: String, changes: [Change], recoveryOnly: Bool = false) {
        self.workspaceID = workspaceID
        self.changes = changes
        self.recoveryOnly = recoveryOnly
    }
}

/// Physical editor commands submitted by a registered native window.
public enum EditorWindowRequest: Sendable {
    case save(EditorSaveRequest)
    case create(title: String, entry: String)
    case search(String)
    case open(String)
}
