import FunctionContracts

enum WriterLocalTools {
    static let declarations: [ActionDeclaration] = [
        tool(
            "ask", "Pause for essential user information.",
            [.init("question", description: "Nonempty question for the user, up to 2048 UTF-8 bytes.")]),
        tool(
            "finish", "End the delegation in a separate tool round. Report actual results.",
            [
                .init("summary", description: "Brief factual completion summary."),
                .init(
                    "outcome", required: false,
                    description:
                        "Use artifact for publishing or library operations, explanation for a completed answer, declined for infeasible work, or cancelled when the user asks you to stop. Cancelled preserves the draft without publishing.",
                    values: ["artifact", "explanation", "declined", "cancelled"]),
            ]),
        tool(
            "enter", "Enter a saved workspace for editing or switch to another saved workspace. Call alone.",
            [
                .init(
                    "workspaceID",
                    description: "Exact workspace_N known from the user, current context, or workspace.search.")
            ]),
        tool(
            "create", "Create a new workspace, initialize an empty entry file and enter it for editing. Call alone.",
            [
                .init("title", description: "Nonempty display title in the user’s language."),
                .init(
                    "entry",
                    description:
                        "Workspace-relative file path ending in .html, .md or .txt, such as flowchart.html or docs/flowchart.md. Pass the path only. Write source content with edit."
                ),
            ]),
    ]

    /// Writer generates source for a Vim insertion in a separate request without tools.
    static let generateInsert = tool(
        "generateInsert",
        "Generate source text into a Vim insertion. Call after positioning the cursor; the text streams separately.",
        [
            .init("reference", description: "Current reference from the Vim context."),
            .init(
                "entry",
                description:
                    "Normal keys that start the insertion, such as i, a, A, o, O, ciw, ci{, cit or ggcG to replace the file."
            ),
            .init("instruction", description: "What to write at the cursor, with format and scope."),
        ])

    static func declarations(for backend: WriterEditingBackend) -> [ActionDeclaration] {
        backend == .vim ? declarations + [generateInsert] : declarations
    }

    static func contains(_ path: String) -> Bool {
        (declarations + [generateInsert]).contains { $0.path.description == path }
    }

    private static func tool(_ name: String, _ doc: String, _ parameters: [ActionParameter]) -> ActionDeclaration {
        .init(path: .init(domain: "Agent", module: "Writer", function: name), doc: doc, parameters: parameters)
    }
}
