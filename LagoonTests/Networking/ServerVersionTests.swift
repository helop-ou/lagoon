import Foundation
import Testing
@testable import Lagoon

/// The client learns its server's version for failure reports, and for
/// nothing else.
@Suite("Server version", .serialized)
@MainActor
struct ServerVersionTests {
    private static func client(
        host: String, reporting: Bool, sink: DiagnosticSink? = nil
    ) -> JellyfinClient {
        let client = JellyfinClient(
            deviceId: "server-version-tests",
            sessionConfiguration: StubURLProtocol.configuration(),
            diagnostics: DiagnosticsHub(sink: sink, reportingEnabled: { reporting })
        )
        client.configure(serverURL: URL(string: "https://\(host)")!)
        client.activateSession(token: "token", userId: "user")
        return client
    }

    private static func answer(host: String, with body: String, status: Int = 200) {
        StubURLProtocol.register(host: host) { _ in
            (status, ["Content-Type": "application/json"], Data(body.utf8))
        }
    }

    @Test func aRememberedSessionAsksTheServerItsVersion() async throws {
        let host = "server-version-asks.test"
        Self.answer(host: host, with: #"{"ServerName":"Fixture","Version":"10.11.4","Id":"fixture"}"#)
        defer { StubURLProtocol.unregister(host: host) }
        let client = Self.client(host: host, reporting: true)
        #expect(client.serverVersion == nil)
        await client.refreshServerVersion()
        #expect(client.serverVersion == "10.11.4")
        #expect(StubURLProtocol.requests(host: host).map(\.url?.path) == ["/System/Info/Public"])
    }

    /// Off means off: with reports turned off there is no request to make.
    @Test func nothingIsAskedWhileReportingIsOff() async {
        let host = "server-version-off.test"
        Self.answer(host: host, with: #"{"Version":"10.11.4"}"#)
        defer { StubURLProtocol.unregister(host: host) }
        let client = Self.client(host: host, reporting: false)
        await client.refreshServerVersion()
        #expect(client.serverVersion == nil)
        #expect(StubURLProtocol.requests(host: host).isEmpty)
    }

    /// The question is optional, so a server that refuses it is not a fault.
    @Test func aServerThatWillNotSayIsNotReported() async {
        let host = "server-version-refused.test"
        Self.answer(host: host, with: "{}", status: 500)
        defer { StubURLProtocol.unregister(host: host) }
        let client = Self.client(host: host, reporting: true)
        await client.refreshServerVersion()
        #expect(client.serverVersion == nil)
        #expect(client.diagnostics.snapshot().isEmpty)
    }

    /// What the version is for: a refused request says which Jellyfin
    /// refused it.
    @Test func aRefusedRequestCarriesTheVersion() async throws {
        let host = "server-version-carried.test"
        Self.answer(host: host, with: "{}", status: 404)
        defer { StubURLProtocol.unregister(host: host) }
        let sink = APIDiagnosticsTests.CapturingSink()
        let client = Self.client(host: host, reporting: true, sink: sink)
        client.setServerVersion("10.11.4")
        await #expect(throws: JellyfinError.self) {
            _ = try await client.libraryYears(LibraryYearScope(kind: .movies, libraryID: nil))
        }
        let incident = try #require(sink.all.first)
        #expect(incident.fields["route"] == .string("Years"))
        #expect(incident.fields["serverVersion"] == .string("10.11.4"))
    }

    @Test func anotherServerStartsWithNoVersion() {
        let client = Self.client(host: "server-version-first.test", reporting: true)
        client.setServerVersion("10.11.4")
        client.configure(serverURL: URL(string: "https://server-version-first.test")!)
        #expect(client.serverVersion == "10.11.4")
        client.configure(serverURL: URL(string: "https://server-version-second.test")!)
        #expect(client.serverVersion == nil)
    }
}
