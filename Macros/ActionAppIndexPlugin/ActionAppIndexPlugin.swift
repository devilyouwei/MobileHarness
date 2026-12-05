import Foundation
import PackagePlugin

@main
struct ActionAppIndexPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let root = context.package.directoryURL
        let apps = root.appending(path: "MobileHarness/Actions/Apps")
        let generator = root.appending(path: "scripts/resources/index-action-apps.py")
        let system = apps.deletingLastPathComponent().appending(path: "System")
        var inputs: [URL] = []
        var catalogs: [URL] = []
        for directory in [system, apps] {
            for path in try FileManager.default.subpathsOfDirectory(atPath: directory.path).sorted() {
                let parts = path.split(separator: "/")
                guard !parts.contains(where: { $0.hasPrefix(".") }),
                    !parts.dropLast().contains(where: { $0.hasSuffix(".bundle") })
                else { continue }
                let url = directory.appending(path: path)
                let name = url.lastPathComponent
                if name.hasSuffix(".xcstrings") && url.deletingLastPathComponent().lastPathComponent == "Resources" {
                    catalogs.append(url)
                } else if name.hasSuffix("ActionApp.swift") || (name.hasPrefix("Instructions") && name.hasSuffix(".md"))
                {
                    inputs.append(url)
                }
            }
        }
        let output = context.pluginWorkDirectoryURL.appending(path: "CompiledAppIndex.swift")
        var commands: [Command] = [
            .buildCommand(
                displayName: "Index Action apps and workflow instructions",
                executable: URL(fileURLWithPath: "/usr/bin/python3"),
                arguments: [generator.path, output.path, apps.path] + inputs.map(\.path),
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
