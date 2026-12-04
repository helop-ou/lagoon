import LagoonEngine
import SwiftUI
import Testing
import UIKit
@testable import Lagoon

/// The speed and the pause mark beside the title. On tvOS they sit before the
/// button row and share its centre line.
@Suite("Player transport snapshots", .serialized)
@MainActor
struct PlayerTransportSnapshotTests {
    private static var size: CGSize {
        #if os(tvOS)
        CGSize(width: 1_280, height: 360)
        #else
        CGSize(width: 600, height: 200)
        #endif
    }

    private struct Transport: View {
        @FocusState private var focus: PlayerControlFocus?
        @State private var menus = PlayerRowMenus()
        let engine: PausedEngine

        var body: some View {
            PlayerTransportOverlay(
                engine: engine,
                info: PlayerItemInfo(title: "The Rookie", subtitle: "S4 E2 · Five Minutes", facts: []),
                isVisible: true,
                scrubTarget: nil,
                showsEndTime: false,
                showsPanelHint: false,
                trickplay: nil,
                controls: controls
            )
            .frame(width: PlayerTransportSnapshotTests.size.width, height: PlayerTransportSnapshotTests.size.height)
            // Black: tvOS glass adapts to anything lighter across its first
            // frames.
            .background(Color.black)
        }

        @ViewBuilder
        private var controls: some View {
            #if os(tvOS)
            PlayerTVControlRow(
                episodes: PlayerEpisodeButtons(hasPrevious: true, hasNext: true),
                episodeList: nil,
                soundOptions: PlayerSoundOptions(
                    shaping: .off,
                    setNightMode: { _ in },
                    setDialogueBoost: { _ in },
                    setChannelLimit: { _ in }
                ),
                pictureInPicture: .start,
                focus: $focus,
                menus: menus,
                onPrevious: {},
                onPlayEpisode: { _ in },
                onTogglePictureInPicture: {},
                onNext: {},
                onMoveDown: {}
            )
            #else
            EmptyView()
            #endif
        }
    }

    @Test func pausedAtAnotherSpeed() async throws {
        try await Snapshot.verify(Transport(engine: PausedEngine()), named: "transport-paused", size: Self.size)
    }
}

@Observable
private final class PausedEngine: PlayerEngine {
    var bufferState = PlaybackBufferState.empty
    var timePosition: Double = 754
    var duration: Double = 2_529
    var isPaused = true
    var isBuffering = false
    var rate: Double = 1.5
    var stallCount = 0
    var videoSize: CGSize?
    var audioTracks: [PlayerTrack] = []
    var subtitleTracks: [PlayerTrack] = []
    var currentSubtitleText: String?
    var currentSubtitleImages: [SubtitleImage] = []
    var audioDelay: Double = 0
    var displayMatchRequest: DisplayMatchRequest?

    func play() {}
    func pause() {}
    func togglePause() {}
    func setRate(_ rate: Double) {}
    func seek(by seconds: Double) {}
    func seek(to seconds: Double) {}
    func selectAudioTrack(id: Int?) {}
    func selectSubtitleTrack(id: Int?) {}
    func addExternalSubtitle(_ track: ExternalSubtitleTrack) {}
    func setAudioDelay(_ seconds: Double) {}
}
