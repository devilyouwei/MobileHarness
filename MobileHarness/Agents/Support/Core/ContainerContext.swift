import Foundation
import FunctionContracts

public enum ContainerContextError: Error, Equatable, Sendable {
    case duplicate, invalidName, missing, closed, capacityExceeded, invalidSnapshot
}
public typealias MultimodalContextSnapshot = FunctionContracts.MultimodalContextSnapshot
public typealias ContextImage = FunctionContracts.ContextImage
