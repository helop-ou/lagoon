import SwiftUI
import Testing
@testable import Lagoon

/// A request page's actions: the one that leads sits where a title page puts
/// Play, the rest beside or under it, and a viewer's own Cancel never leads.
/// Pages without artwork, so nothing reaches the network.
@Suite("Seerr request detail snapshots", .serialized)
@MainActor
struct SeerrRequestDetailSnapshotTests {
    private static let host = "seerr.request.snapshot.test"
    private static let seerrURL = URL(string: "https://\(host)")!
    private static let jellyfinURL = URL(string: "https://jellyfin.request.snapshot.test")!

    private nonisolated static let media = #"{"id":1,"tmdbId":603,"mediaType":"movie","status":2}"#
    private nonisolated static let alex = #"{"id":7,"username":"alex","permissions":32}"#
    private nonisolated static let viewer = #"{"id":9,"username":"Viewer","permissions":32}"#
    private nonisolated static let moderator = #"{"id":1,"username":"Moderator","permissions":16}"#

    private nonisolated static let requests: [Int: String] = [
        42: #"{"id":42,"status":1,"type":"movie","media":\#(media),"requestedBy":\#(alex)}"#,
        43: #"""
        {"id":43,"status":2,"type":"movie","requestedBy":\#(alex),
         "media":{"id":1,"tmdbId":603,"mediaType":"movie","status":3,
                  "downloadStatus":[{"size":100,"sizeLeft":40,"status":"downloading","title":"The Matrix"}]}}
        """#,
        44: #"{"id":44,"status":1,"type":"movie","media":\#(media),"requestedBy":\#(viewer)}"#,
    ]

    #if os(tvOS)
    private static let sizes = [("", CGSize(width: 1920, height: 1080))]
    #else
    private static let sizes = [("-phone", CGSize(width: 402, height: 874)), ("-wide", CGSize(width: 669, height: 951))]
    #endif

    @Test func aPendingRequestLeadsWithApprove() async throws {
        try await verify(request: 42, as: Self.moderator, named: "pending-moderator")
    }

    @Test func aDownloadLeadsWithItsProgress() async throws {
        try await verify(request: 43, as: Self.moderator, named: "downloading")
    }

    @Test func aViewersOwnPendingRequestHasOnlyCancel() async throws {
        try await verify(request: 44, as: Self.viewer, named: "pending-own")
    }

    private func verify(request id: Int, as user: String, named name: String) async throws {
        let suite = "seerr-request-snapshot-tests-\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        let session = SessionStore(
            defaults: defaults, credentials: MemoryAccountCredentials(), stores: .isolated(defaults: defaults)
        )
        session.client.configure(serverURL: Self.jellyfinURL)
        session.client.activateSession(token: "token", userId: "user")
        let seerr = try await signedInSeerr(as: user, defaults: defaults)

        let json = try #require(Self.requests[id])
        let request = try JSONDecoder().decode(SeerrMediaRequest.self, from: Data(json.utf8))
        let model = SeerrRequestDetailModel(request: request)
        await model.load(client: seerr.client, jellyfin: session.client)
        try #require(model.details != nil)
        for (suffix, size) in Self.sizes {
            var page = AnyView(
                SeerrRequestDetailView(model: model)
                    .environment(session)
                    .environment(seerr)
            )
            #if os(iOS)
            let horizontal: UserInterfaceSizeClass = suffix == "-wide" ? .regular : .compact
            page = AnyView(page.environment(\.horizontalSizeClass, horizontal).environment(\.verticalSizeClass, .regular))
            #endif
            try await Snapshot.verify(page, named: name + suffix, size: size)
        }
    }

    private func signedInSeerr(as user: String, defaults: UserDefaults) async throws -> SeerrSessionStore {
        StubURLProtocol.register(host: Self.host) { request in
            let path = request.url?.path ?? ""
            let body: String = switch path {
            case "/api/v1/status": #"{"version":"test"}"#
            case "/api/v1/settings/public": #"{"initialized":true,"mediaServerType":2}"#
            case "/api/v1/auth/me": user
            case "/api/v1/movie/603":
                #"{"id":603,"title":"The Matrix","releaseDate":"1999-03-31","runtime":136,"overview":"A computer hacker learns the truth about his reality."}"#
            case "/api/v1/service/radarr": "[]"
            default:
                Int(path.split(separator: "/").last ?? "").flatMap { Self.requests[$0] } ?? "{}"
            }
            return (200, ["Content-Type": "application/json"], Data(body.utf8))
        }
        let credentials = MemoryAccountCredentials()
        let account = StoredAccount(serverURL: Self.jellyfinURL, serverName: "Fixture", userId: "user", userName: "Viewer")
        defaults.set(Self.seerrURL.absoluteString, forKey: AccountLocalData.seerrServerKey(account))
        try credentials.set("cookie", for: AccountLocalData.seerrCookieKey(account, serverURL: Self.seerrURL))
        let store = SeerrSessionStore(
            client: SeerrClient(session: URLSession(configuration: StubURLProtocol.configuration())),
            defaults: defaults,
            localData: AccountLocalData(defaults: defaults, credentials: credentials)
        )
        store.select(account)
        for _ in 0..<200 where store.user == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(store.user != nil)
        return store
    }
}
