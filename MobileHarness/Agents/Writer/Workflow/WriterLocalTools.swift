import FunctionContracts

/// Writer-local native tools. Each layer projects its own subset; Writer executes them through Actions.
enum WriterLocalTools {
    static let ask = tool(
        "ask", "Pause for essential user information.",
        [.init("question", description: "Nonempty question for the user, up to 2048 UTF-8 bytes.")])
    static let finish = tool(
        "finish",
        "End the delegation in a separate tool round. Report actual results. A selected workspace is published or saved and then deselected; it stays open.",
        [
            .init("summary", description: "Brief factual completion summary."),
            .init(
                "outcome", required: false,
                description:
                    "Use artifact for publishing or workspace operations, explanation for a completed answer without edits, declined for infeasible work, or cancelled when the user asks you to stop. Cancelled preserves the draft without publishing.",
                values: ["artifact", "explanation", "declined", "cancelled"]),
            .init(
                "description", required: false,
                description:
                    "One short searchable sentence describing the work's current purpose and distinguishing features."),
        ])
    static let open = tool(
        "open",
        "Select a saved workspace for editing and raise its source and render windows, without changing content. An open workspace resumes its editor state. Call alone.",
        [
            .init(
                "workspaceID",
                description: "Exact workspace_N from the requester, the State or workspace.search.")
        ])
    static let create = tool(
        "create", "Create a workspace with an empty entry file, open it and select it for editing. Call alone.",
        [
            .init("title", description: "Nonempty display title in the user’s language."),
            .init(
                "entry", required: false,
                description:
                    "Workspace-relative entry path ending in .html, .md or .txt, such as docs/flowchart.md. Defaults to index.html. Pass the path only."
            ),
        ])
    static let close = tool(
        "close",
        "Close an open workspace's editing session and windows without changing content. Closing the selected workspace ends editing.",
        [.init("workspaceID", description: "Exact workspace_N of an open workspace.")])
    static let render = tool(
        "render",
        "Run the selected workspace in its Web render window and return page evidence or diagnostics. Required after changes before finish.",
        [])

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

    static let all = [ask, finish, open, create, close, render, generateInsert]
    /// Workspace transitions are exposed with a `workspace.` alias in both layers.
    static let workspaceAliased: Set<String> = ["open", "create", "close"]

    static func alias(_ declaration: ActionDeclaration) -> String {
        let name = declaration.path.function
        return workspaceAliased.contains(name) ? "workspace." + name : name
    }

    static func contains(_ path: String) -> Bool { all.contains { $0.path.description == path } }

    private static func tool(_ name: String, _ doc: String, _ parameters: [ActionParameter]) -> ActionDeclaration {
        .init(path: .init(domain: "Agent", module: "Writer", function: name), doc: doc, parameters: parameters)
    }
}
