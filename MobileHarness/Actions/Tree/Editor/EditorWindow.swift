#if os(iOS)
    import Foundation
    import FunctionContracts
    import StorageCore
    import SwiftUI
    import UI
    import UIKit

    @MainActor @Observable final class EditorDocument {
        let workspace: WorkspaceID
        private(set) var originals: [String: String]
        var files: [String: String]
        var binaryPaths: [String] = []
        var active: String
        var tabs: [String]
        var selections: [String: NSRange] = [:]
        var scrollOffsets: [String: CGPoint] = [:]
        private var undoSteps: [String: [String]] = [:]
        private var redoSteps: [String: [String]] = [:]

        func edit(_ path: String, text: String) {
            guard let before = files[path], before != text else { return }
            push(before, into: &undoSteps[path, default: []])
            redoSteps[path] = nil
            files[path] = text
        }
        private func push(_ text: String, into stack: inout [String]) {
            stack.append(text)
            var bytes = stack.reduce(0) { $0 + $1.utf8.count }
            while stack.count > 100 || (bytes > 4_000_000 && stack.count > 1) {
                bytes -= stack.removeFirst().utf8.count
            }
        }
        func undo(_ path: String) {
            guard let text = undoSteps[path]?.popLast(), let current = files[path] else { return }
            push(current, into: &redoSteps[path, default: []])
            files[path] = text
        }
        func redo(_ path: String) {
            guard let text = redoSteps[path]?.popLast(), let current = files[path] else { return }
            push(current, into: &undoSteps[path, default: []])
            files[path] = text
        }
        let supportsPreview: Bool
        var showingPreview: Bool
        var query = ""
        var replacement = ""
        var caseSensitive = true
        struct Replacement {
            let path: String
            let original: String
            let updated: String
            let hits: Int
            let lines: [Int]
        }
        var replacements: [Replacement] = []
        var reviewing = false
        var workspaceTitle = ""
        var entryPath = "main.swift"
        var creatingWorkspace = false
        var workspaceList: [[String: String]] = []
        var choosingWorkspace = false
        var newPath = ""
        var creating = false
        var location: NSRange?
        var navigation = 0
        var line = ""

        var saving = false
        var message = ""
        var dirty: Bool { files != originals }

        init(workspace: WorkspaceID, entry: String, files: [String: String]) {
            self.workspace = workspace
            self.files = files
            originals = files
            supportsPreview = ArtifactFilePath.isEntry(entry)
            showingPreview = supportsPreview
            active = entry
            tabs = [entry]
        }

        func select(_ path: String) {
            if !tabs.contains(path) { tabs.append(path) }
            active = path
        }

        func synchronize(_ latest: [String: String]) {
            // Preserve the original base of unsaved edits for optimistic conflict detection.
            for path in Set(originals.keys).union(latest.keys) where originals[path] == files[path] {
                if originals[path] != latest[path] {
                    undoSteps[path] = nil
                    redoSteps[path] = nil
                }
                originals[path] = latest[path]
                files[path] = latest[path]
            }
            tabs.removeAll { files[$0] == nil }
            if files[active] == nil, let first = files.keys.sorted().first { select(first) }
        }

        func recover(_ changes: [EditorSaveRequest.Change]) {
            for change in changes where files[change.path] != change.text {
                originals[change.path] = change.original
                files[change.path] = change.text
                select(change.path)
            }
        }
        var changes: [EditorSaveRequest.Change] {
            files.compactMap { path, text in
                guard text != originals[path] else { return nil }
                return EditorSaveRequest.Change(path: path, original: originals[path], text: text)
            }.sorted { $0.path < $1.path }
        }
        func save(using requests: UIRequests<EditorWindowRequest, String>) async {
            guard !saving, dirty else { return }
            saving = true
            defer { saving = false }
            let changes = self.changes
            do {
                _ = try await requests.submit(.save(.init(workspaceID: workspace.rawValue, changes: changes)))
                for change in changes { originals[change.path] = change.text }
                message = ""
            } catch { message = String(describing: error) }
        }
    }

    private struct EditorFileMenu: View {
        let prefix: String
        let paths: [String]
        let binary: Set<String>
        let select: (String) -> Void

        var body: some View {
            let groups = Dictionary(grouping: paths) { path in
                String(path.dropFirst(prefix.count).prefix { $0 != "/" })
            }
            ForEach(groups.keys.sorted(), id: \.self) { name in
                let path = prefix + name
                if let children = groups[name], !children.contains(path) {
                    Menu(name) {
                        EditorFileMenu(prefix: path + "/", paths: children, binary: binary, select: select)
                    }
                } else if binary.contains(path) {
                    Text(name + " · binary")
                } else {
                    Button(name) { select(path) }
                }
            }
        }
    }

    struct EditorWindow: View {
        @Bindable var document: EditorDocument
        let requests: UIRequests<EditorWindowRequest, String>
        let preview: WebPageContainer?
        init(document: EditorDocument, requests: UIRequests<EditorWindowRequest, String>, preview: WebPageContainer?) {
            self.document = document
            self.requests = requests
            self.preview = preview

        }

        private var matchingFiles: [String] {
            document.files.keys.sorted().filter { path in
                document.query.isEmpty || path.localizedCaseInsensitiveContains(document.query)
                    || match(in: document.files[path] ?? "") != nil
            }
        }
        private var options: String.CompareOptions {
            document.caseSensitive ? [.literal] : [.literal, .caseInsensitive]
        }
        private func match(in text: String) -> Range<String.Index>? {
            document.query.isEmpty ? nil : text.range(of: document.query, options: options)
        }
        private func reviewReplacement() {
            guard !document.query.isEmpty else { return }
            document.replacements = document.files.keys.sorted().compactMap { path in
                guard let value = document.files[path], match(in: value) != nil else { return nil }
                let source = value as NSString
                var offset = 0
                var hits = 0
                var lines: [Int] = []
                while offset < source.length {
                    let hit = source.range(
                        of: document.query, options: options,
                        range: NSRange(location: offset, length: source.length - offset))
                    guard hit.location != NSNotFound, hit.length > 0 else { break }
                    hits += 1
                    if lines.count < 12 {
                        lines.append(1 + source.substring(to: hit.location).filter { $0 == "\n" }.count)
                    }
                    offset = NSMaxRange(hit)
                }
                return .init(
                    path: path, original: value,
                    updated: value.replacingOccurrences(
                        of: document.query, with: document.replacement, options: options), hits: hits, lines: lines)
            }
            document.reviewing = !document.replacements.isEmpty
        }
        private func navigate(_ range: NSRange) {
            document.location = range
            document.navigation += 1
        }
        private func step(backward: Bool) {
            let text = (document.files[document.active] ?? "") as NSString
            let selected = document.selections[document.active] ?? NSRange(location: 0, length: 0)
            let end = min(NSMaxRange(selected), text.length)
            let scope =
                backward
                ? NSRange(location: 0, length: min(selected.location, text.length))
                : NSRange(location: end, length: text.length - end)
            let flags = backward ? options.union(.backwards) : options
            var range = text.range(of: document.query, options: flags, range: scope)
            if range.location == NSNotFound { range = text.range(of: document.query, options: flags) }
            if range.location != NSNotFound { navigate(range) }
        }
        var body: some View {
            VStack(spacing: 4) {
                HStack {
                    Menu {
                        Button("New workspace") { document.creatingWorkspace = true }
                        Button("Open workspace") {
                            Task {
                                do {
                                    let result = try await requests.submit(.search(""))
                                    struct Page: Decodable { let matches: [[String: String]] }
                                    document.workspaceList = try JSONDecoder().decode(
                                        Page.self, from: Data(result.utf8)
                                    ).matches
                                    document.choosingWorkspace = true
                                } catch { document.message = String(describing: error) }
                            }
                        }
                    } label: {
                        Image(systemName: "folder.badge.gearshape")
                    }
                    if document.supportsPreview {
                        Picker("Mode", selection: $document.showingPreview) {
                            Text("Source").tag(false)
                            Text("Preview").tag(true)
                        }.pickerStyle(.segmented)
                    }
                    Button {
                        Task { await document.save(using: requests) }
                    } label: {
                        Image(systemName: document.dirty ? "square.and.arrow.down.fill" : "square.and.arrow.down")
                    }.accessibilityLabel("Save workspace").keyboardShortcut("s").disabled(
                        !document.dirty || document.saving)
                }
                if !document.showingPreview {
                    HStack {
                        Button("Undo") { document.undo(document.active) }.keyboardShortcut("z")
                        Button("Redo") { document.redo(document.active) }.keyboardShortcut(
                            "z", modifiers: [.command, .shift])
                        Spacer()
                        if document.tabs.count > 1 {
                            Button("Close tab") {
                                document.tabs.removeAll { $0 == document.active }
                                if let last = document.tabs.last { document.active = last }
                            }.keyboardShortcut("w")
                        }
                    }.font(.caption)
                }
                if document.showingPreview, let preview {
                    WebPageView(page: preview)
                } else {
                    HStack {
                        TextField("Find file or text", text: $document.query).autocorrectionDisabled()
                        Menu {
                            EditorFileMenu(
                                prefix: "",
                                paths: matchingFiles
                                    + document.binaryPaths.filter {
                                        document.query.isEmpty || $0.localizedCaseInsensitiveContains(document.query)
                                    }, binary: Set(document.binaryPaths)
                            ) { path in
                                document.select(path)
                                if let text = document.files[path], let hit = match(in: text) {
                                    navigate(NSRange(hit, in: text))
                                }
                            }
                            Button("New file") { document.creating = true }
                        } label: {
                            Image(systemName: "folder")
                        }
                        TextField("Line", text: $document.line).frame(width: 48).keyboardType(.numberPad).onSubmit {
                            guard let number = Int(document.line), number > 0,
                                let text = document.files[document.active]
                            else {
                                return
                            }
                            let lines = text.components(separatedBy: "\n")
                            guard number <= lines.count else { return }
                            navigate(
                                NSRange(
                                    location: lines.prefix(number - 1).reduce(0) { $0 + $1.utf16.count + 1 }, length: 0)
                            )
                        }
                    }
                    if !document.query.isEmpty {
                        HStack {
                            Toggle("Aa", isOn: $document.caseSensitive).fixedSize()
                            Button {
                                step(backward: true)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            Button {
                                step(backward: false)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            TextField("Replacement", text: $document.replacement)
                            Button("Replace all") { reviewReplacement() }
                        }
                    }
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(document.tabs, id: \.self) { path in
                                Button(path + (document.files[path] == document.originals[path] ? "" : " •")) {
                                    document.select(path)
                                }.fontWeight(path == document.active ? .bold : .regular)
                            }
                        }
                    }
                    EditorTextView(
                        document: document, path: document.active, location: document.location,
                        navigation: document.navigation
                    )
                    .id(document.active)
                }
                if !document.message.isEmpty { Text(document.message).font(.caption).foregroundStyle(.red) }
            }
            .padding(6)
            .task(id: document.saving ? nil : document.changes) {
                guard !document.saving else { return }
                do {
                    try await Task.sleep(for: .milliseconds(400))
                    guard !document.saving else { return }
                    _ = try await requests.submit(
                        .save(
                            .init(
                                workspaceID: document.workspace.rawValue,
                                changes: document.changes, recoveryOnly: true)))
                } catch {
                    if !Task.isCancelled { document.message = String(describing: error) }
                }
            }
            .alert("New workspace", isPresented: $document.creatingWorkspace) {
                TextField("Project title", text: $document.workspaceTitle)
                TextField("Entry path", text: $document.entryPath)
                Button("Create") {
                    Task {
                        do {
                            _ = try await requests.submit(
                                .create(title: document.workspaceTitle, entry: document.entryPath))
                        } catch { document.message = String(describing: error) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Open workspace", isPresented: $document.choosingWorkspace) {
                ForEach(document.workspaceList.indices, id: \.self) { index in
                    let row = document.workspaceList[index]
                    if let id = row["workspaceID"] {
                        Button(row["title"] ?? id) {
                            Task {
                                do { _ = try await requests.submit(.open(id)) } catch {
                                    document.message = String(describing: error)
                                }
                            }
                        }
                    }
                }
            }
            .alert("Create file", isPresented: $document.creating) {
                TextField("Relative path", text: $document.newPath)
                Button("Create") {
                    guard ArtifactFilePath.isFile(document.newPath), document.files[document.newPath] == nil else {
                        document.message = "Invalid path or file already exists."
                        return
                    }
                    document.files[document.newPath] = ""
                    document.select(document.newPath)
                    document.newPath = ""
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Replace matches across the workspace?", isPresented: $document.reviewing) {
                Button("Replace in matching files") {
                    guard document.replacements.allSatisfy({ document.files[$0.path] == $0.original }) else {
                        document.message = "The files changed. Review the replacements again."
                        return
                    }
                    for item in document.replacements { document.edit(item.path, text: item.updated) }
                }
            } message: {
                Text(
                    document.replacements.map { item in
                        item.path + " · " + String(item.hits) + " · "
                            + item.lines.map(String.init).joined(separator: ", ")
                    }.joined(separator: "\n"))
            }
        }
    }

    private final class CodeTextView: UITextView {
        var languageExtension = ""
        override var keyCommands: [UIKeyCommand]? {
            (super.keyCommands ?? []) + [
                UIKeyCommand(input: "]", modifierFlags: .command, action: #selector(indent)),
                UIKeyCommand(input: "[", modifierFlags: .command, action: #selector(outdent)),
                UIKeyCommand(input: "/", modifierFlags: .command, action: #selector(toggleComment)),
            ]
        }
        @objc private func indent() { changeLines { "    " + $0 } }
        @objc private func outdent() {
            changeLines { String($0.dropFirst($0.prefix(while: { $0 == " " }).prefix(4).count)) }
        }
        @objc private func toggleComment() {
            let opening: String
            let closing: String
            switch languageExtension {
            case "py", "sh", "yaml", "yml", "toml": (opening, closing) = ("# ", "")
            case "js", "ts", "swift", "c", "h", "cpp", "rs", "go": (opening, closing) = ("// ", "")
            case "html", "md", "xml", "svg": (opening, closing) = ("<!-- ", " -->")
            case "css": (opening, closing) = ("/* ", " */")
            default: return
            }
            changeLines { line in
                if line.hasPrefix(opening), line.hasSuffix(closing), line.count >= opening.count + closing.count {
                    return String(line.dropFirst(opening.count).dropLast(closing.count))
                }
                return opening + line + closing
            }
        }
        private func changeLines(_ transform: (String) -> String) {
            guard markedTextRange == nil else { return }
            let value = text as NSString
            let range = value.lineRange(for: selectedRange)
            let before = value.substring(with: range)
            let hasEnding = before.hasSuffix("\n")
            let body = hasEnding ? String(before.dropLast()) : before
            let changed =
                body.components(separatedBy: "\n").map(transform).joined(separator: "\n") + (hasEnding ? "\n" : "")
            selectedRange = range
            insertText(changed)
        }
        override func insertText(_ input: String) {
            if input == "\n", markedTextRange == nil {
                let value = text as NSString
                let line = value.lineRange(for: NSRange(location: selectedRange.location, length: 0))
                let prefix = value.substring(
                    with: NSRange(location: line.location, length: selectedRange.location - line.location))
                let indent = prefix.prefix { $0 == " " || $0 == "\t" }
                super.insertText(
                    "\n" + indent + (prefix.trimmingCharacters(in: .whitespaces).hasSuffix("{") ? "    " : ""))
            } else {
                super.insertText(input)
            }
        }
        override func draw(_ rect: CGRect) {
            super.draw(rect)
            let visible = bounds.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
            let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: textContainer)
            guard glyphs.length > 0 else { return }
            let value = text as NSString
            let start = layoutManager.characterIndexForGlyph(at: glyphs.location)
            var line = 1 + value.substring(to: start).reduce(0) { $0 + ($1 == "\n" ? 1 : 0) }
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { [self] rect, _, _, glyphs, _ in
                let index = layoutManager.characterIndexForGlyph(at: glyphs.location)
                guard index == 0 || value.character(at: index - 1) == 10 else { return }
                (String(line) as NSString).draw(
                    at: CGPoint(x: 4, y: rect.minY + textContainerInset.top),
                    withAttributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                        .foregroundColor: UIColor.secondaryLabel,
                    ])
                line += 1
            }
        }
    }

    private struct EditorTextView: UIViewRepresentable {
        let document: EditorDocument
        let path: String
        let location: NSRange?
        let navigation: Int
        func makeCoordinator() -> Coordinator { Coordinator(self) }
        func makeUIView(context: Context) -> UITextView {
            let view = CodeTextView(usingTextLayoutManager: false)
            view.textContainerInset.left = 48
            view.languageExtension = (path as NSString).pathExtension
            view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
            view.autocapitalizationType = .none
            view.autocorrectionType = .no
            view.smartQuotesType = .no
            view.smartDashesType = .no
            view.spellCheckingType = .no
            view.delegate = context.coordinator
            view.text = document.files[path] ?? ""
            if let selection = document.selections[path], NSMaxRange(selection) <= view.text.utf16.count {
                view.selectedRange = selection
            }
            context.coordinator.highlight(view)
            if let position = document.scrollOffsets[path] { view.setContentOffset(position, animated: false) }
            return view
        }
        func updateUIView(_ view: UITextView, context: Context) {
            context.coordinator.owner = self
            guard view.markedTextRange == nil else { return }
            if view.text != document.files[path] {
                view.text = document.files[path] ?? ""
                context.coordinator.highlight(view)
            }
            if context.coordinator.navigation != navigation {
                context.coordinator.navigation = navigation
                if let location, NSMaxRange(location) <= view.text.utf16.count {
                    view.selectedRange = location
                    view.scrollRangeToVisible(location)
                }
            }
        }
        final class Coordinator: NSObject, UITextViewDelegate {
            var owner: EditorTextView
            var navigation: Int
            private var highlightedBrackets: [NSRange] = []
            init(_ owner: EditorTextView) {
                self.owner = owner
                navigation = owner.navigation
            }
            func textViewDidChange(_ textView: UITextView) {
                guard textView.markedTextRange == nil else { return }
                owner.document.edit(owner.path, text: textView.text)
                textView.setNeedsDisplay()
                highlight(textView)
            }
            func scrollViewDidScroll(_ scrollView: UIScrollView) {
                owner.document.scrollOffsets[owner.path] = scrollView.contentOffset
                scrollView.setNeedsDisplay()
            }
            func textViewDidChangeSelection(_ textView: UITextView) {
                owner.document.selections[owner.path] = textView.selectedRange
                guard textView.markedTextRange == nil else { return }
                let storage = textView.textStorage
                for range in highlightedBrackets where NSMaxRange(range) <= storage.length {
                    storage.removeAttribute(.backgroundColor, range: range)
                }
                highlightedBrackets.removeAll()
                let selection = textView.selectedRange
                guard selection.length == 0, selection.location > 0, selection.location <= storage.length else {
                    return
                }
                let source = storage.string as NSString
                let start = selection.location - 1
                let bracket = source.character(at: start)
                let pairs: [unichar: unichar] = [40: 41, 91: 93, 123: 125, 41: 40, 93: 91, 125: 123]
                guard let other = pairs[bracket] else { return }
                let direction = [40, 91, 123].contains(Int(bracket)) ? 1 : -1
                var depth = 1
                var index = start + direction
                while index >= 0, index < source.length, abs(index - start) < 12000 {
                    let character = source.character(at: index)
                    if character == bracket { depth += 1 }
                    if character == other { depth -= 1 }
                    if depth == 0 {
                        highlightedBrackets = [
                            NSRange(location: start, length: 1), NSRange(location: index, length: 1),
                        ]
                        for range in highlightedBrackets {
                            storage.addAttribute(
                                .backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.35), range: range)
                        }
                        break
                    }
                    index += direction
                }
            }
            func highlight(_ view: UITextView) {
                let text = view.text as NSString? ?? ""
                guard text.length <= 120_000 else { return }
                let ext = (owner.path as NSString).pathExtension.lowercased()
                guard ["swift", "js", "json", "html", "css", "md"].contains(ext) else { return }
                let range = NSRange(location: 0, length: text.length)
                let storage = view.textStorage
                storage.beginEditing()
                defer { storage.endEditing() }
                storage.addAttribute(.foregroundColor, value: UIColor.label, range: range)
                for (regex, color) in Self.rules {
                    for match in regex.matches(in: text as String, range: range) {
                        storage.addAttribute(.foregroundColor, value: color, range: match.range)
                    }
                }
            }
            private static let rules: [(NSRegularExpression, UIColor)] = [
                (
                    #"\b(let|var|func|struct|class|actor|import|return|if|else|guard|throw|async|await|const|function|true|false|null)\b"#,
                    .systemPurple
                ),
                (#"</?[a-zA-Z][\w-]*|^#{1,6}\s.+|[.#][a-zA-Z][\w-]*(?=\s*\{)"#, .systemBlue),
                (#""(?:\\.|[^"\\])*""#, .systemRed),
                (#"//[^\n]*|/\*[\s\S]*?\*/|<!--[\s\S]*?-->"#, .systemGreen),
            ].compactMap { (pattern: String, color: UIColor) in
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
                    return nil
                }
                return (regex, color)
            }
        }
    }
#endif
