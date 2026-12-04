import Foundation

/// How long autoplay has run with nobody touching anything, so the player
/// can ask before it plays one more.
nonisolated struct StillWatchingWatch {
    static let defaultsKey = "playback.asksIfStillWatching"
    /// Both have to pass, as Jellyfin's own prompt counts them: three short
    /// episodes are half an hour, and nobody has fallen asleep yet.
    static let items = 3
    static let idle: Duration = .seconds(90 * 60)

    private let neededItems: Int
    private let neededIdle: Duration
    /// The one playing counts.
    private var itemsSinceInput = 1
    private var lastInput: ContinuousClock.Instant

    init(now: ContinuousClock.Instant, items: Int = Self.items, idle: Duration = Self.idle) {
        lastInput = now
        neededItems = items
        neededIdle = idle
    }

    mutating func noteInput(at now: ContinuousClock.Instant) {
        itemsSinceInput = 1
        lastInput = now
    }

    /// An item started without anyone asking for it.
    mutating func noteAutoplay() {
        itemsSinceInput += 1
    }

    func isDue(at now: ContinuousClock.Instant) -> Bool {
        itemsSinceInput >= neededItems && now - lastInput >= neededIdle
    }
}
