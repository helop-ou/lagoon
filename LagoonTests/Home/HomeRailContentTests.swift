import Foundation
import Testing
@testable import Lagoon

@Suite("Home rail content", .serialized)
@MainActor
struct HomeRailContentTests {
    @Test func nextUpRequestsUnstartedEpisodesAndRejectsProgressDefensively() async throws {
        let client = makeClient()
        HomeRailURLProtocol.set(nextUp: #"""
        {"Items":[
            {"Id":"ready","Type":"Episode","UserData":{"PlaybackPositionTicks":0,"PlayedPercentage":0,"Played":false}},
            {"Id":"started","Type":"Episode","UserData":{"PlaybackPositionTicks":1}},
            {"Id":"percentage-only","Type":"Episode","UserData":{"PlayedPercentage":0.1}},
            {"Id":"finished","Type":"Episode","UserData":{"Played":true}},
            {"Id":"no-user-data","Type":"Episode"}
        ]}
        """#)

        let items = try await client.nextUp(limit: 7)

        #expect(items.map(\.id) == ["ready", "no-user-data"])
        let url = try #require(HomeRailURLProtocol.urls.first)
        #expect(url.path == "/Shows/NextUp")
        #expect(query(url, "UserId") == "user")
        #expect(query(url, "Limit") == "7")
        #expect(query(url, "EnableResumable") == "false")
        #expect(query(url, "EnableRewatching") == "false")
    }

    @Test func continueWatchingAndSeriesPlayStillResume() async throws {
        let client = makeClient()
        let started = #"{"Items":[{"Id":"started","Type":"Episode","UserData":{"PlaybackPositionTicks":100}}]}"#
        HomeRailURLProtocol.set(nextUp: started, resume: started)

        #expect(try await client.resumeItems().map(\.id) == ["started"])
        #expect(try await client.nextUpEpisode(seriesId: "show")?.id == "started")
        let url = try #require(HomeRailURLProtocol.urls.last)
        #expect(query(url, "seriesId") == "show")
        #expect(query(url, "EnableResumable") == "true")
    }

    @Test func latestShowsResolveRealParentsOnceAndKeepFirstAdditionOrder() async throws {
        let client = makeClient()
        HomeRailURLProtocol.set(latest: #"""
        [
            {"Id":"a-episode","Type":"Episode","SeriesId":"a","ImageTags":{"Primary":"episode-still"}},
            {"Id":"b-episode","Type":"Episode","SeriesId":"b"},
            {"Id":"c-season","Type":"Season","SeriesId":"c"},
            {"Id":"a-episode-2","Type":"Episode","SeriesId":"a"},
            {"Id":"b","Type":"Series","Name":"Show B"},
            {"Id":"b","Type":"Series","Name":"Duplicate B"}
        ]
        """#, parents: #"""
        {"Items":[
            {"Id":"c","Type":"Series","Name":"Show C"},
            {"Id":"a","Type":"Series","Name":"Show A","Overview":"Series overview","ImageTags":{"Thumb":"series-thumb"},"BackdropImageTags":["series-backdrop"]},
            {"Id":"a","Type":"Series","Name":"Duplicate A"},
            {"Id":"unrelated","Type":"Series"}
        ]}
        """#)

        let shows = try await client.latestSeries(parentId: "shows", limit: 9)

        #expect(shows.map(\.id) == ["a", "b", "c"])
        #expect(shows.allSatisfy { $0.type == .series })
        #expect(shows.first?.name == "Show A")
        #expect(shows.first?.overview == "Series overview")
        #expect(shows.first?.imageTags == ["Thumb": "series-thumb"])
        #expect(shows.first?.backdropImageTags == ["series-backdrop"])
        #expect(shows[1].name == "Show B")
        #expect(HomeRailURLProtocol.urls.count == 2)
        let latestURL = try #require(HomeRailURLProtocol.urls.first)
        #expect(query(latestURL, "ParentId") == "shows")
        #expect(query(latestURL, "Limit") == "9")
        #expect(query(latestURL, "IncludeItemTypes") == nil)
        let lookup = try #require(HomeRailURLProtocol.urls.last)
        #expect(lookup.path == "/Users/user/Items")
        #expect(query(lookup, "Ids") == "a,c")
        #expect(query(lookup, "IncludeItemTypes") == "Series")
        #expect(query(lookup, "Limit") == "2")
        #expect(query(lookup, "Fields") == JellyfinClient.defaultFields)
    }

    @Test func missingOrInvalidParentsNeverFallBackToEpisodeCards() async throws {
        let client = makeClient()
        HomeRailURLProtocol.set(latest: #"""
        [
            {"Id":"orphan","Type":"Episode"},
            {"Id":"empty-parent","Type":"Episode","SeriesId":""},
            {"Id":"removed-episode","Type":"Episode","SeriesId":"removed"},
            {"Id":"invalid-episode","Type":"Episode","SeriesId":"invalid"},
            {"Id":"movie","Type":"Movie"},
            {"Id":"valid","Type":"Series"}
        ]
        """#, parents: #"{"Items":[{"Id":"invalid","Type":"Episode"}]}"#)

        #expect(try await client.latestSeries(parentId: "shows").map(\.id) == ["valid"])
    }

    @Test(arguments: ["[]", #"[{"Id":"show","Type":"Series"},{"Id":"show","Type":"Series"}]"#])
    func emptyOrAlreadyGroupedResultsNeedNoParentRequest(latest: String) async throws {
        let client = makeClient()
        HomeRailURLProtocol.set(latest: latest)

        let shows = try await client.latestSeries(parentId: "shows")

        #expect(shows.map(\.id) == (latest == "[]" ? [] : ["show"]))
        #expect(HomeRailURLProtocol.urls.count == 1)
    }

    @Test func homeNormalizesOnLoadAndRefreshAndRetainsTheRailOnLookupFailure() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(latest: #"[{"Id":"episode","Type":"Episode","SeriesId":"show"}]"#,
                                parents: #"{"Items":[{"Id":"show","Type":"Series","Name":"Original"}]}"#)

        await model.load(client: client, accountID: "account")
        #expect(model.latestRails.first?.items.first?.type == .series)
        #expect(model.latestRails.first?.items.first?.name == "Original")
        // The same fixture in a movie library is deliberately not normalized.
        #expect(model.latestRails.last?.items.first?.id == "episode")

        HomeRailURLProtocol.set(parents: #"{"Items":[{"Id":"show","Type":"Series","Name":"Refreshed"}]}"#)
        await model.refreshServerContent(client: client, homeSectionPreferences: HomeSectionPreferenceValues())
        #expect(model.latestRails.first?.items.first?.name == "Refreshed")

        HomeRailURLProtocol.set(parentStatus: 503)
        await model.refreshServerContent(client: client, homeSectionPreferences: HomeSectionPreferenceValues())
        #expect(model.latestRails.first?.items.first?.name == "Refreshed")

        HomeRailURLProtocol.set(parents: #"{"Items":[]}"#, parentStatus: 200)
        await model.refreshServerContent(client: client, homeSectionPreferences: HomeSectionPreferenceValues())
        for task in model.discoveryTasks { await task.value }
        #expect(model.latestRails.first?.items.isEmpty == true)
    }

    @Test func aLoadSupersededByAnAccountSwitchPublishesNothing() async {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(resume: #"{"Items":[{"Id":"first","Type":"Movie"}]}"#)
        HomeRailURLProtocol.hold("latest")
        defer { HomeRailURLProtocol.release() }

        let stale = Task { await model.load(client: client, accountID: "first") }
        while !HomeRailURLProtocol.hasPending { await Task.yield() }
        // Keep the first load parked so its results land after the second's.
        HomeRailURLProtocol.hold("none")
        HomeRailURLProtocol.set(resume: #"{"Items":[{"Id":"second","Type":"Movie"}]}"#)
        await model.load(client: client, accountID: "second")
        #expect(model.resume.map(\.id) == ["second"])

        HomeRailURLProtocol.release()
        await stale.value

        #expect(model.resume.map(\.id) == ["second"])
        #expect(!model.isLoading)
        #expect(model.errorMessage == nil)
        for task in model.discoveryTasks { await task.value }
    }

    @Test(arguments: ["latest", "parents"])
    func switchingAccountsCannotMixLatestAndParentRecords(heldStage: String) async throws {
        let client = makeClient()
        HomeRailURLProtocol.set(latest: #"[{"Id":"episode","Type":"Episode","SeriesId":"show"}]"#,
                                parents: #"{"Items":[{"Id":"show","Type":"Series"}]}"#)
        HomeRailURLProtocol.hold(heldStage)
        let request = Task { try await client.latestSeries(parentId: "shows") }
        while !HomeRailURLProtocol.hasPending { await Task.yield() }
        client.activateSession(token: "different-token", userId: "different-user")
        HomeRailURLProtocol.release()

        do {
            _ = try await request.value
            Issue.record("Obsolete account results must be discarded")
        } catch is CancellationError {
            #expect(HomeRailURLProtocol.urls.count == (heldStage == "latest" ? 1 : 2))
        }
        #expect(HomeRailURLProtocol.urls.allSatisfy { $0.path.hasPrefix("/Users/user/") })
    }

    @Test func cancelledLatestDoesNotStartNetworkWork() async {
        let client = makeClient()
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await client.latestSeries(parentId: "shows")
        }
        do {
            _ = try await request.value
            Issue.record("Cancelled work must not return a rail")
        } catch is CancellationError {
            #expect(HomeRailURLProtocol.urls.isEmpty)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func slowTopTenScanDoesNotDelayNativeCuratedShelves() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(discoveryItems: #"""
        [
            {"Id":"a","Type":"Movie","ProviderIds":{"Tmdb":"1"}},
            {"Id":"b","Type":"Movie","ProviderIds":{"Tmdb":"2"}},
            {"Id":"c","Type":"Movie","ProviderIds":{"Tmdb":"3"}},
            {"Id":"d","Type":"Movie","ProviderIds":{"Tmdb":"4"}}
        ]
        """#)
        HomeRailURLProtocol.hold("topTen")
        defer { HomeRailURLProtocol.release() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HomeRailURLProtocol.self]
        let seerr = SeerrClient(session: URLSession(configuration: configuration))
        seerr.configure(serverURL: try #require(URL(string: "https://home-rails.test")))
        seerr.setSessionCookie("fixture")

        await model.load(client: client, accountID: "account", seerr: seerr)
        let deadline = ContinuousClock.now + .seconds(5)
        while (!HomeRailURLProtocol.hasPending
                || model.curatedRails[HomeCuratedRows.ID.highlyRated] == nil),
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(HomeRailURLProtocol.hasPending)
        #expect(!model.isLoading)
        #expect(model.curatedRails[HomeCuratedRows.ID.highlyRated]?.items.count == 4)
        #expect(model.curatedRails[HomeCuratedRows.ID.topMovies] == nil)

        HomeRailURLProtocol.release()
        await model.refreshServerContent(client: client, homeSectionPreferences: .init(), seerr: seerr)
        for task in model.discoveryTasks { await task.value }
        #expect(model.curatedRails[HomeCuratedRows.ID.topMovies]?.items.map(\.id) == ["d", "c", "b", "a"])
        #expect(model.curatedRails[HomeCuratedRows.ID.topShows] == nil)
    }

    @Test func aTopTenScanForASeerrSessionThatEndedPublishesNothing() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(discoveryItems: Self.matchableMovies)
        HomeRailURLProtocol.hold("topTen")
        defer { HomeRailURLProtocol.release() }
        let seerr = try makeSeerr()

        await model.load(client: client, accountID: "account", seerr: seerr)
        let discovery = model.discoveryTasks
        while !HomeRailURLProtocol.hasPending { await Task.yield() }
        // Signed out of Seerr while the library scan was still running.
        seerr.clear()
        HomeRailURLProtocol.release()
        for task in discovery { await task.value }

        #expect(model.curatedRails[HomeCuratedRows.ID.highlyRated]?.items.count == 4)
        #expect(model.curatedRails[HomeCuratedRows.ID.topMovies] == nil)
    }

    @Test func switchingAccountsClearsEveryShelfEvenWhenTheNewLoadFails() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            discoveryItems: Self.matchableMovies,
            collections: #"[{"Id":"box","Type":"BoxSet","Name":"Box","ChildCount":2,"BackdropImageTags":["b"]}]"#,
            genres: #"[{"Id":"drama","Name":"Drama"}]"#
        )
        await model.load(client: client, accountID: "first")
        for task in model.discoveryTasks { await task.value }
        #expect(!model.curatedRails.isEmpty)
        #expect(model.collections.map(\.id) == ["box"])
        #expect(!model.movieGenreShelf.isEmpty)
        #expect(!model.heroItems.isEmpty)

        HomeRailURLProtocol.set(viewsStatus: 500)
        await model.load(client: client, accountID: "second")

        #expect(model.errorMessage != nil)
        #expect(model.curatedRails.isEmpty)
        #expect(model.collections.isEmpty)
        #expect(model.movieGenreShelf.isEmpty)
        #expect(model.showGenreShelf.isEmpty)
        #expect(model.heroItems.isEmpty)
    }

    @Test(arguments: ["collections", "section"])
    func discoveryStillLoadingForTheLastAccountNeverReachesTheNextOne(heldStage: String) async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            collections: #"[{"Id":"box","Type":"BoxSet","Name":"Box","ChildCount":2,"BackdropImageTags":["b"]}]"#,
            homeSections: #"[{"Section":"MyList"}]"#,
            homeSectionItems: #"[{"Id":"listed","Type":"Movie"}]"#
        )
        HomeRailURLProtocol.hold(heldStage)
        defer { HomeRailURLProtocol.release() }

        await model.load(client: client, accountID: "first")
        let stale = model.discoveryTasks
        try await Polling.untilMainActor(timeout: .seconds(5)) { HomeRailURLProtocol.hasPending }
        try #require(HomeRailURLProtocol.hasPending)
        HomeRailURLProtocol.set(viewsStatus: 500)
        await model.load(client: client, accountID: "second")
        HomeRailURLProtocol.release()
        for task in stale { await task.value }

        #expect(model.collections.isEmpty)
        #expect(model.pluginRails.isEmpty)
    }

    @Test(arguments: ["catalogue", "section"])
    func aSlowPluginDoesNotHoldUpHome(heldStage: String) async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            resume: #"{"Items":[{"Id":"ready","Type":"Movie","Overview":"A","BackdropImageTags":["a"]}]}"#,
            homeSections: #"[{"Section":"MyList"}]"#,
            homeSectionItems: #"[{"Id":"listed","Type":"Movie","Overview":"B","BackdropImageTags":["b"]}]"#
        )
        HomeRailURLProtocol.hold(heldStage)
        defer { HomeRailURLProtocol.release() }

        let load = Task { await model.load(client: client, accountID: "account") }
        try await Polling.untilMainActor(timeout: .seconds(5)) { HomeRailURLProtocol.hasPending }
        try #require(HomeRailURLProtocol.hasPending)
        #expect(!model.isLoading)
        #expect(model.resume.map(\.id) == ["ready"])
        #expect(model.heroItems.map(\.id) == ["ready"])
        #expect(model.pluginRails.isEmpty)

        HomeRailURLProtocol.release()
        await load.value
        for task in model.discoveryTasks { await task.value }
        #expect(model.pluginRails.first?.items.map(\.id) == ["listed"])
        #expect(model.heroItems.map(\.id) == ["ready"])
    }

    @Test func pluginRailsAreFiledUnderTheSectionHomeDrawsThemFor() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            homeSections: #"[{"Section":"MyList","DisplayText":"My List"}]"#,
            homeSectionItems: #"[{"Id":"listed","Type":"Movie"}]"#
        )

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        #expect(model.pluginRails.map(\.title) == ["My List"])
        #expect(model.pluginRails.map(\.pluginSection) == ["MyList"])
    }

    @Test func aPluginRefreshCannotOverwriteANewerArrangement() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            homeSections: #"[{"Section":"MyList"}]"#,
            homeSectionItems: #"[{"Id":"listed","Type":"Movie"}]"#
        )
        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }
        try #require(model.pluginRails.count == 1)

        HomeRailURLProtocol.hold("section")
        defer { HomeRailURLProtocol.release() }
        HomeRailURLProtocol.set(resume: #"{"Items":[{"Id":"fresh","Type":"Movie"}]}"#)
        await model.refreshServerContent(client: client, homeSectionPreferences: .init())
        try await Polling.untilMainActor(timeout: .seconds(5)) { HomeRailURLProtocol.hasPending }
        try #require(HomeRailURLProtocol.hasPending)
        #expect(model.resume.first?.id == "fresh")
        #expect(model.pluginRails.count == 1)

        let hidden = HomeSectionPreferenceValues(layout: [.init(id: "MyList", isEnabled: false)])
        await model.refreshPluginRails(client: client, preferences: hidden)
        HomeRailURLProtocol.release()
        for task in model.discoveryTasks { await task.value }
        #expect(model.pluginRails.isEmpty)
    }

    @Test func aPluginDeadlineKeepsTheLastGoodRows() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            homeSections: #"[{"Section":"MyList"}]"#,
            homeSectionItems: #"[{"Id":"listed","Type":"Movie"}]"#
        )
        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }
        try #require(model.pluginRails.count == 1)

        HomeRailURLProtocol.hold("section")
        defer { HomeRailURLProtocol.release() }
        await model.refreshPluginRails(client: client, preferences: .init(), timeout: .milliseconds(100))
        #expect(model.pluginRails.first?.items.map(\.id) == ["listed"])
    }

    @Test func pluginTitlesAreFoundInSeerrOnceForTheirPageAndBackdrop() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            homeSections: #"[{"Section":"DiscoverMovies","DisplayText":"Discover Movies"}]"#,
            homeSectionItems: #"""
            [
                {"Name":"Listed","Id":"0","SourceType":"movie","ProviderIds":{"Jellyseerr":"4","JellyseerrPoster":"/p"}},
                {"Name":"Unlisted","Id":"0","SourceType":"movie","ProviderIds":{"Jellyseerr":"99","JellyseerrPoster":"/p"}},
                {"Name":"Law & Order: Special Victims Unit","Id":"r1","Type":"Episode","ProviderIds":{"SonarrEpisodeId":"7","SonarrPoster":"/p"}},
                {"Name":"Verity","Id":"r2","Type":"Movie","ProductionYear":2026,"ProviderIds":{"RadarrMovieId":"973","RadarrPoster":"/p"}},
                {"Name":"Nowhere","Id":"r3","Type":"Movie","ProviderIds":{"RadarrMovieId":"974","RadarrPoster":"/p"}}
            ]
            """#
        )
        HomeRailURLProtocol.setSeerrSearch([
            "Law & Order: Special Victims Unit": #"[{"id":1,"mediaType":"movie","title":"Law & Order: Special Victims Unit"},{"id":2734,"mediaType":"tv","name":"Law & Order: Special Victims Unit","backdropPath":"/svu.jpg"}]"#,
            "Verity": #"[{"id":748763,"mediaType":"movie","title":"Verity","releaseDate":"2020-01-01"},{"id":1283515,"mediaType":"movie","title":"Verity","releaseDate":"2026-10-02"}]"#,
        ])
        let seerr = try makeSeerr()
        await model.load(client: client, accountID: "account", seerr: seerr)
        for task in model.discoveryTasks { await task.value }

        await model.matchExternalTitles(seerr: seerr)

        let found = model.externalSeerrTitles.mapValues { "\($0.mediaType.rawValue):\($0.id):\($0.backdropPath ?? "")" }
        #expect(found == [
            "Jellyseerr:movie:4": "movie:4:/list-4.jpg",
            "Jellyseerr:movie:99": "movie:99:/details-99.jpg",
            "Sonarr:7": "tv:2734:/svu.jpg",
            "Radarr:973": "movie:1283515:",
        ])
        let lookups = { HomeRailURLProtocol.urls.filter { $0.path == "/api/v1/search" || $0.path.hasPrefix("/api/v1/movie/") } }
        #expect(lookups().count == 4)

        await model.matchExternalTitles(seerr: seerr)

        #expect(lookups().count == 4)
    }

    /// The live catalogue repeats a genre and has three `Starring` instances.
    @Test func everyInstanceOfASectionFetchesWithItsOwnDataAndDrawsItsOwnRail() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.set(
            homeSections: #"""
            [
                {"Section":"Starring","DisplayText":"Starring Mark Hamill","AdditionalData":"hamill"},
                {"Section":"Genre","DisplayText":"Drama Movies","AdditionalData":"Drama"},
                {"Section":"Starring","DisplayText":"Starring Marlene Forte","AdditionalData":"forte"},
                {"Section":"Genre","DisplayText":"Drama Movies","AdditionalData":"Drama"},
                {"Section":"RecentlyAddedInLibrary","DisplayText":"Recently Added in Shows","AdditionalData":"shows"}
            ]
            """#,
            homeSectionItems: #"[{"Id":"listed","Type":"Movie"}]"#
        )

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        #expect(model.pluginRails.map(\.title) == [
            "Starring Mark Hamill", "Starring Marlene Forte", "Drama Movies",
        ])
        #expect(model.pluginRails.map(\.pluginSection) == ["Starring", "Starring", "Genre"])
        #expect(Set(model.pluginRails.map(\.id)).count == 3)
        let fetched = HomeRailURLProtocol.urls
            .filter { $0.path.hasPrefix("/HomeScreen/Section/") }
            .map { "\($0.lastPathComponent)|\(query($0, "additionalData") ?? "")" }
        #expect(fetched.sorted() == ["Genre|Drama", "Starring|forte", "Starring|hamill"])
    }

    /// Shapes as a live server returned them.
    @Test func pluginTitlesFromSonarrRadarrAndSeerrStayOutOfTheLibraryRail() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        let seerrMovie = #"{"Name":"Matchbox","Id":"00000000000000000000000000000000","SourceType":"movie","PremiereDate":"2026-10-05T00:00:00.0000000Z","Type":"AggregateFolder","ProviderIds":{"Jellyseerr":"1148365","JellyseerrRoot":"https://seerr.example","JellyseerrPoster":"/HomeScreen/CachedImage/m"}}"#
        HomeRailURLProtocol.set(
            homeSections: #"[{"Section":"Upcoming","DisplayText":"Upcoming"}]"#,
            homeSectionItems: #"""
            [
                {"Name":"90 Day","Id":"8ef3fd1c2ae647449e086e02448d210c","Type":"Episode","ParentIndexNumber":2,"IndexNumber":3,"ProviderIds":{"SonarrSeriesId":"226","SonarrEpisodeId":"21295","FormattedDate":"1 Day - 2026/10/20","SonarrPoster":"/HomeScreen/CachedImage/s"}},
                {"Name":"Verity","Id":"eec0cbad6c1c469188509f2065671ad7","Type":"Movie","ProviderIds":{"RadarrMovieId":"973","FormattedDate":"1 Week - 2026/10/27","RadarrPoster":"https://image.example/v.jpg"}},
                \#(seerrMovie),
                \#(seerrMovie),
                {"Name":"Matchbox","Id":"00000000000000000000000000000000","SourceType":"tv","PremiereDate":"1970-01-01T00:00:00.0000000Z","ProviderIds":{"Jellyseerr":"1148365","JellyseerrPoster":"/HomeScreen/CachedImage/t"}}
            ]
            """#
        )

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        let rail = try #require(model.pluginRails.first)
        #expect(rail.items.isEmpty)
        #expect(rail.externalItems.map(\.id) == [
            "Sonarr:21295", "Radarr:973", "Jellyseerr:movie:1148365", "Jellyseerr:tv:1148365",
        ])
        #expect(rail.externalItems.map(\.subtitle) == [
            "S2 E3 · 1 Day - 2026/10/20", "1 Week - 2026/10/27", "2026", nil,
        ])
        #expect(rail.externalItems.map(\.posterPath) == [
            "/HomeScreen/CachedImage/s", "https://image.example/v.jpg",
            "/HomeScreen/CachedImage/m", "/HomeScreen/CachedImage/t",
        ])
        #expect(rail.externalItems.map(\.seerrType) == [.tv, .movie, .movie, .tv])
        #expect(rail.externalItems.last?.seerrID == 1148365)
        #expect(rail.externalItems.map(\.seerrAddress) == [nil, nil, "https://seerr.example", nil])
        #expect(model.heroItems.isEmpty)
        #expect(client.serverRelativeURL("/HomeScreen/CachedImage/s")?.absoluteString
            == "https://home-rails.test/HomeScreen/CachedImage/s")
    }

    @Test func theTopTenScanAdvancesByWhatTheServerReturnsAndStopsAtItsTotal() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        // A server that caps every page at three, whatever Limit asked for.
        HomeRailURLProtocol.setTopTenLibrary(Self.topTenLibrary(7), pageCap: 3, reportsTotal: true)

        await model.load(client: client, accountID: "account", seerr: try makeSeerr())
        for task in model.discoveryTasks { await task.value }

        #expect(topTenStartIndexes() == [0, 3, 6])
        #expect(model.curatedRails[HomeCuratedRows.ID.topMovies]?.items.map(\.id) == ["4", "3", "2", "1"])
    }

    @Test func theTopTenScanStopsAtAShortPageWhenTheServerGivesNoTotal() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setTopTenLibrary(Self.topTenLibrary(7), pageCap: 3, reportsTotal: false)

        await model.load(client: client, accountID: "account", seerr: try makeSeerr())
        for task in model.discoveryTasks { await task.value }

        #expect(topTenStartIndexes() == [0])
    }

    @Test(arguments: [(2, [1, 2]), (5, [1, 2, 3])])
    func seerrDiscoveryFollowsItsPagesButNoFurtherThanThree(totalPages: Int, expected: [Int]) async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setSeerrTotalPages(totalPages)

        await model.load(client: client, accountID: "account", seerr: try makeSeerr())
        for task in model.discoveryTasks { await task.value }

        let pages = HomeRailURLProtocol.urls
            .filter { $0.path == "/api/v1/discover/movies" }
            .compactMap { HomeRailURLProtocol.query($0, "page").flatMap(Int.init) }
        #expect(pages == expected)
    }

    @Test func becauseYouWatchedPassesOverASeedWithTooFewSimilarTitles() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setWatchHistory(
            played: #"[{"Id":"thin","Type":"Movie","Name":"Thin"},{"Id":"rich","Type":"Movie","Name":"Rich"}]"#,
            similarCounts: ["thin": HomeCuratedRows.minimumItems - 1, "rich": HomeCuratedRows.minimumItems]
        )

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        let rail = try #require(model.curatedRails[HomeCuratedRows.ID.becauseYouWatched])
        #expect(rail.title == "Because You Watched Rich")
        #expect(rail.items.count == HomeCuratedRows.minimumItems)
    }

    // MARK: Watched titles kept

    @Test func recentlyAddedMoviesComeNewestFirstWithNoWatchedFilter() async throws {
        let client = makeClient()
        HomeRailURLProtocol.setRecentlyAdded(
            movies: #"[{"Id":"new","Type":"Movie","UserData":{"Played":true}},{"Id":"older","Type":"Movie"}]"#
        )

        let movies = try await client.recentlyAdded(parentId: "movies", limit: 9)

        #expect(movies.map(\.id) == ["new", "older"])
        #expect(HomeRailURLProtocol.urls.count == 1)
        let url = try #require(HomeRailURLProtocol.urls.first)
        #expect(url.path == "/Users/user/Items")
        #expect(query(url, "ParentId") == "movies")
        #expect(query(url, "IncludeItemTypes") == "Movie")
        #expect(query(url, "SortBy") == "DateCreated,SortName")
        #expect(query(url, "SortOrder") == "Descending")
        #expect(query(url, "Limit") == "9")
        #expect(query(url, "Filters") == nil)
    }

    @Test func recentlyAddedShowsAreTheSeriesOfTheNewestEpisodesInThatOrder() async throws {
        let client = makeClient()
        HomeRailURLProtocol.setRecentlyAdded(episodes: [
            Self.episode("b1", of: "b"), Self.episode("a1", of: "a"),
            Self.episode("b2", of: "b"), Self.episode("c1", of: "c"),
        ])
        HomeRailURLProtocol.set(parents: #"""
        {"Items":[{"Id":"a","Type":"Series"},{"Id":"c","Type":"Series"},{"Id":"b","Type":"Series","UserData":{"Played":true}}]}
        """#)

        let shows = try await client.recentlyAddedSeries(parentId: "shows", limit: 9)

        #expect(shows.map(\.id) == ["b", "a", "c"])
        #expect(HomeRailURLProtocol.urls.count == 2)
        let episodes = try #require(HomeRailURLProtocol.urls.first)
        #expect(episodes.path == "/Users/user/Items")
        #expect(query(episodes, "ParentId") == "shows")
        #expect(query(episodes, "IncludeItemTypes") == "Episode")
        #expect(query(episodes, "SortBy") == "DateCreated")
        #expect(query(episodes, "SortOrder") == "Descending")
        #expect(query(episodes, "Filters") == nil)
        // Only their series ids are read.
        #expect(query(episodes, "EnableUserData") == "false")
        #expect(query(HomeRailURLProtocol.urls[1], "Ids") == "b,a,c")
    }

    /// One show's new season can fill a whole page of episodes.
    @Test func recentlyAddedShowsReadOnUntilEnoughSeriesTurnUp() async throws {
        let client = makeClient()
        let season = (0..<200).map { Self.episode("x\($0)", of: "x") }
        HomeRailURLProtocol.setRecentlyAdded(
            episodes: season + [Self.episode("y1", of: "y"), Self.episode("z1", of: "z")]
        )
        HomeRailURLProtocol.set(parents: #"""
        {"Items":[{"Id":"x","Type":"Series"},{"Id":"y","Type":"Series"},{"Id":"z","Type":"Series"}]}
        """#)

        #expect(try await client.recentlyAddedSeries(parentId: "shows", limit: 1).map(\.id) == ["x"])
        #expect(HomeRailURLProtocol.urls.compactMap { query($0, "StartIndex") } == ["0"])

        #expect(try await client.recentlyAddedSeries(parentId: "shows", limit: 2).map(\.id) == ["x", "y"])
        #expect(HomeRailURLProtocol.urls.compactMap { query($0, "StartIndex") } == ["0", "0", "200"])
        #expect(query(try #require(HomeRailURLProtocol.urls.last), "Ids") == "x,y")
    }

    @Test func byDefaultHomeAsksLatestAndItsChosenRowsLeaveWatchedTitlesOut() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setWatchHistory(played: Self.dramaWatched, similarCounts: [:])

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        #expect(HomeRailURLProtocol.urls.filter { $0.path.hasSuffix("/Latest") }.count == 2)
        #expect(!HomeRailURLProtocol.urls.contains { query($0, "SortBy") == "DateCreated,SortName" })
        #expect(curatedFilters() == [
            "genre": "IsUnplayed", "binge": "IsUnplayed", "surprise": "IsUnplayed",
            "haventSeen": "IsUnplayed", "haventStarted": "IsUnplayed",
        ])
    }

    /// The two rows named for unwatched titles keep their filter.
    @Test func withWatchedTitlesKeptHomeNeverAsksLatestAndOnlyTheRowsNamedForItFilter() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setRecentlyAdded(
            movies: #"[{"Id":"seen","Type":"Movie","UserData":{"Played":true}}]"#,
            episodes: [Self.episode("e", of: "show")]
        )
        HomeRailURLProtocol.set(parents: #"{"Items":[{"Id":"show","Type":"Series"}]}"#)
        HomeRailURLProtocol.setWatchHistory(played: Self.dramaWatched, similarCounts: [:])

        await model.load(
            client: client,
            accountID: "account",
            homeSectionPreferences: HomeSectionPreferenceValues(showsWatched: true)
        )
        for task in model.discoveryTasks { await task.value }

        #expect(model.latestRails.map { $0.items.map(\.id) } == [["show"], ["seen"]])
        #expect(!HomeRailURLProtocol.urls.contains { $0.path.hasSuffix("/Latest") })
        #expect(curatedFilters() == ["haventSeen": "IsUnplayed", "haventStarted": "IsUnplayed"])
        #expect(Set(curatedRows()) == ["genre", "binge", "surprise", "haventSeen", "haventStarted"])
    }

    @Test func changingTheChoiceRefetchesRecentlyAddedAndTheCuratedRowsOnly() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }
        let before = HomeRailURLProtocol.urls.count
        HomeRailURLProtocol.setRecentlyAdded(movies: #"[{"Id":"seen","Type":"Movie","UserData":{"Played":true}}]"#)

        await model.refreshWatchedRows(
            client: client,
            homeSectionPreferences: HomeSectionPreferenceValues(showsWatched: true)
        )

        let requests = Array(HomeRailURLProtocol.urls.dropFirst(before))
        #expect(model.latestRails.last?.items.map(\.id) == ["seen"])
        #expect(!requests.contains { $0.path.hasSuffix("/Latest") })
        #expect(requests.contains { query($0, "SeriesStatus") == "Ended" && query($0, "Filters") == nil })
        #expect(!requests.contains { ["/Shows/NextUp", "/Users/user/Items/Resume", "/Genres"].contains($0.path) })
    }

    // MARK: Series You Haven't Started

    /// The server's unplayed filter keeps a series until its last episode is
    /// watched.
    @Test func seriesYouHaventStartedLeavesOutASeriesWithAnEpisodeWatched() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setUnfinishedSeries([
            Self.series("new"), Self.series("begun", watched: 1.4), Self.series("untouched", watched: 0),
            Self.series("halfway", watched: 50), Self.series("older"), Self.series("marked", played: true),
            Self.series("oldest"),
        ])

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        let rail = try #require(model.curatedRails[HomeCuratedRows.ID.unstartedSeries])
        #expect(rail.title == "Series You Haven't Started")
        #expect(rail.items.map(\.id) == ["new", "untouched", "older", "oldest"])
        // A short page is the end of the list.
        #expect(unfinishedSeriesStartIndexes() == [0])
    }

    @Test func seriesYouHaventStartedReadsOnUntilTheRowIsFull() async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setUnfinishedSeries(
            (0..<16).map { Self.series("begun\($0)", watched: 10) } + (0..<40).map { Self.series("new\($0)") }
        )

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        let rail = try #require(model.curatedRails[HomeCuratedRows.ID.unstartedSeries])
        #expect(rail.items.map(\.id) == (0..<16).map { "new\($0)" })
        #expect(unfinishedSeriesStartIndexes() == [0, 16])
    }

    /// Too few to look deliberate, however far it reads.
    @Test(arguments: [0, HomeCuratedRows.minimumItems - 1])
    func seriesYouHaventStartedGivesUpAfterItsPagesAndHidesAThinRow(unstarted: Int) async throws {
        let client = makeClient()
        let model = HomeViewModel()
        HomeRailURLProtocol.setUnfinishedSeries(
            (0..<unstarted).map { Self.series("new\($0)") } + (0..<200).map { Self.series("begun\($0)", watched: 10) }
        )

        await model.load(client: client, accountID: "account")
        for task in model.discoveryTasks { await task.value }

        #expect(model.curatedRails[HomeCuratedRows.ID.unstartedSeries] == nil)
        #expect(unfinishedSeriesStartIndexes() == (0..<HomeCuratedRows.unstartedSeriesPages).map { $0 * 16 })
    }

    private static func series(_ id: String, watched percentage: Double? = nil, played: Bool = false) -> String {
        let progress = percentage.map { #""PlayedPercentage":\#($0),"# } ?? ""
        return #"{"Id":"\#(id)","Type":"Series","UserData":{\#(progress)"Played":\#(played)}}"#
    }

    private func unfinishedSeriesStartIndexes() -> [Int] {
        HomeRailURLProtocol.urls
            .filter { curatedRow($0) == "haventStarted" }
            .compactMap { query($0, "StartIndex").flatMap(Int.init) }
    }

    private static let dramaWatched = #"[{"Id":"played","Type":"Movie","Name":"Played","Genres":["Drama"]}]"#

    private static func episode(_ id: String, of series: String) -> String {
        #"{"Id":"\#(id)","Type":"Episode","SeriesId":"\#(series)"}"#
    }

    /// The curated rows Home asked for, by what tells their requests apart.
    private func curatedRows() -> [String] {
        HomeRailURLProtocol.urls.compactMap(curatedRow)
    }

    /// The watched filter each curated row was asked with, if any.
    private func curatedFilters() -> [String: String] {
        var filters: [String: String] = [:]
        for url in HomeRailURLProtocol.urls {
            guard let row = curatedRow(url), let filter = query(url, "Filters") else { continue }
            filters[row] = filter
        }
        return filters
    }

    private func curatedRow(_ url: URL) -> String? {
        guard url.path == "/Users/user/Items", query(url, "Limit") == "16", query(url, "ParentId") == nil else {
            return nil
        }
        if query(url, "Genres") != nil { return "genre" }
        if query(url, "SeriesStatus") == "Ended" { return "binge" }
        if query(url, "SortBy") == "Random" { return "surprise" }
        if query(url, "MinCommunityRating") != nil { return "haventSeen" }
        if query(url, "IncludeItemTypes") == "Series", query(url, "SortBy") == "DateCreated" { return "haventStarted" }
        return nil
    }

    private static func topTenLibrary(_ count: Int) -> [String] {
        (1...count).map { #"{"Id":"\#($0)","Type":"Movie","ProviderIds":{"Tmdb":"\#($0)"}}"# }
    }

    private func topTenStartIndexes() -> [Int] {
        HomeRailURLProtocol.urls
            .filter { HomeRailURLProtocol.query($0, "Fields")?.hasPrefix("ProviderIds,") == true }
            .compactMap { HomeRailURLProtocol.query($0, "StartIndex").flatMap(Int.init) }
    }

    /// Four movies the Top 10 stub's TMDB ids match, eligible for the hero,
    /// with a genre for the genre shelf.
    private static let matchableMovies = #"""
    [
        {"Id":"a","Type":"Movie","Overview":"A","Genres":["Drama"],"BackdropImageTags":["a"],"ProviderIds":{"Tmdb":"1"}},
        {"Id":"b","Type":"Movie","Overview":"B","Genres":["Drama"],"BackdropImageTags":["b"],"ProviderIds":{"Tmdb":"2"}},
        {"Id":"c","Type":"Movie","Overview":"C","Genres":["Drama"],"BackdropImageTags":["c"],"ProviderIds":{"Tmdb":"3"}},
        {"Id":"d","Type":"Movie","Overview":"D","Genres":["Drama"],"BackdropImageTags":["d"],"ProviderIds":{"Tmdb":"4"}}
    ]
    """#

    private func makeSeerr() throws -> SeerrClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HomeRailURLProtocol.self]
        let seerr = SeerrClient(session: URLSession(configuration: configuration))
        seerr.configure(serverURL: try #require(URL(string: "https://home-rails.test")))
        seerr.setSessionCookie("fixture")
        return seerr
    }

    private func makeClient() -> JellyfinClient {
        HomeRailURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HomeRailURLProtocol.self]
        let client = JellyfinClient(deviceId: "home-rail-tests", sessionConfiguration: configuration)
        client.configure(serverURL: URL(string: "https://home-rails.test")!)
        client.activateSession(token: "token", userId: "user")
        return client
    }

    private func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }
}

private nonisolated final class HomeRailURLProtocol: URLProtocol, @unchecked Sendable {
    private struct State {
        var urls: [URL] = []
        var latest = "[]"
        var parents = #"{"Items":[]}"#
        var nextUp = #"{"Items":[]}"#
        var resume = #"{"Items":[]}"#
        var parentStatus = 200
        var discoveryItems = "[]"
        var viewsStatus = 200
        var collections = "[]"
        var genres = "[]"
        var homeSections = "[]"
        var homeSectionItems = "[]"
        /// When set, the Top 10 scan pages through these, at most
        /// `topTenPageCap` at a time, as a server capping `Limit` would.
        var topTenLibrary: [String]?
        var topTenPageCap = 500
        var topTenReportsTotal = true
        var played = "[]"
        var recentMovies = "[]"
        var recentEpisodes: [String] = []
        /// When set, what the server's unplayed filter lets through for
        /// Series You Haven't Started, a page at a time.
        var unfinishedSeries: [String]?
        var similarCounts: [String: Int] = [:]
        var seerrTotalPages = 1
        var seerrSearch: [String: String] = [:]
        var heldStage: String?
        var pending: [HomeRailURLProtocol] = []
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var state = State()

    static var urls: [URL] { lock.withLock { state.urls } }
    static var hasPending: Bool { lock.withLock { !state.pending.isEmpty } }

    static func reset() { lock.withLock { state = State() } }

    static func set(latest: String? = nil, parents: String? = nil, nextUp: String? = nil,
                    resume: String? = nil, parentStatus: Int? = nil, discoveryItems: String? = nil,
                    viewsStatus: Int? = nil, collections: String? = nil, genres: String? = nil,
                    homeSections: String? = nil, homeSectionItems: String? = nil) {
        lock.withLock {
            if let viewsStatus { state.viewsStatus = viewsStatus }
            if let collections { state.collections = collections }
            if let genres { state.genres = genres }
            if let homeSections { state.homeSections = homeSections }
            if let homeSectionItems { state.homeSectionItems = homeSectionItems }
            if let latest { state.latest = latest }
            if let parents { state.parents = parents }
            if let nextUp { state.nextUp = nextUp }
            if let resume { state.resume = resume }
            if let parentStatus { state.parentStatus = parentStatus }
            if let discoveryItems { state.discoveryItems = discoveryItems }
        }
    }

    static func setTopTenLibrary(_ items: [String], pageCap: Int, reportsTotal: Bool) {
        lock.withLock {
            state.topTenLibrary = items
            state.topTenPageCap = pageCap
            state.topTenReportsTotal = reportsTotal
        }
    }

    static func setWatchHistory(played: String, similarCounts: [String: Int]) {
        lock.withLock {
            state.played = played
            state.similarCounts = similarCounts
        }
    }

    static func setRecentlyAdded(movies: String? = nil, episodes: [String]? = nil) {
        lock.withLock {
            if let movies { state.recentMovies = movies }
            if let episodes { state.recentEpisodes = episodes }
        }
    }

    static func setUnfinishedSeries(_ series: [String]) {
        lock.withLock { state.unfinishedSeries = series }
    }

    static func setSeerrSearch(_ results: [String: String]) {
        lock.withLock { state.seerrSearch = results }
    }

    static func setSeerrTotalPages(_ pages: Int) {
        lock.withLock { state.seerrTotalPages = pages }
    }

    static func hold(_ stage: String) { lock.withLock { state.heldStage = stage } }

    static func release() {
        let pending = lock.withLock {
            let pending = state.pending
            state.pending = []
            state.heldStage = nil
            return pending
        }
        for request in pending { request.respond() }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "home-rails.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let held = Self.lock.withLock {
            Self.state.urls.append(url)
            let stage = Self.stage(of: url)
            if stage == Self.state.heldStage {
                Self.state.pending.append(self)
                return true
            }
            return false
        }
        if !held { respond() }
    }

    private static func stage(of url: URL) -> String {
        if url.path == "/HomeScreen/Sections" { return "catalogue" }
        if url.path.hasPrefix("/HomeScreen/Section/") { return "section" }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if query.contains(where: { $0.name == "Fields" && $0.value?.hasPrefix("ProviderIds,") == true }) {
            return "topTen"
        }
        if query.contains(where: { $0.name == "IncludeItemTypes" && $0.value == "BoxSet" }) {
            return "collections"
        }
        return url.path.hasSuffix("/Latest") ? "latest" : "parents"
    }

    static func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    /// Called with the lock held.
    private static func topTenPage(of library: [String], at url: URL) -> String {
        let start = min(Int(query(url, "StartIndex") ?? "0") ?? 0, library.count)
        let limit = min(Int(query(url, "Limit") ?? "") ?? library.count, state.topTenPageCap)
        let page = library[start..<min(start + limit, library.count)]
        let total = state.topTenReportsTotal ? #","TotalRecordCount":\#(library.count)"# : ""
        return #"{"Items":[\#(page.joined(separator: ","))]\#(total)}"#
    }

    private func respond() {
        guard let url = request.url else { return }
        let (body, status) = Self.lock.withLock { () -> (String, Int) in
            switch url.path {
            case "/Users/user/Views":
                return (#"{"Items":[{"Id":"shows","Type":"CollectionFolder","CollectionType":"tvshows"},{"Id":"movies","Type":"CollectionFolder","CollectionType":"movies"}]}"#, Self.state.viewsStatus)
            case "/Genres": return (#"{"Items":\#(Self.state.genres)}"#, 200)
            case "/HomeScreen/Sections": return (#"{"Items":\#(Self.state.homeSections)}"#, 200)
            case let path where path.hasPrefix("/HomeScreen/Section/"):
                return (#"{"Items":\#(Self.state.homeSectionItems)}"#, 200)
            case "/Users/user/Items/Latest": return (Self.state.latest, 200)
            case "/Shows/NextUp": return (Self.state.nextUp, 200)
            case "/Users/user/Items/Resume": return (Self.state.resume, 200)
            case "/Users/user/Items":
                if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "Ids" }) == true {
                    return (Self.state.parents, Self.state.parentStatus)
                }
                if Self.stage(of: url) == "collections" {
                    return (#"{"Items":\#(Self.state.collections)}"#, 200)
                }
                if Self.stage(of: url) == "topTen", let library = Self.state.topTenLibrary {
                    return (Self.topTenPage(of: library, at: url), 200)
                }
                if Self.query(url, "SortBy") == "DatePlayed" {
                    return (#"{"Items":\#(Self.state.played)}"#, 200)
                }
                if Self.query(url, "IncludeItemTypes") == "Episode", Self.query(url, "SortBy") == "DateCreated" {
                    let start = min(Int(Self.query(url, "StartIndex") ?? "0") ?? 0, Self.state.recentEpisodes.count)
                    let limit = Int(Self.query(url, "Limit") ?? "") ?? Self.state.recentEpisodes.count
                    let page = Self.state.recentEpisodes[start..<min(start + limit, Self.state.recentEpisodes.count)]
                    return (#"{"Items":[\#(page.joined(separator: ","))]}"#, 200)
                }
                if Self.query(url, "IncludeItemTypes") == "Series", Self.query(url, "SortBy") == "DateCreated",
                   let series = Self.state.unfinishedSeries {
                    let start = min(Int(Self.query(url, "StartIndex") ?? "0") ?? 0, series.count)
                    let limit = Int(Self.query(url, "Limit") ?? "") ?? series.count
                    return (#"{"Items":[\#(series[start..<min(start + limit, series.count)].joined(separator: ","))]}"#, 200)
                }
                if Self.query(url, "SortBy") == "DateCreated,SortName" {
                    return (#"{"Items":\#(Self.state.recentMovies)}"#, 200)
                }
                return (#"{"Items":\#(Self.state.discoveryItems)}"#, 200)
            case let path where path.hasPrefix("/Items/") && path.hasSuffix("/Similar"):
                let seed = path.split(separator: "/")[1]
                let count = Self.state.similarCounts[String(seed)] ?? 0
                let items = (0..<count).map { #"{"Id":"\#(seed)-similar-\#($0)","Type":"Movie"}"# }
                return (#"{"Items":[\#(items.joined(separator: ","))]}"#, 200)
            case "/api/v1/discover/trending", "/api/v1/discover/movies", "/api/v1/discover/tv":
                return (#"{"page":1,"totalPages":\#(Self.state.seerrTotalPages),"totalResults":4,"results":[{"id":4,"mediaType":"movie","backdropPath":"/list-4.jpg"},{"id":3,"mediaType":"movie"},{"id":2,"mediaType":"movie"},{"id":1,"mediaType":"movie"}]}"#, 200)
            case "/api/v1/search":
                let results = Self.state.seerrSearch[Self.query(url, "query") ?? ""] ?? "[]"
                return (#"{"page":1,"totalPages":1,"results":\#(results)}"#, 200)
            case let path where path.hasPrefix("/api/v1/movie/") || path.hasPrefix("/api/v1/tv/"):
                return (#"{"id":\#(url.lastPathComponent),"backdropPath":"/details-\#(url.lastPathComponent).jpg"}"#, 200)
            default: return (#"{"Items":[]}"#, 200)
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.lock.withLock { Self.state.pending.removeAll { $0 === self } }
    }
}
