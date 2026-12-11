import Foundation

/// Shared document output for a workspace render window, history preview and PDF export.
public enum ArtifactTextRendering {
    @MainActor public static func document(
        _ text: String, markdown: Bool, language: AppLanguage = .english, path: String = "",
        files: [String: String] = [:]
    ) async throws
        -> (html: String, diagnostics: String)
    {
        let fragment: (html: String, diagnostics: String)
        if markdown {
            fragment = try await WebPageContainer.renderMarkdown(text, language: language, path: path, files: files)
        } else {
            let escaped = text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            fragment = ("<pre>" + escaped + "</pre>", "")
        }
        let document = """
            <!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
            <style>
              body { font: 17px system-ui; padding: 20px; color: #182034; background: #fff; line-height: 1.6;
                overflow-wrap: anywhere; }
              pre { white-space: pre-wrap; background: #f3f4f7; padding: 12px; border-radius: 10px; }
              blockquote { border-left: 3px solid #6878ac; padding-left: 12px; margin-left: 0; }
              table { border-collapse: collapse; }
              th, td { border: 1px solid #c4c9d4; padding: 4px 8px; }
              .mermaid-diagram { margin: 1em 0; break-inside: avoid; }
              .mermaid-diagram img { display: block; max-width: 100%; height: auto; }
              .mermaid-failure > p { color: #9a342e; }
              @media print { .mermaid-diagram img { max-height: 700px; object-fit: contain; } }
            </style>
            """
        return (document + fragment.html, fragment.diagnostics)
    }
}
