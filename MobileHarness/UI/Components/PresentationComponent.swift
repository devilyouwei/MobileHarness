import Foundation

/// Public data for one visible control. Private view state and callbacks stay in the mounted view.
public struct PresentationComponent: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case button, toggle, picker, textField, secureField, form, list, scrollView, zoomView, toast
    }
    public enum Operation: String, Codable, Sendable { case activate, setText, select, setToggle, setZoom }
    public let id: String
    public let role: Role
    public let label: String
    public let value: String?
    public let choices: [String]
    public let operations: [Operation]
    public var enabled: Bool

    public init(
        id: String, role: Role, label: String, value: String? = nil, choices: [String] = [],
        operations: [Operation] = [], enabled: Bool = true
    ) {
        self.id = id
        self.role = role
        self.label = label
        self.value = role == .secureField ? nil : value
        self.choices = role == .secureField ? [] : choices
        self.operations = role == .secureField ? [] : operations
        self.enabled = enabled
    }
}

#if os(iOS)
    import SwiftUI

    /// Retains native button behavior and registers the same activation closure for presentation input.
    @MainActor public struct PresentationButton<Label: View>: View {
        let component: PresentationComponent
        let action: () -> Void
        let label: Label
        public init(id: String, title: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
            component = .init(id: id, role: .button, label: title, operations: [.activate])
            self.action = action
            self.label = label()
        }
        public var body: some View {
            Button(action: action) { label }
                .presentationComponent(component) { _, _ in action() }
        }
    }

    extension View {
        public func presentationTextField(id: String, label: String, text: Binding<String>, maximumBytes: Int = 1024)
            -> some View
        {
            presentationComponent(.init(id: id, role: .textField, label: label, operations: [.setText])) { _, value in
                guard let value, value.utf8.count <= maximumBytes else { throw PresentationCaptureError.invalidValue }
                text.wrappedValue = value
            }
        }

        public func presentationToggle(id: String, label: String, isOn: Binding<Bool>) -> some View {
            presentationComponent(
                .init(
                    id: id, role: .toggle, label: label, value: String(isOn.wrappedValue),
                    operations: [.setToggle])
            ) { _, value in
                guard let value, let next = Bool(value) else { throw PresentationCaptureError.invalidValue }
                isOn.wrappedValue = next
            }
        }

        public func presentationPicker(id: String, label: String, selection: Binding<String>, choices: [String])
            -> some View
        {
            presentationComponent(
                .init(
                    id: id, role: .picker, label: label, value: selection.wrappedValue,
                    choices: choices, operations: [.select])
            ) { _, value in
                guard let value, choices.contains(value) else { throw PresentationCaptureError.invalidValue }
                selection.wrappedValue = value
            }
        }
    }

    @MainActor public struct PresentationZoomView<Content: View>: View {
        let id: String
        let title: String
        let content: Content
        @Binding var scale: Double
        @GestureState private var magnification: CGFloat = 1
        public init(id: String, title: String, scale: Binding<Double>, @ViewBuilder content: () -> Content) {
            self.id = id
            self.title = title
            _scale = scale
            self.content = content()
        }
        public var body: some View {
            content.scaleEffect(min(4, max(1, scale * Double(magnification))))
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .gesture(
                    MagnifyGesture().updating($magnification) { value, current, _ in
                        current = value.magnification
                    }.onEnded { value in scale = min(4, max(1, scale * value.magnification)) }
                )
                .presentationComponent(
                    .init(
                        id: id, role: .zoomView, label: title, value: String(scale),
                        operations: [.setZoom])
                ) { _, raw in
                    guard let raw, let next = Double(raw), next.isFinite, (1...4).contains(next) else {
                        throw PresentationCaptureError.invalidValue
                    }
                    scale = next
                }
        }
    }
#endif
