import Foundation
import LagoonEngine

/// A subtitle file as Jellyfin names it. Engine track numbers shift between
/// direct play and HLS, which delivers some embedded tracks as files and
/// drops others, so they cannot name a file across engines.
nonisolated struct SubtitleSyncTrack: Hashable {
    let sourceID: String
    let streamIndex: Int
}

/// What sync came to for each subtitle file of an item, while the app runs.
/// A timing fixes a file, not one viewing, so reopening the item starts in
/// step, and an undone file stays on its own timing.
nonisolated struct SubtitleSyncMemory {
    enum Outcome: Equatable {
        case timing(SubtitleTiming)
        case undone
    }

    private var outcomes: [String: [SubtitleSyncTrack: Outcome]] = [:]
    /// Files the viewer asked to sync, which the setting does not cover.
    private var requests: [String: Set<SubtitleSyncTrack>] = [:]

    /// An undo takes the request back with it.
    mutating func remember(_ outcome: Outcome, for track: SubtitleSyncTrack, itemID: String) {
        guard !itemID.isEmpty else { return }
        outcomes[itemID, default: [:]][track] = outcome
        if outcome == .undone {
            requests[itemID]?.remove(track)
        }
    }

    /// A request takes an undo back.
    mutating func rememberRequest(for track: SubtitleSyncTrack, itemID: String) {
        guard !itemID.isEmpty else { return }
        requests[itemID, default: []].insert(track)
        if outcomes[itemID]?[track] == .undone {
            outcomes[itemID]?[track] = nil
        }
    }

    func outcomes(for itemID: String) -> [SubtitleSyncTrack: Outcome] {
        outcomes[itemID] ?? [:]
    }

    func requests(for itemID: String) -> Set<SubtitleSyncTrack> {
        requests[itemID] ?? []
    }
}

/// Automatic subtitle sync on whatever plays. It follows the engine the
/// controller last made, so Undo reaches that engine and what sync comes to
/// is kept for the item.
@MainActor
final class PlayerSubtitleSync {
    /// For the app's lifetime, across players: see `SubtitleSyncMemory`.
    private static var memory = SubtitleSyncMemory()
    private weak var engine: (any PlayerEngine)?
    private var itemID = ""
    /// The engine's subtitle tracks in its order, nil where a track names no
    /// file. Read when needed: subtitle search adds tracks mid-play.
    private var tracks: () -> [SubtitleSyncTrack?] = { [] }
    private var kept: SubtitleSyncState = .idle
    private var pauseAnnouncedFor: String?

    /// Before the first subtitle track loads, so a remembered outcome is in
    /// place when it does.
    func attach(
        _ engine: any PlayerEngine,
        itemID: String,
        enabled: Bool,
        tracks: @escaping () -> [SubtitleSyncTrack?]
    ) {
        self.engine = engine
        self.itemID = itemID
        self.tracks = tracks
        kept = .idle
        let order = tracks()
        for track in Self.memory.requests(for: itemID) {
            guard let index = order.firstIndex(of: track) else { continue }
            engine.requestSubtitleSync(trackID: index + 1)
        }
        for (track, outcome) in Self.memory.outcomes(for: itemID) {
            guard let index = order.firstIndex(of: track) else { continue }
            switch outcome {
            case .timing(let timing): engine.restoreSubtitleSync(timing, trackID: index + 1)
            case .undone: engine.undoSubtitleSync(trackID: index + 1)
            }
        }
        engine.setAutomaticSubtitleSync(enabled)
    }

    /// Keeps a timing the engine applied. Cheap enough for every clock tick.
    func check() {
        guard let engine, engine.subtitleSync != kept else { return }
        kept = engine.subtitleSync
        guard case .synced(let timing) = kept, let track = selectedTrack() else { return }
        Self.memory.remember(.timing(timing), for: track, itemID: itemID)
    }

    /// The viewer asked for the selected file's sync in the Subtitles panel.
    var isRequested: Bool {
        guard let track = selectedTrack() else { return false }
        return Self.memory.requests(for: itemID).contains(track)
    }

    /// True the first time playback pauses sync for an item while the app
    /// runs: strain that comes back is not news.
    func announcesPause() -> Bool {
        guard pauseAnnouncedFor != itemID else { return false }
        pauseAnnouncedFor = itemID
        return true
    }

    func undo() {
        guard let engine else { return }
        if let track = selectedTrack() {
            Self.memory.remember(.undone, for: track, itemID: itemID)
        }
        engine.undoSubtitleSync()
        kept = engine.subtitleSync
    }

    /// The panel's Sync to Audio, for the selected file whatever the setting.
    func request() {
        guard let engine else { return }
        if let track = selectedTrack() {
            Self.memory.rememberRequest(for: track, itemID: itemID)
        }
        engine.requestSubtitleSync()
        kept = engine.subtitleSync
    }

    private func selectedTrack() -> SubtitleSyncTrack? {
        guard let ordinal = engine?.subtitleTracks.first(where: \.isSelected)?.engineID else { return nil }
        let order = tracks()
        return order.indices.contains(ordinal - 1) ? order[ordinal - 1] : nil
    }
}
