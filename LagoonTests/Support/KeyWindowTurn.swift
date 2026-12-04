#if os(tvOS)
import Foundation

/// One at a time for tests that make a window key. A scene has one focus,
/// and suites run interleaved on the main actor, so two of them would take
/// it from each other.
@MainActor
enum KeyWindowTurn {
    private static var isTaken = false
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    static func take<Result>(_ body: () async throws -> Result) async rethrows -> Result {
        if isTaken {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isTaken = true
        }
        defer {
            // Handed straight on, so nothing slips in between.
            if waiting.isEmpty {
                isTaken = false
            } else {
                waiting.removeFirst().resume()
            }
        }
        return try await body()
    }
}
#endif
