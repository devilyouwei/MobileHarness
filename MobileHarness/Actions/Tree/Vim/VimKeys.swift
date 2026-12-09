import Foundation

/// One decoded key of Vim key notation.
enum VimKey: Hashable, Sendable {
    case character(Character)
    case escape, enter, tab, backspace, delete
    case up, down, left, right, home, end
    case control(Character)

    var character: Character? {
        if case .character(let value) = self { return value }
        return nil
    }

    /// Literal text keys for a string; line breaks become Enter and tabs stay literal characters.
    static func literal(_ text: String) -> [VimKey] {
        text.replacingOccurrences(of: "\r\n", with: "\n").map { $0 == "\n" ? .enter : .character($0) }
    }

    var notation: String {
        switch self {
        case .character("<"): return "<lt>"
        case .character(let value): return String(value)
        case .escape: return "<Esc>"
        case .enter: return "<CR>"
        case .tab: return "<Tab>"
        case .backspace: return "<BS>"
        case .delete: return "<Del>"
        case .up: return "<Up>"
        case .down: return "<Down>"
        case .left: return "<Left>"
        case .right: return "<Right>"
        case .home: return "<Home>"
        case .end: return "<End>"
        case .control(let value): return "<C-\(value)>"
        }
    }
}

enum VimKeyNotation {
    private static let names: [String: VimKey] = [
        "esc": .escape, "cr": .enter, "enter": .enter, "return": .enter, "nl": .enter, "tab": .tab,
        "bs": .backspace, "backspace": .backspace, "del": .delete, "delete": .delete, "up": .up, "down": .down,
        "left": .left, "right": .right, "home": .home, "end": .end, "lt": .character("<"), "space": .character(" "),
        "bar": .character("|"), "bslash": .character("\\"),
    ]

    /// Decode key notation once. Unknown bracketed names stay literal, as in Vim.
    static func parse(_ text: String) throws -> [VimKey] {
        let characters = Array(text)
        var keys: [VimKey] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "<", let close = characters[index...].prefix(16).firstIndex(of: ">") {
                let name = String(characters[(index + 1)..<close])
                if let key = decode(name) {
                    keys.append(key)
                    index = close + 1
                    continue
                }
            }
            switch character {
            case "\n", "\r": keys.append(.enter)
            case "\t": keys.append(.tab)
            case "\u{1B}": keys.append(.escape)
            default: keys.append(.character(character))
            }
            index += 1
        }
        return keys
    }

    private static func decode(_ name: String) -> VimKey? {
        let lower = name.lowercased()
        if let key = names[lower] { return key }
        if lower.count == 3, lower.hasPrefix("c-"), let value = lower.last, value.isLetter || "[]^_@\\".contains(value)
        {
            return value == "["
                ? .escape : value == "m" ? .enter : value == "i" ? .tab : value == "h" ? .backspace : .control(value)
        }
        return nil
    }
}

/// Stable failures reported by Vim tools. The raw value is the model-facing code.
enum VimError: Error, Sendable, CustomStringConvertible, Equatable {
    case missingBuffer, missingWorkspace, staleReference, staleTree, staleMatch, vimBusy, editingBusy, closedEditing
    case invalidChunkSequence, incompleteCommand, invalidRange, dirtyBuffer, vimCapacity, commandLimit
    case recoveryCapacity, cancelled, persistenceFailed, invalidPath, missingFile, existingFile, protectedEntry
    case readOnly
    case invalidArgument(String)
    case unsupportedCommand(String, offset: Int?)
    case unsupportedPattern(String)
    case patternNotFound(String)
    case motionFailed(String)
    case missingMark(String)
    case emptyRegister(String)
    case mixedEffects, missingWindow, missingTab
    case unknownBuffer(String)

    var code: String {
        switch self {
        case .missingBuffer: "missingBuffer"
        case .missingWorkspace: "missingWorkspace"
        case .staleReference: "staleReference"
        case .staleTree: "staleTree"
        case .staleMatch: "staleMatch"
        case .vimBusy: "vimBusy"
        case .editingBusy: "editingBusy"
        case .closedEditing: "closedEditing"
        case .invalidChunkSequence: "invalidChunkSequence"
        case .incompleteCommand: "incompleteCommand"
        case .invalidRange: "invalidRange"
        case .dirtyBuffer: "dirtyBuffer"
        case .vimCapacity: "vimCapacity"
        case .commandLimit: "commandLimit"
        case .recoveryCapacity: "recoveryCapacity"
        case .cancelled: "cancelled"
        case .persistenceFailed: "persistenceFailed"
        case .invalidPath: "invalidPath"
        case .missingFile: "missingFile"
        case .existingFile: "existingFile"
        case .protectedEntry: "protectedEntry"
        case .readOnly: "readOnly"
        case .invalidArgument: "invalidArgument"
        case .unsupportedCommand: "unsupportedCommand"
        case .unsupportedPattern: "unsupportedPattern"
        case .patternNotFound: "patternNotFound"
        case .motionFailed: "motionFailed"
        case .missingMark: "missingMark"
        case .emptyRegister: "emptyRegister"
        case .mixedEffects: "mixedEffects"
        case .missingWindow: "missingWindow"
        case .missingTab: "missingTab"
        case .unknownBuffer: "unknownBuffer"
        }
    }

    var description: String {
        switch self {
        case .staleReference: "staleReference: inspect again and use the fresh reference."
        case .staleTree: "staleTree: list the tree again and use the fresh treeRevision."
        case .staleMatch: "staleMatch: the file changed after the search; run findText again."
        case .vimBusy: "vimBusy: another Vim operation is running for this caller."
        case .editingBusy: "editingBusy: finish or cancel the open insertion first."
        case .incompleteCommand:
            "incompleteCommand: the key sequence ended inside a command or Insert mode; end Insert with <Esc>."
        case .missingBuffer: "missingBuffer: open a file with openBuffer first."
        case .missingWorkspace: "missingWorkspace: create, open or resume a workspace first."
        case .mixedEffects: "mixedEffects: run write, quit and file-switch commands in their own call."
        case .protectedEntry: "protectedEntry: the workspace entry file cannot be deleted."
        case .invalidArgument(let detail): "invalidArgument: " + detail
        case .unsupportedCommand(let command, let offset):
            "unsupportedCommand: \(command)" + (offset.map { " at key offset \($0)" } ?? "")
                + " is outside the Vim profile."
        case .unsupportedPattern(let detail): "unsupportedPattern: " + detail
        case .patternNotFound(let pattern): "patternNotFound: " + pattern
        case .motionFailed(let detail): "motionFailed: " + detail
        case .missingMark(let mark): "missingMark: " + mark
        case .emptyRegister(let name): "emptyRegister: " + name
        case .unknownBuffer(let value): "unknownBuffer: " + value
        default: code
        }
    }
}

/// Initial resource limits. Changing them requires updating instructions and tests.
enum VimLimits {
    static let viewportLines = 40
    static let viewportBytes = 8 * 1024
    static let resultEntries = 100
    static let resultBytes = 8 * 1024
    static let tabs = 8
    static let windows = 16
    static let buffers = 32
    static let input = 16 * 1024
    static let steps = 100_000
    static let duration: Duration = .seconds(2)
    static let chunk = 64 * 1024
    static let undoEntries = 100
    static let undoBytes = 8 * 1024 * 1024
    static let registerBytes = 1024 * 1024
    static let jumps = 100
    static let receipts = 64
    static let sessions = 8
    static let references = 64
}
