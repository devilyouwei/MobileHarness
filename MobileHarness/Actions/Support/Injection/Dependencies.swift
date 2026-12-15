import FunctionContracts

/// The host supplies stable service references for one live owner.
public protocol AgentDependencies: AnyObject, Sendable {
    var prompt: PromptTree? { get }
    var workspace: (any WorkspaceControlling)? { get }
    var delegation: (any DelegationControlling)? { get }
    var tasks: (any ForegroundTaskAccess & AnyObject)? { get }
    var speaking: (any SpeakingPolicyAccess & AnyObject)? { get }
}

extension AgentDependencies {
    public var prompt: PromptTree? { nil }
    public var workspace: (any WorkspaceControlling)? { nil }
    public var delegation: (any DelegationControlling)? { nil }
    public var tasks: (any ForegroundTaskAccess & AnyObject)? { nil }
    public var speaking: (any SpeakingPolicyAccess & AnyObject)? { nil }
}

public protocol GatewayDependencies: AnyObject, Sendable {
    var sender: (any PeerMessageSending & AnyObject)? { get }
}

extension GatewayDependencies {
    public var sender: (any PeerMessageSending & AnyObject)? { nil }
}

extension ActionShell {
    public struct Dependencies: Sendable {
        public let agent: (any AgentDependencies)?
        public let gateway: (any GatewayDependencies)?

        public init(agent: (any AgentDependencies)? = nil, gateway: (any GatewayDependencies)? = nil) {
            self.agent = agent
            self.gateway = gateway
        }

        /// Direct execution may receive explicitly supplied business ports, never prompt or observation services.
        package func bindDirect() -> ChannelBindings {
            ChannelBindings(
                workspace: agent?.workspace, delegation: agent?.delegation, tasks: agent?.tasks,
                speaking: agent?.speaking, sender: gateway?.sender)
        }

        package func bind(
            validateCandidate: (@Sendable (ActionCapabilityView) throws -> Void)? = nil
        ) -> ChannelBindings {
            let speaking = agent?.speaking
            return ChannelBindings(
                prompt: agent?.prompt?.binding(validateCandidate: validateCandidate),
                workspace: agent?.workspace, delegation: agent?.delegation, tasks: agent?.tasks, speaking: speaking,
                sender: gateway?.sender,
                makeSpeakingEvents: speaking.map { _ in { @Sendable in Event(Speech.Events.speakingChanged) } })
        }
    }

    public func register(owner: ExecutionOwner, dependencies: Dependencies = .init()) throws -> RootChannel {
        try install(owner: owner, bindings: dependencies.bind())
    }
}

/// A PromptTree can be supplied directly by a host with no other Agent services.
extension PromptTree: AgentDependencies {
    public var prompt: PromptTree? { self }
}
