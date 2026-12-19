import Foundation
import FunctionContracts

public enum ActionLocalizationError: Error, Equatable {
    case invalidFile(String)
    case unknownParameter(function: String, parameter: String)
}

/// The filename stem of an app-owned string catalog. Fixtures can supply an in-memory table.
public struct ActionDocTable: ExpressibleByStringLiteral, Sendable {
    public let name: String
    let strings: [String: [String: String]]

    public init(name: String, strings: [String: [String: String]]) {
        self.name = name
        self.strings = strings
    }

    public init(stringLiteral value: String) {
        name = value
        // Declarations are synchronous values. Assembly reports package errors before publishing them.
        strings = (try? ActionLocalization.tables.get()[value]) ?? [:]
    }

    public func text(_ key: String, language: String = "en") -> String? {
        strings[language]?[key] ?? strings["en"]?[key]
    }
}

public struct ActionNodeDefinition: Sendable {
    public let path: String
    public let doc: ActionDocTable

    public let declarations: @Sendable () -> [ActionDeclaration]

    public init(path: String, doc: ActionDocTable, declarations: @escaping @Sendable () -> [ActionDeclaration] = { [] })
    {
        self.declarations = declarations
        self.path = path
        self.doc = doc
    }

    public func member(_ name: String) -> ActionIdentifier {
        let parts = path.split(separator: ".")
        return .init(
            domain: parts.first.map(String.init) ?? "", module: parts.dropFirst().joined(separator: "."), function: name
        )
    }

    public var descriptions: [String: String] {
        doc.strings.compactMapValues { $0[path.isEmpty ? "doc" : path + ".doc"] }
    }

    public var summaries: [String: String] {
        doc.strings.compactMapValues { $0[path.isEmpty ? "summary" : path + ".summary"] }
    }
}

public enum ActionLocalization {
    public static func result<T: Encodable>(_ value: T) throws -> String {
        if let text = value as? String { return text }
        return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    typealias Tables = [String: [String: [String: String]]]
    static let tables: Result<Tables, any Error> = Result {
        guard let url = Bundle.module.url(forResource: "ActionDocumentation", withExtension: "bundle") else {
            throw ActionLocalizationError.invalidFile("ActionDocumentation.bundle")
        }
        var tables: Tables = [:]
        for folder in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        where folder.pathExtension == "lproj" {
            let language = folder.deletingPathExtension().lastPathComponent
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where file.pathExtension == "strings" {
                let name = file.deletingPathExtension().lastPathComponent
                tables[name, default: [:]][language] = try PropertyListDecoder().decode(
                    [String: String].self, from: Data(contentsOf: file))
            }
        }
        return tables
    }

    private static func key(_ path: ActionIdentifier) -> String {
        path.module.isEmpty ? path.function : path.module + "." + path.function
    }

    public static func title(path: ActionIdentifier, table: ActionDocTable, language: String = "en") -> String {
        table.text(key(path) + ".title", language: language) ?? path.function
    }

    public static func completion(path: ActionIdentifier, table: ActionDocTable, language: String = "en") -> String {
        table.text(key(path) + ".completion", language: language) ?? table.text(
            "defaults.completion", language: language) ?? table.text(key(path) + ".doc", language: language)
            ?? path.function
    }

    private static func translation(
        key: String, parameters: [ActionParameter], table: ActionDocTable, language: String
    ) -> ActionTranslation {
        var translated: [String: ActionTranslation.Parameter] = [:]
        for parameter in parameters {
            let prefix = key + ".parameters." + parameter.name
            translated[parameter.name] = .init(
                description: table.text(prefix + ".doc", language: language) ?? parameter.description,
                constraints: table.text(prefix + ".constraints", language: language))
        }
        return .init(
            description: table.text(key + ".doc", language: language) ?? "", parameters: translated,
            resultDoc: table.text(key + ".returns.doc", language: language))
    }

    public static func declaration(
        path: ActionIdentifier, table: ActionDocTable, hidden: Bool = false, parameters: [ActionParameter] = [],
        tagForm: ActionTagForm? = nil,
        resultType: String? = nil
    ) -> ActionDeclaration {
        ActionDeclaration(
            path: path, doc: "", parameters: parameters, tagForm: tagForm, docTable: table.name, resultType: resultType,
            hidden: hidden
        )
        .localized(translation(key: key(path), parameters: parameters, table: table, language: "en"))
    }

    public static func translations(for declarations: [ActionDeclaration]) throws -> [String: [String:
        ActionTranslation]]
    {
        let packaged = try tables.get()
        var result: [String: [String: ActionTranslation]] = [:]
        for declaration in declarations {
            guard let name = declaration.docTable else { continue }
            guard let strings = packaged[name] else { throw ActionLocalizationError.invalidFile(name) }
            let table = ActionDocTable(name: name, strings: strings)
            let member = key(declaration.path)
            let prefix = member + ".parameters."
            let names = Set(declaration.parameters.map(\.name))
            for key in strings["en", default: [:]].keys where key.hasPrefix(prefix) {
                let parameter = String(key.dropFirst(prefix.count).prefix(while: { $0 != "." }))
                guard names.contains(parameter) else {
                    throw ActionLocalizationError.unknownParameter(
                        function: declaration.path.description, parameter: parameter)
                }
            }
            for language in strings.keys {
                let value = translation(
                    key: member, parameters: declaration.parameters, table: table, language: language)
                try declaration.localized(value).validate()
                if language != "en" { result[language, default: [:]][declaration.path.description] = value }
            }
        }
        return result
    }

    public static func state<Owner: Sendable>(
        path: ActionIdentifier, table: ActionDocTable, schema: ActionStateSchema, hidden: Bool = false,
        read: @escaping @MainActor @Sendable (Owner) async throws -> MultimodalContextSnapshot
    ) -> ReadOnlyAppState<Owner> {
        let member = key(path)
        func declaration(_ language: String) -> AppStateDeclaration {
            let localized = schema.documentingFields { field in
                table.text(member + "." + field + ".doc", language: language) ?? ""
            }
            return .init(
                path: path, doc: table.text(member + ".doc", language: language) ?? "", schema: localized,
                hidden: hidden)
        }
        let english = declaration("en")
        return .init(
            path: path, doc: english.doc, schema: english.schema, hidden: hidden,
            translations: table.strings.keys.reduce(into: [:]) { $0[$1] = declaration($1) }, read: read)
    }
}
