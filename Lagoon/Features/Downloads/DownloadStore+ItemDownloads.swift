#if os(iOS)
import SwiftUI

/// Downloads as shared cards and menus show them.
extension DownloadStore: ItemDownloadPresenting {
    func contextMenuItems(for item: MediaItem) -> AnyView {
        AnyView(DownloadContextMenuItems(item: item, store: self))
    }
}

extension DownloadStore {
    /// A card's item carries no media sources, so it is fetched first.
    func startFromMenu(_ item: MediaItem, quality: DownloadQuality, client: JellyfinClient) async {
        let resolved: MediaItem
        do {
            resolved = if item.mediaSources != nil { item } else { try await client.item(id: item.id) }
        } catch {
            menuPrompts.show(error)
            return
        }
        guard let pending = menuPrompts.review(resolved, quality: quality, in: self) else { return }
        await menuPrompts.start(pending, in: self, client: client)
    }
}

/// A card's long-press download entries. Movies and episodes only. Others
/// have no file of their own. A new download gets `DownloadControl`'s
/// quality picker.
private struct DownloadContextMenuItems: View {
    let item: MediaItem
    let store: DownloadStore
    @Environment(SessionStore.self) private var session

    var body: some View {
        if item.type == .movie || item.type == .episode {
            if store.isDownloaded(item.id) {
                Button(role: .destructive) {
                    store.delete(item.id)
                } label: {
                    Label("Delete Download", systemImage: "trash")
                }
            } else if store.entry(for: item.id) != nil {
                Button(role: .destructive) {
                    store.delete(item.id)
                } label: {
                    Label("Cancel Download", systemImage: "xmark.circle")
                }
            } else if session.client.cachedContentDownloadingAllowed == true {
                Menu {
                    ForEach(qualities) { quality in
                        Button(quality.title) {
                            Task { await store.startFromMenu(item, quality: quality, client: session.client) }
                        }
                    }
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
            }
        }
    }

    /// High and Standard need transcode permission. Original needs only
    /// download permission.
    private var qualities: [DownloadQuality] {
        DownloadQuality.ordered(
            default: store.defaultQuality,
            transcodingAllowed: session.client.cachedVideoTranscodingAllowed == true
        )
    }
}
#endif
