import Foundation
import Testing
@testable import Lagoon

@Suite("Seerr account privacy", .serialized)
@MainActor
struct SeerrAccountPrivacyTests {
    @Test func switchingBeforeRestoreStartsCannotReconfigureTheSignedOutClient() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.store.select(fixture.a)
        await fixture.store.activate(for: nil)
        #expect(fixture.store.client.serverURL == nil)
        #expect(fixture.store.client.sessionCookie == nil)
        #expect(SeerrPrivacyProtocol.requests.isEmpty)
    }

    @Test func delayedAuthenticationCannotInstallACookieOrUserInTheNextAccount() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        SeerrPrivacyProtocol.hold("/api/v1/auth/jellyfin")
        let pending = Task { try await fixture.store.signIn(username: "A", password: "synthetic") }
        try await SeerrPrivacyProtocol.waitUntilHeld()
        await fixture.store.activate(for: fixture.b)
        #expect(fixture.store.user?.name == "B")
        SeerrPrivacyProtocol.releaseHeld()
        do {
            try await pending.value
            Issue.record("The outgoing authentication should have been invalidated")
        } catch is CancellationError {
        }
        #expect(fixture.store.user?.name == "B")
        #expect(fixture.store.client.sessionCookie == "cookie-b")
        #expect(fixture.credentials.string(for: fixture.cookieA) == "cookie-a")
        #expect(fixture.credentials.string(for: fixture.cookieB) == "cookie-b")
    }

    @Test func delayedDisconnectCannotClearTheNextAccountsSession() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        SeerrPrivacyProtocol.hold("/api/v1/auth/logout")
        let pending = Task { await fixture.store.disconnect() }
        try await SeerrPrivacyProtocol.waitUntilHeld()
        #expect(fixture.store.client.sessionCookie == nil)
        #expect(fixture.store.user == nil)
        #expect(fixture.credentials.string(for: fixture.cookieA) == nil)
        await fixture.store.activate(for: fixture.b)
        SeerrPrivacyProtocol.releaseHeld()
        await pending.value
        #expect(fixture.store.user?.name == "B")
        #expect(fixture.store.client.sessionCookie == "cookie-b")
        let logout = try #require(SeerrPrivacyProtocol.requests.first { $0.url?.path == "/api/v1/auth/logout" })
        #expect(logout.value(forHTTPHeaderField: "Cookie") == "connect.sid=cookie-a")
    }

    @Test func failedCookieDeletionIsNotRestoredByTheActualSessionStore() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        fixture.credentials.failDeletion = true
        await fixture.store.disconnect()
        #expect(fixture.store.errorMessage != nil)
        #expect(fixture.credentials.string(for: fixture.cookieA) == "cookie-a")
        await fixture.store.activate(for: fixture.a)
        #expect(fixture.store.client.sessionCookie == nil)
        #expect(fixture.store.user == nil)
        #expect(fixture.store.errorMessage?.contains("could not be deleted") == true)
        await fixture.store.activate(for: fixture.b)
        #expect(fixture.store.user?.name == "B")
    }

    @Test func lateAutomaticSignInFailureCannotReplaceTheNextAccountsErrorState() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        await fixture.store.disconnect()
        // Re-activation permits the automatic sign-in attempt again.
        await fixture.store.activate(for: fixture.a)
        let jellyfin = JellyfinClient(deviceId: "privacy", sessionConfiguration: fixture.configuration)
        jellyfin.configure(serverURL: fixture.a.serverURL)
        jellyfin.activateSession(token: "synthetic", userId: fixture.a.userId)
        SeerrPrivacyProtocol.hold("/QuickConnect/Enabled")
        let pending = Task { await fixture.store.signInUsingJellyfinIfNeeded(jellyfin) }
        try await SeerrPrivacyProtocol.waitUntilHeld()
        await fixture.store.activate(for: fixture.b)
        SeerrPrivacyProtocol.releaseHeld()
        await pending.value
        #expect(fixture.store.user?.name == "B")
        #expect(fixture.store.errorMessage == nil)
    }

    @Test func aRestoreThatTimesOutKeepsTheSavedCookie() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        SeerrPrivacyProtocol.fail("/api/v1/auth/me", with: .transport(.timedOut))
        await fixture.store.activate(for: fixture.a)
        #expect(fixture.store.user == nil)
        #expect(fixture.store.errorMessage != nil)
        #expect(fixture.credentials.string(for: fixture.cookieA) == "cookie-a")
    }

    @Test func aRestoreTheServerRejectsDeletesTheSavedCookie() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        SeerrPrivacyProtocol.fail("/api/v1/auth/me", with: .status(401))
        await fixture.store.activate(for: fixture.a)
        #expect(fixture.store.user == nil)
        #expect(fixture.store.client.sessionCookie == nil)
        #expect(fixture.credentials.string(for: fixture.cookieA) == nil)
        #expect(fixture.credentials.string(for: fixture.cookieB) == "cookie-b")
    }

    @Test func aRefreshThatTimesOutKeepsTheSession() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        #expect(fixture.store.user?.name == "A")
        SeerrPrivacyProtocol.fail("/api/v1/auth/me", with: .transport(.timedOut))
        await fixture.store.refreshUser()
        #expect(fixture.store.user?.name == "A")
        #expect(fixture.store.errorMessage != nil)
        #expect(fixture.store.client.sessionCookie == "cookie-a")
        #expect(fixture.credentials.string(for: fixture.cookieA) == "cookie-a")
    }

    @Test func aRefreshTheServerRejectsDeletesTheSavedCookie() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        #expect(fixture.store.user?.name == "A")
        SeerrPrivacyProtocol.fail("/api/v1/auth/me", with: .status(401))
        await fixture.store.refreshUser()
        #expect(fixture.store.user == nil)
        #expect(fixture.store.client.sessionCookie == nil)
        #expect(fixture.credentials.string(for: fixture.cookieA) == nil)
        #expect(fixture.credentials.string(for: fixture.cookieB) == "cookie-b")
    }

    @Test func aSessionTheServerEndsIsForgottenButTheServerIsKept() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        let server = try #require(fixture.store.configuredURL)
        #expect(fixture.store.isConnected)
        SeerrPrivacyProtocol.fail("/api/v1/discover/trending", with: .status(401))
        await #expect(throws: SeerrError.unauthenticated) { _ = try await fixture.store.client.trending() }
        #expect(fixture.store.user == nil)
        #expect(!fixture.store.isConnected)
        #expect(fixture.store.client.sessionCookie == nil)
        #expect(fixture.credentials.string(for: fixture.cookieA) == nil)
        #expect(fixture.credentials.string(for: fixture.cookieB) == "cookie-b")
        #expect(fixture.store.configuredURL == server)
        #expect(fixture.store.client.serverURL == server)
        #expect(fixture.store.hasSavedServer(for: fixture.a))
    }

    @Test func aLateRejectionOfTheOldCookieLeavesANewSignInAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        SeerrPrivacyProtocol.fail("/api/v1/discover/trending", with: .status(401))
        SeerrPrivacyProtocol.hold("/api/v1/discover/trending")
        let stale = Task { _ = try await fixture.store.client.trending() }
        try await SeerrPrivacyProtocol.waitUntilHeld()
        try await fixture.store.signIn(username: "A", password: "synthetic")
        SeerrPrivacyProtocol.releaseHeld()
        await #expect(throws: SeerrError.unauthenticated) { try await stale.value }
        #expect(fixture.store.user?.name == "Late A")
        #expect(fixture.store.client.sessionCookie == "late-a")
        #expect(fixture.credentials.string(for: fixture.cookieA) == "late-a")
    }

    @Test func aLateRefreshRejectionLeavesANewSignInAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        SeerrPrivacyProtocol.fail("/api/v1/auth/me", with: .status(401))
        SeerrPrivacyProtocol.hold("/api/v1/auth/me")
        let refresh = Task { await fixture.store.refreshUser() }
        try await SeerrPrivacyProtocol.waitUntilHeld()
        try await fixture.store.signIn(username: "A", password: "synthetic")
        SeerrPrivacyProtocol.releaseHeld()
        await refresh.value
        #expect(fixture.store.user?.name == "Late A")
        #expect(fixture.store.client.sessionCookie == "late-a")
        #expect(fixture.credentials.string(for: fixture.cookieA) == "late-a")
    }

    @Test func aSnapshotsRejectionCannotEndTheNextAccountsSession() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        let outgoing = fixture.store.client.sessionSnapshot()
        await fixture.store.activate(for: fixture.b)
        SeerrPrivacyProtocol.fail("/api/v1/discover/trending", with: .status(401))
        await #expect(throws: SeerrError.unauthenticated) { _ = try await outgoing.trending() }
        #expect(fixture.store.user?.name == "B")
        #expect(fixture.store.client.sessionCookie == "cookie-b")
        #expect(fixture.credentials.string(for: fixture.cookieB) == "cookie-b")
    }

    @Test func expiriesShareTheActivationsOneAutomaticSignIn() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        await fixture.store.activate(for: fixture.a)
        let jellyfin = JellyfinClient(deviceId: "privacy", sessionConfiguration: fixture.configuration)
        jellyfin.configure(serverURL: fixture.a.serverURL)
        jellyfin.activateSession(token: "synthetic", userId: fixture.a.userId)
        SeerrPrivacyProtocol.fail("/api/v1/discover/trending", with: .status(401))
        _ = try? await fixture.store.client.trending()
        await fixture.store.signInUsingJellyfinIfNeeded(jellyfin)
        try await fixture.store.signIn(username: "A", password: "synthetic")
        _ = try? await fixture.store.client.trending()
        #expect(!fixture.store.isConnected)
        await fixture.store.signInUsingJellyfinIfNeeded(jellyfin)
        #expect(SeerrPrivacyProtocol.requests.filter { $0.url?.path == "/QuickConnect/Enabled" }.count == 1)
    }

    private final class Fixture {
        let suite = "SeerrAccountPrivacyTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let credentials = MemoryAccountCredentials()
        let configuration: URLSessionConfiguration
        let store: SeerrSessionStore
        let a = StoredAccount(serverURL: URL(string: "https://a.privacy.test")!, serverName: "A", userId: "same-user", userName: "A")
        let b = StoredAccount(serverURL: URL(string: "https://b.privacy.test")!, serverName: "B", userId: "same-user", userName: "B")
        let seerrURL = URL(string: "https://seerr.privacy.test")!
        var cookieA: String { AccountLocalData.seerrCookieKey(a, serverURL: seerrURL) }
        var cookieB: String { AccountLocalData.seerrCookieKey(b, serverURL: seerrURL) }
        init() throws {
            SeerrPrivacyProtocol.reset()
            defaults = UserDefaults(suiteName: suite)!
            configuration = .ephemeral
            configuration.protocolClasses = [SeerrPrivacyProtocol.self]
            store = SeerrSessionStore(client: SeerrClient(session: URLSession(configuration: configuration)), defaults: defaults,
                                      localData: AccountLocalData(defaults: defaults, credentials: credentials))
            defaults.set(seerrURL.absoluteString, forKey: AccountLocalData.seerrServerKey(a))
            defaults.set(seerrURL.absoluteString, forKey: AccountLocalData.seerrServerKey(b))
            try credentials.set("cookie-a", for: cookieA)
            try credentials.set("cookie-b", for: cookieB)
        }
        func cleanUp() {
            store.select(nil)
            SeerrPrivacyProtocol.releaseHeld()
            defaults.removePersistentDomain(forName: suite)
        }
    }
}

private nonisolated final class SeerrPrivacyProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var heldPath: String?
    private nonisolated(unsafe) static var held: [SeerrPrivacyProtocol] = []
    private nonisolated(unsafe) static var recorded: [URLRequest] = []
    private nonisolated(unsafe) static var failures: [String: Failure] = [:]
    enum Failure { case status(Int), transport(URLError.Code) }
    static var requests: [URLRequest] { lock.withLock { recorded } }
    static func reset() { lock.withLock { recorded = []; heldPath = nil; failures = [:] } }
    static func hold(_ path: String) { lock.withLock { heldPath = path } }
    /// Answers every later request for `path` with this failure.
    static func fail(_ path: String, with failure: Failure) { lock.withLock { failures[path] = failure } }
    static func waitUntilHeld() async throws {
        for _ in 0..<200 {
            if lock.withLock({ !held.isEmpty }) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw URLError(.timedOut)
    }
    static func releaseHeld() {
        let pending = lock.withLock { let result = held; held = []; heldPath = nil; return result }
        for item in pending { item.respond() }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let shouldHold = Self.lock.withLock {
            Self.recorded.append(request)
            if Self.heldPath == request.url?.path { Self.held.append(self); return true }
            return false
        }
        if !shouldHold { respond() }
    }
    override func stopLoading() {}
    private func respond() {
        guard let url = request.url else { return }
        switch Self.lock.withLock({ Self.failures[url.path] }) {
        case .status(let status):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        case .transport(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        case nil:
            break
        }
        var headers = ["Content-Type": "application/json"]
        let body: String
        switch url.path {
        case "/api/v1/status": body = #"{"version":"test"}"#
        case "/api/v1/settings/public": body = #"{"initialized":true,"mediaServerType":2}"#
        case "/api/v1/auth/me":
            let name = request.value(forHTTPHeaderField: "Cookie") == "connect.sid=cookie-b" ? "B" : "A"
            body = "{\"id\":7,\"username\":\"\(name)\",\"permissions\":32}"
        case "/api/v1/auth/jellyfin":
            headers["Set-Cookie"] = "connect.sid=late-a; Path=/; HttpOnly; Secure"
            body = #"{"id":8,"username":"Late A","permissions":32}"#
        case "/QuickConnect/Enabled": body = "false"
        default: body = "{}"
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
