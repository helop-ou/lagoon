import LagoonEngine
import SwiftUI
import Testing
import UIKit
@testable import Lagoon

@Suite("Subtitle sync snapshots", .serialized)
@MainActor
struct SubtitleSyncSnapshotTests {
    @Test func theNoticeOverThePicture() async throws {
        try await Snapshot.verify(
            SubtitleSyncToastLabel(text: "Subtitles synced, 2.4 s later. Undo in Subtitles.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.55)),
            named: "subtitle-sync-notice",
            size: Self.noticeSize
        )
    }

    /// Retimed, so the status has no number to format in the device's style.
    @Test func thePanelOffersUndo() async throws {
        try await Snapshot.verify(
            SubtitlesTab(sync: .synced(SubtitleTiming(scale: 25 / 23.976, offset: 0.4))),
            named: "subtitle-sync-panel",
            size: Self.panelSize
        )
    }

    /// A file sync gave up on: the tab says so and offers another try.
    @Test func thePanelOffersSyncAfterNoMatch() async throws {
        try await Snapshot.verify(
            SubtitlesTab(sync: .idle, gaveUp: true),
            named: "subtitle-sync-request",
            size: Self.panelSize
        )
    }

    private static var noticeSize: CGSize {
        #if os(tvOS)
        CGSize(width: 900, height: 140)
        #else
        CGSize(width: 402, height: 140)
        #endif
    }

    private static var panelSize: CGSize {
        #if os(tvOS)
        CGSize(width: 1920, height: 1080)
        #else
        CGSize(width: 402, height: 874)
        #endif
    }

    private struct SubtitlesTab: View {
        @FocusState private var focus: PlayerControlFocus?
        @State private var tab = PlayerPanelTab.subtitles
        let sync: SubtitleSyncState
        var gaveUp = false

        var body: some View {
            PlayerControlPanel(
                selectedTab: $tab,
                focus: $focus,
                info: PlayerItemInfo(
                    title: "Pilot",
                    subtitle: nil,
                    overview: nil,
                    facts: [],
                    videoSummary: nil,
                    posterURL: nil,
                    chapters: []
                ),
                audioTracks: [
                    PlayerTrack(engineID: 1, kind: .audio, displayName: "English · Stereo · AAC", isSelected: true),
                ],
                subtitleTracks: [
                    PlayerTrack(engineID: 1, kind: .subtitle, displayName: "English", isSelected: false),
                    PlayerTrack(engineID: 2, kind: .subtitle, displayName: "English", isSelected: true, source: .external),
                ],
                audioDelay: 0,
                playbackRate: 1,
                subtitleSync: sync,
                subtitleSyncGaveUp: gaveUp,
                onUndoSubtitleSync: {},
                onRequestSubtitleSync: {},
                onSelectAudioTrack: { _ in },
                onSelectSubtitleTrack: { _ in },
                onSetAudioDelay: { _ in },
                onSetSubtitleOffset: { _ in },
                onSetPlaybackRate: { _ in }
            )
        }
    }
}
