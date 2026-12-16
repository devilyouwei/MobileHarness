import Foundation
import FunctionContracts

/// Finite transition/restore acknowledgments and independent persistent-state commitment.
public protocol ExpressionPresentationCapability: Sendable {
    func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws
    func restoreExpression(invocation: any FunctionInput) async throws
    func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws
}
