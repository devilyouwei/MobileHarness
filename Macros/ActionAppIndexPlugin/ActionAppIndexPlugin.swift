import Foundation
import PackagePlugin

@main
struct ActionAppIndexPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let root = context.package.directoryURL
        let tree = root.appending(path: "MobileHarness/Actions/Tree")
        let generator = root.appending(path: "scripts/resources/index-action-apps.py")
        var inputs: [URL] = []
        var catalogs: [URL] = []
        for path in try FileManager.default.subpathsOfDirectory(atPath: tree.path).sorted() {
            let parts = path.split(separator: "/")
            guard !parts.contains(where: { $0.hasPrefix(".") }),
                !parts.dropLast().contains(where: { $0.hasSuffix(".bundle") })
            else { continue }
            let url = tree.appending(path: path)
            let name = url.lastPathComponent
            if name.hasSuffix(".xcstrings") && url.deletingLastPathComponent().lastPathComponent == "Resources" {
                catalogs.append(url)
            } else if name.hasSuffix("ActionApp.swift") || (name.hasPrefix("Instructions") && name.hasSuffix(".md")) {
                inputs.append(url)
            }
        }
        // Shell scheduling and result guides are model-facing prompts owned outside the tree.
        let shell = root.appending(path: "MobileHarness/Actions/Support/Shell")
        for path in try FileManager.default.subpathsOfDirectory(atPath: shell.path).sorted() {
            let url = shell.appending(path: path)
            let name = url.lastPathComponent
            if !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }), name.hasSuffix(".md"),
                name.contains("Prompt.")
            {
                inputs.append(url)
            }
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "CompiledAppIndex.swift")
        var commands: [Command] = [
            .buildCommand(
                displayName: "Index Action apps and workflow instructions",
                executable: URL(fileURLWithPath: "/usr/bin/python3"),
                arguments: [generator.path, output.path, tree.path] + inputs.map(\.path),
                inputFiles: [generator] + inputs, outputFiles: [output])
        ]
        let packager = root.appending(path: "scripts/resources/package-action-docs.py")
        let bundle = context.pluginWorkDirectoryURL.appending(path: "ActionDocumentation.bundle")
        commands.append(
            .buildCommand(
                displayName: "Package localized Action and State documentation",
                executable: URL(fileURLWithPath: "/usr/bin/python3"),
                arguments: [packager.path, bundle.path] + catalogs.map(\.path),
                inputFiles: [packager] + catalogs, outputFiles: [bundle]))
        return commands
    }
}
