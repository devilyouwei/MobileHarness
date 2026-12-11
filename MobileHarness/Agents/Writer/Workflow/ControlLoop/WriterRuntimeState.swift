import AgentCore
import Foundation
import ModelKit

/// Host-generated notices for the next model request. They are rendered as a section of the dynamic System message, never stored in
/// the conversation, and a notice of one kind replaces the previous one.
struct WriterRuntimeState: Sendable, Equatable {
    /// Declaration order is the priority order when the block exceeds its budget.
    enum Kind: Int, CaseIterable, Sendable {
        case retry, recovery, recoveredEvidence, editCycle, finishRequired, transitionFailure, stalled, repeatedCall,
            transitions

        var key: String {
            switch self {
            case .retry: "retry"
            case .editCycle: "editCycle"
            case .recovery: "recovery"
            case .recoveredEvidence: "recoveredEvidence"
            case .finishRequired: "finishRequired"
            case .transitionFailure: "transitionFailure"
            case .stalled: "stalled"
            case .repeatedCall: "repeatedCall"
            case .transitions: "transitions"
            }
        }
    }

    static let budget = 2048
    private var notices: [Kind: String] = [:]

    var isEmpty: Bool { notices.isEmpty }

    mutating func set(_ kind: Kind, _ text: String) { notices[kind] = text }

    /// Notices about the layer that was just left.
    mutating func clearLayerScoped() {
        for kind in [Kind.retry, .editCycle, .stalled, .repeatedCall, .finishRequired] { notices[kind] = nil }
    }

    /// Every notice is meant for one request; call after that request succeeded.
    mutating func consume() { notices.removeAll() }

    /// The `Writer.runtime` section of the request's dynamic System message, or nil when there is nothing to report.
    func section() throws -> String? {
        guard !notices.isEmpty else { return nil }
        var lines = [try AgentPrompts.text("Writer/Prompts", "runtimeHeading"), "Writer.runtime:"]
        var remaining = Self.budget - lines.joined(separator: "\n").utf8.count
        for kind in Kind.allCases {
            guard let text = notices[kind] else { continue }
            let prefix = "  \(kind.key): "
            let room = remaining - prefix.utf8.count - 1
            guard room >= 3 else { break }
            let body = Self.bounded(text.replacingOccurrences(of: "\n", with: "\n    "), bytes: room)
            lines.append(prefix + body)
            remaining -= prefix.utf8.count + body.utf8.count + 1
        }
        return lines.joined(separator: "\n")
    }

    private static func bounded(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var result = ""
        var used = 0
        for scalar in text.unicodeScalars {
            let size = String(scalar).utf8.count
            guard used + size + 3 <= bytes else { break }
            result.unicodeScalars.append(scalar)
            used += size
        }
        return result + "..."
    }
}

/// Retain only the last twelve edit rounds. Reads and renders do not erase demonstrated cycles.
struct WriterEditCycles {
    struct Attempt {
        let before: String
        let key: String
        let label: String
        let noChange: Bool
    }
    private struct Edge {
        let attempt: Attempt
        let after: String
        var refusal: String?
    }
    private var edges: [Edge] = []

    static func key(_ signatures: [String], focus: String) -> String {
        var hash = Hasher()
        hash.combine(focus)
        for signature in signatures { hash.combine(signature) }
        return String(hash.finalize())
    }

    static func editorTarget(_ view: String) -> (focus: String, reference: String?) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(view.utf8)) as? [String: Any] else {
            return ("", nil)
        }
        let focus = [
            "mode": object["mode"], "cursor": object["cursor"], "selection": object["selection"],
            "path": (object["buffer"] as? [String: Any])?["path"],
            "window": (object["layout"] as? [String: Any])?["activeWindowID"],
        ].compactMapValues { $0 }
        guard let data = try? JSONSerialization.data(withJSONObject: focus, options: [.sortedKeys]) else {
            return ("", nil)
        }
        return (String(decoding: data, as: UTF8.self), object["reference"] as? String)
    }

    static func receipt(_ text: String) -> (location: String, noChange: Bool) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "[]" { return ("", true) }
        let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        let range = (obj?["changedRanges"] as? [[String: String]])?.first
        let path = range?["path"] ?? obj?["path"] as? String ?? ""
        let lines = [range?["firstLine"], range?["lastLine"]].compactMap { $0 }.joined(separator: "-")
        return (
            String(path.prefix(160)) + (lines.isEmpty ? "" : ":" + lines),
            (obj?["note"] as? String)?.hasPrefix("No net change:") == true
        )
    }

    func blocked(before: String, key: String) -> String? {
        edges.last { $0.attempt.before == before && $0.attempt.key == key && $0.refusal != nil }?.refusal
    }

    mutating func record(_ attempt: Attempt, after: String) -> String? {
        if edges.count == 12 { edges.removeFirst() }
        edges.append(.init(attempt: attempt, after: after))
        for period in 1...3 where edges.count >= period * 2 {
            let recent = Array(edges.suffix(period * 2))
            guard recent.last?.after == recent[0].attempt.before,
                zip(recent, recent.dropFirst()).allSatisfy({ $0.after == $1.attempt.before }),
                (0..<period).allSatisfy({ recent[$0].after == recent[$0 + period].after }),
                period == 1 ? recent.allSatisfy({ $0.attempt.noChange }) : Set(recent.map(\.after)).count == period
            else { continue }
            let label = recent.suffix(period).map { $0.attempt.label }.joined(separator: " → ")
            let evidence =
                "editCycle: " + label + " revisited " + String(period)
                + " content state(s) twice. Replaying the same edit at the same target is blocked. Inspect the failing dependency or try a different repair."
            for i in (edges.count - period * 2)..<edges.count { edges[i].refusal = evidence }
            return evidence
        }
        return nil
    }
}
