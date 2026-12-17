import Actions
import AgentCore
import Foundation
import FunctionContracts
import StorageTasks

/// The workspace Actions report as selected for Writer's editor identity.
struct WriterSelectedWorkspace: Decodable, Sendable {
    let workspaceID: String
    let title: String
    let entry: String
    let entryExists: Bool
    let entryEmpty: Bool
    let fingerprint: String
    let hasDraft: Bool
    let streaming: Bool
}

/// A Web render window and the content of its last full render.
struct WriterRenderWindow: Decodable, Sendable {
    let workspaceID: String
    let windowID: String?
    let title: String
    let renderStatus: String
    let renderedFingerprint: String?
    let diagnostics: String?
}

/// One read of every workspace State Writer uses. Actions owns the values; Writer only decodes this sample.
struct WriterWorkspaceSample: Sendable {
    let facts: [(path: String, facts: Data?)]
    let selected: WriterSelectedWorkspace?
    /// Workspaces holding an editing session for Writer's editor identity, selected or not.
    let openWorkspaceIDs: Set<String>
    let renders: [WriterRenderWindow]
    /// Workspace IDs on the currently selected catalog page.
    let catalogWorkspaceIDs: Set<String>

    func layer(for delegation: WriterDelegationState?, revisionCount: Int) throws -> WriterLayer {
        let enteredWorkspaceID = delegation?.enteredWorkspaceID
        if let delegation, let editing = delegation.taskWorkspaceID {
            guard editing == enteredWorkspaceID, editing == selected?.workspaceID else {
                throw CommunicationError.scopeClosed
            }
            if delegation.recordedRevisionCount < revisionCount {
                return .amendment(workspaceID: editing, recorded: delegation.recordedRevisionCount)
            }
            return .editing(workspaceID: editing)
        }
        guard let enteredWorkspaceID, selected?.workspaceID == enteredWorkspaceID else { return .workspaceEntry }
        return .ready(workspaceID: enteredWorkspaceID)
    }

    /// True when the selected workspace was fully rendered at its current content without reported errors.
    var selectedRenderIsCurrent: Bool {
        guard let selected, let window = renders.first(where: { $0.workspaceID == selected.workspaceID }) else {
            return false
        }
        return window.renderedFingerprint == selected.fingerprint
            && ["observed", "deferred"].contains(window.renderStatus)
    }
}

extension WriterAgent {
    /// Samples the workspace States through Writer's editor identity. A failed State renders as unavailable.
    func sampleWorkspaces() async -> WriterWorkspaceSample {
        let tree = capabilityTree
        var facts: [(path: String, facts: Data?)] = []
        func sample<N>(_ key: StateKey<N, MultimodalContextSnapshot>) async -> (path: String, facts: Data?) {
            let value = try? await EditorStatePublication.reading(editorID: AgentTaskScope.writerEditorID) {
                try await tree.node(N.self).read(key).facts
            }
            return (key.path.description, value)
        }
        facts.append(await sample(Editor.States.workspaceContext))
        facts.append(await sample(Editor.States.workspaceCatalog))
        facts.append(await sample(Editor.States.openWorkspaces))
        facts.append(await sample(Web.States.workspaces))
        facts.append(await sample(Editor.States.selectedWorkspace))
        func decode<T: Decodable, N>(_ type: T.Type, _ key: StateKey<N, MultimodalContextSnapshot>) -> T? {
            facts.first { $0.path == key.path.description }?.facts.flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        struct Workspaces: Decodable {
            struct Item: Decodable { let workspaceID: String }
            let items: [Item]
        }
        return WriterWorkspaceSample(
            facts: facts, selected: decode(WriterSelectedWorkspace.self, Editor.States.selectedWorkspace),
            openWorkspaceIDs: Set(
                decode(Workspaces.self, Editor.States.openWorkspaces)?.items.map(\.workspaceID) ?? []),
            renders: decode([WriterRenderWindow].self, Web.States.workspaces) ?? [],
            catalogWorkspaceIDs: Set(
                decode(Workspaces.self, Editor.States.workspaceCatalog)?.items.map(\.workspaceID) ?? [])
        )
    }

    /// The control loop's view of a sample: the layer, its history domain and the rendered State message.
    func observeLayer(input: AgentInput) async throws -> WriterStateObservation {
        let sample = await sampleWorkspaces()
        guard let id = input.taskScope?.id else { throw CommunicationError.unauthorized }
        try await reconcileSelection(sample, input: input)
        guard let request = requests[id] else { throw CommunicationError.scopeClosed }
        let layer = try sample.layer(for: delegations[id], revisionCount: request.followUps.count)
        let domain: String
        switch layer {
        case .workspaceEntry: domain = "workspaceEntry"
        case .ready(let id): domain = "ready:" + id
        case .amendment(let id, let recorded): domain = "amendment:" + id + "#" + String(recorded)
        case .editing(let id):
            domain = "editing:" + (id ?? "") + (editingBackend == .editor ? "" : "#" + editingBackend.rawValue)
        }
        let progress = sample.selected.map { selected in
            let render = sample.renders.first { $0.workspaceID == selected.workspaceID }
            return [
                selected.workspaceID, selected.fingerprint, render?.renderedFingerprint ?? "",
                render?.renderStatus ?? "",
            ].joined(separator: "|")
        }
        var facts = sample.facts
        facts.append(("requester", try JSONEncoder().encode(input.taskScope?.requester.rawValue)))
        if layer.isEditing {
            guard let stateAccess else { throw CommunicationError.unauthorized }
            let access = try await stateAccess.credential(input.sessionID)
            let list = try await access.read(System.Task.States.list, in: capabilityTree.directory)
            facts.append(
                (
                    System.Task.States.list.path.description,
                    try JSONEncoder().encode(list)
                ))
        }
        return .init(
            layer: layer, domain: domain, message: try WriterWorkspaceEntryPrompt.stateMessage(facts),
            progress: progress, fingerprint: sample.selected?.fingerprint)
    }
}
