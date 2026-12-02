import Foundation

/// Owns only the waiting loop. Each caller keeps its own on-timeout behavior
/// (silent return, `Issue.record`, or `#require`).
enum Polling {
    /// Every caller waits for something that should happen, and a loaded CI
    /// runner can take many times longer than a Mac.
    static let minimumTimeout: Duration = .seconds(30)

    /// A `nil` `pollInterval` yields between checks instead of sleeping.
    @MainActor
    static func untilMainActor(
        timeout: Duration,
        pollInterval: Duration? = nil,
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: max(timeout, minimumTimeout))
        while !condition(), ContinuousClock.now < deadline {
            if let pollInterval {
                try await Task.sleep(for: pollInterval)
            } else {
                await Task.yield()
            }
        }
    }

    static func until(
        timeout: Duration,
        pollInterval: Duration? = nil,
        condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: max(timeout, minimumTimeout))
        while !condition(), ContinuousClock.now < deadline {
            if let pollInterval {
                try await Task.sleep(for: pollInterval)
            } else {
                await Task.yield()
            }
        }
    }
}
