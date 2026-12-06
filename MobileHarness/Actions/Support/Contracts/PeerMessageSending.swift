public protocol PeerMessageSending: Sendable {
    func send(to target: String, text: String, input: any FunctionInput) async throws
}
