import LagoonEngine
import SwiftUI

/// The player's transient subtitle-sync notice.
///
/// Reads the engine's sync state in its own body, so the player root never
/// re-renders for it. Never hit-tested: on tvOS a focusable overlay would take
/// the remote from the video surface.
struct SubtitleSyncNoticeToast: View {
    @PlayerEngineRef var engine: any PlayerEngine
    /// Decides whether a pause is still news for this item.
    let sync: PlayerSubtitleSync
    var reduceMotion = false

    private static let dwell = Duration.seconds(4)
    #if os(iOS)
    /// Clears the player's toolbar, which sits in the same band.
    private static let topInset = Metrics.Space.section
    #else
    private static let topInset = Metrics.Space.xl
    #endif

    @State private var shown: Shown?

    private struct Shown: Equatable {
        let id = UUID()
        let text: String
    }

    private var watched: SubtitleSyncText.Moment {
        SubtitleSyncText.Moment(
            state: engine.subtitleSync,
            track: engine.subtitleTracks.first(where: \.isSelected)?.engineID,
            paused: engine.subtitleSyncPaused
        )
    }

    var body: some View {
        VStack {
            if let shown {
                SubtitleSyncToastLabel(text: shown.text)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, Metrics.screenGutter)
        .padding(.top, Self.topInset)
        // Value-driven: a withAnimation transaction does not survive tvOS's
        // MenuPressGate hosting boundary.
        .animation(reduceMotion ? nil : .easeOut(duration: Motion.fast), value: shown?.id)
        .allowsHitTesting(false)
        .onChange(of: watched) { old, new in
            let pausing = new.paused && !old.paused
            guard let text = SubtitleSyncText.notice(from: old, to: new, announcesPause: pausing && sync.announcesPause())
            else { return }
            shown = Shown(text: text)
        }
        .task(id: shown?.id) {
            guard shown != nil else { return }
            do { try await Task.sleep(for: Self.dwell) } catch { return }
            shown = nil
        }
    }
}

/// Shared with the snapshot tests.
struct SubtitleSyncToastLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "waveform")
            .font(.callout)
            .lineLimit(2)
            .padding(.horizontal, Metrics.Space.l)
            .padding(.vertical, Metrics.Space.m)
            .background(.regularMaterial, in: Capsule())
            .accessibilityIdentifier("player.subtitleSync.notice")
    }
}
