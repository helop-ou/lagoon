#if os(iOS)
import Foundation
import Testing
@testable import Lagoon

@Suite("Download decision")
@MainActor
struct DownloadDecisionTests {
    @Test func aDownloadThatWouldFillTheDeviceIsRefused() {
        #expect(DownloadStore.Estimate(bytes: 10, freeBytes: 10).decision == .refuse)
    }

    @Test func aDownloadOverHalfTheFreeSpaceAsksFirst() {
        #expect(DownloadStore.Estimate(bytes: 6, freeBytes: 10).decision == .confirm)
    }

    @Test func aDownloadOfHalfTheFreeSpaceStarts() {
        #expect(DownloadStore.Estimate(bytes: 5, freeBytes: 10).decision == .start)
    }

    @Test func anUnknownSizeOrFreeSpaceStarts() {
        #expect(DownloadStore.Estimate(bytes: nil, freeBytes: 10).decision == .start)
        #expect(DownloadStore.Estimate(bytes: 5, freeBytes: nil).decision == .start)
    }
}

@Suite("Download prompt messages")
@MainActor
struct DownloadPromptMessageTests {
    @Test func eachStartErrorSaysWhatWentWrong() {
        let messages: [DownloadStore.StartError: String] = [
            .notSignedIn: "Sign in again to start downloads.",
            .accountChanged: "The account changed before the download could start. Try again.",
            .notPermitted: "This account isn't allowed to download from this server.",
            .noSpace: "There isn't enough free space on this device for this download.",
            .unsupportedItem: "This title can't be downloaded.",
            .redirectedOffServer: "The server's sign-in proxy sent the download to another address. Check the custom headers for this server.",
            .serverUnreachable: "Couldn't reach the server to start the download. Check the connection and try again.",
        ]
        for (error, message) in messages {
            #expect(DownloadPrompts.message(for: error) == message)
        }
    }

    @Test func anyOtherErrorAsksToTryAgain() {
        #expect(DownloadPrompts.message(for: URLError(.timedOut)) == "The download couldn't start. Try again.")
    }

    @Test func aLargeDownloadSaysItsSize() {
        let estimate = DownloadStore.Estimate(bytes: 3_000_000_000, freeBytes: 4_000_000_000)
        #expect(DownloadPrompts.largeDownloadMessage(for: estimate) == "This download is about 3 GB. Continue?")
    }

    @Test func aLargeDownloadOfUnknownSizeStillAsks() {
        let estimate = DownloadStore.Estimate(bytes: nil, freeBytes: 4_000_000_000)
        #expect(DownloadPrompts.largeDownloadMessage(for: estimate) == "This download is large. Continue?")
    }
}

/// A card's menu download, against a private store directory and a stub
/// server whose account may not download, so a start that runs fails with
/// `notPermitted` after asking the server.
@Suite("Download from a card's menu", .serialized)
@MainActor
struct MenuDownloadTests {
    private final class Owner {}

    private let owner = Owner()
    private let base = FileManager.default.temporaryDirectory
        .appending(path: "MenuDownloadTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func makeStore() -> DownloadStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [UnansweredProtocol.self]
        let store = DownloadStore(baseDirectory: base, sessionConfiguration: configuration)
        store.activate(accountID: "a", owner: ObjectIdentifier(owner))
        return store
    }

    private func makeClient(host: String) -> JellyfinClient {
        let client = JellyfinClient(
            deviceId: "menu-download-tests",
            sessionConfiguration: StubURLProtocol.configuration(),
            diagnostics: DiagnosticsHub(reportingEnabled: { false })
        )
        client.configure(serverURL: URL(string: "https://\(host)")!)
        client.activateSession(token: "token", userId: "user")
        return client
    }

    /// `item` answers the item fetch, or nil for a server error.
    private func serve(host: String, item: String? = nil) {
        StubURLProtocol.register(host: host) { request in
            let json = ["Content-Type": "application/json"]
            if request.url?.path == "/Users/Me" {
                return (200, json, Data(#"{"Id":"user","Policy":{"EnableContentDownloading":false}}"#.utf8))
            }
            guard let item else { return (500, json, Data()) }
            return (200, json, Data(item.utf8))
        }
    }

    private func paths(host: String) -> [String] {
        StubURLProtocol.requests(host: host).compactMap(\.url?.path)
    }

    private static func movieJSON(size: Int64?) -> String {
        let source = size.map { #"[{"Id":"source1","Container":"mkv","Size":\#($0)}]"# } ?? "null"
        return #"{"Id":"movie1","Name":"Movie","Type":"Movie","MediaSources":\#(source)}"#
    }

    private static func movie(size: Int64) throws -> MediaItem {
        try JellyfinClient.decoder.decode(MediaItem.self, from: Data(movieJSON(size: size).utf8))
    }

    private static func cardItem() throws -> MediaItem {
        try JellyfinClient.decoder.decode(MediaItem.self, from: Data(#"{"Id":"movie1","Name":"Movie","Type":"Movie"}"#.utf8))
    }

    private func cleanUp(host: String) {
        StubURLProtocol.unregister(host: host)
        try? FileManager.default.removeItem(at: base)
    }

    @Test func aDownloadThatWouldNotFitIsRefusedWithoutStarting() async throws {
        let host = "menu-download-refused.test"
        serve(host: host)
        defer { cleanUp(host: host) }
        let store = makeStore()

        await store.startFromMenu(try Self.movie(size: 1_000_000_000_000_000), quality: .original, client: makeClient(host: host))

        #expect(store.menuPrompts.failure == "There isn't enough free space on this device for this download.")
        #expect(store.menuPrompts.confirmation == nil)
        #expect(paths(host: host).isEmpty)
    }

    @Test func aLargeDownloadAsksFirstAndStartsOnceConfirmed() async throws {
        let host = "menu-download-large.test"
        serve(host: host)
        defer { cleanUp(host: host) }
        let store = makeStore()
        let client = makeClient(host: host)
        let free = try #require(store.freeSpace())

        await store.startFromMenu(try Self.movie(size: free / 4 * 3), quality: .original, client: client)

        let pending = try #require(store.menuPrompts.confirmation)
        #expect(pending.item.id == "movie1")
        #expect(pending.quality == .original)
        #expect(store.menuPrompts.failure == nil)
        #expect(paths(host: host).isEmpty)

        await store.menuPrompts.start(pending, in: store, client: client)

        #expect(paths(host: host) == ["/Users/Me"])
        #expect(store.menuPrompts.failure == "This account isn't allowed to download from this server.")
    }

    @Test func aStartThatFailsSaysWhy() async throws {
        let host = "menu-download-fails.test"
        serve(host: host)
        defer { cleanUp(host: host) }
        let store = makeStore()

        await store.startFromMenu(try Self.movie(size: 1_000_000), quality: .original, client: makeClient(host: host))

        #expect(paths(host: host) == ["/Users/Me"])
        #expect(store.menuPrompts.failure == "This account isn't allowed to download from this server.")
        #expect(store.menuPrompts.confirmation == nil)
    }

    @Test func aCancelledStartSaysNothing() async throws {
        let host = "menu-download-cancelled.test"
        serve(host: host)
        defer { cleanUp(host: host) }
        let store = makeStore()
        let client = makeClient(host: host)
        let item = try Self.movie(size: 1_000_000)

        let start = Task { await store.startFromMenu(item, quality: .original, client: client) }
        start.cancel()
        await start.value

        #expect(store.menuPrompts.failure == nil)
        #expect(store.menuPrompts.confirmation == nil)
    }

    @Test func aCardItemThatWillNotLoadSaysTheDownloadCouldNotStart() async throws {
        let host = "menu-download-unloaded.test"
        serve(host: host)
        defer { cleanUp(host: host) }
        let store = makeStore()

        await store.startFromMenu(try Self.cardItem(), quality: .original, client: makeClient(host: host))

        #expect(paths(host: host) == ["/Users/user/Items/movie1"])
        #expect(store.menuPrompts.failure == "The download couldn't start. Try again.")
    }

    @Test func aCardItemWithoutAFileCannotBeDownloaded() async throws {
        let host = "menu-download-fileless.test"
        serve(host: host, item: Self.movieJSON(size: nil))
        defer { cleanUp(host: host) }
        let store = makeStore()

        await store.startFromMenu(try Self.cardItem(), quality: .original, client: makeClient(host: host))

        #expect(paths(host: host) == ["/Users/user/Items/movie1"])
        #expect(store.menuPrompts.failure == "This title can't be downloaded.")
    }
}
#endif
