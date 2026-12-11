import Foundation

/// Bounded literal or Vim-pattern search across workspace text files.
enum VimFileSearch {
    struct Result {
        var matches: [VimMatchItem]
        var total: Int
        var truncated: Bool
    }

    static func search(
        files: [String: String], query: String, path: String?, caseSensitive: Bool, regex: Bool,
        revision: (String) -> String, firstID: Int, limit: Int = VimLimits.resultEntries
    ) throws -> Result {
        guard !query.isEmpty else { throw VimError.invalidArgument("empty search query") }
        let pattern: VimPattern? = regex ? try VimPattern(query, ignoreCase: !caseSensitive) : nil
        var matches: [VimMatchItem] = []
        var total = 0
        var bytes = 0
        var truncated = false
        for (file, text) in files.sorted(by: { $0.key < $1.key }) {
            if let path, !VimPaths.contains(path, file) { continue }
            let token = revision(file)
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
            for (offset, line) in lines.enumerated() {
                let columns: [Int]
                if let pattern {
                    columns = pattern.matches(in: line).map(\.range.lowerBound)
                } else {
                    columns = literalColumns(of: query, in: line, caseSensitive: caseSensitive)
                }
                for column in columns {
                    total += 1
                    let excerpt = String(line.prefix(120))
                    guard matches.count < limit, bytes + excerpt.utf8.count + file.utf8.count < VimLimits.resultBytes
                    else {
                        truncated = true
                        continue
                    }
                    bytes += excerpt.utf8.count + file.utf8.count + 32
                    matches.append(
                        .init(
                            matchID: "vim_match_\(firstID + matches.count + 1)", path: file, line: offset + 1,
                            column: column + 1, text: excerpt, revision: token))
                }
            }
        }
        return .init(matches: matches, total: total, truncated: truncated)
    }

    /// Case-insensitive glob where `*` and `?` match within the file name, or the full path when the glob holds `/`.
    static func globMatches(_ glob: String, path: String) -> Bool {
        let subject = Array((glob.contains("/") ? path : String(path.split(separator: "/").last ?? "")).lowercased())
        let pattern = Array(glob.lowercased())
        /// A `*` also matches nothing, so every state sitting on one reaches the state after it.
        func closed(_ states: Set<Int>) -> Set<Int> {
            var result = states
            for index in states.sorted() where index < pattern.count && pattern[index] == "*" {
                var next = index
                while next < pattern.count, pattern[next] == "*" {
                    next += 1
                    result.insert(next)
                }
            }
            return result
        }
        var states = closed([0])
        for character in subject {
            var next: Set<Int> = []
            for index in states {
                guard index < pattern.count else { continue }
                switch pattern[index] {
                case "*":
                    next.insert(index)
                    next.insert(index + 1)
                case "?": next.insert(index + 1)
                default: if pattern[index] == character { next.insert(index + 1) }
                }
            }
            states = closed(next)
        }
        return states.contains(pattern.count)
    }

    static func literalColumns(of query: String, in line: String, caseSensitive: Bool) -> [Int] {
        let haystack = Array(caseSensitive ? line : line.lowercased())
        let needle = Array(caseSensitive ? query : query.lowercased())
        guard !needle.isEmpty, haystack.count >= needle.count else { return [] }
        var result: [Int] = []
        var column = 0
        while column + needle.count <= haystack.count {
            if haystack[column] == needle[0], Array(haystack[column..<(column + needle.count)]) == needle {
                result.append(column)
                column += needle.count
            } else {
                column += 1
            }
        }
        return result
    }
}
