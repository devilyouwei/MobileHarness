/// Direct worker lifecycle operations. The encoded cases preserve the private audit record format.
enum AssistantSessionControl: Encodable, Sendable {
    case interruptSession
    case cancelSession
}
