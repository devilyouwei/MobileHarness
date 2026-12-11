#if os(iOS)
    import SwiftUI
    import UI

    /// Native feature list. Selecting a row updates the local navigation stack.
    @MainActor
    public struct SettingsMenuView: View {
        @Environment(\.locale) private var appCopyLocale
        private var appCopy: AppLanguage { AppLanguage(preferredLanguage: appCopyLocale.identifier) }
        let pages: [SettingsPageEntry]
        let bluetooth: BluetoothSettingsState
        let navigate: (AppDestination) -> Void
        let languagePreference: Binding<AppLanguagePreference>?
        public init(
            bluetooth: BluetoothSettingsState, languagePreference: Binding<AppLanguagePreference>? = nil,
            pages: [SettingsPageEntry] = [], navigate: @escaping (AppDestination) -> Void
        ) {
            self.pages = pages
            self.bluetooth = bluetooth
            self.languagePreference = languagePreference
            self.navigate = navigate
        }
        public var body: some View {
            List {
                if let languagePreference {
                    Picker(selection: languagePreference) {
                        Text(appCopy.text("System")).tag(AppLanguagePreference.system)
                        Text(verbatim: "简体中文").tag(AppLanguagePreference.simplifiedChinese)
                        Text(verbatim: "English").tag(AppLanguagePreference.english)
                    } label: {
                        Label(appCopy.text("App Language"), systemImage: "globe")
                    }
                    .accessibilityIdentifier("settings.appLanguage")
                }
                Section(appCopy.text("AI Models")) {
                    destination(
                        .speech, title: "Speech", icon: "waveform",
                        identifier: "settings.speech.open")
                    destination(.vision, title: "Vision", icon: "viewfinder", identifier: "settings.vision.open")
                    destination(.language, title: "Agents", icon: "atom", identifier: "settings.language.open")
                }
                Section(appCopy.text("External Devices")) {
                    destination(
                        .bluetooth, title: "Bluetooth", icon: "bluetooth",
                        identifier: "settings.bluetooth.open")
                }
                Section(appCopy.text("User")) {
                    ForEach(pages) { entry in
                        Button {
                            navigate(entry.id)
                        } label: {
                            HStack {
                                Label(entry.label.title(appCopy), systemImage: entry.label.icon)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier(entry.label.accessibilityID)
                    }
                    Label(appCopy.text("Memory"), systemImage: "brain.head.profile")
                        .accessibilityIdentifier("settings.user.memory")
                }
            }
            .navigationTitle(appCopy.text("Settings")).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar).preferredColorScheme(.dark)
        }
        private func destination(_ page: AppDestination, title: String, icon: String, identifier: String) -> some View {
            Button(action: { navigate(page) }) {
                HStack {
                    if page == .bluetooth {
                        Label {
                            Text(appCopy.text(title))
                        } icon: {
                            BluetoothSymbol()
                                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                                .frame(width: 18, height: 22)
                        }
                    } else {
                        Label(appCopy.text(title), systemImage: icon)
                    }
                    Spacer()
                    if page == .bluetooth {
                        Text(appCopy.text(bluetooth.summary)).foregroundStyle(.secondary).font(.subheadline)
                    }
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
            }.accessibilityIdentifier(identifier)
        }
    }

    private struct BluetoothSymbol: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.width * 0.4, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.width * 0.4, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.width * 0.85, y: rect.height * 0.72))
            path.addLine(to: CGPoint(x: rect.width * 0.1, y: rect.height * 0.25))
            path.move(to: CGPoint(x: rect.width * 0.1, y: rect.height * 0.75))
            path.addLine(to: CGPoint(x: rect.width * 0.85, y: rect.height * 0.28))
            path.addLine(to: CGPoint(x: rect.width * 0.4, y: rect.minY))
            return path
        }
    }
#endif
