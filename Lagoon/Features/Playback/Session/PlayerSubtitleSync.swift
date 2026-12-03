import Foundation
import LagoonEngine

/// The timing sync found for each item, and for which side-loaded track,
/// while the app runs. A timing fixes a subtitle file, not one viewing, so
/// reopening the item starts in step.
nonisolated struct SubtitleSyncMemory {
    private var timings: [String: (trackID: Int, timing: SubtitleTiming)] = [:]

    mutating func remember(_ timing: SubtitleTiming, trackID: Int, for itemID: String) {
        guard !itemID.isEmpty else { return }
        timings[itemID] = (trackID, timing)
    }

    mutating func forget(_ itemID: String) {
        timings[itemID] = nil
    }

    func timing(for itemID: String) -> (trackID: Int, timing: SubtitleTiming)? {
        timings[itemID]
    }
}

/// Automatic subtitle sync on whatever plays. It follows the engine the
/// controller last made, so Undo reaches that engine and a timing it finds
/// is kept for the item.
@MainActor
final class PlayerSubtitleSync {
    /// For the app's lifetime, across players: see `SubtitleSyncMemory`.
    private static var memory = SubtitleSyncMemory()
    private weak var engine: (any PlayerEngine)?
    private var itemID = ""
    private var kept: SubtitleSyncState = .idle

    /// Before the first subtitle track loads, so a remembered timing is in
    /// place when it does.
    func attach(_ engine: any PlayerEngine, itemID: String, enabled: Bool) {
        self.engine = engine
        self.itemID = itemID
        kept = .idle
        if let remembered = Self.memory.timing(for: itemID) {
            engine.restoreSubtitleSync(remembered.timing, trackID: remembered.trackID)
        }
        engine.setAutomaticSubtitleSync(enabled)
    }

    /// Keeps a timing the engine applied. Cheap enough for every clock tick.
    func check() {
        guard let engine, engine.subtitleSync != kept else { return }
        kept = engine.subtitleSync
        guard case .synced(let timing) = kept,
              let trackID = engine.subtitleTracks.first(where: \.isSelected)?.engineID else { return }
        Self.memory.remember(timing, trackID: trackID, for: itemID)
    }

    func undo() {
        guard let engine else { return }
        Self.memory.forget(itemID)
        engine.undoSubtitleSync()
        kept = engine.subtitleSync
    }
}
