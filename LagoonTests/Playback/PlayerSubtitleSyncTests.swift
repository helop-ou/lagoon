import CoreGraphics
import LagoonEngine
import Observation
import Testing
@testable import Lagoon

/// Sync follows the viewer's setting, and a timing the engine finds stays
/// with its item, so the next engine for that item starts in step.
@Suite("Player subtitle sync")
@MainActor
struct PlayerSubtitleSyncTests {
    @Test func theSettingReachesTheEngine() {
        let on = SyncingEngine()
        PlayerSubtitleSync().attach(on, itemID: "sync-setting-on", enabled: true)
        #expect(on.automaticSync == true)
        let off = SyncingEngine()
        PlayerSubtitleSync().attach(off, itemID: "sync-setting-off", enabled: false)
        #expect(off.automaticSync == false)
    }

    @Test func aTimingFoundIsRestoredForTheSameItemAndTrack() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-kept", enabled: true)
        engine.subtitleTracks = [PlayerTrack(engineID: 3, kind: .subtitle, displayName: "English", isSelected: true)]
        let timing = SubtitleTiming(scale: 1, offset: 2.4)
        engine.subtitleSync = .synced(timing)
        sync.check()

        // A fallback rung in this player, or the item reopened in another.
        let next = SyncingEngine()
        PlayerSubtitleSync().attach(next, itemID: "sync-kept", enabled: true)
        #expect(next.restored.map(\.trackID) == [3])
        #expect(next.restored.map(\.timing) == [timing])

        let other = SyncingEngine()
        PlayerSubtitleSync().attach(other, itemID: "sync-other-item", enabled: true)
        #expect(other.restored.isEmpty)
    }

    @Test func undoForgetsTheTiming() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-undone", enabled: true)
        engine.subtitleTracks = [PlayerTrack(engineID: 3, kind: .subtitle, displayName: "English", isSelected: true)]
        engine.subtitleSync = .synced(SubtitleTiming(offset: -1.3))
        sync.check()
        sync.undo()
        #expect(engine.undoCount == 1)

        let next = SyncingEngine()
        PlayerSubtitleSync().attach(next, itemID: "sync-undone", enabled: true)
        #expect(next.restored.isEmpty)
    }

    /// The panel's Undo reaches the engine the controller made last.
    @Test func theControllerHandsThePanelsUndoToItsEngine() {
        let controller = PlaybackController()
        let engine = SyncingEngine()
        controller.subtitleSync.attach(engine, itemID: "sync-wiring", enabled: true)
        controller.adjustments.undoSubtitleSync()
        #expect(engine.undoCount == 1)
    }
}

@Suite("Subtitle sync text")
struct SubtitleSyncTextTests {
    @Test func listeningIsAnnouncedOnce() {
        #expect(SubtitleSyncText.notice(from: .idle, to: .listening) == "Syncing subtitles to the audio")
        #expect(SubtitleSyncText.notice(from: .listening, to: .listening) == nil)
    }

    @Test func aSyncSaysWhichWayTheSubtitlesMoved() {
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(SubtitleTiming(offset: 2.4)))
            == "Subtitles synced, \(Self.seconds(2.4)) s later. Undo in Subtitles.")
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(SubtitleTiming(offset: -1.3)))
            == "Subtitles synced, \(Self.seconds(1.3)) s earlier. Undo in Subtitles.")
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(SubtitleTiming(scale: 25 / 23.976, offset: 0.4)))
            == "Subtitles synced to the audio. Undo in Subtitles.")
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(.unchanged)) == "Subtitles are already in sync")
    }

    /// A timing restored when the track loads arrives without listening first.
    @Test func aRestoredTimingIsNotAnnounced() {
        #expect(SubtitleSyncText.notice(from: .idle, to: .synced(SubtitleTiming(offset: 2.4))) == nil)
    }

    @Test func onlyAJumpIsAnnouncedAfterTheFirstSync() {
        let applied = SubtitleTiming(offset: 1.5)
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .synced(SubtitleTiming(offset: 1.62))) == nil)
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .synced(SubtitleTiming(offset: 3)))
            == "Subtitles synced to the audio again")
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .idle) == nil)
    }

    @Test func thePanelShowsWhereTheSyncStands() {
        #expect(SubtitleSyncText.status(.idle) == nil)
        #expect(SubtitleSyncText.status(.listening) == "Listening…")
        #expect(SubtitleSyncText.status(.synced(.unchanged)) == "In sync")
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(offset: 2.4))) == "\(Self.seconds(2.4)) s later")
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(offset: -0.5))) == "\(Self.seconds(0.5)) s earlier")
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(scale: 24 / 25, offset: 0))) == "Retimed to the audio")
    }

    /// In the device's own decimal style, as the player shows it.
    private static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

/// Records what sync asks of it. The state is set by the test, as the real
/// engine's sync would.
@Observable
private final class SyncingEngine: PlayerEngine {
    var timePosition: Double = 0
    var duration: Double = 0
    var isPaused = true
    var isBuffering = false
    var rate: Double = 1
    var stallCount = 0
    var videoSize: CGSize?
    var audioTracks: [PlayerTrack] = []
    var subtitleTracks: [PlayerTrack] = []
    var currentSubtitleText: String?
    var currentSubtitleImages: [SubtitleImage] = []
    var audioDelay: Double = 0
    var displayMatchRequest: DisplayMatchRequest?
    var subtitleSync: SubtitleSyncState = .idle
    var automaticSync: Bool?
    var restored: [(trackID: Int, timing: SubtitleTiming)] = []
    var undoCount = 0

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

    func setAutomaticSubtitleSync(_ enabled: Bool) {
        automaticSync = enabled
    }

    func restoreSubtitleSync(_ timing: SubtitleTiming, trackID: Int) {
        restored.append((trackID, timing))
    }

    func undoSubtitleSync() {
        undoCount += 1
        subtitleSync = .idle
    }
}
