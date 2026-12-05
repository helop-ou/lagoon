import Foundation
import LagoonEngine

/// The launch flags are in `docs/reference/regression-lane.md`. Not
/// `#if DEBUG`, because the frame-loss bench runs in Release builds.
struct LaunchFixtureResolver {
    let client: JellyfinClient
    var defaults: UserDefaults = .standard

    enum Outcome {
        case notRequested
        /// `probe` is the `player.regression.resolution` value, `missing:…` or `error:…`.
        case unresolved(probe: String)
        /// `replaysLifecycle`: the title the lifecycle replay benchmark replays.
        case resolved(MediaItem, startFromBeginning: Bool, replaysLifecycle: Bool)
    }

    var isRequested: Bool { benchTerm != nil }

    func resolve() async -> Outcome {
        guard let term = benchTerm else { return .notRequested }
        if regressionRun {
            if flag("debug.regressionFindVC1InSeries"), let requestedSeries {
                return await findVC1Episode(inSeries: requestedSeries)
            }
            if flag("debug.regressionFindEpisodeWithSuccessor") {
                return await findEpisodeWithSuccessor()
            }
            if flag("debug.regressionFindDirectStream") {
                return await findDirectStream()
            }
            if flag("debug.regressionFindPlayable") {
                return await findPlayable()
            }
            if flag("debug.regressionFindMultiAudioH264") {
                return await findMultiAudioH264()
            }
            if flag("debug.regressionFindSubtitled") {
                return await findSubtitled()
            }
            if flag("debug.regressionFindSkippableEpisode") {
                return await findSkippableEpisode()
            }
        }
        return await findExactTitle(term)
    }

    private var regressionRun: Bool { flag("debug.playerRegression") }

    private func flag(_ key: String) -> Bool {
        defaults.bool(forKey: key)
    }

    private var benchTerm: String? {
        guard flag("debug.frameLossBench") || regressionRun,
              let term = defaults.string(forKey: "debug.benchSearchTerm")?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !term.isEmpty else { return nil }
        return term
    }

    private var requestedSeries: String? {
        guard let name = defaults.string(forKey: "debug.regressionSeriesName")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }

    private func findVC1Episode(inSeries requestedSeries: String) async -> Outcome {
        // Keep "no such series" (`missing:`, skips the journey) apart
        // from "request failed" (`error:`, fails it), or a server without
        // the fixture reads as a broken player.
        let episodes: [MediaItem]
        switch await episodesInSeries(named: requestedSeries) {
        case .resolved(let found):
            episodes = found
        case .seriesSearchFailed:
            print("RegressionResolve failed VC-1 series search=\"\(requestedSeries)\"")
            return .unresolved(probe: "error:VC-1 series search failed")
        case .seriesNotFound:
            print("RegressionResolve no VC-1 series named \"\(requestedSeries)\"")
            return .unresolved(probe: "missing:series \(requestedSeries)")
        case .episodeListFailed:
            print("RegressionResolve failed VC-1 episode list for \"\(requestedSeries)\"")
            return .unresolved(probe: "error:VC-1 episode list failed")
        }
        for episode in episodes {
            guard let info = try? await client.playbackInfo(itemId: episode.id),
                  let source = info.mediaSources.first,
                  (source.mediaStreams ?? []).contains(where: {
                      $0.isVideo && ["vc1", "vc-1"].contains($0.codec?.lowercased() ?? "")
                  }) else { continue }
            print("RegressionResolve VC-1 series=\"\(requestedSeries)\" title=\"\(episode.name ?? "?")\" id=\(episode.id)")
            return .resolved(episode, startFromBeginning: true, replaysLifecycle: true)
        }
        print("RegressionResolve no VC-1 episode series=\"\(requestedSeries)\"")
        return .unresolved(probe: "missing:VC-1 episode")
    }

    private func findEpisodeWithSuccessor() async -> Outcome {
        let episodeItems: [MediaItem]
        if let requestedSeries {
            guard case .resolved(let episodes) = await episodesInSeries(named: requestedSeries) else {
                print("RegressionResolve failed handoff series=\"\(requestedSeries)\"")
                return .unresolved(probe: "missing:requested handoff series")
            }
            episodeItems = episodes
        } else {
            guard let page = try? await client.items(
                includeTypes: [.episode],
                sortBy: "SeriesSortName,ParentIndexNumber,IndexNumber",
                limit: 100
            ) else {
                print("RegressionResolve failed episode handoff library scan")
                return .unresolved(probe: "error:episode handoff library scan failed")
            }
            episodeItems = page.items
        }
        // Grouped locally: calling `episodeAfter` per item trips the XCTest
        // watchdog on the demo server. In the order the server listed them,
        // so the same library resolves to the same episode every run.
        var grouped: [[MediaItem]] = []
        var positions: [String: Int] = [:]
        for episode in episodeItems {
            guard let seriesId = episode.seriesId else { continue }
            if let position = positions[seriesId] {
                grouped[position].append(episode)
            } else {
                positions[seriesId] = grouped.count
                grouped.append([episode])
            }
        }
        let series = grouped.map { $0.sorted(by: Self.airsBefore) }.filter { $0.count > 1 }
        let requireDirectH264 = flag("debug.regressionRequireDirectH264Successor")
        let requireSkippableSuccessor = flag("debug.regressionRequireSkippableSuccessor")
        // Any episode can be the one before a skippable opening. Otherwise
        // a series offers its earliest.
        let pairs = requireSkippableSuccessor
            ? series.flatMap { Array(zip($0, $0.dropFirst())) }
            : series.map { ($0[0], $0[1]) }
        for (episode, successor) in pairs.prefix(20) {
            if requireSkippableSuccessor {
                let segments = await client.mediaSegments(itemId: successor.id)
                guard segments.contains(where: Self.opensTheEpisode) else { continue }
            }
            guard let info = try? await client.playbackInfo(itemId: episode.id),
                  let source = info.mediaSources.first,
                  source.videoStream != nil else {
                continue
            }
            if requireDirectH264 {
                let isDirectH264 = source.supportsDirectPlay == true
                    && (source.mediaStreams ?? []).contains {
                        $0.isVideo && $0.codec?.lowercased() == "h264"
                    }
                guard isDirectH264 else { continue }
            }
            print("RegressionResolve handoff title=\"\(episode.name ?? "?")\" id=\(episode.id)")
            return .resolved(episode, startFromBeginning: true, replaysLifecycle: true)
        }
        print("RegressionResolve no playable episode with a successor (skippable=\(requireSkippableSuccessor))")
        return .unresolved(
            probe: requireSkippableSuccessor
                ? "missing:episode before a skippable opening"
                : "missing:playable episode with successor"
        )
    }

    private static func airsBefore(_ lhs: MediaItem, _ rhs: MediaItem) -> Bool {
        let lhsSeason = lhs.parentIndexNumber ?? Int.max
        let rhsSeason = rhs.parentIndexNumber ?? Int.max
        if lhsSeason != rhsSeason { return lhsSeason < rhsSeason }
        return (lhs.indexNumber ?? Int.max) < (rhs.indexNumber ?? Int.max)
    }

    /// A handoff starts the successor at zero, so only a segment there
    /// puts the skip pill up at once.
    private static func opensTheEpisode(_ segment: MediaSegment) -> Bool {
        segment.kind.isSkippable && segment.start <= 1
    }

    private func findDirectStream() async -> Outcome {
        guard let page = try? await client.items(
            includeTypes: [.movie, .episode],
            limit: 100
        ) else {
            print("RegressionResolve failed direct-stream library scan")
            return .unresolved(probe: "error:direct-stream library scan failed")
        }
        for item in page.items {
            guard let info = try? await client.playbackInfo(itemId: item.id),
                  let source = info.mediaSources.first,
                  source.supportsDirectPlay != true,
                  source.supportsDirectStream == true,
                  source.videoStream != nil else {
                continue
            }
            print("RegressionResolve direct-stream title=\"\(item.name ?? "?")\" id=\(item.id)")
            return .resolved(item, startFromBeginning: true, replaysLifecycle: true)
        }
        print("RegressionResolve no direct-stream item")
        return .unresolved(probe: "missing:direct-stream item")
    }

    private func findPlayable() async -> Outcome {
        guard let page = try? await client.items(
            includeTypes: [.movie, .episode],
            limit: 100
        ) else {
            print("RegressionResolve failed playable library scan")
            return .unresolved(probe: "error:playable library scan failed")
        }
        // Journeys that need direct play ask for it, so a server whose
        // first title transcodes yields a skip, not a timeout.
        let requireDirectPlay = flag("debug.regressionRequireDirectPlay")
        let requireAudio = flag("debug.regressionRequireAudio")
        for item in page.items {
            guard let info = try? await client.playbackInfo(itemId: item.id),
                  let source = info.mediaSources.first,
                  source.videoStream != nil,
                  !requireDirectPlay || source.supportsDirectPlay == true,
                  !requireAudio || !source.audioStreams.isEmpty else {
                continue
            }
            print("RegressionResolve playable title=\"\(item.name ?? "?")\" id=\(item.id)")
            return .resolved(item, startFromBeginning: true, replaysLifecycle: true)
        }
        print("RegressionResolve no playable item (directPlay=\(requireDirectPlay), audio=\(requireAudio))")
        return .unresolved(probe: requireDirectPlay ? "missing:direct-play playable item" : "missing:playable item")
    }

    private func findMultiAudioH264() async -> Outcome {
        guard let page = try? await client.items(
            includeTypes: [.movie, .episode],
            limit: 100
        ) else {
            print("RegressionResolve failed multi-audio library scan")
            return .unresolved(probe: "error:multi-audio library scan failed")
        }
        // Direct play keeps every embedded audio stream. Asking the
        // server avoids hard-coding a private-library title.
        for item in page.items {
            guard let info = try? await client.playbackInfo(itemId: item.id),
                  let source = info.mediaSources.first(where: { $0.supportsDirectPlay == true }) else {
                continue
            }
            let streams = source.mediaStreams ?? []
            let isH264 = streams.contains {
                $0.isVideo && $0.codec?.lowercased() == "h264"
            }
            let audioCount = streams.count { $0.isAudio }
            if isH264, audioCount > 1 {
                print("RegressionResolve multi-audio title=\"\(item.name ?? "?")\" id=\(item.id)")
                return .resolved(item, startFromBeginning: true, replaysLifecycle: false)
            }
        }
        print("RegressionResolve no direct-play H.264 multi-audio item")
        return .unresolved(probe: "missing:direct-play H.264 multi-audio item")
    }

    private func findSubtitled() async -> Outcome {
        guard let page = try? await client.items(
            includeTypes: [.movie, .episode],
            limit: 100
        ) else {
            print("RegressionResolve failed subtitled library scan")
            return .unresolved(probe: "error:subtitled library scan failed")
        }
        let requireFile = flag("debug.regressionRequireSubtitleFile")
        let requireScrubPreviews = flag("debug.regressionRequireScrubPreviews")
        // Direct-play H.264 plays in the simulator without a transcode, and
        // lists every subtitle in the file and beside it.
        for item in page.items {
            guard let info = try? await client.playbackInfo(itemId: item.id),
                  let source = info.mediaSources.first(where: { $0.supportsDirectPlay == true }) else {
                continue
            }
            let streams = source.mediaStreams ?? []
            guard streams.contains(where: { $0.isVideo && $0.codec?.lowercased() == "h264" }),
                  streams.contains(where: { $0.isSubtitle && (!requireFile || $0.isExternal == true) }) else {
                continue
            }
            if requireScrubPreviews {
                let extras = await client.playbackExtras(itemId: item.id)
                guard !extras.chapters.isEmpty, !extras.trickplay.isEmpty else { continue }
            }
            print("RegressionResolve subtitled title=\"\(item.name ?? "?")\" id=\(item.id)")
            return .resolved(item, startFromBeginning: true, replaysLifecycle: false)
        }
        print("RegressionResolve no subtitled item (file=\(requireFile), scrubPreviews=\(requireScrubPreviews))")
        return .unresolved(probe: "missing:direct-play H.264 subtitled item")
    }

    private func findSkippableEpisode() async -> Outcome {
        let episodes: [MediaItem]
        if let requestedSeries {
            guard case .resolved(let found) = await episodesInSeries(named: requestedSeries) else {
                print("RegressionResolve failed series=\"\(requestedSeries)\"")
                return .unresolved(probe: "missing:requested skippable series")
            }
            episodes = found
        } else {
            guard let page = try? await client.items(
                includeTypes: [.episode],
                sortBy: "SeriesSortName,ParentIndexNumber,IndexNumber",
                limit: 100
            ) else {
                print("RegressionResolve failed skippable library scan")
                return .unresolved(probe: "error:skippable library scan failed")
            }
            episodes = page.items
        }
        for episode in episodes {
            let segments = await client.mediaSegments(itemId: episode.id)
            if segments.contains(where: { $0.kind.isSkippable }) {
                print("RegressionResolve skippable title=\"\(episode.name ?? "?")\" id=\(episode.id)")
                return .resolved(episode, startFromBeginning: true, replaysLifecycle: false)
            }
        }
        print("RegressionResolve no skippable episode")
        return .unresolved(probe: "missing:skippable episode")
    }

    private func findExactTitle(_ term: String) async -> Outcome {
        guard let page = try? await client.items(
            includeTypes: regressionRun ? [.movie, .episode] : [.movie],
            searchTerm: term,
            limit: regressionRun ? 100 : 20
        ) else {
            print("BenchResolve failed term=\"\(term)\"")
            return .unresolved(probe: "error:item lookup failed")
        }
        let requestedYear = defaults.integer(forKey: "debug.benchProductionYear")
        let candidates = page.items.filter { item in
            item.name?.compare(term, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                && (requestedSeries.map {
                    item.seriesName?.compare($0, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                } ?? true)
        }
        let item = candidates.first(where: { requestedYear <= 0 || $0.productionYear == requestedYear })
            ?? candidates.first
        guard let item else {
            print("BenchResolve no exact match term=\"\(term)\" year=\(requestedYear)")
            return .unresolved(probe: "missing:exact media fixture")
        }
        print("BenchResolve title=\"\(item.name ?? term)\" year=\(item.productionYear ?? 0) id=\(item.id)")
        return .resolved(item, startFromBeginning: regressionRun, replaysLifecycle: false)
    }

    /// The failures stay apart: a search failure is a broken server
    /// (`error:`), a missing series is a missing fixture (`missing:`).
    private enum SeriesEpisodesLookup {
        case resolved([MediaItem])
        case seriesSearchFailed
        case seriesNotFound
        case episodeListFailed
    }

    private func episodesInSeries(named name: String) async -> SeriesEpisodesLookup {
        guard let seriesPage = try? await client.items(
            includeTypes: [.series],
            searchTerm: name,
            limit: 20
        ) else {
            return .seriesSearchFailed
        }
        guard let series = seriesPage.items.first(where: {
            $0.name?.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }) else {
            return .seriesNotFound
        }
        guard let episodes = try? await client.episodes(seriesId: series.id, seasonId: nil) else {
            return .episodeListFailed
        }
        return .resolved(episodes)
    }
}
