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

    /// A switch to another track starts afresh: its restored timing is no
    /// news, and its listening is.
    static func notice(
        from old: SubtitleSyncState,
        track oldTrack: Int?,
        to new: SubtitleSyncState,
        track newTrack: Int?
    ) -> String? {
        notice(from: oldTrack == newTrack ? old : .idle, to: new)
    }

    /// Nil while sync is idle.
    static func status(_ state: SubtitleSyncState) -> String? {
        switch state {
        case .idle:
            return nil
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

    private static func synced(_ timing: SubtitleTiming) -> String {
        if timing == .unchanged { return String(localized: "Subtitles are already in sync") }
        if timing.scale != 1 { return String(localized: "Subtitles synced to the audio. Undo in Subtitles.") }
        let seconds = abs(timing.offset).formatted(.number.precision(.fractionLength(1)))
        return timing.offset > 0
            ? String(localized: "Subtitles synced, \(seconds) s later. Undo in Subtitles.")
            : String(localized: "Subtitles synced, \(seconds) s earlier. Undo in Subtitles.")
    }
}
