#if os(iOS)
    import SwiftUI
    import UI

    @MainActor public enum HistoryPages {
        public static func install(
            in navigation: NavigationState,
            records: @escaping @MainActor () -> [AgentRecordDestination]
        ) throws {
            try navigation.registerPage(
                .assistantHistory,
                menu: .init(
                    icon: "bubble.left.and.bubble.right", accessibilityID: "settings.assistant.records", order: 10
                ) { $0.text("My Assistant") }
            ) { HistoryPage(id: "assistant", records: records) }
            do {
                try navigation.registerPage(
                    .writerHistory,
                    menu: .init(icon: "pencil.and.outline", accessibilityID: "settings.writer.records", order: 20) {
                        $0.text("My Writer")
                    }
                ) { HistoryPage(id: "writer", records: records) }
            } catch {
                try navigation.unregisterPage(.assistantHistory)
                throw error
            }
        }
    }

    @MainActor private struct HistoryPage: View {
        let id: String
        let records: @MainActor () -> [AgentRecordDestination]
        @Environment(\.locale) private var locale
        var body: some View {
            if let record = records().first(where: { $0.id == id }) {
                record.makeView().environment(\.recordContextID, id).navigationContext(.agentRecords, itemID: id)
            } else {
                Text(AppLanguage(preferredLanguage: locale.identifier).text("Records are temporarily unavailable"))
            }
        }
    }
#endif
