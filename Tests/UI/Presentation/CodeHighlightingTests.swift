import Foundation
import Testing

@testable import UI

/// The highlighted substrings of `text`, by kind, in source order.
private func spans(_ text: String, path: String) throws -> [(CodeTokenKind, String)] {
    let language = try #require(CodeHighlighter.language(forPath: path))
    let source = text as NSString
    return CodeHighlighter.tokens(in: text, language: language).map { ($0.kind, source.substring(with: $0.range)) }
}

private func contains(_ spans: [(CodeTokenKind, String)], _ kind: CodeTokenKind, _ text: String) -> Bool {
    spans.contains { $0.0 == kind && $0.1 == text }
}

@Test func everyAcceptedCodeExtensionHasAGrammarAndPlainTextHasNone() {
    for ext in [
        "html", "css", "js", "svg", "json", "md", "swift", "ts", "py", "yaml", "yml", "sh", "c", "h", "cpp", "rs",
        "go", "hpp", "m", "mm", "tsx", "jsx", "java", "kt", "rb", "toml", "ini", "xml", "sql", "plist", "cxx", "lua",
        "zsh", "fish", "bash", "jsonl", "gradle", "properties",
    ] {
        #expect(CodeHighlighter.language(forPath: "src/file." + ext) != nil, "\(ext)")
    }
    #expect(CodeHighlighter.language(forPath: "Makefile")?.name == "shell")
    for plain in ["notes.txt", "data.csv", "README", "LICENSE"] {
        #expect(CodeHighlighter.language(forPath: plain) == nil)
    }
}

@Test func htmlHighlightsTagsAttributesAndEmbeddedScriptAndStyle() throws {
    let html = """
        <!-- note --><div class="box">&amp;</div>
        <style>.box { color: #f00; }</style>
        <script>const n = 1; // done
        </script>
        """
    let result = try spans(html, path: "index.html")
    #expect(contains(result, .comment, "<!-- note -->"))
    #expect(contains(result, .tag, "<div") && contains(result, .attribute, "class"))
    #expect(contains(result, .string, "\"box\"") && contains(result, .number, "&amp;"))
    #expect(
        contains(result, .tag, ".box") && contains(result, .attribute, "color") && contains(result, .number, "#f00"))
    #expect(contains(result, .keyword, "const") && contains(result, .number, "1"))
    #expect(contains(result, .comment, "// done") && contains(result, .tag, "</script"))
    let starts = CodeHighlighter.tokens(in: html, language: try #require(CodeHighlighter.language(forPath: "a.html")))
        .map(\.range.location)
    #expect(starts == starts.sorted())
}

@Test func scriptLanguagesHighlightKeywordsStringsCommentsAndTypes() throws {
    let js = try spans("/* a\nb */ let s = `x\ny` + 'q'; class Foo {}", path: "app.js")
    #expect(contains(js, .comment, "/* a\nb */") && contains(js, .keyword, "let"))
    #expect(contains(js, .string, "`x\ny`") && contains(js, .string, "'q'") && contains(js, .type, "Foo"))
    let python = try spans("@dec\ndef f():\n    \"\"\"doc\n\"\"\"  # end", path: "a.py")
    #expect(contains(python, .attribute, "@dec") && contains(python, .keyword, "def"))
    #expect(contains(python, .string, "\"\"\"doc\n\"\"\"") && contains(python, .comment, "# end"))
    let c = try spans("#include <stdio.h>\nint main() { return 0; }", path: "main.c")
    #expect(contains(c, .keyword, "#include") && contains(c, .keyword, "int") && contains(c, .number, "0"))
    let shell = try spans("echo \"$HOME\" ${PATH} # x", path: "run.sh")
    #expect(
        contains(shell, .keyword, "echo") && contains(shell, .attribute, "${PATH}") && contains(shell, .comment, "# x"))
    let sql = try spans("SELECT id FROM t -- all", path: "q.sql")
    #expect(contains(sql, .keyword, "SELECT") && contains(sql, .keyword, "FROM") && contains(sql, .comment, "-- all"))
    let lua = try spans("--[[ block ]] local x = nil", path: "a.lua")
    #expect(contains(lua, .comment, "--[[ block ]]") && contains(lua, .keyword, "local"))
}

@Test func dataFormatsDistinguishKeysFromValues() throws {
    let json = try spans(#"{"name": "Ann", "age": -3.5e2, "ok": true}"#, path: "a.json")
    #expect(contains(json, .attribute, "\"name\"") && contains(json, .string, "\"Ann\""))
    #expect(contains(json, .number, "-3.5e2") && contains(json, .keyword, "true"))
    let yaml = try spans("# top\n- name: demo # c\n  enabled: true\n---", path: "a.yaml")
    #expect(contains(yaml, .comment, "# top") && contains(yaml, .attribute, "name"))
    #expect(contains(yaml, .keyword, "true") && contains(yaml, .keyword, "---"))
    let toml = try spans("[server]\nport = 8080 # p", path: "a.toml")
    #expect(contains(toml, .tag, "[server]") && contains(toml, .attribute, "port") && contains(toml, .number, "8080"))
}

@Test func markdownHighlightsBlocksInlineAndFencedCodeByLanguage() throws {
    let markdown = """
        # Title
        - item with `code` and **bold** and [link](https://x.dev)
        > quote
        ```js
        const a = "s";
        ```
        ```
        plain
        ```
        """
    let result = try spans(markdown, path: "README.md")
    #expect(contains(result, .heading, "# Title") && contains(result, .keyword, "-"))
    #expect(contains(result, .string, "`code`") && contains(result, .emphasis, "**bold**"))
    #expect(contains(result, .attribute, "(https://x.dev)") && contains(result, .comment, "> quote"))
    #expect(contains(result, .comment, "```js") && contains(result, .keyword, "const"))
    #expect(contains(result, .string, "\"s\"") && contains(result, .string, "plain"))
}

@Test func textAboveTheLimitIsNotHighlighted() throws {
    let language = try #require(CodeHighlighter.language(forPath: "a.js"))
    let text = String(repeating: "let ", count: CodeHighlighter.characterLimit / 4 + 1)
    #expect(CodeHighlighter.tokens(in: text, language: language).isEmpty)
}
