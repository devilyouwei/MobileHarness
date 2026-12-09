import Foundation
import Testing

@testable import Actions

/// Builds a one-buffer editor state for interpreter tests.
enum VimFixture {
    static func machine(_ text: String, line: Int = 1, column: Int = 1, files: [String: String] = [:]) -> VimMachine {
        var state = VimEditorState()
        state.files = files
        state.files["main.txt"] = text
        let buffer = VimBufferState(id: "vim_buffer_1", path: "main.txt", text: text)
        state.buffers[buffer.id] = buffer
        state.bufferOrder = [buffer.id]
        var window = VimWindowState(id: "vim_window_1")
        window.bufferID = buffer.id
        window.cursor = .init(line: line - 1, column: column - 1)
        window.curswant = column - 1
        state.windows[window.id] = window
        state.tabs = [.init(id: "vim_tab_1", layout: .window(window.id), activeWindowID: window.id)]
        state.counters = ["vim_buffer": 1, "vim_window": 1, "vim_tab": 1]
        return VimMachine(state: state)
    }

    static func run(_ text: String, line: Int = 1, column: Int = 1, keys: String) throws -> (
        text: String, line: Int, column: Int
    ) {
        var machine = machine(text, line: line, column: column)
        try machine.run(try VimKeyNotation.parse(keys))
        return (machine.buffer.text, machine.cursor.line + 1, machine.cursor.column + 1)
    }
}

/// Runs the same keys in a locally installed Vim with the declared profile options.
enum VimReference {
    static let executable = ["/usr/bin/vim", "/opt/homebrew/bin/vim", "/usr/local/bin/vim"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    static let options = "set sw=2 et ts=8 bs=indent,eol,start nojs nf=bin,hex hidden noai nofixeol ws noic sol"

    static func run(_ text: String, line: Int, column: Int, keys: String) throws -> (
        text: String, line: Int, column: Int
    ) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vim-ref-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("main.txt")
        let position = directory.appendingPathComponent("pos")
        try Data(text.utf8).write(to: file)
        let parsed = try VimKeyNotation.parse(keys)
        let literal = parsed.map { key -> String in
            switch key {
            case .character("\\"): return "\\\\"
            case .character("\""): return "\\\""
            case .character("<"): return "<"
            case .character(let value): return String(value)
            default: return "\\" + key.notation
            }
        }.joined()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable!)
        process.arguments = [
            "-u", "NONE", "-i", "NONE", "-N", "-n", "-es",
            "-c", options,
            "-c", "call setcursorcharpos(\(line), \(column))",
            "-c", "exe \"normal " + literal + "\"",
            "-c", "call writefile([line('.'), charcol('.')], '\(position.path)')",
            "-c", "wq", file.path,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let result = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        let cursor = String(decoding: try Data(contentsOf: position), as: UTF8.self)
            .split(separator: "\n").compactMap { Int($0) }
        return (result, cursor.first ?? 0, cursor.last ?? 0)
    }
}

struct VimCase: CustomStringConvertible, Sendable {
    let text: String
    let line: Int
    let column: Int
    let keys: String
    var checkCursor = true
    var description: String { keys + " @\(line):\(column)" }

    init(_ text: String, _ line: Int = 1, _ column: Int = 1, _ keys: String, cursor: Bool = true) {
        self.text = text
        self.line = line
        self.column = column
        self.keys = keys
        checkCursor = cursor
    }
}

private let words = "foo bar.baz qux\n  indented line here\n\nlast (one) [two] {three}\n"
private let code = """
    function greet(name) {
      if (name) {
        return "Hello, " + name;
      }
      return 'Hi';
    }

    const items = [1, 2, 3];
    greet("Ada");

    """
private let html = """
    <html>
      <body>
        <h1 class="title">Old Title</h1>
        <p>Some <b>bold</b> text</p>
      </body>
    </html>

    """
private let numbers = "alpha 7\nbeta -3\ngamma 0x0f\ndelta 41\nepsilon 9\n"

let vimReferenceCases: [VimCase] = [
    // Motions
    .init(words, 1, 1, "w"), .init(words, 1, 1, "3w"), .init(words, 1, 1, "W"), .init(words, 1, 1, "e"),
    .init(words, 1, 9, "b"), .init(words, 1, 9, "B"), .init(words, 1, 1, "5e"), .init(words, 2, 8, "ge"),
    .init(words, 1, 1, "$"), .init(words, 2, 8, "0"), .init(words, 2, 8, "^"), .init(words, 1, 1, "fz"),
    .init(words, 1, 1, "tz"), .init(words, 1, 14, "Fb"), .init(words, 1, 14, "Tb"), .init(words, 1, 1, "fa;"),
    .init(words, 1, 1, "fa;,"), .init(words, 1, 1, "ta;"), .init(words, 1, 1, "jj"), .init(words, 1, 12, "jj"),
    .init(words, 1, 12, "j$k"), .init(words, 4, 1, "gg"), .init(words, 1, 1, "G"), .init(words, 1, 1, "2G"),
    .init(words, 1, 1, "}"), .init(words, 4, 3, "{"), .init(words, 4, 6, "%"), .init(code, 1, 1, "f{%"),
    .init(code, 3, 1, "+"), .init(code, 3, 1, "-"), .init(code, 1, 1, "3_"), .init(code, 1, 5, "g_"),
    .init(code, 1, 1, "50%"), .init(code, 1, 1, "/name<CR>"), .init(code, 1, 1, "/name<CR>n"),
    .init(code, 3, 1, "?name<CR>"), .init(code, 1, 1, "/return<CR>N"), .init(code, 1, 10, "*"),
    .init(code, 1, 10, "#"), .init(code, 1, 1, "/Hello/e<CR>"), .init(code, 1, 1, "/greet/+1<CR>"),
    .init(code, 9, 1, "/greet<CR>"), .init(code, 1, 1, "10|"), .init(code, 2, 3, "ma3jd'a"),
    .init(code, 2, 6, "mbG`bx"), .init(code, 1, 1, "w<Space><Space>"), .init(code, 2, 1, "<BS><BS>"),
    // Operators
    .init(words, 1, 1, "dw"), .init(words, 1, 1, "d2w"), .init(words, 1, 1, "2dw"), .init(words, 1, 13, "dw"),
    .init(words, 1, 1, "dd"), .init(words, 1, 1, "2dd"), .init(words, 2, 3, "d$"), .init(words, 2, 8, "d0"),
    .init(words, 1, 1, "dj"), .init(words, 2, 1, "dk"), .init(words, 1, 5, "de"), .init(words, 1, 9, "db"),
    .init(words, 1, 1, "d}"), .init(words, 2, 3, "d}"), .init(words, 1, 1, "dG"), .init(words, 3, 1, "dgg"),
    .init(words, 1, 1, "dfz"), .init(words, 1, 1, "dtz"), .init(words, 4, 7, "d%"), .init(words, 1, 1, "cwxyz<Esc>"),
    .init(words, 1, 3, "cwxyz<Esc>"), .init(words, 1, 4, "cwab<Esc>"), .init(words, 1, 1, "c2wxyz<Esc>"),
    .init(words, 1, 1, "ccnew<Esc>"), .init(words, 1, 5, "Cend<Esc>"), .init(words, 1, 1, "3sab<Esc>"),
    .init(words, 2, 3, "Sfresh<Esc>"), .init(words, 1, 1, "yyp"), .init(words, 1, 1, "yyP"),
    .init(words, 1, 1, "ywP"), .init(words, 1, 5, "yeP"), .init(words, 1, 1, "Yjp"), .init(words, 1, 1, "y$$p"),
    .init(words, 1, 1, "2yyGp"), .init(words, 1, 1, "x"), .init(words, 1, 1, "3x"), .init(words, 1, 5, "X"),
    .init(words, 1, 5, "3X"), .init(words, 1, 1, "D"), .init(words, 1, 1, "xp"), .init(words, 1, 1, "ddp"),
    .init(words, 1, 1, "J"), .init(words, 1, 1, "3J"), .init(words, 1, 1, "gJ"), .init(words, 2, 1, "J"),
    .init(words, 1, 1, "rx"), .init(words, 1, 1, "3rx"), .init(words, 1, 4, "r<CR>"), .init(words, 1, 1, "~"),
    .init(words, 1, 1, "5~"), .init(words, 1, 1, "g~w"), .init(words, 1, 1, "gUiw"), .init(words, 1, 1, "gUU"),
    .init(words, 1, 1, "guu"), .init("ABC def\n", 1, 1, "guiw"), .init(words, 1, 1, ">>"), .init(words, 1, 1, "3>>"),
    .init(words, 2, 1, "<<"), .init(words, 1, 1, ">j"), .init(code, 2, 1, "<ip"), .init(code, 1, 1, ">G"),
    // Text objects
    .init(words, 1, 6, "diw"), .init(words, 1, 6, "daw"), .init(words, 1, 6, "diW"), .init(words, 1, 6, "daW"),
    .init(words, 1, 4, "diw"), .init(words, 1, 4, "daw"), .init(words, 1, 15, "daw"), .init(words, 1, 6, "d2aw"),
    .init(words, 1, 1, "dip"), .init(words, 1, 1, "dap"), .init(words, 4, 7, "di("), .init(words, 4, 7, "da("),
    .init(words, 4, 13, "di["), .init(words, 4, 20, "ci{new<Esc>"), .init(code, 3, 14, "di\""),
    .init(code, 3, 14, "da\""),
    .init(code, 3, 14, "ci\"Bye<Esc>"), .init(code, 5, 12, "di'"), .init(code, 3, 5, "di{"), .init(code, 3, 5, "da{"),
    .init(code, 3, 5, "ci{x<Esc>"), .init(code, 1, 20, "di("), .init(code, 3, 5, "yi{P"), .init(code, 3, 5, "d2i{"),
    .init(html, 3, 25, "dit"), .init(html, 3, 25, "dat"), .init(html, 3, 25, "citNew Title<Esc>"),
    .init(html, 4, 15, "dit"), .init(html, 4, 15, "d2it"), .init(html, 4, 6, "dat"), .init(html, 3, 10, "di<"),
    // Insert
    .init(words, 1, 1, "ihello <Esc>"), .init(words, 1, 1, "aX<Esc>"), .init(words, 2, 5, "IX<Esc>"),
    .init(words, 1, 1, "AX<Esc>"), .init(words, 1, 1, "onew line<Esc>"), .init(words, 2, 1, "Onew line<Esc>"),
    .init(words, 1, 1, "3ia<Esc>"), .init(words, 1, 1, "2onew<Esc>"), .init(words, 1, 1, "ia<CR>b<Esc>"),
    .init(words, 1, 1, "Aabc<BS><BS>x<Esc>"), .init(words, 1, 5, "i<BS><BS><Esc>"), .init(words, 2, 1, "i<BS><Esc>"),
    .init(words, 1, 1, "Afoo bar<C-w>baz<Esc>"), .init(words, 1, 5, "a<Del><Esc>"), .init(words, 1, 1, "A<Del>!<Esc>"),
    .init(words, 1, 1, "i<Tab>x<Esc>"), .init(words, 1, 1, "Rabc<Esc>"), .init(words, 1, 1, "Rab<BS><BS><Esc>"),
    .init(words, 1, 13, "Rwxyz<Esc>"), .init(words, 1, 1, "yiwA <C-r>\"<Esc>"), .init(words, 1, 1, "Anew<C-u>old<Esc>"),
    .init(words, 1, 1, "ixyz<Esc>ggA!<Esc>gi?<Esc>"),
    // Visual
    .init(words, 1, 1, "vwd"), .init(words, 1, 1, "vey"), .init(words, 1, 1, "veyP"), .init(words, 1, 1, "Vjd"),
    .init(words, 1, 1, "Vj>"), .init(words, 1, 1, "vjc!<Esc>"), .init(words, 1, 5, "viwU"), .init(words, 1, 5, "vawd"),
    .init(words, 1, 1, "v$d"), .init(words, 1, 1, "vjJ"), .init(words, 1, 1, "VjJ"), .init(words, 1, 1, "veox"),
    .init(words, 1, 1, "vetzd"), .init(words, 1, 1, "vlllrz"), .init(words, 1, 1, "Vj~"),
    .init(words, 1, 1, "yiwwviwp"),
    .init(words, 1, 1, "yyjVp"), .init(words, 1, 5, "viw<Esc>wgvd"), .init(code, 3, 5, "vi{d"),
    .init(code, 3, 5, "Vi{d"),
    .init(words, 1, 1, "vjD"), .init(words, 1, 5, "vX"), .init(words, 1, 1, "vjY P"),
    // Undo, redo and repeat
    .init(words, 1, 1, "xu"), .init(words, 1, 1, "xxuu"), .init(words, 1, 1, "xxu<C-r>"), .init(words, 1, 1, "dw."),
    .init(words, 1, 1, "dwj."), .init(words, 1, 1, "ciwnew<Esc>w."), .init(words, 1, 1, "Aend<Esc>j."),
    .init(words, 1, 1, "2x3."), .init(words, 1, 1, ">>j."), .init(words, 1, 1, "ix<Esc>u"),
    .init(words, 1, 1, "onew<Esc>u"),
    .init(words, 1, 1, "ddu"), .init(words, 1, 1, "3ddu<C-r>"), .init(words, 1, 1, "x."),
    // Registers
    .init(words, 1, 1, "\"ayyj\"ap"), .init(words, 1, 1, "\"ayyj\"Ayy\"aP"),
    .init(words, 1, 1, "\"ayiww\"byiw\"aP\"bp"),
    .init(words, 1, 1, "yiwdd\"0P"), .init(words, 1, 1, "ddjdd\"1p\"2p"), .init(words, 1, 1, "yyj\"_ddp"),
    .init(words, 1, 1, "yiwxx\"-p"), .init(words, 1, 1, "yyjdiwp"),
    // Counts and numbers
    .init(numbers, 1, 1, "<C-a>"), .init(numbers, 1, 1, "5<C-a>"), .init(numbers, 2, 1, "<C-a>"),
    .init(numbers, 2, 1, "5<C-a>"),
    .init(numbers, 3, 1, "<C-a>"), .init(numbers, 4, 1, "<C-x>"), .init(numbers, 4, 1, "50<C-x>"),
    .init(numbers, 1, 1, "<C-a>j."),
    // Ex commands
    .init(code, 1, 1, ":s/greet/hello/<CR>"), .init(code, 1, 1, ":%s/name/who/g<CR>"),
    .init(code, 1, 1, ":%s/name/who/<CR>"),
    .init(code, 1, 1, ":%s/\\<return\\>/yield/g<CR>"), .init(code, 1, 1, ":%s/\\v(\\w+)\\(/\\1 (/g<CR>"),
    .init(code, 1, 1, ":%s/\"\\(.*\\)\"/'\\1'/<CR>"), .init(code, 1, 1, ":2,4s/^/# /<CR>"),
    .init(code, 1, 1, ":%s/ *$//e<CR>"),
    .init(code, 1, 1, ":%s/Hello/\\U&/<CR>"), .init(code, 1, 1, ":%s/name/\\u&/g<CR>"),
    .init(code, 1, 1, ":%s/,/,\\r/g<CR>"),
    .init(code, 1, 1, ":2s/name/n/<CR>j:&<CR>"), .init(code, 1, 1, ":%s/e/E/g<CR>u"),
    .init(code, 1, 1, ":%s/name\\zs)/ )/<CR>"),
    .init(code, 1, 1, ":%s/return \\zs'\\w\\+'\\ze;/X/<CR>"), .init(code, 1, 1, ":%s/\\V[1,/[0,/<CR>"),
    .init(code, 1, 1, ":%s/\\cHELLO/hey/<CR>"), .init(code, 1, 1, ":%s/[0-9]/N/g<CR>"),
    .init(code, 1, 1, ":%s/\\d\\+/<&>/g<CR>"),
    .init(code, 1, 1, ":3<CR>"), .init(code, 1, 1, ":$<CR>"), .init(code, 1, 1, ":/return/<CR>"),
    .init(code, 9, 1, ":?if?<CR>"),
    .init(code, 1, 1, ":.+2<CR>"), .init(code, 1, 1, ":2d<CR>"), .init(code, 1, 1, ":2,3d<CR>"),
    .init(code, 1, 1, ":2d 3<CR>"),
    .init(code, 1, 1, ":1,2y<CR>Gp"), .init(code, 1, 1, ":2m$<CR>"), .init(code, 1, 1, ":2,3m0<CR>"),
    .init(code, 1, 1, ":1t.<CR>"),
    .init(code, 1, 1, ":2,4t$<CR>"), .init(code, 1, 1, ":2,4><CR>"), .init(code, 1, 1, ":2,4>><CR>"),
    .init(code, 3, 1, ":<<CR>"),
    .init(code, 1, 1, ":1,3j<CR>"), .init(code, 1, 1, ":1j!<CR>"), .init(code, 1, 1, ":g/return/d<CR>"),
    .init(code, 1, 1, ":v/return/d<CR>"), .init(code, 1, 1, ":g/^$/d<CR>"), .init(code, 1, 1, ":g/name/s/name/n/g<CR>"),
    .init(code, 1, 1, ":g/^/m0<CR>"), .init(code, 1, 1, ":g/return/normal A // r<CR>"),
    .init(code, 1, 1, ":%normal I> <CR>"),
    .init(code, 1, 1, ":2,4normal dw<CR>"), .init(numbers, 1, 1, ":sort<CR>"), .init(numbers, 1, 1, ":sort!<CR>"),
    .init(numbers, 1, 1, ":sort n<CR>"), .init("b\na\nb\nA\n", 1, 1, ":sort u<CR>"),
    .init("b\na\nB\nA\n", 1, 1, ":sort i<CR>"),
    .init(code, 1, 1, "Vjj:s/^/-/<CR>"), .init(code, 2, 1, "ma2j:'a,.d<CR>"), .init(code, 1, 1, ":2;+1d<CR>"),
    .init(code, 1, 1, "yy:3pu<CR>"), .init(code, 1, 1, "yy:0pu<CR>"), .init(code, 3, 1, ":ka<CR>gg:'ad<CR>"),
    .init(code, 1, 1, ":%s/x/y/ge<CR>"), .init(code, 1, 1, ":2,3s/return/r/<CR>:2,$&&<CR>"),
    // Unicode and edge text
    .init("héllo wörld\n日本語 テキスト\n", 1, 1, "wdw"), .init("héllo wörld\n日本語 テキスト\n", 1, 2, "x"),
    .init("héllo wörld\n日本語 テキスト\n", 2, 1, "dw"), .init("a👍b\n", 1, 2, "x"), .init("no newline", 1, 1, "Aend<Esc>"),
    .init("no newline", 1, 1, "ddix<Esc>"), .init("", 1, 1, "ihello<Esc>"), .init("one\n", 1, 1, "ddp"),
    .init("\ttab line\n", 1, 1, ">>"), .init("\ttab line\n", 1, 2, "x"), .init("a\n\n\nb\n", 1, 1, "dap"),
    .init("x  y\n", 1, 2, "cwz<Esc>"), .init("one two\n", 1, 5, "dw"), .init("one two\nthree\n", 1, 5, "dw"),
    .init("one\n\ntwo\n", 2, 1, "dw"), .init("one\ntwo\n", 1, 1, "d/two<CR>"),
    .init("one two\nthree\n", 1, 1, "d/three<CR>"),
    .init("one two\nthree\n", 1, 5, "d/three<CR>"), .init("ab ab ab\n", 1, 1, "c/b<CR>x<Esc>"),
]

@Suite(.serialized, .enabled(if: VimReference.executable != nil, "Requires a local vim executable"))
struct VimDifferentialTests {
    @Test(arguments: vimReferenceCases)
    func matchesReferenceVim(_ item: VimCase) throws {
        let expected = try VimReference.run(item.text, line: item.line, column: item.column, keys: item.keys)
        let actual = try VimFixture.run(item.text, line: item.line, column: item.column, keys: item.keys)
        #expect(
            actual.text == expected.text,
            "text for \(item.keys): \(actual.text.debugDescription) vs vim \(expected.text.debugDescription)")
        if item.checkCursor {
            #expect(
                actual.line == expected.line && actual.column == expected.column,
                "cursor for \(item.keys): \(actual.line):\(actual.column) vs vim \(expected.line):\(expected.column)")
        }
    }
}
