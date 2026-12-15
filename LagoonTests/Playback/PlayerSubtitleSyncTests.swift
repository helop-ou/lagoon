import CoreGraphics
import LagoonEngine
import Observation
import Testing
@testable import Lagoon

/// Sync follows the viewer's setting, and what it comes to stays with the
/// subtitle file, so the next engine for that item starts where it ended.
@Suite("Player subtitle sync")
@MainActor
struct PlayerSubtitleSyncTests {
    private static let english = SubtitleSyncTrack(sourceID: "source", streamIndex: 4)
    private static let french = SubtitleSyncTrack(sourceID: "source", streamIndex: 5)

    /// The Apple TV HD, the only two-core device the app supports.
    @Test func twoCoresAreTooFewToListen() {
        #expect(!SubtitleSyncSupport.isAvailable(processorCount: 2))
        #expect(SubtitleSyncSupport.isAvailable(processorCount: 6))
    }

    @Test func theSettingReachesTheEngine() {
        let on = SyncingEngine()
        PlayerSubtitleSync().attach(on, itemID: "sync-setting-on", enabled: true) { [] }
        #expect(on.automaticSync == true)
        let off = SyncingEngine()
        PlayerSubtitleSync().attach(off, itemID: "sync-setting-off", enabled: false) { [] }
        #expect(off.automaticSync == false)
    }

    /// Direct play lists an embedded track first, and HLS delivers it burned
    /// in, so the same file is track 2 there and track 1 here.
    @Test func aTimingFollowsItsFileWhenTrackNumbersShift() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        let embedded = SubtitleSyncTrack(sourceID: "source", streamIndex: 2)
        sync.attach(engine, itemID: "sync-kept", enabled: true) { [embedded, Self.english, Self.french] }
        engine.select(2)
        let timing = SubtitleTiming(scale: 1, offset: 2.4)
        engine.subtitleSync = .synced(timing)
        sync.check()

        let next = SyncingEngine()
        PlayerSubtitleSync().attach(next, itemID: "sync-kept", enabled: true) { [Self.english, Self.french] }
        #expect(next.restored.map(\.trackID) == [1])
        #expect(next.restored.map(\.timing) == [timing])

        let other = SyncingEngine()
        PlayerSubtitleSync().attach(other, itemID: "sync-other-item", enabled: true) { [Self.english, Self.french] }
        #expect(other.restored.isEmpty)
    }

    @Test func eachFileKeepsItsOwnTiming() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-each", enabled: true) { [Self.english, Self.french] }
        engine.select(1)
        engine.subtitleSync = .synced(SubtitleTiming(offset: 2.4))
        sync.check()
        engine.select(2)
        engine.subtitleSync = .synced(SubtitleTiming(offset: -1.3))
        sync.check()

        let next = SyncingEngine()
        PlayerSubtitleSync().attach(next, itemID: "sync-each", enabled: true) { [Self.english, Self.french] }
        let restored = Dictionary(uniqueKeysWithValues: next.restored.map { ($0.trackID, $0.timing) })
        #expect(restored == [1: SubtitleTiming(offset: 2.4), 2: SubtitleTiming(offset: -1.3)])
    }

    @Test func anUndoneFileStaysUndone() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-undone", enabled: true) { [Self.english, Self.french] }
        engine.select(2)
        engine.subtitleSync = .synced(SubtitleTiming(offset: -1.3))
        sync.check()
        sync.undo()
        #expect(engine.undoCount == 1)

        let next = SyncingEngine()
        PlayerSubtitleSync().attach(next, itemID: "sync-undone", enabled: true) { [Self.french] }
        #expect(next.restored.isEmpty)
        #expect(next.undone == [1])
    }

    /// With the setting off, a file the viewer asked about is the only one
    /// the next engine listens to.
    @Test func aRequestReachesTheEngineAndFollowsItsFile() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-requested", enabled: false) { [Self.english, Self.french] }
        engine.select(2)
        sync.request()
        #expect(engine.requestCount == 1)

        let next = SyncingEngine()
        PlayerSubtitleSync().attach(next, itemID: "sync-requested", enabled: false) { [Self.french] }
        #expect(next.requested == [1])
        #expect(next.automaticSync == false)
    }

    @Test func aRequestTakesAnUndoBackAndAnUndoTheRequest() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-request-undo", enabled: true) { [Self.english] }
        engine.select(1)
        sync.undo()
        sync.request()
        let asked = SyncingEngine()
        PlayerSubtitleSync().attach(asked, itemID: "sync-request-undo", enabled: true) { [Self.english] }
        #expect(asked.undone.isEmpty)
        #expect(asked.requested == [1])

        sync.undo()
        let undone = SyncingEngine()
        PlayerSubtitleSync().attach(undone, itemID: "sync-request-undo", enabled: true) { [Self.english] }
        #expect(undone.undone == [1])
        #expect(undone.requested.isEmpty)
    }

    /// Only the file the viewer asked about, until an undo takes it back.
    @Test func aRequestIsKnownForItsFileOnly() {
        let sync = PlayerSubtitleSync()
        let engine = SyncingEngine()
        sync.attach(engine, itemID: "sync-is-requested", enabled: true) { [Self.english, Self.french] }
        engine.select(1)
        #expect(!sync.isRequested)
        sync.request()
        #expect(sync.isRequested)
        engine.select(2)
        #expect(!sync.isRequested)
        engine.select(1)
        sync.undo()
        #expect(!sync.isRequested)
    }

    @Test func aPauseIsNewsOncePerItem() {
        let sync = PlayerSubtitleSync()
        sync.attach(SyncingEngine(), itemID: "sync-pause-a", enabled: true) { [] }
        let first = sync.announcesPause()
        let again = sync.announcesPause()
        // A fallback rung for the same item.
        sync.attach(SyncingEngine(), itemID: "sync-pause-a", enabled: true) { [] }
        let sameItem = sync.announcesPause()
        sync.attach(SyncingEngine(), itemID: "sync-pause-b", enabled: true) { [] }
        let nextItem = sync.announcesPause()
        #expect([first, again, sameItem, nextItem] == [true, false, false, true])
    }

    /// The panel's Undo reaches the engine the controller made last.
    @Test func theControllerHandsThePanelsUndoToItsEngine() {
        let controller = PlaybackController()
        let engine = SyncingEngine()
        controller.subtitleSync.attach(engine, itemID: "sync-wiring", enabled: true) { [] }
        controller.adjustments.undoSubtitleSync()
        #expect(engine.undoCount == 1)
        controller.adjustments.requestSubtitleSync()
        #expect(engine.requestCount == 1)
    }
}

@Suite("Subtitle sync text")
struct SubtitleSyncTextTests {
    @Test func listeningIsNoNews() {
        #expect(SubtitleSyncText.notice(from: .idle, to: .listening) == nil)
        #expect(SubtitleSyncText.notice(from: .idle, to: .listening, requested: true) == nil)
    }

    @Test func aSyncSaysWhichWayTheSubtitlesMoved() {
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(SubtitleTiming(offset: 2.4)))
            == "Subtitles now appear \(Self.seconds(2.4)) s later")
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(SubtitleTiming(offset: -1.3)))
            == "Subtitles now appear \(Self.seconds(1.3)) s earlier")
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(SubtitleTiming(scale: 25 / 23.976, offset: 0.4)))
            == "Subtitle timing adjusted to the audio")
    }

    /// Nothing moved, so only a viewer who asked needs to hear it.
    @Test func anUnchangedTimingIsNewsOnlyWhenAsked() {
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(.unchanged)) == nil)
        #expect(SubtitleSyncText.notice(from: .listening, to: .synced(.unchanged), requested: true)
            == "Subtitles are already in sync")
    }

    /// A timing restored when the track loads arrives without listening first.
    @Test func aRestoredTimingIsNotAnnounced() {
        #expect(SubtitleSyncText.notice(from: .idle, to: .synced(SubtitleTiming(offset: 2.4))) == nil)
    }

    /// A jump names the whole shift, as the first sync did.
    @Test func onlyAJumpIsAnnouncedAfterTheFirstSync() {
        let applied = SubtitleTiming(offset: 1.5)
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .synced(SubtitleTiming(offset: 1.62))) == nil)
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .synced(SubtitleTiming(offset: 3)))
            == "Subtitles now appear \(Self.seconds(3)) s later")
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .synced(SubtitleTiming(scale: 24 / 25, offset: 1.5)))
            == "Subtitle timing adjusted to the audio")
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .synced(.unchanged))
            == "Subtitles back to their original timing")
        #expect(SubtitleSyncText.notice(from: .synced(applied), to: .idle) == nil)
    }

    @Test func anotherTrackStartsAfresh() {
        typealias Moment = SubtitleSyncText.Moment
        let synced = SubtitleSyncState.synced(SubtitleTiming(offset: 1.5))
        func notice(_ old: Moment, _ new: Moment) -> String? {
            SubtitleSyncText.notice(from: old, to: new, requested: true, announcesPause: false)
        }
        // Switching back to a track brings its timing back unannounced.
        #expect(notice(Moment(state: .listening, track: 4), Moment(state: synced, track: 3)) == nil)
        // A track that already found no fit says nothing on the way in.
        #expect(notice(Moment(state: synced, track: 3), Moment(state: .idle, track: 4, gaveUp: true)) == nil)
        #expect(notice(Moment(state: synced, track: 3), Moment(state: .synced(SubtitleTiming(offset: 3)), track: 3))
            == "Subtitles now appear \(Self.seconds(3)) s later")
    }

    /// The viewer who asked hears how it ended, even with nothing found.
    @Test func noFitIsNewsOnlyWhenAsked() {
        typealias Moment = SubtitleSyncText.Moment
        let listening = Moment(state: .listening, track: 3)
        let gaveUp = Moment(state: .idle, track: 3, gaveUp: true)
        #expect(SubtitleSyncText.notice(from: listening, to: gaveUp, requested: true, announcesPause: false)
            == "Couldn't sync these subtitles")
        #expect(SubtitleSyncText.notice(from: listening, to: gaveUp, requested: false, announcesPause: false) == nil)
        #expect(SubtitleSyncText.notice(from: gaveUp, to: gaveUp, requested: true, announcesPause: false) == nil)
        #expect(SubtitleSyncText.notice(from: gaveUp, to: listening, requested: true, announcesPause: false) == nil)
    }

    /// Strain comes and goes, so only its first pause is news, only for a
    /// sync the viewer asked for, and listening again after one is no news.
    @Test func aPauseIsAnnouncedWhenAskedAndAResumeNever() {
        typealias Moment = SubtitleSyncText.Moment
        let listening = Moment(state: .listening, track: 3)
        let paused = Moment(state: .idle, track: 3, paused: true)
        #expect(SubtitleSyncText.notice(from: listening, to: paused, requested: true, announcesPause: true)
            == "Subtitle sync paused to keep playback smooth")
        #expect(SubtitleSyncText.notice(from: listening, to: paused, requested: false, announcesPause: true) == nil)
        #expect(SubtitleSyncText.notice(from: listening, to: paused, requested: true, announcesPause: false) == nil)
        #expect(SubtitleSyncText.notice(from: paused, to: listening, requested: true, announcesPause: false) == nil)
        let synced = SubtitleSyncState.synced(SubtitleTiming(offset: 1.5))
        #expect(SubtitleSyncText.notice(
            from: Moment(state: synced, track: 3, paused: true),
            to: Moment(state: synced, track: 3),
            requested: true,
            announcesPause: false
        ) == nil)
    }

    @Test func thePanelShowsWhereTheSyncStands() {
        #expect(SubtitleSyncText.status(.idle) == nil)
        #expect(SubtitleSyncText.status(.listening) == "Listening…")
        #expect(SubtitleSyncText.status(.synced(.unchanged)) == "In sync")
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(offset: 2.4))) == "Moved \(Self.seconds(2.4)) s later")
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(offset: -0.5))) == "Moved \(Self.seconds(0.5)) s earlier")
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(scale: 24 / 25, offset: 0))) == "Timing adjusted")
        #expect(SubtitleSyncText.status(.idle, paused: true) == "Paused to keep playback smooth")
        // A timing found before the pause stays, and is what matters.
        #expect(SubtitleSyncText.status(.synced(SubtitleTiming(offset: 2.4)), paused: true)
            == "Moved \(Self.seconds(2.4)) s later")
        #expect(SubtitleSyncText.status(.idle, gaveUp: true) == "No match found")
    }

    /// Only for a file from outside the video that nothing is syncing, on a
    /// device that can listen.
    @Test func syncIsOfferedForAnIdleSideLoadedFile() {
        func track(_ source: PlayerTrack.Source) -> PlayerTrack {
            PlayerTrack(engineID: 1, kind: .subtitle, displayName: "English", isSelected: true, source: source)
        }
        #expect(SubtitleSyncText.offersRequest(.idle, paused: false, selected: track(.external), isAvailable: true))
        #expect(SubtitleSyncText.offersRequest(.idle, paused: false, selected: track(.downloaded), isAvailable: true))
        #expect(!SubtitleSyncText.offersRequest(.idle, paused: false, selected: track(.embedded), isAvailable: true))
        #expect(!SubtitleSyncText.offersRequest(.idle, paused: false, selected: nil, isAvailable: true))
        #expect(!SubtitleSyncText.offersRequest(.listening, paused: false, selected: track(.external), isAvailable: true))
        #expect(!SubtitleSyncText.offersRequest(.idle, paused: true, selected: track(.external), isAvailable: true))
        #expect(!SubtitleSyncText.offersRequest(.idle, paused: false, selected: track(.external), isAvailable: false))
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
    var undone: [Int] = []
    var undoCount = 0
    var requested: [Int] = []
    var requestCount = 0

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

    func undoSubtitleSync(trackID: Int) {
        undone.append(trackID)
    }

    func requestSubtitleSync() {
        requestCount += 1
        subtitleSync = .listening
    }

    func requestSubtitleSync(trackID: Int) {
        requested.append(trackID)
    }

    /// Side-loaded tracks only, numbered from 1 as the engine numbers them.
    func select(_ id: Int) {
        subtitleTracks = (1...max(id, subtitleTracks.count)).map {
            PlayerTrack(engineID: $0, kind: .subtitle, displayName: "Track \($0)", isSelected: $0 == id)
        }
    }
}
