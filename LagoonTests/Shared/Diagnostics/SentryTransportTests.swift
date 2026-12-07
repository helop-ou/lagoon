import Foundation
import os
import Testing
@testable import Lagoon

private nonisolated enum SentryFixture {
    private nonisolated struct State: Sendable {
        var responder: @Sendable (URLRequest) -> (status: Int, headers: [String: String]) = { _ in (200, [:]) }
        var recorded: [URLRequest] = []
    }
    private static let state = OSAllocatedUnfairLock(initialState: State())

    static var responder: @Sendable (URLRequest) -> (status: Int, headers: [String: String]) {
        get { state.withLock { $0.responder } }
        set { state.withLock { $0.responder = newValue } }
    }

    static var requests: [URLRequest] { state.withLock { $0.recorded } }

    static func reset() {
        state.withLock { $0 = State() }
    }

    static func respond(to request: URLRequest) throws -> (Int, [String: String], Data) {
        let responder = state.withLock { state in
            state.recorded.append(request)
            return state.responder
        }
        let answer = responder(request)
        return (answer.status, answer.headers, Data("{}".utf8))
    }
}

@Suite("Sentry transport", .serialized)
struct SentryTransportTests {
    static let context = DiagnosticContext(
        bundleIdentifier: "ee.helop.lagoon", appVersion: "0.1", build: "95", osName: "tvOS", osVersion: "26.0",
        deviceModel: "AppleTV14,1", isSimulator: true, environment: "debug", engineVersion: "lavf62.3.100"
    )

    static func incident(
        _ code: DiagnosticIncidentCode = .playbackStall,
        timestamp: Date = Date()
    ) -> DiagnosticIncident {
        DiagnosticIncident(
            code: code, level: .warning, variant: ["test"], fields: ["stalls": .int(1)],
            history: [], occurrences: 1, timestamp: timestamp, uptime: 10
        )
    }

    static func makeTransport(
        policy: SentryTransportPolicy = .standard,
        enabled: @escaping @Sendable () -> Bool = { true }
    ) throws -> (SentryTransport, URL) {
        SentryFixture.reset()
        StubURLProtocol.register(host: "o1.ingest.de.sentry.io", handler: SentryFixture.respond)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "sentry-transport-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let transport = SentryTransport(
            dsn: try #require(SentryDSN(string: "https://key@o1.ingest.de.sentry.io/1")),
            context: context,
            directory: directory,
            policy: policy,
            session: URLSession(configuration: StubURLProtocol.configuration()),
            isEnabled: enabled
        )
        return (transport, directory)
    }

    /// Pending file names, oldest first, without their event ids.
    static func pendingStamps(_ directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasSuffix(".envelope") }
            .map { String($0.prefix { $0 != "-" }) }
            .sorted()
    }

    static func pendingCount(_ directory: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".envelope") }.count
    }

    static func wait(until condition: @escaping () -> Bool, seconds: Double = 3) async {
        try? await Polling.until(timeout: .seconds(seconds), pollInterval: .milliseconds(20), condition: condition)
    }

    @Test func anAcceptedEnvelopeLeavesTheQueue() async throws {
        let (transport, directory) = try Self.makeTransport()
        transport.submit(Self.incident())
        await Self.wait { SentryFixture.requests.count == 1 && Self.pendingCount(directory) == 0 }
        let request = try #require(SentryFixture.requests.first)
        #expect(request.url?.absoluteString == "https://o1.ingest.de.sentry.io/api/1/envelope/")
        #expect(request.value(forHTTPHeaderField: "X-Sentry-Auth")?.contains("sentry_key=key") == true)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-sentry-envelope")
        #expect(Self.pendingCount(directory) == 0)
    }

    /// Otherwise it waits for the next report or the next return to the
    /// foreground.
    @Test func anEnvelopeLeftByAnEarlierLaunchLeavesWhenReportingStarts() async throws {
        let (transport, directory) = try Self.makeTransport()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: directory.appending(path: "0000000000001-left.envelope"))
        DiagnosticsHub(reportingEnabled: { true }).configure(sink: transport)
        await Self.wait { SentryFixture.requests.count == 1 && Self.pendingCount(directory) == 0 }
        #expect(SentryFixture.requests.count == 1)
        #expect(Self.pendingCount(directory) == 0)
    }

    @Test func turningReportingOffStopsUploadsAndDiscardsTheQueue() async throws {
        let enabled = OSAllocatedUnfairLock(initialState: true)
        let (transport, directory) = try Self.makeTransport(enabled: { enabled.withLock { $0 } })
        // Park one envelope by answering with a server error.
        SentryFixture.responder = { _ in (503, [:]) }
        transport.submit(Self.incident())
        await Self.wait { SentryFixture.requests.count == 1 }
        #expect(Self.pendingCount(directory) == 1)
        // Opt out: a flush neither sends nor keeps it, and nothing new queues.
        enabled.withLock { $0 = false }
        SentryFixture.responder = { _ in (200, [:]) }
        transport.flush()
        await Self.wait { Self.pendingCount(directory) == 0 }
        transport.submit(Self.incident(.playbackFailed))
        try await Task.sleep(for: .milliseconds(300))
        #expect(SentryFixture.requests.count == 1)
        #expect(Self.pendingCount(directory) == 0)
    }

    @Test func aRateLimitOnASuccessPausesTheNextUpload() async throws {
        let (transport, directory) = try Self.makeTransport()
        SentryFixture.responder = { _ in (200, ["X-Sentry-Rate-Limits": "60:error:organization"]) }
        transport.submit(Self.incident())
        transport.submit(Self.incident(.playbackFailed))
        await Self.wait { SentryFixture.requests.count == 1 && Self.pendingCount(directory) == 1 }
        try await Task.sleep(for: .milliseconds(500))
        // The first was taken. The second waits out the 60 s the server asked for.
        #expect(SentryFixture.requests.count == 1)
        #expect(Self.pendingCount(directory) == 1)
        transport.flush()
        try await Task.sleep(for: .milliseconds(300))
        #expect(SentryFixture.requests.count == 1)
    }

    @Test func aRejectedEnvelopeIsDroppedAndTheNextOneSent() async throws {
        let (transport, directory) = try Self.makeTransport()
        SentryFixture.responder = { _ in (400, [:]) }
        transport.submit(Self.incident())
        await Self.wait { SentryFixture.requests.count == 1 && Self.pendingCount(directory) == 0 }
        SentryFixture.responder = { _ in (200, [:]) }
        transport.submit(Self.incident(.playbackFailed))
        // The stub records a request before its response reaches the
        // transport, so wait for the accepted file to go as well.
        await Self.wait { SentryFixture.requests.count == 2 && Self.pendingCount(directory) == 0 }
        #expect(SentryFixture.requests.count == 2)
        #expect(Self.pendingCount(directory) == 0)
    }

    /// Offline for a long time, the queue keeps the newest reports and
    /// drops the oldest, so it never grows without bound.
    @Test func aFullQueueDropsTheOldestEnvelope() async throws {
        var policy = SentryTransportPolicy.standard
        policy.maximumPending = 2
        let (transport, directory) = try Self.makeTransport(policy: policy)
        // A server error parks each envelope on disk.
        SentryFixture.responder = { _ in (503, [:]) }
        for seconds in [1_000.0, 2_000, 3_000] {
            transport.submit(Self.incident(timestamp: Date(timeIntervalSince1970: seconds)))
        }
        let newest = ["0000002000000", "0000003000000"]
        await Self.wait { Self.pendingStamps(directory) == newest }
        #expect(Self.pendingStamps(directory) == newest)
    }
}
