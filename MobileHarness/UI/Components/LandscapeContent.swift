#if os(iOS)
    import SwiftUI

    /// Lays content out in landscape. When the offered area is taller than wide, the content receives the swapped size
    /// and is rotated 90° clockwise, so it reads upright with the device turned to the left. A wide area is used as is.
    /// One view tree serves both cases, so content state survives a change of shape.
    public struct LandscapeContent<Content: View>: View {
        private let content: Content

        public init(@ViewBuilder content: () -> Content) {
            self.content = content()
        }

        public var body: some View {
            GeometryReader { proxy in
                let size = proxy.size
                let rotated = Self.rotates(size)
                content
                    .frame(width: rotated ? size.height : size.width, height: rotated ? size.width : size.height)
                    .rotationEffect(.degrees(rotated ? 90 : 0))
                    .frame(width: size.width, height: size.height)
            }
            .ignoresSafeArea(.keyboard)
        }

        static func rotates(_ size: CGSize) -> Bool { size.height > size.width }
    }
#endif
