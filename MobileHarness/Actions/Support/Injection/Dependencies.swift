import FunctionContracts

/// The host supplies stable service references for one live owner.
public protocol AgentDependencies: AnyObject, Sendable {
    var workspace: (any WorkspaceControlling)? { get }
}

extension AgentDependencies {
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

        /// Explicit business services only. State authority travels with the invocation.
        package func bind() -> ChannelBindings {
            ChannelBindings(workspace: agent?.workspace, sender: gateway?.sender)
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
