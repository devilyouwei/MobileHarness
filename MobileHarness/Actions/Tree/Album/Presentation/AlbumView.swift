#if os(iOS)
    import CoreTransferable
    import PhotosUI
    import ImageIO
    import UI

    import SwiftUI
    import UniformTypeIdentifiers

    /// Selector-owned file URLs are read only inside the transfer callback, never persisted as media references.
    private struct AlbumPickedFile: Transferable, Sendable {
        let data: Data
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .image) { file in
                let handle = try FileHandle(forReadingFrom: file.file)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: 32 * 1024 * 1024 + 1) ?? Data()
                guard !data.isEmpty, data.count <= 32 * 1024 * 1024 else { throw AlbumSelectionError.tooLarge }
                return AlbumPickedFile(data: data)
            }
        }
    }
    private enum AlbumSelectionError: Error, LocalizedError {
        case tooLarge, unavailable
        var errorDescription: String? {
            switch self {
            case .tooLarge: "The photo exceeds 32 MiB"
            case .unavailable: "Could not read the selected photo"
            }
        }
    }
    @MainActor public struct AlbumView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        @Bindable private var album: UIAlbumContainer
        @FeatureViewState private var showsPicker = false
        @FeatureViewState private var selection: [PhotosPickerItem] = []
        @FeatureViewState private var selected: AlbumPhoto?
        public init(album: UIAlbumContainer) { self.album = album }
        public var body: some View {
            ScrollView {
                if !album.hasLoaded, album.loading { ProgressView().padding() }
                if album.hasLoaded, album.items.isEmpty {
                    ContentUnavailableView(
                        appCopy.text("Your album is empty"), systemImage: "photo.on.rectangle",
                        description: Text(
                            appCopy.text("Save captured photos and videos here, or import photos from your device.")))
                }
                if let message = album.message {
                    Text(appCopy.text(message)).font(.footnote).foregroundStyle(.secondary).padding()
                        .accessibilityIdentifier("album.status")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 3) {
                    ForEach(album.items) { photo in
                        Button {
                            selected = photo
                        } label: {
                            AlbumThumbnail(album: album, photo: photo)
                        }.buttonStyle(.plain).accessibilityLabel(
                            (photo.mime == "video/quicktime" ? appCopy.text("Video, ") : appCopy.text("Photo, "))
                                + photo.date.formatted())
                    }
                }.padding(.horizontal, 3)
                if album.next != nil {
                    Button(appCopy.text("Load more")) { Task { await album.loadMore() } }.disabled(album.loading)
                        .padding()
                }
                if !album.hasLoaded, !album.loading {
                    Button(appCopy.text("Reload")) { Task { await album.loadMore(reset: true) } }.padding()
                }
            }
            .navigationTitle(appCopy.text("Album")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(appCopy.text("Import"), systemImage: "plus") { showsPicker = true }
                    .disabled(album.busy).accessibilityIdentifier("album.import")
            }
            .photosPicker(
                isPresented: $showsPicker, selection: $selection, maxSelectionCount: 20,
                matching: .images, preferredItemEncoding: .current
            )
            .navigationContext(
                .album, content: album.contextSnapshot().content,
                overlay: showsPicker ? .photoPicker : nil
            )
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 4) {
                    if album.busy { ProgressView(appCopy.text("Working…")) }
                    Text(appCopy.text("Supports JPEG, HEIC, and PNG. Live Photos are imported as still photos."))
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(8).background(.bar)
            }
            .task { await album.loadMore(reset: true) }
            .refreshable { await album.loadMore(reset: true) }
            .onChange(of: selection) { _, items in
                guard !items.isEmpty else { return }
                let sources = items.map { item in
                    AlbumImportSource {
                        guard let value = try await item.loadTransferable(type: AlbumPickedFile.self) else {
                            throw AlbumSelectionError.unavailable
                        }
                        return value.data
                    }
                }
                selection = []
                album.importPhotos(sources)
            }
            .navigationDestination(item: $selected) { photo in
                AlbumDetailView(album: album, photo: photo)
            }
        }
    }
    @MainActor struct AlbumThumbnail: View {
        let album: UIAlbumContainer
        let photo: AlbumPhoto
        @FeatureViewState private var image: UIImage?
        @FeatureViewState private var failed = false
        var body: some View {
            ZStack {
                Rectangle().fill(.quaternary)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .frame(height: 115).frame(maxWidth: .infinity).clipped()
            .overlay(alignment: .bottomTrailing) {
                if photo.mime == "video/quicktime" {
                    Image(systemName: "video.fill").padding(6).background(.black.opacity(0.6)).foregroundStyle(.white)
                }
            }
            .task(id: photo.id) {
                do {
                    let data = try await album.image(photo.id, thumbnail: true)
                    try Task.checkCancellation()
                    guard let value = UIImage(data: data) else { throw AlbumSelectionError.unavailable }
                    image = value
                } catch is CancellationError {} catch { failed = true }
            }
            .onDisappear { image = nil }
        }
    }
    @MainActor private struct AlbumDetailView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let album: UIAlbumContainer
        let photo: AlbumPhoto
        @Environment(\.dismiss) private var dismiss
        @FeatureViewState private var video: URL?
        @FeatureViewState private var data: Data?
        @FeatureViewState private var error: String?
        @FeatureViewState private var confirmingDelete = false
        var body: some View {
            VStack(spacing: 12) {
                if let video {
                    LocalVideoPlayer(file: video)
                } else if let data {
                    AlbumZoomImage(data: data)
                } else if let error {
                    ContentUnavailableView(
                        appCopy.text("Media unavailable"), systemImage: "exclamationmark.triangle",
                        description: Text(error))
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Text(photo.date.formatted()).font(.caption).foregroundStyle(.secondary)
                if let message = album.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                }
                HStack {
                    Button(appCopy.text("Save to Photos"), systemImage: "square.and.arrow.down") {
                        album.export(photo.id)
                    }
                    .disabled(album.busy || (data == nil && video == nil)).accessibilityIdentifier("album.export")
                    Spacer()
                    Button(appCopy.text("Delete"), systemImage: "trash", role: .destructive) { confirmingDelete = true }
                        .disabled(album.busy).accessibilityIdentifier("album.delete")
                }.padding()
            }
            .navigationContext(
                .albumPhoto, itemID: photo.id,
                content: data != nil || video != nil ? .ready : error != nil ? .failed : .loading,
                overlay: confirmingDelete ? .deleteConfirmation : nil
            )
            .navigationTitle(photo.mime == "video/quicktime" ? appCopy.text("Video") : appCopy.text("Photo"))
            .navigationBarTitleDisplayMode(.inline)
            .task(id: photo.id) {
                album.clearMessage()
                do {
                    if photo.mime == "video/quicktime" {
                        video = try await album.video(photo.id)
                    } else {
                        data = try await album.image(photo.id, thumbnail: false)
                    }
                } catch is CancellationError {} catch {
                    self.error = error.localizedDescription
                }
            }
            .confirmationDialog(
                photo.mime == "video/quicktime"
                    ? appCopy.text("Delete this video from the app album?")
                    : appCopy.text("Delete this photo from the app album?"), isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button(appCopy.text("Delete"), role: .destructive) { album.delete(photo.id) }
            } message: {
                Text(
                    appCopy.text(
                        "This removes the item from the app. Copies in Photos remain, and the original will be unavailable in related chats."
                    ))
            }
            .onChange(of: album.items) { _, values in
                if album.hasLoaded, !values.contains(where: { $0.id == photo.id }), !album.busy { dismiss() }
            }
            .onChange(of: album.busy) { _, busy in
                if !busy, !album.items.contains(where: { $0.id == photo.id }) { dismiss() }
            }
        }
    }
    private struct AlbumZoomImage: UIViewRepresentable {
        let data: Data
        func makeCoordinator() -> Coordinator { Coordinator() }
        func makeUIView(context: Context) -> UIScrollView {
            let scroll = UIScrollView()
            scroll.minimumZoomScale = 1
            scroll.maximumZoomScale = 5
            scroll.delegate = context.coordinator
            scroll.contentInsetAdjustmentBehavior = .never
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: false,
            ]
            let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            let decoded = source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
            guard let decoded else {
                let label = UILabel(frame: scroll.bounds)
                label.text = "Could not open the photo. Go back and try again."
                label.textAlignment = .center
                label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                scroll.addSubview(label)
                return scroll
            }
            let image = UIImageView(image: UIImage(cgImage: decoded))
            image.contentMode = .scaleAspectFit
            image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            image.frame = scroll.bounds
            scroll.addSubview(image)
            context.coordinator.image = image
            return scroll
        }
        func updateUIView(_ view: UIScrollView, context: Context) {}
        final class Coordinator: NSObject, UIScrollViewDelegate {
            weak var image: UIImageView?
            func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
        }
    }
#endif
