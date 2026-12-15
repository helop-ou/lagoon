import Foundation
import LagoonEngine
import OSLog

private let reportLog = Logger(subsystem: "ee.helop.lagoon", category: "playback-reports")

/// Owns one server-side playback session. Its final report outlives local
/// teardown without retaining the controller, engine or a successor session.
@MainActor
final class PlaybackReportingSession {
    struct Progress {
        let seconds: Double
        let isPaused: Bool
    }

    typealias ProgressSleep = @MainActor (Duration) async throws -> Void
    static let progressInterval: Duration = .seconds(10)

    private let client: JellyfinClient
    private let identity: JellyfinClient.SessionIdentity?
    #if os(iOS)
    private let downloads: DownloadStore
    private let downloadGeneration: Int?
    #endif
    private let itemID: String
    private let mediaSourceID: String
    private let playSessionID: String?
    private let method: PlayMethod
    private let signpostID: OSSignpostID
    private let ledgerSession: UUID
    private let runtimeTicks: Int64?
    private let progressSleep: ProgressSleep
    private var progressTask: Task<Void, Never>?
    private(set) var isActive = true

    private var canReport: Bool {
        isActive && identity != nil && client.sessionIdentity == identity
    }

    init(
        client: JellyfinClient,
        itemID: String,
        mediaSourceID: String,
        playSessionID: String?,
        method: PlayMethod,
        signpostID: OSSignpostID,
        runtimeTicks: Int64? = nil,
        stores: AccountScopedStores,
        progressSleep: @escaping ProgressSleep = { try await Task.sleep(for: $0) }
    ) {
        self.client = client
        identity = client.sessionIdentity
        #if os(iOS)
        downloads = stores.downloads
        downloadGeneration = stores.downloads.playbackGeneration(for: identity)
        #endif
        self.itemID = itemID
        self.mediaSourceID = mediaSourceID
        self.playSessionID = playSessionID
        self.method = method
        self.signpostID = signpostID
        self.runtimeTicks = runtimeTicks
        self.progressSleep = progressSleep
        ledgerSession = client.playbackReports.open()
    }

    deinit {
        progressTask?.cancel()
    }

    func reportStart(at seconds: Double) async throws {
        try Task.checkCancellation()
        guard canReport else { throw CancellationError() }
        try await client.reportPlaybackStart(.init(
            itemId: itemID,
            mediaSourceId: mediaSourceID,
            playSessionId: playSessionID,
            positionTicks: Ticks.ticks(seconds),
            playMethod: method.rawValue,
            canSeek: true
        ))
        guard canReport else { throw CancellationError() }
    }

    /// Reads a value snapshot before each report, so nothing retains an engine.
    func startProgress(
        snapshot: @escaping @MainActor () -> Progress?,
        didReport: @escaping @MainActor () -> Void
    ) {
        cancelProgress()
        guard canReport else { return }
        let sleep = progressSleep
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleep(Self.progressInterval)
                } catch {
                    return
                }
                guard let self, self.canReport, let progress = snapshot() else { return }
                let memory = MemorySnapshot.current()
                os_signpost(
                    .event,
                    log: PlaybackPerformance.log,
                    name: "Playback Memory",
                    signpostID: self.signpostID,
                    "footprintMB=%{public}.1f availableMB=%{public}.1f position=%{public}.3f",
                    memory.footprintMB,
                    memory.availableMB,
                    progress.seconds
                )
                try? await self.client.reportPlaybackProgress(.init(
                    itemId: self.itemID,
                    mediaSourceId: self.mediaSourceID,
                    playSessionId: self.playSessionID,
                    positionTicks: Ticks.ticks(progress.seconds),
                    isPaused: progress.isPaused,
                    playMethod: self.method.rawValue
                ))
                guard !Task.isCancelled, self.canReport else { return }
                didReport()
            }
        }
    }

    func cancelProgress() {
        progressTask?.cancel()
        progressTask = nil
    }

    nonisolated static func isPlayedThrough(positionTicks: Int64, runtimeTicks: Int64?) -> Bool {
        guard let runtimeTicks, runtimeTicks > 0 else { return false }
        return Double(positionTicks) >= Double(runtimeTicks) * 0.98
    }

    /// Claims the stop report synchronously and returns the network work. Call
    /// after local teardown. Dismissal never awaits it.
    func stop(at seconds: Double) -> Task<Void, Never>? {
        cancelProgress()
        guard isActive else { return nil }
        isActive = false
        let client = client
        let identity = identity
        #if os(iOS)
        let downloads = downloads
        let downloadGeneration = downloadGeneration
        #endif
        let itemID = itemID
        let mediaSourceID = mediaSourceID
        let playSessionID = playSessionID
        let signpostID = signpostID
        let ledgerSession = ledgerSession
        let runtimeTicks = runtimeTicks
        let positionTicks = Ticks.ticks(seconds)
        return Task {
            defer { client.playbackReports.close(ledgerSession) }
            guard let identity, client.sessionIdentity == identity else { return }
            os_signpost(
                .begin, log: PlaybackPerformance.log,
                name: "Playback Stopped Report", signpostID: signpostID
            )
            defer {
                os_signpost(
                    .end, log: PlaybackPerformance.log,
                    name: "Playback Stopped Report", signpostID: signpostID
                )
            }
            #if os(iOS)
            // The local resume point is kept whether or not the report below lands, and
            // cleared once the title played through.
            if let downloadGeneration {
                let recorded = Self.isPlayedThrough(positionTicks: positionTicks, runtimeTicks: runtimeTicks)
                    ? nil
                    : positionTicks
                downloads.recordPosition(itemID: itemID, ticks: recorded, generation: downloadGeneration)
            }
            #endif
            do {
                try await client.reportPlaybackStopped(.init(
                    itemId: itemID,
                    mediaSourceId: mediaSourceID,
                    playSessionId: playSessionID,
                    positionTicks: positionTicks
                ))
                reportLog.notice("stopped at \(seconds, format: .fixed(precision: 1)) s reported")
            } catch {
                guard client.sessionIdentity == identity else { return }
                reportLog.error("stopped report failed: \(error.localizedDescription, privacy: .public)")
                #if os(iOS)
                guard let downloadGeneration else { return }
                downloads.enqueuePendingReport(PendingPlaybackReport(
                    itemID: itemID,
                    mediaSourceID: mediaSourceID,
                    positionTicks: positionTicks,
                    createdAt: Date()
                ), generation: downloadGeneration)
                #endif
            }
        }
    }
}
