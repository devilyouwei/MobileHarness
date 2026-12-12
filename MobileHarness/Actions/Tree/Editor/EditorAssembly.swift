#if os(iOS)
    import FunctionContracts
    import StorageCore
    import StorageDatabase
    import StorageFiles
    import UI

    /// Prepared before connecting the render window and the second editing backend.
    @MainActor struct EditorAssembly {
        let workspace: ArtifactWorkspace
        let exports: ArtifactExportService
        let editorPresentation: EditorPresentation
        private let disk: DiskFileStore
        private let language: @Sendable () -> AppLanguage

        init(
            disk: DiskFileStore, catalog: any WorkspaceRepository, windows: WindowState,
            language: @escaping @Sendable () -> AppLanguage
        ) {
            let workspace = ArtifactWorkspace(disk: disk, catalog: catalog)
            self.workspace = workspace
            self.disk = disk
            self.language = language
            exports = ArtifactExportService(workspace: workspace, disk: disk, language: language)
            editorPresentation = EditorPresentation(
                windows: windows, disk: disk,
                indexedPaths: { id in try await workspace.indexedFiles(id).map(\.path) })
        }

        func binding(artifacts: ArtifactService) -> ActionAppBinding {
            EditorActionApp.bind(artifacts: artifacts).installingSurfaces(editorPresentation.registerEditor)
        }

        func connect(
            alternateWindow: @escaping @Sendable (String, String) -> String?,
            closeRenderWindow: @escaping @MainActor @Sendable (WorkspaceID) async throws -> Void,
            describeRenderWindow: @escaping @MainActor @Sendable (WorkspaceID, String?, String?) async -> Void
        ) -> ArtifactService {
            ArtifactService(
                workspace: workspace, recoveryDisk: disk, language: language,
                prepare: { id, deleting in
                    try await editorPresentation.prepare(id: id, deleting: deleting)
                    if deleting { try await closeRenderWindow(id) }
                },
                closeWindow: { id in try await editorPresentation.close(id) },
                sourceWindow: { editorID, id in
                    if let vim = alternateWindow(editorID, id.rawValue) { return vim }
                    return await editorPresentation.windowReference(id)
                },
                describe: { id, title, subtitle in
                    await editorPresentation.describe(id: id, title: title, subtitle: subtitle)
                    await describeRenderWindow(id, title, subtitle)
                },
                sourceSaved: { id, title, entry, files in
                    await editorPresentation.sourceSaved(id: id, title: title, entry: entry, files: files)
                },
                present: { id, title, entry, files in
                    try await editorPresentation.present(id: id, title: title, entry: entry, files: files)
                })
        }
    }
#endif
