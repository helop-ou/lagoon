import Foundation
import LagoonEngine

/// What the player says about automatic subtitle sync: the notice when it
/// starts or moves the subtitles, and its status in the Subtitles panel.
nonisolated enum SubtitleSyncText {
    /// After the first sync, a smaller move is a refinement nobody needs to
    /// hear about.
    static let resyncSeconds = 0.5

    /// Nil when the change is not worth a notice: a restored timing, a
    /// refinement, or sync stopping.
    static func notice(from old: SubtitleSyncState, to new: SubtitleSyncState) -> String? {
        switch (old, new) {
        case (.idle, .listening):
            return String(localized: "Syncing subtitles to the audio")
        case (.listening, .synced(let timing)):
            return synced(timing)
        case (.synced(let before), .synced(let after))
            where before.scale != after.scale || abs(before.offset - after.offset) >= resyncSeconds:
            return String(localized: "Subtitles synced to the audio again")
        default:
            return nil
        }
    }

    /// What the notice watches: the sync, the selected track, and whether
    /// playback paused the listening.
    struct Moment: Equatable {
        var state: SubtitleSyncState
        var track: Int?
        var paused = false
    }

    /// A switch to another track starts afresh: its restored timing is no
    /// news, and its listening is. A pause is news only when `announcesPause`,
    /// and listening again after one is not news at all.
    static func notice(from old: Moment, to new: Moment, announcesPause: Bool) -> String? {
        if new.paused, !old.paused {
            return announcesPause ? String(localized: "Subtitle sync paused to keep playback smooth") : nil
        }
        guard !old.paused, !new.paused else { return nil }
        return notice(from: old.track == new.track ? old.state : .idle, to: new.state)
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
            if timing.scale != 1 { return String(localized: "Retimed to the audio") }
            let seconds = abs(timing.offset).formatted(.number.precision(.fractionLength(1)))
            return timing.offset > 0
                ? String(localized: "\(seconds) s later")
                : String(localized: "\(seconds) s earlier")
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

    private static func synced(_ timing: SubtitleTiming) -> String {
        if timing == .unchanged { return String(localized: "Subtitles are already in sync") }
        if timing.scale != 1 { return String(localized: "Subtitles synced to the audio. Undo in Subtitles.") }
        let seconds = abs(timing.offset).formatted(.number.precision(.fractionLength(1)))
        return timing.offset > 0
            ? String(localized: "Subtitles synced, \(seconds) s later. Undo in Subtitles.")
            : String(localized: "Subtitles synced, \(seconds) s earlier. Undo in Subtitles.")
    }
}

private extension SubtitleSyncState {
    var isSynced: Bool {
        if case .synced = self { true } else { false }
    }
}
