import Foundation
import Testing

@testable import Actions

@Test func vimKeyNotationDecodesNamesOnceAndKeepsUnknownBracketsLiteral() throws {
    #expect(
        try VimKeyNotation.parse("ciwx<Esc>") == [
            .character("c"), .character("i"), .character("w"), .character("x"), .escape,
        ])
    #expect(try VimKeyNotation.parse("<lt>div>") == Array("<div>").map { VimKey.character($0) })
    #expect(try VimKeyNotation.parse("<div>") == Array("<div>").map { VimKey.character($0) })
    #expect(try VimKeyNotation.parse("<C-r><c-w><CR>") == [.control("r"), .control("w"), .enter])
}

@Test func vimRejectsIncompleteSequencesWithoutPartialEffects() throws {
    for keys in ["d", "ciwabc", "f", "\"", "/abc", ":s/a/b/", "3"] {
        var machine = VimFixture.machine("abc def\n")
        #expect(throws: VimError.incompleteCommand) { try machine.run(try VimKeyNotation.parse(keys)) }
    }
}

@Test func vimLiteralInsertionKeepsCommandLikeTextAndTabs() throws {
    var machine = VimFixture.machine("x\n")
    try machine.run(try VimKeyNotation.parse("o"), allowInsert: true)
    machine.insertLiteral("<Vim.ex command=\":w\"/>\n\t<Esc>")
    try machine.insertKey(.escape)
    try machine.finishCommand()
    #expect(machine.buffer.text == "x\n<Vim.ex command=\":w\"/>\n\t<Esc>\n")
    #expect(machine.state.mode == .normal)
    try machine.run(try VimKeyNotation.parse("u"))
    #expect(machine.buffer.text == "x\n")
}

@Test func vimReportsUnsupportedAndFailedCommands() throws {
    var machine = VimFixture.machine("abc\n")
    #expect(throws: VimError.self) { try machine.run(try VimKeyNotation.parse("qa")) }
    #expect(throws: VimError.patternNotFound("zzz")) { try machine.run(try VimKeyNotation.parse("/zzz<CR>")) }
    #expect(throws: VimError.self) { try machine.run(try VimKeyNotation.parse(":set nu<CR>")) }
    #expect(throws: VimError.unsupportedPattern("Patterns cannot match line breaks: a\\nb")) {
        try machine.run(try VimKeyNotation.parse(":%s/a\\nb/x/<CR>"))
    }
}

@Test func vimLayoutSharesBuffersAcrossWindowsAndTabs() throws {
    var machine = VimFixture.machine("one\ntwo\nthree\n", files: ["other.txt": "other\n"])
    try machine.run(try VimKeyNotation.parse(":vsplit other.txt<CR>"))
    #expect(machine.state.tabs[0].layout?.windowIDs.count == 2)
    #expect(machine.buffer.path == "other.txt")
    try machine.run(try VimKeyNotation.parse("<C-w>l"))
    #expect(machine.buffer.path == "main.txt")
    try machine.run(try VimKeyNotation.parse(":split<CR>Gdd"))
    let shared = machine.state.windows.values.filter { $0.bufferID == machine.bufferID }
    #expect(shared.count == 2 && machine.buffer.text == "one\ntwo\n")
    try machine.run(try VimKeyNotation.parse(":tabnew other.txt<CR>"))
    #expect(machine.state.tabs.count == 2 && machine.state.activeTab == 1)
    try machine.run(try VimKeyNotation.parse("gT:only<CR>"))
    #expect(machine.state.tabs[0].layout?.windowIDs.count == 1)
    try machine.run(try VimKeyNotation.parse(":b 2<CR>:ls<CR>"))
    #expect(machine.state.message?.contains("other.txt") == true)
}

@Test func vimGrepAndMatchesNavigateAcrossFiles() throws {
    var machine = VimFixture.machine("alpha\n", files: ["a/one.txt": "x\nneedle here\n", "b.txt": "needle\n"])
    try machine.run(try VimKeyNotation.parse(":grep needle<CR>"))
    #expect(machine.state.matches.map(\.path) == ["a/one.txt", "b.txt"])
    #expect(machine.buffer.path == "a/one.txt" && machine.cursor.line == 1)
    try machine.run(try VimKeyNotation.parse(":cn<CR>"))
    #expect(machine.buffer.path == "b.txt")
}

@Test func vimWriteAndQuitProduceEffectsAndEmptyLayout() throws {
    var machine = VimFixture.machine("abc\n")
    try machine.run(try VimKeyNotation.parse("x:wq<CR>"))
    #expect(machine.state.effects == [.write])
    #expect(machine.windowID == nil)
    #expect(machine.state.buffers["vim_buffer_1"]?.text == "bc\n")
}

@Test func vimSubstituteOffscreenAndUndoAsOneUnit() throws {
    let text = (1...500).map { "line \($0) value" }.joined(separator: "\n") + "\n"
    var machine = VimFixture.machine(text)
    try machine.run(try VimKeyNotation.parse(":%s/value/v/g<CR>"))
    #expect(machine.buffer.lines[499] == "line 500 v")
    #expect(machine.state.message == "500 substitutions on 500 lines")
    try machine.run(try VimKeyNotation.parse("u"))
    #expect(machine.buffer.text == text)
}
