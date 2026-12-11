#if os(iOS)
    import SwiftUI
    import UI

    /// Native Vim surface: tabs, file tree, split panes, status line and key input.
    struct VimWindow: View {
        @Bindable var model: VimSurfaceModel

        var body: some View {
            LandscapeContent { content }
        }

        private var content: some View {
            VStack(spacing: 0) {
                if let snapshot = model.snapshot {
                    tabBar(snapshot)
                    HStack(spacing: 0) {
                        if model.showTree {
                            VimFileTreeView(snapshot: snapshot) { path in
                                Task { await model.submit(":e " + path + "<CR>") }
                            }
                            .frame(width: 150)
                            Divider()
                        }
                        if let layout = snapshot.layout {
                            VimLayoutView(node: layout, snapshot: snapshot)
                        } else {
                            Text("[No Name]").foregroundStyle(.secondary).frame(
                                maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    statusBar(snapshot)
                } else {
                    Text(model.phase == .detached ? "Workspace closed" : "Loading…")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                keyInput
            }
            .font(.system(.footnote, design: .monospaced))
            .accessibilityIdentifier("Vim.window")
        }

        private func tabBar(_ snapshot: VimSurfaceSnapshot) -> some View {
            HStack(spacing: 4) {
                Button {
                    model.showTree.toggle()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .accessibilityLabel("Files")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(Array(snapshot.tabs.enumerated()), id: \.element.id) { offset, tab in
                            Button(tab.title) { Task { await model.submit(":tabn \(offset + 1)<CR>") } }
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(tab.active ? Color.accentColor.opacity(0.2) : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
            .padding(4)
        }

        private func statusBar(_ snapshot: VimSurfaceSnapshot) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(snapshot.status).lineLimit(1).accessibilityIdentifier("Vim.status")
                if let message = model.diagnostic ?? snapshot.message {
                    Text(message)
                        .foregroundStyle(
                            model.diagnostic != nil || snapshot.messageIsError ? Color.red : Color.secondary
                        )
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.secondary.opacity(0.12))
        }

        private var keyInput: some View {
            HStack {
                TextField("Keys, e.g. 3dd or :w<CR>", text: $model.draftKeys)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(model.snapshot?.inserting == true)
                    .onSubmit(send)
                Button("Run", action: send).disabled(model.draftKeys.isEmpty)
            }
            .padding(6)
        }

        private func send() {
            let value = model.draftKeys
            model.draftKeys = ""
            Task { await model.submit(value) }
        }
    }

    private struct VimLayoutView: View {
        let node: VimLayoutNode
        let snapshot: VimSurfaceSnapshot

        var body: some View {
            switch node {
            case .window(let id):
                if let pane = snapshot.panes[id] { VimTextView(pane: pane, mode: snapshot.mode) }
            case .split(let orientation, let children):
                if orientation == .vertical {
                    HStack(spacing: 1) { panes(children) }
                } else {
                    VStack(spacing: 1) { panes(children) }
                }
            }
        }

        private func panes(_ nodes: [VimLayoutNode]) -> some View {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, child in
                VimLayoutView(node: child, snapshot: snapshot)
            }
        }
    }

    private struct VimTextView: View {
        let pane: VimPaneSnapshot
        let mode: VimMode

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(pane.lines.enumerated()), id: \.offset) { offset, line in
                            let number = pane.firstLine + offset
                            HStack(alignment: .top, spacing: 6) {
                                Text(String(number + 1)).foregroundStyle(.secondary).frame(
                                    minWidth: 28, alignment: .trailing)
                                Text(attributed(line, line: number, highlights: highlights(offset)))
                            }
                            .background(pane.cursor?.line == number ? Color.accentColor.opacity(0.06) : Color.clear)
                        }
                    }
                    .padding(4)
                }
                Text((pane.path ?? "[No Name]") + (pane.dirty ? " [+]" : ""))
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    .background(pane.active ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.15))
            }
            .accessibilityIdentifier("Vim.pane." + pane.id)
        }

        private func highlights(_ offset: Int) -> [VimHighlight] {
            pane.highlights.indices.contains(offset) ? pane.highlights[offset] : []
        }

        private func attributed(_ text: String, line: Int, highlights: [VimHighlight]) -> AttributedString {
            var characters = Array(text)
            if characters.isEmpty { characters = [" "] }
            var kinds = [CodeTokenKind?](repeating: nil, count: characters.count)
            for highlight in highlights {
                for column in highlight.columns where kinds.indices.contains(column) { kinds[column] = highlight.kind }
            }
            var result = AttributedString()
            for (column, character) in characters.enumerated() {
                var piece = AttributedString(String(character == "\t" ? " " : character))
                if let kind = kinds[column] { piece.foregroundColor = kind.color }
                let position = VimPosition(line: line, column: column)
                if let selection = pane.selection,
                    pane.selectionLinewise
                        ? (selection.lowerBound.line...selection.upperBound.line).contains(line)
                        : selection.contains(position)
                {
                    piece.backgroundColor = .blue.opacity(0.3)
                }
                if pane.matches.contains(where: { $0.line == line && $0.column == column }) {
                    piece.backgroundColor = .yellow.opacity(0.5)
                }
                if pane.active, pane.cursor == position {
                    piece.backgroundColor = mode == .insert || mode == .replace ? .green.opacity(0.6) : .primary
                    if mode != .insert && mode != .replace { piece.foregroundColor = Color(uiColor: .systemBackground) }
                }
                result += piece
            }
            return result
        }
    }

    private struct VimFileTreeView: View {
        let snapshot: VimSurfaceSnapshot
        let open: (String) -> Void

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(snapshot.tree, id: \.path) { row in
                        let name = (row.path as NSString).lastPathComponent
                        let icon = row.kind == "directory" ? "folder" : row.kind == "binary" ? "doc.zipper" : "doc.text"
                        Button {
                            if row.kind == "file" { open(row.path) }
                        } label: {
                            Label(name, systemImage: icon).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, CGFloat(row.depth) * 10)
                        .background(snapshot.selectedPath == row.path ? Color.accentColor.opacity(0.15) : Color.clear)
                    }
                }
                .padding(4)
            }
            .accessibilityIdentifier("Vim.files")
        }
    }
#endif
