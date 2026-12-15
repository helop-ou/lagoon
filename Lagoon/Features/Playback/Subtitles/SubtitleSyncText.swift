import Foundation
import LagoonEngine

/// What the player says about subtitle sync: the notice when it moves the
/// subtitles or ends a sync the viewer asked for, and its status in the
/// Subtitles panel.
nonisolated enum SubtitleSyncText {
    /// After the first sync, a smaller move is a refinement nobody needs to
    /// hear about.
    static let resyncSeconds = 0.5

    /// Nil when the change is not worth a notice: listening starting, a
    /// restored timing, a refinement, or sync stopping. Finding nothing to
    /// change is news only when the viewer asked.
    static func notice(from old: SubtitleSyncState, to new: SubtitleSyncState, requested: Bool = false) -> String? {
        switch (old, new) {
        case (.listening, .synced(let timing)):
            if timing == .unchanged {
                return requested ? String(localized: "Subtitles are already in sync") : nil
            }
            return moved(timing)
        case (.synced(let before), .synced(let after))
            where before.scale != after.scale || abs(before.offset - after.offset) >= resyncSeconds:
            return after == .unchanged ? String(localized: "Subtitles back to their original timing") : moved(after)
        default:
            return nil
        }
    }

    /// What the notice watches: the sync, the selected track, and whether
    /// playback paused the listening or it found no fit.
    struct Moment: Equatable {
        var state: SubtitleSyncState
        var track: Int?
        var paused = false
        var gaveUp = false
    }

    /// A switch to another track starts afresh: its restored timing is no
    /// news. A pause or no fit is news only for a sync the viewer asked for,
    /// a pause only when `announcesPause`, and listening again after one is
    /// not news at all.
    static func notice(from old: Moment, to new: Moment, requested: Bool, announcesPause: Bool) -> String? {
        if new.paused, !old.paused {
            return requested && announcesPause ? String(localized: "Subtitle sync paused to keep playback smooth") : nil
        }
        guard !old.paused, !new.paused else { return nil }
        let sameTrack = old.track == new.track
        if new.gaveUp, !old.gaveUp, sameTrack {
            return requested ? String(localized: "Couldn't sync these subtitles") : nil
        }
        return notice(from: sameTrack ? old.state : .idle, to: new.state, requested: requested)
    }

    /// Nil while sync is idle, not paused and has not given up. A timing
    /// found before a pause stays, so it is what the panel shows.
    static func status(_ state: SubtitleSyncState, paused: Bool = false, gaveUp: Bool = false) -> String? {
        if paused, !state.isSynced {
            return String(localized: "Paused to keep playback smooth")
        }
        switch state {
        case .idle:
            return gaveUp ? String(localized: "No match found") : nil
        case .listening:
            return String(localized: "Listening…")
        case .synced(let timing):
            if timing == .unchanged { return String(localized: "In sync") }
            if timing.scale != 1 { return String(localized: "Timing adjusted") }
            let seconds = abs(timing.offset).formatted(.number.precision(.fractionLength(1)))
            return timing.offset > 0
                ? String(localized: "Moved \(seconds) s later")
                : String(localized: "Moved \(seconds) s earlier")
        }
    }

    /// The panel offers Sync to Audio for a side-loaded file nothing is
    /// syncing: the setting is off, the viewer undid it, or it found no
    /// match. The engine syncs no other kind of track.
    static func offersRequest(
        _ state: SubtitleSyncState,
        paused: Bool,
        selected: PlayerTrack?,
        isAvailable: Bool = SubtitleSyncSupport.isAvailable
    ) -> Bool {
        guard isAvailable, state == .idle, !paused, let selected else { return false }
        return selected.source == .external || selected.source == .downloaded
    }

    /// The whole shift from the file's own timing, so a later refinement
    /// reads the same as the first sync.
    private static func moved(_ timing: SubtitleTiming) -> String {
        if timing.scale != 1 { return String(localized: "Subtitle timing adjusted to the audio") }
        let seconds = abs(timing.offset).formatted(.number.precision(.fractionLength(1)))
        return timing.offset > 0
            ? String(localized: "Subtitles now appear \(seconds) s later")
            : String(localized: "Subtitles now appear \(seconds) s earlier")
    }
}

nonisolated private extension SubtitleSyncState {
    var isSynced: Bool {
        if case .synced = self { true } else { false }
    }
}
