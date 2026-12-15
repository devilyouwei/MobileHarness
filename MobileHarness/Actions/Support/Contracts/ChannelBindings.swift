import Foundation
import Synchronization

/// Capability supplied by trusted composition. The Shell never looks up an Agent or mutates a Node.
package struct ChannelPrompt: Sendable {
    package let identity: ObjectIdentifier
    package let directory: ActionCapabilityDirectory
    package let validate: @Sendable (ExecutionOwner) throws -> Void
    package let apply: @Sendable (FunctionRequest) throws -> ActionCompletion

    package init(
        identity: ObjectIdentifier, directory: ActionCapabilityDirectory,
        validate: @escaping @Sendable (ExecutionOwner) throws -> Void,
        apply: @escaping @Sendable (FunctionRequest) throws -> ActionCompletion
    ) {
        self.identity = identity
        self.directory = directory
        self.validate = validate
        self.apply = apply
    }
}

package enum DependencySlot: String, Sendable {
    case prompt = "agent.prompt"
    case workspace = "agent.workspace"
    case delegation = "agent.delegation"
    case tasks = "agent.tasks"
    case speaking = "agent.speaking"
    case sender = "gateway.sender"

    package var missing: ActionExecutionFailure {
        .init(code: .missingDependency, message: "Missing dependency: " + rawValue)
    }
}

/// A snapshot of one host's references. The Shell retains no producer or transport container.
package struct ChannelBindings: Sendable {
    package let prompt: ChannelPrompt?
    package let workspace: (any WorkspaceControlling)?
    package let delegation: (any DelegationControlling)?
    package let tasks: (any ForegroundTaskAccess & AnyObject)?
    package let speaking: (any SpeakingPolicyAccess & AnyObject)?
    package let sender: (any PeerMessageSending & AnyObject)?
    let makeSpeakingEvents: (@Sendable () -> Event<SpeakingPolicySnapshot>)?

    package init(
        prompt: ChannelPrompt? = nil, workspace: (any WorkspaceControlling)? = nil,
        delegation: (any DelegationControlling)? = nil, tasks: (any ForegroundTaskAccess & AnyObject)? = nil,
        speaking: (any SpeakingPolicyAccess & AnyObject)? = nil, sender: (any PeerMessageSending & AnyObject)? = nil,
        makeSpeakingEvents: (@Sendable () -> Event<SpeakingPolicySnapshot>)? = nil
    ) {
        self.prompt = prompt
        self.workspace = workspace
        self.delegation = delegation
        self.tasks = tasks
        self.speaking = speaking
        self.sender = sender
        self.makeSpeakingEvents = makeSpeakingEvents
    }

    func matches(_ other: Self) -> Bool {
        workspace === other.workspace && delegation === other.delegation && prompt?.identity == other.prompt?.identity
            && tasks === other.tasks
            && speaking === other.speaking && sender === other.sender
    }

    func contains(_ slot: DependencySlot) -> Bool {
        switch slot {
        case .workspace: workspace != nil
        case .delegation: delegation != nil
        case .prompt: prompt != nil
        case .tasks: tasks != nil
        case .speaking: speaking != nil
        case .sender: sender != nil
        }
    }
}

/// Completed rounds may retain this gate. Revocation drops the live references.
package final class ChannelLease: Sendable {
    private struct Live: Sendable {
        let bindings: ChannelBindings
        let directory: ActionCapabilityDirectory?
    }
    private let live: Mutex<Live?>
    package let speakingEvents: Event<SpeakingPolicySnapshot>?
    package let observations = ActionStateObservationRegistry()
    let promptID: ObjectIdentifier?
    init(_ bindings: ChannelBindings, directory: ActionCapabilityDirectory?) {
        live = Mutex(Live(bindings: bindings, directory: directory ?? bindings.prompt?.directory))
        self.speakingEvents = bindings.makeSpeakingEvents?()
        self.promptID = bindings.prompt?.identity
    }

    private func current() throws -> Live {
        try live.withLock {
            guard let current = $0 else { throw NodeError.staleReference }
            return current
        }
    }

    package func snapshot() throws -> ChannelBindings { try current().bindings }

    func invalidate() {
        let released = live.withLock { value in
            defer { value = nil }
            return value
        }
        speakingEvents?.binding.close()
        withExtendedLifetime(released) {}
    }

    package func requireState(_ path: ActionIdentifier) throws {
        guard let directory = try current().directory else { throw NodeError.unavailable }
        _ = try directory.state(path)
    }

    func handles(_ request: FunctionRequest) throws -> Bool {
        guard let directory = try current().directory else { return false }
        if let member = request.member {
            let declaration = try directory.action(member)
            guard declaration.path == request.actionPath else { throw ActionExecutionError.invalidInvocation }
            return declaration.route == .context
        }
        guard request.actionPath.domain.isEmpty else { return false }
        return try directory.action(at: request.actionPath).route == .context
    }
}
