import Foundation
import Testing
@testable import Lagoon

/// A journey names what it needs, and the resolver finds a title with it on
/// whichever server the lane points at.
@Suite("Launch fixture resolver", .serialized)
@MainActor
struct LaunchFixtureResolverTests {
    @Test func aSubtitledTitleIsDirectPlayH264WithASubtitle() async throws {
        let library = Library(
            items: ["hevc", "transcoded", "silent", "wanted", "later"].map { Self.item($0) },
            sources: [
                "hevc": Self.source(codec: "hevc", subtitles: [false]),
                "transcoded": Self.source(directPlay: false, subtitles: [false]),
                "silent": Self.source(),
                "wanted": Self.source(subtitles: [false]),
                "later": Self.source(subtitles: [false]),
            ]
        )
        #expect(try await resolve(["debug.regressionFindSubtitled"], in: library) == "wanted")
    }

    @Test func aSubtitleFileHasToSitBesideTheVideo() async throws {
        let library = Library(
            items: ["embedded", "beside"].map { Self.item($0) },
            sources: [
                "embedded": Self.source(subtitles: [false]),
                "beside": Self.source(subtitles: [false, true]),
            ]
        )
        #expect(try await resolve(["debug.regressionFindSubtitled"], in: library) == "embedded")
        #expect(try await resolve(
            ["debug.regressionFindSubtitled", "debug.regressionRequireSubtitleFile"], in: library
        ) == "beside")
    }

    @Test func scrubPreviewsNeedChaptersAndTrickplay() async throws {
        let chapters = #""Chapters":[{"StartPositionTicks":0,"Name":"One"}]"#
        let trickplay = #""Trickplay":{"source":{"320":{"Width":320,"Height":180}}}"#
        let library = Library(
            items: ["bare", "chapters", "trickplay", "both"].map { Self.item($0) },
            sources: Dictionary(
                uniqueKeysWithValues: ["bare", "chapters", "trickplay", "both"].map { ($0, Self.source(subtitles: [false])) }
            ),
            details: [
                "chapters": "{\(chapters)}",
                "trickplay": "{\(trickplay)}",
                "both": "{\(chapters),\(trickplay)}",
            ]
        )
        #expect(try await resolve(
            ["debug.regressionFindSubtitled", "debug.regressionRequireScrubPreviews"], in: library
        ) == "both")
    }

    /// `missing:` skips the journey and `error:` fails it.
    @Test func aLibraryWithoutSubtitlesIsMissingTheFixture() async throws {
        let silent = Library(items: [Self.item("silent")], sources: ["silent": Self.source()])
        #expect(try await resolve(["debug.regressionFindSubtitled"], in: silent)
            == "missing:direct-play H.264 subtitled item")
        #expect(try await resolve(["debug.regressionFindSubtitled"], in: Library(failsScan: true))
            == "error:subtitled library scan failed")
    }

    @Test func aSkippableEpisodeComesFromAnySeries() async throws {
        let episodes = [
            Self.item("plain", series: "a", season: 1, number: 1),
            Self.item("credits", series: "a", season: 1, number: 2),
            Self.item("intro", series: "b", season: 1, number: 1),
        ]
        let library = Library(
            items: episodes,
            segments: ["credits": Self.segment("Outro", start: 1_200), "intro": Self.segment("Intro", start: 40)]
        )
        #expect(try await resolve(["debug.regressionFindSkippableEpisode"], in: library) == "intro")
        #expect(try await resolve(["debug.regressionFindSkippableEpisode"], in: Library(items: episodes))
            == "missing:skippable episode")
        #expect(try await resolve(["debug.regressionFindSkippableEpisode"], in: Library(failsScan: true))
            == "error:skippable library scan failed")
    }

    /// A handoff starts the successor at zero, so an intro half a minute in
    /// puts no skip pill up when it starts.
    @Test func theSuccessorHasToOpenOnASkippableSegment() async throws {
        let ids = ["one", "two", "three", "four"]
        let episodes = ids.enumerated().map { Self.item($1, series: "s", season: 1, number: $0 + 1) }
        let sources = Dictionary(uniqueKeysWithValues: ids.map { ($0, Self.source()) })
        let library = Library(
            items: episodes,
            sources: sources,
            segments: [
                "two": Self.segment("Intro", start: 30),
                "three": Self.segment("Outro", start: 0),
                "four": Self.segment("Intro", start: 0),
            ]
        )
        let flags = ["debug.regressionFindEpisodeWithSuccessor", "debug.regressionRequireSkippableSuccessor"]
        #expect(try await resolve(flags, in: library) == "three")
        #expect(try await resolve(["debug.regressionFindEpisodeWithSuccessor"], in: library) == "one")
        #expect(try await resolve(flags, in: Library(items: episodes, sources: sources))
            == "missing:episode before a skippable opening")
    }

    /// The first series the server lists that has a second episode, and its
    /// earliest episode whatever order they arrived in.
    @Test func aHandoffStartsOnTheEarliestEpisodeOfTheFirstSeries() async throws {
        let library = Library(
            items: [
                Self.item("lone", series: "a", season: 1, number: 1),
                Self.item("b-2x01", series: "b", season: 2, number: 1),
                Self.item("b-1x02", series: "b", season: 1, number: 2),
                Self.item("b-1x01", series: "b", season: 1, number: 1),
                Self.item("c-1x01", series: "c", season: 1, number: 1),
                Self.item("c-1x02", series: "c", season: 1, number: 2),
            ],
            sources: Dictionary(uniqueKeysWithValues: ["lone", "b-2x01", "b-1x02", "b-1x01", "c-1x01", "c-1x02"].map {
                ($0, Self.source())
            })
        )
        #expect(try await resolve(["debug.regressionFindEpisodeWithSuccessor"], in: library) == "b-1x01")
    }

    @Test func nothingIsResolvedOutsideARegressionRun() async throws {
        let library = Library(items: [Self.item("wanted")], sources: ["wanted": Self.source(subtitles: [false])])
        #expect(try await resolve(["debug.regressionFindSubtitled"], in: library, regressionRun: false) == "notRequested")
    }

    // MARK: - Stub server

    /// What the stub server holds, as the JSON Jellyfin would send.
    private nonisolated struct Library {
        var items: [String] = []
        /// Item id to its one media source.
        var sources: [String: String] = [:]
        var segments: [String: String] = [:]
        /// Item id to the item's own record, where chapters and trickplay live.
        var details: [String: String] = [:]
        var failsScan = false
    }

    private static func item(_ id: String, series: String? = nil, season: Int? = nil, number: Int? = nil) -> String {
        var fields = [#""Id":"\#(id)""#, #""Name":"\#(id)""#, #""Type":"\#(series == nil ? "Movie" : "Episode")""#]
        if let series { fields.append(#""SeriesId":"\#(series)""#) }
        if let season { fields.append(#""ParentIndexNumber":\#(season)"#) }
        if let number { fields.append(#""IndexNumber":\#(number)"#) }
        return "{\(fields.joined(separator: ","))}"
    }

    /// One subtitle stream per entry of `subtitles`: true for a file beside
    /// the video.
    private static func source(codec: String = "h264", directPlay: Bool = true, subtitles: [Bool] = []) -> String {
        var streams = [#"{"Type":"Video","Codec":"\#(codec)","Index":0}"#, #"{"Type":"Audio","Codec":"aac","Index":1}"#]
        for (offset, isExternal) in subtitles.enumerated() {
            streams.append(#"{"Type":"Subtitle","Codec":"subrip","Index":\#(offset + 2),"IsExternal":\#(isExternal)}"#)
        }
        return #"{"Id":"source","SupportsDirectPlay":\#(directPlay),"MediaStreams":[\#(streams.joined(separator: ","))]}"#
    }

    /// Thirty seconds long, from `start` seconds.
    private static func segment(_ type: String, start: Int64) -> String {
        #"{"Id":"\#(type)-\#(start)","Type":"\#(type)","StartTicks":\#(start * 10_000_000),"EndTicks":\#((start + 30) * 10_000_000)}"#
    }

    /// The resolved item's id, or the probe a journey would read.
    private func resolve(
        _ flags: [String],
        in library: Library,
        regressionRun: Bool = true,
        function: String = #function
    ) async throws -> String {
        let host = "fixture-resolver-\(abs(function.hashValue)).test"
        StubURLProtocol.register(host: host) { request in
            let path = request.url?.path ?? ""
            let id = request.url?.lastPathComponent ?? ""
            func json(_ body: String) -> (Int, [String: String], Data) {
                (200, ["Content-Type": "application/json"], Data(body.utf8))
            }
            if path.hasSuffix("/PlaybackInfo") {
                let item = request.url?.deletingLastPathComponent().lastPathComponent ?? ""
                return json(#"{"MediaSources":[\#(library.sources[item] ?? "")]}"#)
            }
            if path.contains("/MediaSegments/") {
                return json(#"{"Items":[\#(library.segments[id] ?? "")]}"#)
            }
            if path.hasSuffix("/Items") {
                guard !library.failsScan else { return (500, [:], Data()) }
                return json(#"{"Items":[\#(library.items.joined(separator: ","))]}"#)
            }
            if path.contains("/Items/") {
                return json(library.details[id] ?? "{}")
            }
            return (404, [:], Data())
        }
        defer { StubURLProtocol.unregister(host: host) }
        let suite = "fixture-resolver-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(regressionRun, forKey: "debug.playerRegression")
        defaults.set("fixture", forKey: "debug.benchSearchTerm")
        for flag in flags { defaults.set(true, forKey: flag) }
        let client = StubURLProtocol.makeJellyfinClient(host: host, deviceId: "fixture-resolver-tests")
        switch await LaunchFixtureResolver(client: client, defaults: defaults).resolve() {
        case .resolved(let item, _, _): return item.id
        case .unresolved(let probe): return probe
        case .notRequested: return "notRequested"
        }
    }
}
