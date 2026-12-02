import FunctionContracts

enum AppPageActions {
    @Action(
        domain: "UI", module: "AppPage", title: "snapshot",
        doc: "Open the App page and capture its visible contents. Stay on the page.",
        parameters: [
            .init(
                "pageID", type: .string, required: true,
                description: "App page ID, such as home, settings, or language.")
        ], timeout: .seconds(30))
    static func snapshot(invocation: any FunctionInput, using presentation: PresentationInteraction) async throws
        -> String
    {
        let args = ActionArguments(invocation.call.parameters)
        try args.validateAllowedKeys(["pageID"])
        let id = try args.requiredString("pageID", maximumUTF8Bytes: 160)
        return try await presentation.snapshot(target: .page(id), invocation: invocation)
    }

    @Action(
        domain: "UI", module: "AppPage", title: "tap",
        doc: "Activate an App-owned control at a point in the identified screenshot.",
        parameters: [
            .init(
                "snapshotID", type: .string, required: true,
                description: "ui_snapshot_ ID returned by AppPage.snapshot for this target."),
            .init("x", type: .number, required: true, description: "Horizontal fraction of the image."),
            .init("y", type: .number, required: true, description: "Vertical fraction of the image."),
        ], timeout: .seconds(30))
    static func tap(invocation: any FunctionInput, using presentation: PresentationInteraction) async throws
        -> String
    {
        try await PresentationInteraction.invokeInput(invocation, using: presentation, window: false, swipe: false)
    }

    @Action(
        domain: "UI", module: "AppPage", title: "swipe",
        doc: "Scroll the App-owned region under a point in the screenshot. Direction is the motion of the finger.",
        parameters: [
            .init(
                "snapshotID", type: .string, required: true,
                description: "ui_snapshot_ ID returned by AppPage.snapshot for this target."),
            .init("x", type: .number, required: true, description: "Horizontal fraction of the image."),
            .init("y", type: .number, required: true, description: "Vertical fraction of the image."),
            .init("direction", type: .string, required: true, description: "up or down."),
        ], timeout: .seconds(30))
    static func swipe(invocation: any FunctionInput, using presentation: PresentationInteraction) async throws
        -> String
    {
        try await PresentationInteraction.invokeInput(invocation, using: presentation, window: false, swipe: true)
    }
}

@ActionCatalog
struct AppPageModule: CapabilityModule {
    let presentation: PresentationInteraction
    var definitions: [ActionFunction] {
        [
            AppPageActions.snapshotDefinition(completing: { [presentation] in
                .value(try await AppPageActions.snapshot(invocation: $0, using: presentation))
            }),
            AppPageActions.tapDefinition(completing: { [presentation] in
                .value(try await AppPageActions.tap(invocation: $0, using: presentation))
            }),
            AppPageActions.swipeDefinition(completing: { [presentation] in
                .value(try await AppPageActions.swipe(invocation: $0, using: presentation))
            }),
        ]
    }
}
