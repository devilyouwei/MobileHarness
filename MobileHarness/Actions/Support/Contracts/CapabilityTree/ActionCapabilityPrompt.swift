import Foundation

/// Model-facing directory and its visible declarations, derived from the same mount traversal.
public struct ActionCapabilityPrompt: Sendable {
    public struct Options: Sendable {
        var measureStateBytes = false
        public var descriptions = true
        public var invocations = true
        public var parameters = true
        public var parameterConstraints = true
        public var returns = true
        public var controls = true
        public var stateFields = true
        public var stateFieldDescriptions = true
        public var stateSchema = false
        public var stateAccess = false
        public var stateValues = true
        public var instructions = true
        public var subtreeCounts = true
        public init() {}
    }

    public let text: String
    public let actions: Set<ActionIdentifier>
    public let states: [BoundAppState]

    /// Request-time samples retain shared app-owned image/audio attachments alongside their State address.
    public private(set) var samples: [ActionIdentifier: MultimodalContextSnapshot] = [:]

    /// UTF-8 bytes for sample-dependent field hints, values and attachment references.
    let sampledStateBytes: [ActionIdentifier: Int]
    fileprivate let utf8Bytes: Int

    /// The complete context in the established tree Markdown format.
    public func toMarkdown() -> String { text }

    /// Per-State media inspection; the final context does not require callers to use this API.
    public var multimodalStates: [ActionMultimodalState] {
        states.compactMap { state in
            guard let sample = samples[state.declaration.path],
                !sample.images.isEmpty || !sample.audio.isEmpty
            else { return nil }
            return .init(
                path: state.declaration.path.description, description: state.declaration.doc,
                images: sample.images, audio: sample.audio)
        }
    }

    /// Reduce internal reflection details to the two outputs consumed by Agent/provider adapters.
    public func context() -> ActionsContext {
        var media: [ActionContextMedia] = []
        for state in states {
            guard let sample = samples[state.declaration.path] else { continue }
            let path = state.declaration.path.description
            func description(_ reference: String, _ detail: String?) -> String {
                ([reference, state.declaration.doc] + [detail].compactMap { $0 })
                    .filter { !$0.isEmpty }.joined(separator: "\n")
            }
            for (index, image) in sample.images.enumerated() {
                let reference = Self.mediaReference(path, "image", index)
                media.append(
                    .init(
                        reference: reference, description: description(reference, image.description),
                        content: .image(image)))
            }
            for (index, audio) in sample.audio.enumerated() {
                let reference = Self.mediaReference(path, "audio", index)
                media.append(
                    .init(
                        reference: reference, description: description(reference, audio.description),
                        content: .audio(audio)))
            }
        }
        return .init(text: text, media: media)
    }

    private static func mediaReference(_ path: String, _ kind: String, _ index: Int) -> String {
        path + "." + kind + "[" + String(index) + "]"
    }

    @MainActor public static func sampled(
        view: ActionCapabilityMount.View,
        maximumBytes: Int = .max, options: Options = .init()
    ) async throws -> Self {
        var inventory = options
        inventory.stateFields = false
        let directory = try Self(view: view, maximumBytes: maximumBytes, options: inventory)
        var samples: [ActionIdentifier: MultimodalContextSnapshot] = [:]
        for state in directory.states {
            try Task.checkCancellation()
            do {
                samples[state.declaration.path] = try await state.read()
            } catch {
                try Task.checkCancellation()
                let message = ActionReport.description(for: error)
                samples[state.declaration.path] = .init(facts: try JSONEncoder().encode(message))
            }
        }
        try Task.checkCancellation()
        return try Self(roots: [(view, 0)], maximumBytes: maximumBytes, options: options, samples: samples)
    }

    public init(
        view: ActionCapabilityMount.View, maximumBytes: Int = .max,
        options: Options = .init()
    ) throws {
        try self.init(roots: [(view, 0)], maximumBytes: maximumBytes, options: options, samples: [:])
    }

    fileprivate init(
        roots: [(ActionCapabilityMount.View, Int)],
        maximumBytes: Int, options: Options, samples: [ActionIdentifier: MultimodalContextSnapshot],
        countingWith stateBytes: [ActionIdentifier: Int]? = nil
    ) throws {
        self.samples = samples
        var sampledStateBytes: [ActionIdentifier: Int] = [:]
        var lines: [String] = []
        var bytes = 0
        var hasLines = false
        var actions: Set<ActionIdentifier> = []
        var states: [BoundAppState] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        func append(_ text: String, depth: Int) throws {
            let indent = String(repeating: "  ", count: depth)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                bytes += indent.utf8.count + line.utf8.count + (hasLines ? 1 : 0)
                guard bytes <= maximumBytes else { throw CapabilityTreeError.promptCapacity }
                hasLines = true
                if stateBytes == nil { lines.append(indent + line) }
            }
        }
        func prose(_ value: String) -> String {
            value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        }
        func field(_ label: String, _ value: String) throws {
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try append("- " + label + ": " + prose(value), depth: 1)
            }
        }
        func fields(_ schema: ActionStateSchema, value: Any?, prefix: String = "", heading: inout Bool) throws {
            switch schema {
            case .object(let members):
                for member in members {
                    let key = prefix + member.name
                    let sample = (value as? [String: Any])?[member.name]
                    let documented = options.stateFieldDescriptions && !member.doc.isEmpty
                    if documented || sample == nil || sample is NSNull {
                        if !heading {
                            try append("- Fields:", depth: 1)
                            heading = true
                        }
                        let explanation =
                            documented ? " — " + prose(member.doc) : ""
                        try append("- `" + key + "`" + explanation, depth: 2)
                    }
                    try fields(member.type, value: sample, prefix: key + ".", heading: &heading)
                }
            case .array(let item):
                try fields(item, value: (value as? [Any])?.first, prefix: prefix, heading: &heading)
            case .map(let item):
                let entries = value as? [String: Any]
                let first = entries?.keys.min().flatMap { entries?[$0] }
                try fields(item, value: first, prefix: prefix, heading: &heading)
            case .optional(let item), .constrained(let item, _):
                try fields(item, value: value, prefix: prefix, heading: &heading)
            default: break
            }
        }
        func visit(_ node: ActionCapabilityMount.View, depth: Int) throws {
            let label = node.path.isEmpty ? "System" : node.path
            try append(String(repeating: "#", count: min(depth + 1, 6)) + " " + label, depth: 0)
            try append("", depth: 0)
            if options.descriptions {
                try append(prose(node.summary), depth: 0)
                if let description = node.description { try append(prose(description), depth: 0) }
            }
            if node.path.isEmpty, node.actions.contains(where: { $0.path.description == "load" }) {
                try append("Use load with the node path to expand an unexpanded node.", depth: 0)
            }
            if !node.expanded {
                let counts = options.subtreeCounts ? " Actions: \(node.actionCount), States: \(node.stateCount)." : ""
                try append("Unexpanded." + counts, depth: 0)
            }
            guard node.loaded else {
                try append("", depth: 0)
                return
            }
            let members = node.children.filter { $0.leafKind != nil && $0.loaded }
            let localActions = node.actions + members.flatMap(\.actions)
            let localStates = node.states + members.flatMap(\.states)
            if !localActions.isEmpty { try append("\n**Actions**\n", depth: 0) }
            for action in localActions.sorted(by: { $0.path.description < $1.path.description }) {
                actions.insert(action.path)
                let name = action.path.description
                var signature = "`" + name + "`"
                if options.invocations {
                    let attributes = action.parameters.map { " " + $0.name + "=\"…\"" }.joined()
                    signature = "`<" + name + attributes + "/>`"
                    if action.tagForm?.acceptsPair == true {
                        signature += " or `<" + name + attributes + ">…</" + name + ">`"
                    }
                }
                try append(
                    "- " + signature + (options.descriptions && !action.doc.isEmpty ? " — " + prose(action.doc) : ""),
                    depth: 0)
                for parameter in action.parameters
                where options.parameters || (options.invocations && !parameter.required) {
                    var details: [String] = []
                    if !parameter.required { details.append("optional") }
                    if options.parameters && options.parameterConstraints {
                        if !parameter.values.isEmpty {
                            details.append(parameter.values.joined(separator: " | "))
                        } else if parameter.valueType == .boolean {
                            details.append("true | false")
                        }
                        if !parameter.constraints.isEmpty { details.append(prose(parameter.constraints)) }
                    }
                    if options.parameters && options.descriptions && !parameter.description.isEmpty {
                        details.append(prose(parameter.description))
                    }
                    if !details.isEmpty || !options.invocations {
                        try append("- `" + parameter.name + "`" + details.map { " — " + $0 }.joined(), depth: 1)
                    }
                }
                if options.returns, let result = action.resultDoc, !result.isEmpty {
                    try field("Return value", result)
                }
                if options.controls { try field("Controls", (action.controls ?? []).joined(separator: ", ")) }
            }
            if !localStates.isEmpty {
                try append("\n**States**\n", depth: 0)
            }
            for state in localStates.sorted(by: { $0.declaration.path.description < $1.declaration.path.description }) {
                states.append(state)
                let doc =
                    options.descriptions && !state.declaration.doc.isEmpty ? " — " + prose(state.declaration.doc) : ""
                try append("- `" + state.declaration.path.description + "`" + doc, depth: 0)
                if options.stateSchema {
                    try field("Schema", String(decoding: try encoder.encode(state.declaration.schema), as: UTF8.self))
                }
                if options.stateAccess { try field("Access", "Read-only") }
                let path = state.declaration.path
                if let cached = stateBytes?[path] {
                    bytes += cached
                    guard bytes <= maximumBytes else { throw CapabilityTreeError.promptCapacity }
                    continue
                }
                let beforeValue = bytes
                let sample = options.stateValues ? samples[path] : nil
                if let sample, sample.facts.count > maximumBytes { throw CapabilityTreeError.promptCapacity }
                if options.stateFields {
                    var heading = false
                    var value: Any?
                    if let sample {
                        value = try? JSONSerialization.jsonObject(with: sample.facts, options: .fragmentsAllowed)
                    }
                    try fields(state.declaration.schema, value: value, heading: &heading)
                }
                if let sample {
                    guard let facts = String(data: sample.facts, encoding: .utf8) else {
                        throw CapabilityTreeError.invalidNode(state.declaration.path.description)
                    }
                    try field("Value", facts)
                    for (index, image) in sample.images.enumerated() {
                        try field(
                            "Image",
                            Self.mediaReference(state.declaration.path.description, "image", index) + " (" + image.id
                                + ")")
                    }
                    for (index, audio) in sample.audio.enumerated() {
                        try field(
                            "Audio",
                            Self.mediaReference(state.declaration.path.description, "audio", index) + " (" + audio.id
                                + ")")
                    }
                    if options.measureStateBytes { sampledStateBytes[state.declaration.path] = bytes - beforeValue }
                }
            }
            let guides = ([node] + members).compactMap(\.instructions).filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if options.instructions && !guides.isEmpty {
                try append("\n**Instructions**\n", depth: 0)
                for guide in guides {
                    // Keep workflow headings inside the owning node's section.
                    for line in guide.split(separator: "\n", omittingEmptySubsequences: false) {
                        let content = line.drop(while: { $0 == "#" })
                        try append(
                            content.count == line.count
                                ? String(line) : "**" + content.trimmingCharacters(in: .whitespaces) + "**", depth: 0)
                    }
                }
            }
            try append("", depth: 0)
            for child in node.children where child.leafKind == nil { try visit(child, depth: depth + 1) }
        }
        for (view, depth) in roots { try visit(view, depth: depth) }
        utf8Bytes = bytes
        text = lines.joined(separator: "\n")
        self.actions = actions
        self.states = states
        self.sampledStateBytes = sampledStateBytes
    }
}

extension ActionCapabilityMount {
    public func toMarkdown(
        language: String = "en", translations: [String: ActionTranslation] = [:],
        options: ActionCapabilityPrompt.Options = .init(),
        maximumBytes: Int = .max
    ) throws -> String {
        try ActionCapabilityPrompt(
            view: view(language: language, translations: translations),
            maximumBytes: maximumBytes, options: options
        ).text
    }
}

extension ActionCapabilityMount {
    /// Read shared app State and assemble both context outputs from one mounted view.
    @MainActor public func context(
        language: String = "en", translations: [String: ActionTranslation] = [:],
        options: ActionCapabilityPrompt.Options = .init(), maximumBytes: Int = .max
    ) async throws -> ActionsContext {
        return try await snapshot(
            language: language, translations: translations, options: options, maximumBytes: maximumBytes
        ).full.context()
    }
}

extension ActionCapabilityMount {
    public enum PromptSelection: Sendable {
        case all
        case subtrees([String])
        case removingLoads([String])
    }

    public struct PromptSize: Sendable {
        public let utf8Bytes: Int
    }

    /// Frozen mount, presentation and samples. Subsequent queries perform no State I/O.
    public struct PromptSnapshot: Sendable {
        fileprivate let mount: ActionCapabilityMount
        fileprivate let language: String
        fileprivate let translations: [String: ActionTranslation]
        fileprivate let options: ActionCapabilityPrompt.Options
        fileprivate let maximumBytes: Int
        public let view: View
        public let full: ActionCapabilityPrompt

        public func prompt() -> String { full.text }

        public func prompt(_ selection: PromptSelection) throws -> String {
            if case .all = selection { return prompt() }
            let roots = try mount.promptRoots(selection, language: language, translations: translations)
            return try ActionCapabilityPrompt(
                roots: roots, maximumBytes: maximumBytes, options: options,
                samples: full.samples
            ).text
        }

        public func measure(_ selection: PromptSelection = .all) throws -> PromptSize {
            if case .all = selection { return PromptSize(utf8Bytes: full.utf8Bytes) }
            return try mount.measure(
                selection, language: language, translations: translations, options: options,
                maximumBytes: maximumBytes, stateBytes: full.sampledStateBytes)
        }
    }

    @MainActor public func snapshot(
        language: String = "en", translations: [String: ActionTranslation] = [:],
        options: ActionCapabilityPrompt.Options = .init(), maximumBytes: Int = .max
    ) async throws -> PromptSnapshot {
        try await snapshot(
            view: view(language: language, translations: translations), language: language,
            translations: translations, options: options, maximumBytes: maximumBytes)
    }

    @MainActor func snapshot(
        view: View, language: String, translations: [String: ActionTranslation] = [:],
        options: ActionCapabilityPrompt.Options = .init(), maximumBytes: Int = .max
    ) async throws -> PromptSnapshot {
        var options = options
        options.measureStateBytes = true
        let full = try await ActionCapabilityPrompt.sampled(
            view: view,
            maximumBytes: maximumBytes, options: options)
        return PromptSnapshot(
            mount: self, language: language, translations: translations, options: options,
            maximumBytes: maximumBytes, view: view, full: full)
    }

    private func promptRoots(_ selection: PromptSelection, language: String, translations: [String: ActionTranslation])
        throws -> [(View, Int)]
    {
        switch selection {
        case .all:
            return [(view(language: language, translations: translations), 0)]
        case .removingLoads(let paths):
            return [(try releasingLoads(paths).view(language: language, translations: translations), 0)]
        case .subtrees(let paths):
            var pending = Set(paths)
            var roots: [(View, Int)] = []
            func collect(_ node: View, depth: Int, covered: Bool) {
                guard !pending.isEmpty, node.leafKind == nil || node.loaded else { return }
                let selected = pending.remove(node.path) != nil
                if selected && !covered { roots.append((node, depth)) }
                for child in node.children { collect(child, depth: depth + 1, covered: covered || selected) }
            }
            collect(view(language: language, translations: translations), depth: 0, covered: false)
            if let missing = pending.min() { throw CapabilityTreeError.unknownNode(missing) }
            return roots
        }
    }

    func measure(
        _ selection: PromptSelection, language: String, translations: [String: ActionTranslation] = [:],
        options: ActionCapabilityPrompt.Options = .init(), maximumBytes: Int = .max, stateBytes: [ActionIdentifier: Int]
    )
        throws -> PromptSize
    {
        let roots = try promptRoots(selection, language: language, translations: translations)
        let result = try ActionCapabilityPrompt(
            roots: roots, maximumBytes: maximumBytes, options: options,
            samples: [:], countingWith: stateBytes)
        return PromptSize(utf8Bytes: result.utf8Bytes)
    }
}
