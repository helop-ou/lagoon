#if os(iOS)
import SwiftUI

/// A download request's two alerts: why it couldn't start, and whether to
/// start a large one. The detail page owns one, and `DownloadStore` one for
/// card menus.
@MainActor
@Observable
final class DownloadPrompts {
    struct PendingDownload {
        let item: MediaItem
        let source: MediaSource
        let quality: DownloadQuality
        let estimate: DownloadStore.Estimate
    }

    var failure: String?
    var confirmation: PendingDownload?

    /// The download to start now. Nil once a refusal or a large download's
    /// question is showing instead.
    func review(_ item: MediaItem, quality: DownloadQuality, in store: DownloadStore) -> PendingDownload? {
        guard let source = item.mediaSources?.first else {
            show(DownloadStore.StartError.unsupportedItem)
            return nil
        }
        let pending = PendingDownload(
            item: item, source: source, quality: quality,
            estimate: store.estimate(for: item, source: source, quality: quality)
        )
        switch pending.estimate.decision {
        case .refuse:
            show(DownloadStore.StartError.noSpace)
            return nil
        case .confirm:
            confirmation = pending
            return nil
        case .start:
            return pending
        }
    }

    func start(_ pending: PendingDownload, in store: DownloadStore, client: JellyfinClient) async {
        do {
            try await store.start(item: pending.item, source: pending.source, quality: pending.quality, client: client)
        } catch {
            show(error)
        }
    }

    func show(_ error: Error) {
        // A newer start, a delete or an account switch overtook it.
        guard !(error is CancellationError) else { return }
        failure = Self.message(for: error)
    }

    static func message(for error: Error) -> String {
        guard let startError = error as? DownloadStore.StartError else {
            return String(localized: "The download couldn't start. Try again.")
        }
        switch startError {
        case .notPermitted:
            return String(localized: "This account isn't allowed to download from this server.")
        case .accountChanged:
            return String(localized: "The account changed before the download could start. Try again.")
        case .unsupportedItem:
            return String(localized: "This title can't be downloaded.")
        case .notSignedIn:
            return String(localized: "Sign in again to start downloads.")
        case .noSpace:
            return String(localized: "There isn't enough free space on this device for this download.")
        case .redirectedOffServer:
            return String(localized: "The server's sign-in proxy sent the download to another address. Check the custom headers for this server.")
        case .serverUnreachable:
            return String(localized: "Couldn't reach the server to start the download. Check the connection and try again.")
        }
    }

    static func largeDownloadMessage(for estimate: DownloadStore.Estimate) -> String {
        guard let bytes = estimate.bytes else {
            return String(localized: "This download is large. Continue?")
        }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return String(localized: "This download is about \(size). Continue?")
    }
}

extension View {
    /// A confirmed large download starts with `client`.
    func downloadPrompts(_ prompts: DownloadPrompts, client: JellyfinClient) -> some View {
        modifier(DownloadPromptAlerts(prompts: prompts, client: client))
    }
}

private struct DownloadPromptAlerts: ViewModifier {
    let prompts: DownloadPrompts
    let client: JellyfinClient

    func body(content: Content) -> some View {
        content
            .alert("Couldn't Download", isPresented: Binding(
                get: { prompts.failure != nil },
                set: { if !$0 { prompts.failure = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(prompts.failure ?? "")
            }
            .alert(
                "Large Download",
                isPresented: Binding(
                    get: { prompts.confirmation != nil },
                    set: { if !$0 { prompts.confirmation = nil } }
                ),
                presenting: prompts.confirmation
            ) { pending in
                Button("Download") {
                    Task { await prompts.start(pending, in: .shared, client: client) }
                    prompts.confirmation = nil
                }
                Button("Cancel", role: .cancel) { prompts.confirmation = nil }
            } message: { pending in
                Text(DownloadPrompts.largeDownloadMessage(for: pending.estimate))
            }
    }
}
#endif
