import Foundation

/// Listening for sync costs about a tenth of a core while it searches. A
/// two-core Apple TV HD cannot spare that beside playback.
nonisolated enum SubtitleSyncSupport {
    static let isAvailable = isAvailable(processorCount: ProcessInfo.processInfo.processorCount)

    static func isAvailable(processorCount: Int) -> Bool {
        processorCount > 2
    }
}
