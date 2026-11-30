import Foundation
import Testing
@testable import Lagoon

/// Expected conditions go to the history only. An incident is a fault worth
/// someone's attention, and a stream of 403s or offline errors would bury them.
@Suite("API diagnostics")
struct APIDiagnosticsTests {
    nonisolated final class CapturingSink: DiagnosticSink, @unchecked Sendable {
        private let lock = NSLock()
        private var incidents: [DiagnosticIncident] = []
        var all: [DiagnosticIncident] { lock.withLock { incidents } }
        func submit(_ incident: DiagnosticIncident) { lock.withLock { incidents.append(incident) } }
        func flush() {}
    }

    private static let server = URL(string: "https://jellyfin.example.com")!

    private static func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: server.appending(path: path))
        request.httpMethod = "GET"
        return request
    }

    @Test(arguments: [401, 403, 304])
    func anExpectedStatusIsHistoryOnly(status: Int) {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.statusFailed(status, request: Self.request("Items/12c4"), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        #expect(sink.all.isEmpty)
        #expect(hub.snapshot().map(\.code) == [status == 401 ? .apiSessionExpired : .apiFailure])
    }

    @Test func anUnexpectedStatusIsAnIncident() throws {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.statusFailed(500, request: Self.request("Users/8f3a/Items/12c4/PlaybackInfo"), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        let incident = try #require(sink.all.first)
        #expect(sink.all.count == 1)
        #expect(incident.code == .apiRequestFailed)
        #expect(incident.fingerprint == ["api.requestFailed", "jellyfin", "Users_id_Items_id_PlaybackInfo", "status500"])
        #expect(incident.fields["httpStatus"] == .int(500))
    }

    /// The route is what tells one failing endpoint from another, so it must
    /// survive the fingerprint's token filter whatever its last segment is.
    @Test(arguments: [
        ("Items/12c4", "Items_id"),
        ("Users/8f3a/Items/12c4", "Users_id_Items_id"),
        ("api/v1/auth/me", "api_v1_auth_me"),
        ("api/v1/tv/1399", "api_v1_tv_id"),
    ])
    func everyRouteKeepsItsPlaceInTheFingerprint(path: String, token: String) throws {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.statusFailed(500, request: Self.request(path), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        let incident = try #require(sink.all.first)
        #expect(incident.fingerprint == ["api.requestFailed", "jellyfin", token, "status500"])
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .timedOut, .cannotFindHost, .networkConnectionLost])
    func beingOfflineIsHistoryOnly(code: URLError.Code) {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.transportFailed(URLError(code), request: Self.request("Items/12c4"), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        #expect(sink.all.isEmpty)
        #expect(hub.snapshot().map(\.code) == [.apiFailure])
    }

    @Test func aTLSFailureIsAnIncident() {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.transportFailed(URLError(.secureConnectionFailed), request: Self.request("Items/12c4"), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        #expect(sink.all.map(\.code) == [.apiRequestFailed])
    }

    /// A cancel is the app's own doing, not even history.
    @Test func aCancelIsNotRecorded() {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.transportFailed(CancellationError(), request: Self.request("Items"), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        APIDiagnostics.transportFailed(URLError(.cancelled), request: Self.request("Items"), serverURL: Self.server, client: "jellyfin", startedAt: 0, hub: hub)
        #expect(sink.all.isEmpty)
        #expect(hub.snapshot().isEmpty)
    }

    /// A 404 or a 400 means little without knowing which Jellyfin sent it.
    @Test func aFailedRequestSaysWhichServerVersionAnsweredIt() throws {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.statusFailed(
            404, request: Self.request("Years"), serverURL: Self.server, client: "jellyfin",
            serverVersion: "10.11.4", startedAt: 0, hub: hub
        )
        let incident = try #require(sink.all.first)
        #expect(incident.fields["serverVersion"] == .string("10.11.4"))
        #expect(incident.fields["schemaRejected"] == nil)
        // Outside the fingerprint: one issue per route, whatever the server.
        #expect(incident.fingerprint == ["api.requestFailed", "jellyfin", "Years", "status404"])
        let event = SentryEnvelope.eventJSONObject(incident: incident, context: DiagnosticPrivacyTests.context)
        #expect((event["tags"] as? [String: String])?["serverVersion"] == "10.11.4")
    }

    /// The version is the server's own word. One that is not a version is
    /// dropped whole, and the count says the server answered something odd.
    @Test(arguments: ["jellyfin.example.com", "192.168.1.10", "Dad's NAS 10.11"])
    func aServerVersionThatIsNotOneNeverLeaves(version: String) throws {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.statusFailed(
            500, request: Self.request("Items"), serverURL: Self.server, client: "jellyfin",
            serverVersion: version, startedAt: 0, hub: hub
        )
        let incident = try #require(sink.all.first)
        #expect(incident.fields["serverVersion"] == nil)
        #expect(incident.fields["schemaRejected"] == .int(1))
        let envelope = try #require(SentryEnvelope.make(incident: incident, context: DiagnosticPrivacyTests.context))
        #expect(!String(decoding: envelope.data, as: UTF8.self).contains(version))
    }

    @Test func aRequestWithNoKnownVersionSaysNothing() throws {
        let sink = CapturingSink()
        let hub = DiagnosticsHub(sink: sink, reportingEnabled: { true })
        APIDiagnostics.statusFailed(500, request: Self.request("Items"), serverURL: Self.server, client: "seerr", startedAt: 0, hub: hub)
        let incident = try #require(sink.all.first)
        #expect(incident.fields["serverVersion"] == nil)
        #expect(incident.fields["schemaRejected"] == nil)
    }
}
