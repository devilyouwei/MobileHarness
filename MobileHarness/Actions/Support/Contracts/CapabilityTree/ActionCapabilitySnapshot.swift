import Foundation

/// One frozen publication: the caller's selection, its projected view, one pass of State samples and the rendered
/// Action call Markdown with its manifest. Later queries perform no State I/O.
public struct ActionCapabilitySnapshot: Sendable {
    public enum Scope: Sendable {
        case all
        /// Visible subtrees of this snapshot, rendered once each in directory order.
        case subtrees([String])
        /// Another selection rendered with this snapshot's samples, such as a budget-reduced request.
        case selection(ActionCapabilitySelection)
    }

    public let directory: ActionCapabilityDirectory
    public let selection: ActionCapabilitySelection
    public let language: String
    public let view: ActionCapabilityView
    public let prompt: ActionTreePrompt
    let translations: [String: ActionTranslation]
    let globalState: [String: String]
    let options: ActionTreePrompt.Options
    let maximumBytes: Int

    public var markdown: String { prompt.markdown }
    public var manifest: ActionCallManifest { prompt.manifest }

    public func markdown(_ scope: Scope) throws -> String {
        if case .all = scope { return prompt.markdown }
        return try ActionTreePrompt(
            roots: roots(scope), maximumBytes: maximumBytes, options: options, samples: prompt.samples
        ).markdown
    }

    /// UTF-8 size of a scope rendered with this snapshot's sample sizes. Reads no State.
    public func measure(_ scope: Scope = .all) throws -> Int {
        if case .all = scope { return prompt.utf8Bytes }
        return try ActionTreePrompt(
            roots: roots(scope), maximumBytes: maximumBytes, options: options, samples: [:],
            countingWith: prompt.sampledStateBytes
        ).utf8Bytes
    }

    private func roots(_ scope: Scope) throws -> [(ActionCapabilityView, Int)] {
        switch scope {
        case .all:
            return [(view, 0)]
        case .selection(let selection):
            return [
                (
                    try directory.project(
                        selection, language: language, translations: translations, globalState: globalState), 0
                )
            ]
        case .subtrees(let paths):
            var pending = Set(paths)
            var roots: [(ActionCapabilityView, Int)] = []
            func collect(_ node: ActionCapabilityView, depth: Int, covered: Bool) {
                guard !pending.isEmpty, node.leafKind == nil || node.visible else { return }
                let selected = pending.remove(node.path) != nil
                if selected && !covered { roots.append((node, depth)) }
                for child in node.children { collect(child, depth: depth + 1, covered: covered || selected) }
            }
            collect(view, depth: 0, covered: false)
            if let missing = pending.min() { throw ActionCapabilityError.unknownNode(missing) }
            return roots
        }
    }
}

extension ActionCapabilityDirectory {
    /// Project a selection, read its States once and render it. Cancellation stops sampling.
    @MainActor public func snapshot(
        _ selection: ActionCapabilitySelection, language: String = "en",
        translations: [String: ActionTranslation] = [:], globalState: [String: String] = [:],
        options: ActionTreePrompt.Options = .init(), maximumBytes: Int = .max
    ) async throws -> ActionCapabilitySnapshot {
        let view = try project(selection, language: language, translations: translations, globalState: globalState)
        return try await snapshot(
            selection, view: view, language: language, translations: translations,
            globalState: globalState, options: options, maximumBytes: maximumBytes)
    }

    @MainActor package func snapshot(
        _ selection: ActionCapabilitySelection, view: ActionCapabilityView, language: String,
        translations: [String: ActionTranslation] = [:], globalState: [String: String],
        options: ActionTreePrompt.Options = .init(), maximumBytes: Int = .max,
        reader: (@MainActor (BoundAppState) async throws -> MultimodalContextSnapshot)? = nil
    ) async throws -> ActionCapabilitySnapshot {
        var options = options
        options.measureStateBytes = true
        let prompt = try await ActionTreePrompt.sampled(
            view: view, maximumBytes: maximumBytes, options: options, reader: reader)
        return ActionCapabilitySnapshot(
            directory: self, selection: selection, language: language, view: view, prompt: prompt,
            translations: translations, globalState: globalState, options: options, maximumBytes: maximumBytes)
    }

    /// Action call Markdown without State values; no State reader runs.
    public func markdown(
        _ selection: ActionCapabilitySelection, language: String = "en",
        translations: [String: ActionTranslation] = [:], globalState: [String: String] = [:],
        options: ActionTreePrompt.Options = .init(), maximumBytes: Int = .max
    ) throws -> String {
        try ActionTreePrompt(
            view: project(selection, language: language, translations: translations, globalState: globalState),
            maximumBytes: maximumBytes, options: options
        ).markdown
    }

    /// UTF-8 size of a selection using previously sampled State sizes. Unsampled States contribute declared hints.
    public func measure(
        _ selection: ActionCapabilitySelection, language: String = "en",
        translations: [String: ActionTranslation] = [:], globalState: [String: String] = [:],
        options: ActionTreePrompt.Options = .init(), sampledStateBytes: [ActionIdentifier: Int]
    ) throws -> Int {
        try ActionTreePrompt(
            roots: [(project(selection, language: language, translations: translations, globalState: globalState), 0)],
            maximumBytes: .max, options: options, samples: [:], countingWith: sampledStateBytes
        ).utf8Bytes
    }
}
