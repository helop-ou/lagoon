import SwiftUI

#if os(iOS)
struct DownloadsSettingsView: View {
    private var store: DownloadStore { .shared }

    @Environment(\.showDownloadsList) private var showDownloadsList
    @State private var confirmingDeleteAll = false

    var body: some View {
        @Bindable var bindableStore = store
        TouchSettingsPage("Downloads") {
            Section {
                Picker("Quality", selection: $bindableStore.defaultQuality) {
                    ForEach(DownloadQuality.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .accessibilityIdentifier("settings.downloads.quality")
            } footer: {
                Text(store.defaultQuality.detail)
            }

            Section {
                Toggle("Wi-Fi Only", isOn: $bindableStore.wifiOnly)
                    .accessibilityIdentifier("settings.downloads.wifiOnly")
            } footer: {
                Text("New downloads wait for Wi-Fi and pause in Low Data Mode. A download already under way keeps going.")
            }

            Section {
                LabeledContent("Storage", value: storageText)
                LabeledContent("Downloaded Titles", value: store.entries.count, format: .number)
                Button("Show Downloads") {
                    showDownloadsList?()
                }
                .disabled(store.entries.isEmpty)
                .accessibilityIdentifier("settings.downloads.show")
                Button("Delete All Downloads", role: .destructive) {
                    confirmingDeleteAll = true
                }
                .disabled(store.entries.isEmpty)
                .accessibilityIdentifier("settings.downloads.deleteAll")
                .confirmationDialog(
                    "Delete All Downloads?",
                    isPresented: $confirmingDeleteAll,
                    titleVisibility: .visible
                ) {
                    Button("Delete All", role: .destructive) { store.deleteAll() }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }

    private var storageText: String {
        ByteCountFormatter.string(fromByteCount: store.storageUsed, countStyle: .file)
    }
}
#endif
