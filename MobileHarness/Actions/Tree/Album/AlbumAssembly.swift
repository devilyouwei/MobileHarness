#if os(iOS)
    import SwiftUI
    import UI

    extension AlbumActionApp: AppSurfaceProviding {
        func installSurfaces(in installation: AppSurfaceInstallation) throws {
            guard let album = surfaceSource() else { return }
            try installation.page(
                .album,
                menu: .init(icon: "photo.on.rectangle", accessibilityID: "settings.user.album") {
                    $0.text("Album")
                }
            ) { AlbumView(album: album) }
            if let service = windowSource?.album {
                try installation.window(
                    .album, lifecycle: service, hostVisibility: service.setHostVisible
                ) { _ in
                    AnyView(AlbumWindowView(album: album, browser: service.browser))
                }
            }
        }
    }
#endif
