import FunctionContracts

@ActionCatalog
struct AlbumModule: CapabilityModule {
    let album: AlbumWindowService
    var definitions: [ActionFunction] {
        [
            AlbumActions.listDefinition(completing: { [album] in
                .value(try await AlbumActions.list(invocation: $0, using: album))
            }),
            AlbumActions.openDefinition(completing: { [album] in
                .value(try await AlbumActions.open(invocation: $0, using: album))
            }),
            AlbumActions.openPhotoDefinition(completing: { [album] in
                .value(try await AlbumActions.openPhoto(invocation: $0, using: album))
            }),
            AlbumActions.playVideoDefinition(completing: { [album] in
                .value(try await AlbumActions.playVideo(invocation: $0, using: album))
            }),
            AlbumActions.pauseDefinition(handler: { [album] in
                try await AlbumActions.pause(invocation: $0, using: album)
            }),
            AlbumActions.resumeDefinition(handler: { [album] in
                try await AlbumActions.resume(invocation: $0, using: album)
            }),
            AlbumActions.backDefinition(handler: { [album] in try await AlbumActions.back(invocation: $0, using: album)
            }),
        ]
    }
}
