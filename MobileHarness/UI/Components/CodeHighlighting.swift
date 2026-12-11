import Foundation

#if os(iOS)
    import SwiftUI
    import UIKit
#endif

/// The lexical class of a highlighted range. Presentation maps each class to one color.
public enum CodeTokenKind: String, Sendable, Equatable, CaseIterable {
    case keyword, type, string, number, comment, tag, attribute, heading, emphasis
}

/// A highlighted range in UTF-16 code units of the tokenized text.
public struct CodeToken: Sendable, Equatable {
    public let range: NSRange
    public let kind: CodeTokenKind
}

/// A highlighting grammar chosen from a workspace file path.
public struct CodeLanguage: Sendable, Equatable {
    public let name: String
    let grammar: Grammar

    enum Grammar: Sendable {
        case markup, css, json, markdown, yaml
        case keyValue(comments: [UInt16], separators: [UInt16])
        case script(ScriptSyntax)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.name == rhs.name }
}

/// Comment, string and word rules of a script-like language.
struct ScriptSyntax: Sendable {
    var lineComments: [[UInt16]] = []
    var blockComments: [(open: [UInt16], close: [UInt16])] = []
    var quotes: Set<UInt16> = [34, 39]
    var multilineQuotes: Set<UInt16> = []
    var tripleQuotes = false
    var keywords: Set<String> = []
    var caseInsensitive = false
    var capitalizedTypes = false
    var variablePrefix: UInt16?
    var annotationPrefix: UInt16?
    var preprocessor = false
    var dollarIdentifiers = false
}

/// Single-pass syntax highlighting for every code file type a workspace accepts. Highlighting is presentation only.
public enum CodeHighlighter {
    /// Larger texts are shown without color.
    public static let characterLimit = 200_000

    public static func language(forPath path: String) -> CodeLanguage? {
        let name = (path as NSString).lastPathComponent
        switch name {
        case "Makefile", "Dockerfile": return languages["sh"]
        case "Gemfile", "Rakefile": return languages["rb"]
        default: return languages[(name as NSString).pathExtension.lowercased()]
        }
    }

    public static func tokens(in text: String, language: CodeLanguage) -> [CodeToken] {
        let units = Array(text.utf16)
        guard units.count <= characterLimit else { return [] }
        var scanner = CodeScanner(units: units)
        scanner.run(language.grammar, from: 0, to: units.count)
        return scanner.tokens
    }

    /// The language of a Markdown fence info string such as `js`, `python` or `html`.
    static func language(forFence info: String) -> CodeLanguage? {
        let aliases = [
            "javascript": "js", "typescript": "ts", "python": "py", "shell": "sh", "bash": "sh", "zsh": "sh",
            "console": "sh", "rust": "rs", "golang": "go", "kotlin": "kt", "ruby": "rb", "objc": "m",
            "objective-c": "m", "c++": "cpp", "markdown": "md", "yml": "yaml", "jsonc": "json",
        ]
        let key = info.lowercased()
        return languages[aliases[key] ?? key]
    }

    private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }
    private static func units(_ text: String) -> [UInt16] { Array(text.utf16) }

    private static let languages: [String: CodeLanguage] = {
        let slash = ScriptSyntax(
            lineComments: [units("//")], blockComments: [(units("/*"), units("*/"))], capitalizedTypes: true)
        var javascript = slash
        javascript.multilineQuotes = [96]
        javascript.dollarIdentifiers = true
        javascript.annotationPrefix = 64
        javascript.keywords = words(
            "break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while with yield async await get set true false null undefined NaN interface type enum implements private public protected readonly declare namespace abstract as any number string boolean never unknown keyof satisfies"
        )
        var jvm = slash
        jvm.annotationPrefix = 64
        jvm.multilineQuotes = []
        jvm.keywords = words(
            "abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for if implements import instanceof int interface long native new package private protected public return short static super switch synchronized this throw throws transient try void volatile while var record true false null fun val when object data sealed companion override open internal is in out lateinit suspend inline typealias by init constructor where vararg plugins dependencies"
        )
        var swift = slash
        swift.annotationPrefix = 64
        swift.tripleQuotes = true
        swift.quotes = [34]
        swift.keywords = words(
            "actor associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough fileprivate for func guard if import in init inout internal is let nonisolated open operator private protocol public repeat rethrows return self Self some any static struct subscript super switch throw throws try typealias var where while true false nil weak unowned lazy mutating override final convenience required consume borrowing"
        )
        var c = slash
        c.preprocessor = true
        c.annotationPrefix = 64
        c.keywords = words(
            "auto break case char const continue default do double else enum extern float for goto if inline int long register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while bool true false nullptr NULL class namespace template typename public private protected virtual override final new delete this using try catch throw constexpr noexcept operator friend explicit mutable static_cast dynamic_cast reinterpret_cast const_cast nil YES NO self super id instancetype"
        )
        var rust = slash
        rust.keywords = words(
            "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"
        )
        var go = slash
        go.multilineQuotes = [96]
        go.keywords = words(
            "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var true false nil iota"
        )
        let hash = ScriptSyntax(lineComments: [units("#")])
        var python = hash
        python.tripleQuotes = true
        python.annotationPrefix = 64
        python.capitalizedTypes = true
        python.keywords = words(
            "and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield True False None match case self"
        )
        var ruby = hash
        ruby.capitalizedTypes = true
        ruby.keywords = words(
            "alias and begin break case class def defined? do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield require attr_reader attr_accessor"
        )
        var shell = hash
        shell.variablePrefix = 36
        shell.keywords = words(
            "if then else elif fi case esac for while until do done in function return local export readonly set unset source echo exit break continue true false"
        )
        var sql = ScriptSyntax(lineComments: [units("--")], blockComments: [(units("/*"), units("*/"))])
        sql.caseInsensitive = true
        sql.keywords = words(
            "select from where insert into values update set delete create table index view drop alter add column primary key foreign references not null default unique and or in is like between join left right inner outer on group by order having limit offset as distinct union all case when then else end begin commit rollback transaction integer text real blob varchar int boolean true false"
        )
        var lua = ScriptSyntax(lineComments: [units("--")], blockComments: [(units("--[["), units("]]"))])
        lua.keywords = words(
            "and break do else elseif end false for function goto if in local nil not or repeat return then true until while"
        )

        func script(_ name: String, _ syntax: ScriptSyntax) -> CodeLanguage {
            .init(name: name, grammar: .script(syntax))
        }
        let markup = CodeLanguage(name: "markup", grammar: .markup)
        let table: [String: CodeLanguage] = [
            "html": markup, "htm": markup, "xml": markup, "svg": markup, "plist": markup,
            "css": .init(name: "css", grammar: .css),
            "json": .init(name: "json", grammar: .json), "jsonl": .init(name: "json", grammar: .json),
            "md": .init(name: "markdown", grammar: .markdown), "markdown": .init(name: "markdown", grammar: .markdown),
            "yaml": .init(name: "yaml", grammar: .yaml), "yml": .init(name: "yaml", grammar: .yaml),
            "toml": .init(name: "toml", grammar: .keyValue(comments: [35], separators: [61])),
            "ini": .init(name: "ini", grammar: .keyValue(comments: [35, 59], separators: [61, 58])),
            "properties": .init(name: "properties", grammar: .keyValue(comments: [35, 33], separators: [61, 58])),
            "js": script("javascript", javascript), "jsx": script("javascript", javascript),
            "mjs": script("javascript", javascript), "ts": script("javascript", javascript),
            "tsx": script("javascript", javascript),
            "java": script("jvm", jvm), "kt": script("jvm", jvm), "gradle": script("jvm", jvm),
            "swift": script("swift", swift),
            "c": script("c", c), "h": script("c", c), "cpp": script("c", c), "hpp": script("c", c),
            "cxx": script("c", c), "m": script("c", c), "mm": script("c", c),
            "rs": script("rust", rust), "go": script("go", go),
            "py": script("python", python), "rb": script("ruby", ruby),
            "sh": script("shell", shell), "bash": script("shell", shell), "zsh": script("shell", shell),
            "fish": script("shell", shell),
            "sql": script("sql", sql), "lua": script("lua", lua),
        ]
        return table
    }()

    static let javascript = language(forPath: "a.js")!
    static let css = language(forPath: "a.css")!
}

/// Appends tokens in source order while scanning one text.
struct CodeScanner {
    let units: [UInt16]
    var tokens: [CodeToken] = []

    mutating func run(_ grammar: CodeLanguage.Grammar, from start: Int, to end: Int) {
        guard start < end else { return }
        switch grammar {
        case .markup: markup(start, end)
        case .css: css(start, end)
        case .json: json(start, end)
        case .markdown: markdown(start, end)
        case .yaml: yaml(start, end)
        case .keyValue(let comments, let separators): keyValue(start, end, comments: comments, separators: separators)
        case .script(let syntax): script(syntax, start, end)
        }
    }

    // MARK: Primitives

    private mutating func add(_ kind: CodeTokenKind, _ start: Int, _ end: Int) {
        guard end > start else { return }
        tokens.append(.init(range: NSRange(location: start, length: end - start), kind: kind))
    }

    private func has(_ pattern: [UInt16], at index: Int, before end: Int) -> Bool {
        guard index + pattern.count <= end else { return false }
        for offset in pattern.indices where units[index + offset] != pattern[offset] { return false }
        return true
    }

    /// The index after the next `pattern` at or after `index`, or nil.
    private func find(_ pattern: [UInt16], from index: Int, before end: Int, ignoringCase: Bool = false) -> Int? {
        var cursor = index
        while cursor + pattern.count <= end {
            var matched = true
            for offset in pattern.indices {
                let unit = units[cursor + offset]
                let lowered = ignoringCase && unit >= 65 && unit <= 90 ? unit + 32 : unit
                if lowered != pattern[offset] {
                    matched = false
                    break
                }
            }
            if matched { return cursor + pattern.count }
            cursor += 1
        }
        return nil
    }

    private func lineEnd(_ index: Int, _ end: Int) -> Int {
        var cursor = index
        while cursor < end, units[cursor] != 10 { cursor += 1 }
        return cursor
    }

    private func stringEnd(_ index: Int, quote: UInt16, multiline: Bool, _ end: Int) -> Int {
        var cursor = index + 1
        while cursor < end {
            let unit = units[cursor]
            if unit == 92 {
                cursor += 2
                continue
            }
            if unit == quote { return cursor + 1 }
            if unit == 10, !multiline { return cursor }
            cursor += 1
        }
        return end
    }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }
    private static func isIdentifierStart(_ unit: UInt16) -> Bool {
        (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit == 95 || unit >= 0x80
    }
    private static func isIdentifierPart(_ unit: UInt16) -> Bool { isIdentifierStart(unit) || isDigit(unit) }

    private func identifierEnd(_ index: Int, _ end: Int, extra: Set<UInt16> = []) -> Int {
        var cursor = index
        while cursor < end, Self.isIdentifierPart(units[cursor]) || extra.contains(units[cursor]) { cursor += 1 }
        return cursor
    }

    private func skipSpaces(_ index: Int, _ end: Int) -> Int {
        var cursor = index
        while cursor < end, units[cursor] == 32 || units[cursor] == 9 { cursor += 1 }
        return cursor
    }

    private func text(_ start: Int, _ end: Int) -> String {
        String(decoding: units[start..<end], as: UTF16.self)
    }

    // MARK: Script languages

    mutating func script(_ syntax: ScriptSyntax, _ start: Int, _ end: Int) {
        var index = start
        var lineStart = true
        while index < end {
            let unit = units[index]
            if unit == 10 {
                lineStart = true
                index += 1
                continue
            }
            if unit == 32 || unit == 9 {
                index += 1
                continue
            }
            let atLineStart = lineStart
            lineStart = false
            if syntax.preprocessor, atLineStart, unit == 35 {
                let directive = identifierEnd(skipSpaces(index + 1, end), end)
                add(.keyword, index, directive)
                index = max(directive, index + 1)
                continue
            }
            if syntax.lineComments.contains(where: { has($0, at: index, before: end) })
                && !syntax.blockComments.contains(where: { has($0.open, at: index, before: end) })
            {
                let close = lineEnd(index, end)
                add(.comment, index, close)
                index = close
                continue
            }
            if let block = syntax.blockComments.first(where: { has($0.open, at: index, before: end) }) {
                let close = find(block.close, from: index + block.open.count, before: end) ?? end
                add(.comment, index, close)
                index = close
                continue
            }
            if syntax.tripleQuotes, unit == 34 || unit == 39, has([unit, unit, unit], at: index, before: end) {
                let close = find([unit, unit, unit], from: index + 3, before: end) ?? end
                add(.string, index, close)
                index = close
                continue
            }
            if syntax.quotes.contains(unit) || syntax.multilineQuotes.contains(unit) {
                let close = stringEnd(
                    index, quote: unit, multiline: syntax.multilineQuotes.contains(unit), end)
                add(.string, index, close)
                index = close
                continue
            }
            if Self.isDigit(unit) || (unit == 46 && index + 1 < end && Self.isDigit(units[index + 1])) {
                let close = identifierEnd(index, end, extra: [46])
                add(.number, index, close)
                index = close
                continue
            }
            if let prefix = syntax.variablePrefix, unit == prefix, index + 1 < end {
                let next = units[index + 1]
                if next == 123 {
                    let close = find([125], from: index + 2, before: lineEnd(index, end)) ?? index + 2
                    add(.attribute, index, close)
                    index = close
                    continue
                }
                if Self.isIdentifierPart(next) {
                    let close = identifierEnd(index + 1, end)
                    add(.attribute, index, close)
                    index = close
                    continue
                }
            }
            if let prefix = syntax.annotationPrefix, unit == prefix, index + 1 < end,
                Self.isIdentifierStart(units[index + 1])
            {
                let close = identifierEnd(index + 1, end)
                add(.attribute, index, close)
                index = close
                continue
            }
            if Self.isIdentifierStart(unit) || (syntax.dollarIdentifiers && unit == 36) {
                let close = identifierEnd(index, end, extra: syntax.dollarIdentifiers ? [36] : [])
                let word = text(index, close)
                let key = syntax.caseInsensitive ? word.lowercased() : word
                if syntax.keywords.contains(key) {
                    add(.keyword, index, close)
                } else if syntax.capitalizedTypes, unit >= 65, unit <= 90 {
                    add(.type, index, close)
                }
                index = close
                continue
            }
            index += 1
        }
    }

    // MARK: Markup

    private static let commentOpen = Array("<!--".utf16)
    private static let commentClose = Array("-->".utf16)
    private static let cdataOpen = Array("<![CDATA[".utf16)
    private static let cdataClose = Array("]]>".utf16)

    mutating func markup(_ start: Int, _ end: Int) {
        let nameExtra: Set<UInt16> = [45, 58, 46]
        var index = start
        while index < end {
            let unit = units[index]
            if has(Self.commentOpen, at: index, before: end) {
                let close = find(Self.commentClose, from: index + 4, before: end) ?? end
                add(.comment, index, close)
                index = close
            } else if has(Self.cdataOpen, at: index, before: end) {
                let close = find(Self.cdataClose, from: index + 9, before: end) ?? end
                add(.string, index, close)
                index = close
            } else if unit == 60, index + 1 < end,
                Self.isIdentifierStart(units[index + 1]) || [47, 33, 63].contains(units[index + 1])
            {
                var cursor = index + 1
                let closing = units[cursor] == 47
                if [47, 33, 63].contains(units[cursor]) { cursor += 1 }
                let nameStart = cursor
                cursor = identifierEnd(cursor, end, extra: nameExtra)
                let name = text(nameStart, cursor).lowercased()
                add(.tag, index, cursor)
                while cursor < end, units[cursor] != 62, units[cursor] != 60 {
                    let next = units[cursor]
                    if next == 34 || next == 39 {
                        let close = stringEnd(cursor, quote: next, multiline: true, end)
                        add(.string, cursor, close)
                        cursor = close
                    } else if Self.isIdentifierStart(next) {
                        let close = identifierEnd(cursor, end, extra: nameExtra)
                        add(.attribute, cursor, close)
                        cursor = close
                    } else {
                        cursor += 1
                    }
                }
                if cursor < end, units[cursor] == 62 {
                    add(.tag, cursor > index && units[cursor - 1] == 47 ? cursor - 1 : cursor, cursor + 1)
                    cursor += 1
                }
                index = cursor
                if !closing, name == "script" || name == "style" {
                    let close = find(Array(("</" + name).utf16), from: index, before: end, ignoringCase: true)
                    let bodyEnd = close.map { $0 - name.utf16.count - 2 } ?? end
                    run(
                        name == "script" ? CodeHighlighter.javascript.grammar : CodeHighlighter.css.grammar,
                        from: index, to: bodyEnd)
                    index = bodyEnd
                }
            } else if unit == 38 {
                let close = identifierEnd(index + 1, min(end, index + 12), extra: [35])
                if close < end, units[close] == 59, close > index + 1 {
                    add(.number, index, close + 1)
                    index = close + 1
                } else {
                    index += 1
                }
            } else {
                index += 1
            }
        }
    }

    // MARK: CSS

    mutating func css(_ start: Int, _ end: Int) {
        let identifier: Set<UInt16> = [45]
        var depth = 0
        var index = start
        while index < end {
            let unit = units[index]
            let next = index + 1 < end ? units[index + 1] : 0
            if unit == 47, next == 42 {
                let close = find([42, 47], from: index + 2, before: end) ?? end
                add(.comment, index, close)
                index = close
            } else if unit == 34 || unit == 39 {
                let close = stringEnd(index, quote: unit, multiline: false, end)
                add(.string, index, close)
                index = close
            } else if unit == 123 || unit == 125 {
                depth = unit == 123 ? depth + 1 : max(0, depth - 1)
                index += 1
            } else if unit == 64, Self.isIdentifierStart(next) {
                let close = identifierEnd(index + 1, end, extra: identifier)
                add(.keyword, index, close)
                index = close
            } else if unit == 33, Self.isIdentifierStart(next) {
                let close = identifierEnd(index + 1, end)
                add(.keyword, index, close)
                index = close
            } else if unit == 35, Self.isIdentifierPart(next) {
                let close = identifierEnd(index + 1, end, extra: identifier)
                add(depth > 0 ? .number : .tag, index, close)
                index = close
            } else if Self.isDigit(unit) || (unit == 46 && Self.isDigit(next)) {
                let close = identifierEnd(index, end, extra: [46, 37])
                add(.number, index, close)
                index = close
            } else if depth == 0, unit == 46 || unit == 58, Self.isIdentifierStart(next) || next == 58 {
                let close = identifierEnd(index + 1, end, extra: [45, 58])
                add(.tag, index, close)
                index = close
            } else if Self.isIdentifierStart(unit) || (unit == 45 && (Self.isIdentifierStart(next) || next == 45)) {
                let close = identifierEnd(index, end, extra: identifier)
                if depth == 0 {
                    add(.tag, index, close)
                } else {
                    let after = skipSpaces(close, end)
                    if after < end, units[after] == 58 { add(.attribute, index, close) }
                }
                index = close
            } else {
                index += 1
            }
        }
    }

    // MARK: Data formats

    private static let literals: Set<String> = ["true", "false", "null"]

    mutating func json(_ start: Int, _ end: Int) {
        var index = start
        while index < end {
            let unit = units[index]
            if unit == 34 {
                let close = stringEnd(index, quote: 34, multiline: false, end)
                var after = close
                while after < end, [32, 9, 10, 13].contains(units[after]) { after += 1 }
                add(after < end && units[after] == 58 ? .attribute : .string, index, close)
                index = close
            } else if Self.isDigit(unit) || (unit == 45 && index + 1 < end && Self.isDigit(units[index + 1])) {
                var close = index + 1
                while close < end, Self.isDigit(units[close]) || [46, 101, 69, 43, 45].contains(units[close]) {
                    close += 1
                }
                add(.number, index, close)
                index = close
            } else if Self.isIdentifierStart(unit) {
                let close = identifierEnd(index, end)
                if Self.literals.contains(text(index, close)) { add(.keyword, index, close) }
                index = close
            } else {
                index += 1
            }
        }
    }

    private static let yamlValues: ScriptSyntax = {
        var syntax = ScriptSyntax(lineComments: [[32, 35]])
        syntax.keywords = ["true", "false", "null", "yes", "no", "on", "off", "True", "False", "Null", "~"]
        syntax.variablePrefix = 38
        syntax.annotationPrefix = 42
        return syntax
    }()

    mutating func yaml(_ start: Int, _ end: Int) {
        var lineStart = start
        while lineStart < end {
            let close = lineEnd(lineStart, end)
            var cursor = skipSpaces(lineStart, close)
            if cursor < close, units[cursor] == 35 {
                add(.comment, cursor, close)
            } else if has([45, 45, 45], at: cursor, before: close) || has([46, 46, 46], at: cursor, before: close) {
                add(.keyword, cursor, cursor + 3)
                script(Self.yamlValues, cursor + 3, close)
            } else {
                if cursor + 1 < close, units[cursor] == 45, units[cursor + 1] == 32 {
                    add(.keyword, cursor, cursor + 1)
                    cursor = skipSpaces(cursor + 1, close)
                }
                var key = cursor
                while key < close, ![58, 35, 34, 39].contains(units[key]) { key += 1 }
                if key > cursor, key < close, units[key] == 58, key + 1 == close || units[key + 1] == 32 {
                    add(.attribute, cursor, key)
                    cursor = key + 1
                }
                if cursor < close, units[cursor] == 35 {
                    add(.comment, cursor, close)
                } else {
                    script(Self.yamlValues, cursor, close)
                }
            }
            lineStart = close + 1
        }
    }

    private static let keyValueValues: ScriptSyntax = {
        var syntax = ScriptSyntax(lineComments: [[32, 35]])
        syntax.tripleQuotes = true
        syntax.keywords = ["true", "false"]
        return syntax
    }()

    mutating func keyValue(_ start: Int, _ end: Int, comments: [UInt16], separators: [UInt16]) {
        var lineStart = start
        while lineStart < end {
            let close = lineEnd(lineStart, end)
            let cursor = skipSpaces(lineStart, close)
            if cursor < close, comments.contains(units[cursor]) {
                add(.comment, cursor, close)
            } else if cursor < close, units[cursor] == 91 {
                let bracket = find([93], from: cursor, before: close) ?? close
                add(.tag, cursor, bracket)
                script(Self.keyValueValues, bracket, close)
            } else {
                var separator = cursor
                while separator < close, !separators.contains(units[separator]) { separator += 1 }
                if separator < close {
                    var keyEnd = separator
                    while keyEnd > cursor, units[keyEnd - 1] == 32 || units[keyEnd - 1] == 9 { keyEnd -= 1 }
                    add(.attribute, cursor, keyEnd)
                    script(Self.keyValueValues, separator + 1, close)
                }
            }
            lineStart = close + 1
        }
    }

    // MARK: Markdown

    mutating func markdown(_ start: Int, _ end: Int) {
        var fence: (marker: UInt16, language: CodeLanguage?, body: Int)?
        var lineStart = start
        while lineStart < end {
            let close = lineEnd(lineStart, end)
            let cursor = skipSpaces(lineStart, close)
            let indented = cursor - lineStart <= 3
            if indented, cursor + 3 <= close, units[cursor] == 96 || units[cursor] == 126,
                units[cursor + 1] == units[cursor], units[cursor + 2] == units[cursor]
            {
                if let open = fence {
                    if units[cursor] == open.marker {
                        if let language = open.language {
                            run(language.grammar, from: open.body, to: lineStart)
                        } else {
                            add(.string, open.body, max(open.body, lineStart - 1))
                        }
                        add(.comment, lineStart, close)
                        fence = nil
                    }
                } else {
                    let info = text(skipSpaces(cursor + 3, close), close).trimmingCharacters(in: .whitespaces)
                    let name = info.split(separator: " ").first.map(String.init) ?? ""
                    add(.comment, lineStart, close)
                    fence = (units[cursor], CodeHighlighter.language(forFence: name), min(close + 1, end))
                }
            } else if fence == nil {
                markdownLine(cursor, close)
            }
            lineStart = close + 1
        }
        if let open = fence, open.body < end {
            if let language = open.language {
                run(language.grammar, from: open.body, to: end)
            } else {
                add(.string, open.body, end)
            }
        }
    }

    private mutating func markdownLine(_ start: Int, _ end: Int) {
        guard start < end else { return }
        var hashes = start
        while hashes < end, units[hashes] == 35 { hashes += 1 }
        if hashes > start, hashes - start <= 6, hashes == end || units[hashes] == 32 {
            add(.heading, start, end)
            return
        }
        if units[start] == 62 {
            add(.comment, start, end)
            return
        }
        var cursor = start
        if start + 1 < end, [45, 42, 43].contains(units[start]), units[start + 1] == 32 {
            add(.keyword, start, start + 1)
            cursor = start + 2
        } else {
            var digits = start
            while digits < end, Self.isDigit(units[digits]) { digits += 1 }
            if digits > start, digits + 1 < end, units[digits] == 46 || units[digits] == 41, units[digits + 1] == 32 {
                add(.keyword, start, digits + 1)
                cursor = digits + 2
            }
        }
        markdownInline(cursor, end)
    }

    private mutating func markdownInline(_ start: Int, _ end: Int) {
        var index = start
        while index < end {
            let unit = units[index]
            if unit == 96, let close = find([96], from: index + 1, before: end) {
                add(.string, index, close)
                index = close
            } else if unit == 42 || unit == 95,
                unit == 42 || index == start || !Self.isIdentifierPart(units[index - 1])
            {
                let run = index + 1 < end && units[index + 1] == unit ? 2 : 1
                let marker = Array(repeating: unit, count: run)
                if index + run < end, units[index + run] != 32,
                    let close = find(marker, from: index + run + 1, before: end)
                {
                    add(.emphasis, index, close)
                    index = close
                } else {
                    index += run
                }
            } else if unit == 91, let label = find([93], from: index + 1, before: end), label < end,
                units[label] == 40, let target = find([41], from: label + 1, before: end)
            {
                add(.attribute, label, target)
                index = target
            } else if unit == 60, index + 1 < end, Self.isIdentifierStart(units[index + 1]) || units[index + 1] == 47,
                let close = find([62], from: index + 1, before: end)
            {
                add(.tag, index, close)
                index = close
            } else {
                index += 1
            }
        }
    }
}

#if os(iOS)
    extension CodeTokenKind {
        public var uiColor: UIColor {
            switch self {
            case .keyword: .systemPink
            case .type: .systemTeal
            case .string: .systemRed
            case .number: .systemIndigo
            case .comment: .systemGreen
            case .tag: .systemPurple
            case .attribute: .systemOrange
            case .heading: .systemBlue
            case .emphasis: .systemBrown
            }
        }

        public var color: Color { Color(uiColor: uiColor) }
    }
#endif
