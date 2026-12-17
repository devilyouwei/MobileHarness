import FunctionContracts

/// The host supplies stable service references for one live owner.
public protocol AgentDependencies: AnyObject, Sendable {
    var prompt: PromptTree? { get }
    var workspace: (any WorkspaceControlling)? { get }
}

package protocol AgentTaskProviding {
    var taskWriter: (any AgentTaskWriting)? { get }
}

extension AgentDependencies {
    public var prompt: PromptTree? { nil }
    public var workspace: (any WorkspaceControlling)? { nil }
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
            ChannelBindings(workspace: agent?.workspace, sender: gateway?.sender)
        }

        package func bind(
            validateCandidate: (@Sendable (ActionCapabilityView) throws -> Void)? = nil
        ) -> ChannelBindings {
            ChannelBindings(
                prompt: agent?.prompt?.binding(validateCandidate: validateCandidate),
                workspace: agent?.workspace,
                taskWriter: (agent as? any AgentTaskProviding)?.taskWriter, sender: gateway?.sender)
        }
    }

    public func register(credential: OwnerCredential? = nil, dependencies: Dependencies = .init()) async throws
        -> RootChannel
    {
        try await register(owner: nativeOwner(for: credential), credential: credential, dependencies: dependencies)
    }

    package func register(
        owner: ExecutionOwner, credential: OwnerCredential? = nil, dependencies: Dependencies = .init()
    ) async throws -> RootChannel {
        try await install(owner: owner, credential: credential, bindings: dependencies.bind())
    }
}

/// A PromptTree can be supplied directly by a host with no other Agent services.
extension PromptTree: AgentDependencies {
    public var prompt: PromptTree? { self }
}
