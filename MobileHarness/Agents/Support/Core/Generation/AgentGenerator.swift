import Foundation
import FunctionContracts

/// Shared model-output interpreter. It owns one parser and sentence buffer per generation.
public struct AgentGenerator: Sendable {
    public struct LocatedEvent: Sendable {
        public let event: GenerationEvent
        public let source: Range<Int>?
        public let actionCount: Int

        public init(_ event: GenerationEvent, source: Range<Int>? = nil, actionCount: Int = 1) {
            self.event = event
            self.source = source
            self.actionCount = actionCount
        }
    }

    private let capabilities: CapabilityRegistry
    private let manifest: ActionCallManifest?
    public typealias TextMapping = @Sendable (String) throws -> [GenerationEvent]
    private let mapTextCalls: TextMapping?
    private var parser: FunctionTokenParser
    private var sentences: SentenceFunctionBuffer
    private var sentenceSources: [Range<Int>] = []
    private var calls = 0
    private var scopeDepth = 0
    private var rejectedGroup: (depth: Int, rejection: LocatedEvent)?
    private var closed = false

    public init(
        capabilities: CapabilityRegistry, manifest: ActionCallManifest? = nil, textMapping: TextMapping? = nil,
        segmentation: TextSegmentationPolicy = .sentences,
        scopedActions: Set<String>? = nil
    ) {
        sentences = SentenceFunctionBuffer(policy: segmentation)
        parser = FunctionTokenParser(scopedActions: scopedActions ?? capabilities.pairedAliases)
        self.capabilities = capabilities
        self.manifest = manifest
        self.mapTextCalls = textMapping
    }

    public mutating func append(_ fragment: String) throws -> [GenerationEvent] {
        try append(Data(fragment.utf8))
    }

    public mutating func append(_ bytes: Data) throws -> [GenerationEvent] {
        try appendLocated(bytes).map(\.event)
    }

    public mutating func appendLocated(_ bytes: Data) throws -> [LocatedEvent] {
        guard !closed else { throw GenerationError.closed }
        do { return try interpret(parser.appendLocated(bytes)) } catch {
            closed = true
            throw error
        }
    }

    public mutating func finish() throws -> [GenerationEvent] {
        try finishLocated().map(\.event)
    }

    public mutating func finishLocated() throws -> [LocatedEvent] {
        guard !closed else { throw GenerationError.closed }
        do {
            var output = try interpret(parser.finishLocated())
            output += try flush()
            closed = true
            return output
        } catch {
            closed = true
            throw error
        }
    }

    private mutating func interpret(_ tokens: [FunctionTokenParser.LocatedToken]) throws -> [LocatedEvent] {
        var result: [LocatedEvent] = []
        for located in tokens {
            if var group = rejectedGroup {
                // The XML parser still validates balanced nesting. Nothing inside a rejected pair can execute.
                switch located.token {
                case .scope(_, .start, _):
                    try reserve(1)
                    group.depth += 1
                case .scope(_, .end, _): group.depth -= 1
                case .action: try reserve(1)
                case .text: break
                }
                if group.depth == 0 {
                    result.append(group.rejection)
                    rejectedGroup = nil
                } else {
                    rejectedGroup = group
                }
                continue
            }
            switch located.token {
            case .text(let text):
                guard mapTextCalls != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw GenerationError.unknownCapability
                }
                sentenceSources += located.textSources
                result += try mapText(sentences.append(text))
            case .scope(let alias, let boundary, let parameters):
                result += try flush()
                if boundary == .start { try reserve(1) }
                do {
                    var call = try capabilities.resolveAction(alias, parameters: parameters, scope: boundary)
                    if let manifest { call = try call.resolving(manifest, parameters: parameters) }
                    scopeDepth += boundary == .start ? 1 : -1
                    result.append(.init(.action(call), source: located.source))
                } catch GenerationError.invalidParameters where boundary == .start {
                    // Recover only when the next publication can supply missing Node documentation.
                    // Preserve immediate cancellation for invalid openings on already expanded Nodes.
                    guard let manifest, let owner = capabilities.action(named: alias)?.path.nodePath,
                        !owner.isEmpty, !manifest.nodes.contains(where: { $0.path == owner && $0.expanded })
                    else { throw GenerationError.invalidParameters }
                    rejectedGroup = (1, rejection(alias, parameters, .invalidParameters))
                }
            case .action(let alias, let parameters):
                result += try flush()
                try reserve(1)
                do {
                    var call = try capabilities.resolveAction(alias, parameters: parameters)
                    if let manifest { call = try call.resolving(manifest, parameters: parameters) }
                    guard scopeDepth == 0 || capabilities.action(named: alias)?.route != .context else {
                        throw GenerationError.contextCommandInsideGroup
                    }
                    result.append(.init(.action(call), source: located.source))
                } catch let error as GenerationError
                    where error == .unknownCapability || error == .invalidParameters
                    || error == .contextCommandInsideGroup
                {
                    result.append(rejection(alias, parameters, error))
                }
            }
        }
        return result
    }

    private func rejection(_ alias: String, _ parameters: [String: String], _ error: GenerationError) -> LocatedEvent {
        let missing = capabilities.action(named: alias)?.requiredParameters.subtracting(parameters.keys).min()
        return .init(.rejected(.init(kind: .action, alias: alias, reason: error, missingParameter: missing)))
    }

    private mutating func flush() throws -> [LocatedEvent] {
        defer { sentenceSources.removeAll() }
        return try mapText(sentences.finish())
    }

    private mutating func mapText(_ chunks: [String]) throws -> [LocatedEvent] {
        var output: [LocatedEvent] = []
        for chunk in chunks {
            guard let mapTextCalls else { throw GenerationError.unknownCapability }
            let calls = try mapTextCalls(chunk)
            guard !calls.isEmpty, calls.count <= 8 else { throw GenerationError.limitExceeded }
            try reserve(calls.count)
            let span = sentenceSources.prefix(chunk.unicodeScalars.count)
            guard span.count == chunk.unicodeScalars.count, let first = span.first, let last = span.last else {
                throw GenerationError.invalidUTF8
            }
            let source = first.lowerBound..<last.upperBound
            sentenceSources.removeFirst(span.count)
            let actionCount = calls.count { event in
                if case .presentationText = event { return true }
                return event.actionCall != nil
            }
            output += calls.map { event in
                if case .action(let call) = event {
                    return .init(.runtimeAction(call), source: source, actionCount: actionCount)
                }
                return .init(event, source: source, actionCount: actionCount)
            }
        }
        return output
    }

    private mutating func reserve(_ count: Int) throws {
        guard calls + count <= ActionCallLimits.callsPerScope else { throw GenerationError.limitExceeded }
        calls += count
    }
}
