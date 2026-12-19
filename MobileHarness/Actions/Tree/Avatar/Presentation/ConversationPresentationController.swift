#if os(iOS)

    import Foundation
    import FunctionContracts
    import UI

    /// UI effect endpoint; owns presentation fences and actual renderer acknowledgments.
    @MainActor public final class ConversationPresentationController {
        public var conversationPresentation = ConversationPresentation()
        private let phaseChanged: @MainActor (VoicePhase) -> Void
        private let state: any ConversationPresenting
        private var token: UIPresentationToken?
        private let effects: any HomeEffectsPresenting
        private let acceptsRecognition: @MainActor (String?) -> Bool
        private let captureAvailable: @MainActor () -> Bool
        private let handlingTurn: @MainActor () -> Bool
        private let expressions: any ExpressionPresenting
        public init(
            state: any ConversationPresenting, effects: any HomeEffectsPresenting,
            expressions: any ExpressionPresenting,
            acceptsRecognition: @escaping @MainActor (String?) -> Bool,
            captureAvailable: @escaping @MainActor () -> Bool,
            handlingTurn: @escaping @MainActor () -> Bool, phaseChanged: @escaping @MainActor (VoicePhase) -> Void
        ) {
            self.state = state
            token = state.token
            self.expressions = expressions
            self.effects = effects
            self.acceptsRecognition = acceptsRecognition
            self.captureAvailable = captureAvailable
            self.handlingTurn = handlingTurn
            self.phaseChanged = phaseChanged
        }
        public func beginPresentationSession() { token = state.token }
        private func acceptPresentation(_ context: ActionExecutionContext, update: ConversationPresentation.Update)
            -> Bool
        {
            guard state.accepts(token) else { return false }
            return conversationPresentation.accept(context, update: update)
        }

        public func presentTranscript(_ text: String, invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard state.isVoiceActive, acceptsRecognition(invocation.context.correlationID) else {
                throw CancellationError()
            }
            let previous = conversationPresentation.transcriptTurn
            guard acceptPresentation(invocation.context, update: .transcript),
                let turn = conversationPresentation.transcriptTurn
            else { return }
            if previous != turn { state.beginUserCaption(turnID: turn.id) }
            guard state.userCaptionTurnID == turn.id else { return }
            state.presentTranscript(text)
        }

        public func finishTranscript(invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard acceptsRecognition(invocation.context.correlationID) else { throw CancellationError() }
            let previous = conversationPresentation.transcriptTurn
            guard acceptPresentation(invocation.context, update: .finishTranscript),
                let turn = conversationPresentation.transcriptTurn
            else { return }
            if previous != turn { state.beginUserCaption(turnID: turn.id) }
            guard state.userCaptionTurnID == turn.id else { return }
            state.finishUserTranscript()
        }

        public func beginReplyTurn(invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard state.isVoiceActive else { throw CancellationError() }
            guard acceptPresentation(invocation.context, update: .beginReply) else { return }
            effects.replyDidBegin()
            if let id = invocation.context.correlationID { state.beginReplyCaption(turnID: id) }
        }

        public func presentVoiceState(_ voiceState: UIActions.VoiceState, invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard acceptsRecognition(invocation.context.correlationID) else { throw CancellationError() }
            // In-flight perception Tools cannot restore listening after capture admission has closed.
            guard captureAvailable() else { throw CancellationError() }
            // A late perception update must not reopen listening between model rounds or during playback.
            if handlingTurn(), voiceState == .listening || voiceState == .hearing { return }
            if conversationPresentation.isRecognitionCurrent(invocation.context),
                conversationPresentation.transcriptClosed,
                voiceState != .listening
            {
                return
            }
            guard acceptPresentation(invocation.context, update: .voiceState) else { return }
            switch voiceState {
            case .processing:
                phaseChanged(.processing)
                state.presentVoiceStatus("Recognizing speech · New input paused", clearMicrophone: true)
            case .hearing:
                phaseChanged(.listening)
                state.presentVoiceStatus("Speech detected · Waiting for a pause")
            case .listening:
                phaseChanged(.listening)
                state.presentVoiceStatus("Listening · Recognition begins after a pause")
            }
        }

        public func setExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard acceptPresentation(invocation.context, update: .expression) else {
                throw CancellationError()
            }
            expressions.setBase(emotion == .clear ? nil : EyeExpression(emotion))
        }
        public func presentExpression(_ emotion: UIActions.Emotion, invocation: any FunctionInput) async throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard acceptPresentation(invocation.context, update: .expression)
            else { throw CancellationError() }
            do {
                try await expressions.perform(
                    EyeExpression(emotion), owner: ActionTagRuntime.current.owner ?? invocation.executionID,
                    ancestors: ActionTagRuntime.current.ancestors)
            } catch ConversationExpressionError.busy {
                throw UIActions.ExpressionError.busy
            } catch ConversationExpressionError.rendererUnavailable {
                throw UIActions.ExpressionError.rendererUnavailable
            }
        }
        public func restoreExpression(invocation: any FunctionInput) async throws {
            do {
                try await expressions.restore(
                    owner: ActionTagRuntime.current.owner ?? invocation.executionID,
                    accepts: state.accepts(token)
                        && conversationPresentation.isCurrent(invocation.context))
            } catch ConversationExpressionError.busy {
                throw UIActions.ExpressionError.busy
            } catch ConversationExpressionError.rendererUnavailable {
                throw UIActions.ExpressionError.rendererUnavailable
            }
        }
        public func resetExpression() { expressions.resetExpression() }

        public func present(_ text: String, invocation: any FunctionInput) throws {
            try Task.checkCancellation()
            try invocation.requireActiveCall()
            try state.requirePresentation()
            guard state.accepts(token) else { throw CancellationError() }
            guard state.isVoiceActive else { throw CancellationError() }
            guard acceptPresentation(invocation.context, update: .reply),
                let id = invocation.context.correlationID, state.acceptsReplyCaption(turnID: id)
            else { return }
            effects.replyDidBegin()
            state.appendReply(text)
        }

    }
#endif
