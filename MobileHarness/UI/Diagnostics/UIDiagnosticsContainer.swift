import Foundation

@MainActor
public final class UIDiagnosticsContainer {

    public let detectionRequests = UIRequests<AudioDetectionInput, Void>(producer: "ui.diagnostics.audio")
    public let speech = SpeechDiagnosticState()
    public let audioDetection = AudioDetectionState()
    public var speechPresentation: any SpeechDiagnosticPresenting { speech }
    init(admission: UIPresentationAdmission) {
        speech.presentationAdmission = admission
        audioDetection.presentationAdmission = admission
    }
}
