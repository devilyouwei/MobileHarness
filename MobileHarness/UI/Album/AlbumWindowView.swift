#if os(iOS)
    import AVKit
    import SwiftUI

    extension UIAlbumContainer {
        var windowRenderer: WindowState.Renderer { { _ in AnyView(AlbumWindowView(album: self)) } }
    }

    @MainActor struct AlbumWindowView: View {
        let album: UIAlbumContainer
        @Environment(\.locale) private var locale
        @State private var issue: String?
        private var copy: AppLanguage { AppLanguage(preferredLanguage: locale.identifier) }
        private var browser: AlbumBrowser { album.browser }

        var body: some View {
            @Bindable var browser = album.browser
            let ticket = browser.revision
            VStack(spacing: 4) {
                if browser.selection != nil {
                    HStack {
                        PresentationButton(id: "album.back", title: copy.text("Album"), action: browser.grid) {
                            Label(copy.text("Album"), systemImage: "chevron.left")
                        }
                        Spacer()
                    }.padding(.horizontal)
                    Group {
                        if let image = browser.image {
                            PresentationZoomView(
                                id: "album.photo." + (browser.selection ?? ""), title: copy.text("Photo"),
                                scale: $browser.photoScale
                            ) {
                                Image(decorative: image, scale: 1).resizable().scaledToFit()
                                    .accessibilityLabel(copy.text("Photo"))
                            }
                        } else if let player = browser.player {
                            VideoPlayer(player: player)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .task(id: ticket) { browser.acknowledge(ticket) }
                } else {
                    gallery
                }
                if let issue { Text(issue).font(.footnote).padding(4) }
            }
            .task { if !browser.loaded { await load(reset: true) } }
        }

        private var gallery: some View {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 3)], spacing: 3) {
                    ForEach(browser.items) { item in
                        PresentationButton(
                            id: "album.item." + item.id,
                            title: copy.text(item.mime.hasPrefix("video/") ? "Video" : "Photo"),
                            action: {
                                Task { await select(item) }
                            }
                        ) {
                            AlbumThumbnail(album: album, photo: item)
                        }.buttonStyle(.plain)
                            .accessibilityLabel(
                                copy.text(item.mime.hasPrefix("video/") ? "Video" : "Photo") + " "
                                    + item.date.formatted())
                    }
                }.scrollTargetLayout()
                if browser.loading { ProgressView() }
                if browser.loaded && browser.items.isEmpty {
                    ContentUnavailableView(copy.text("Your album is empty"), systemImage: "photo.on.rectangle")
                }
                if browser.cursor != nil || (!browser.loaded && !browser.loading) {
                    Button(copy.text(browser.loaded ? "Load more" : "Reload")) {
                        Task { await load(reset: !browser.loaded) }
                    }
                }
            }
            .presentationComponent(id: "album.grid", role: .scrollView, label: copy.text("Album"))
            .scrollPosition(id: Binding(get: { browser.scrollID }, set: { browser.scrollID = $0 }))
            .refreshable { await load(reset: true) }
        }

        private func load(reset: Bool) async {
            do {
                try await browser.load(album, reset: reset)
                issue = nil
            } catch is CancellationError {} catch { issue = error.localizedDescription }
        }

        private func select(_ item: AlbumPhoto) async {
            do {
                issue = nil
                try await browser.show(id: item.id) {
                    if item.mime.hasPrefix("video/") { return .video(try await album.video(item.id)) }
                    return try AlbumBrowser.photo(await album.image(item.id, thumbnail: false))
                }
            } catch is CancellationError {} catch { issue = error.localizedDescription }
        }
    }
#endif
