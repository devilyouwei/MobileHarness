import AgentCore
import Foundation

/// Loads immutable templates and owns their cache in the Agents resource bundle.
public final class AgentPrompts: @unchecked Sendable {
    public static let shared = AgentPrompts(read: AgentConfigurations.readAsset)
    @TaskLocal static var language = "en"

    static var defaultOutputLanguage: String { language == "zh-Hans" ? "Simplified Chinese" : "English" }

    static func normalizedLanguage(_ language: String) -> String { language == "zh-Hans" ? language : "en" }

    private let read: @Sendable (String) throws -> Data
    private let lock = NSLock()
    private var cache: [String: PromptTemplates] = [:]

    init(read: @escaping @Sendable (String) throws -> Data) {
        self.read = read
    }

    public func load(_ path: String) throws -> PromptTemplates { try load(path, language: Self.language) }

    public func load(_ path: String, language: String) throws -> PromptTemplates {
        if Self.normalizedLanguage(language) == "zh-Hans" {
            do { return try loadAsset(Self.translatedPath(path)) } catch let error as CocoaError
                where error.code == .fileReadNoSuchFile
            {}
        }
        return try loadAsset(path)
    }

    static func translatedPath(_ path: String) -> String {
        (path as NSString).deletingPathExtension + ".zh-Hans." + (path as NSString).pathExtension
    }

    private func loadAsset(_ path: String) throws -> PromptTemplates {
        try lock.withLock {
            if let cached = cache[path] { return cached }
            let format: PromptTemplates.Format
            switch (path as NSString).pathExtension.lowercased() {
            case "json": format = .json
            case "md", "markdown", "txt": format = .text
            default: throw PromptTemplateError.unsupportedFormat(path)
            }
            guard cache.count < 256 else {
                throw AgentConfigurationError.invalidField("prompt cache capacity")
            }
            let templates = try PromptTemplates(data: read(path), format: format)
            cache[path] = templates
            return templates
        }
    }

    public func render(_ path: String, template: String = "body", variables: [String: String] = [:]) throws -> String {
        try load(path).render(template, variables: variables)
    }

    public func unload(_ path: String) {
        lock.withLock { cache[path] = nil }
    }

    /// Simplified Chinese text kept beside an owner's structured metadata file;
    /// nil when the language is English or the owner has not translated the key.
    func translation(of path: String, _ key: String) throws -> String? {
        guard Self.language == "zh-Hans" else { return nil }
        let templates: PromptTemplates
        do { templates = try loadAsset(Self.translatedPath(path)) } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile
        { return nil }
        do { return try templates.render(key) } catch PromptTemplateError.missingTemplate(_) { return nil }
    }

    /// Role/concern paths preserve resource ownership without a global text catalog.
    static func text(_ owner: String, _ key: String, _ variables: [String: String] = [:]) throws -> String {
        let path = owner.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard path.count == 2 else { throw AgentConfigurationError.resourceMissing(owner) }
        return try load(role: String(path[0]), asset: String(path[1]) + ".json").render(key, variables: variables)
    }

    static func load(role: String, asset: String, language: String = AgentPrompts.language) throws -> PromptTemplates {
        try shared.load(AgentConfigurations.roleAsset(role, asset), language: language)
    }

    public static func load(named role: String) throws -> PromptTemplates {
        try load(role: role, asset: "Prompts.json")
    }
}
