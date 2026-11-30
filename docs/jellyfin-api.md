# Jellyfin API

Lagoon uses the user-scoped `Users/{id}/…` routes because both server
generations answer them. That is observed behavior, not a schema guarantee:
several of those routes are in neither version's OpenAPI document.

## Wire format

- JSON keys are **PascalCase** both ways. `JellyfinClient` installs global key
  strategies (lowercase the first letter on decode, uppercase on encode), so
  models stay camelCase with no per-field CodingKeys.
- No `Date` is decoded anywhere. Jellyfin emits 7-digit fractional seconds,
  which `ISO8601DateFormatter` rejects, and the UI only needs
  `ProductionYear`. SyncPlay is the one exception, and even it keeps strings:
  see [SyncPlay](#syncplay).
- Positions and durations are .NET **ticks**: 100 ns, so 1 s = 10 000 000
  ticks. Convert only through the `Ticks` helpers.
- Decoding is defensive: `decodeIfPresent` with defaults, unknown item types
  become `.other`, and a bad shape in an optional relation (`userData`,
  `mediaSources`) becomes nil instead of failing the list.

## Auth

Every request carries:

```
Authorization: MediaBrowser Client="Lagoon", Device="Apple TV",
               DeviceId="<keychain uuid>", Version="<app version>"[, Token="…"]
```

That header is the only credential on media traffic too.
`MediaRequestAuthorization` builds a `URLRequest` with it for streams,
external subtitles and trickplay. No first-party media URL carries the token
in its query.

A server can still return a `TranscodingUrl` or subtitle `DeliveryUrl` with
the token in it, as `ApiKey` or the deprecated `api_key` (disabled by default
in Jellyfin 12). `sanitizedURL(_:)` strips either spelling when the URL is on
the Jellyfin origin and leaves any other origin byte-identical, so the token
never reaches a subtitle provider or CDN.

- `POST Users/AuthenticateByName` `{Username, Pw}` → `AccessToken` + `User`.
- **Quick Connect**: `GET QuickConnect/Enabled` returns true, then
  `POST QuickConnect/Initiate` (MediaBrowser header, no token) returns
  `{Code, Secret}`. Poll `GET QuickConnect/Connect?secret=` every 2 s until
  `Authenticated`, then `POST Users/AuthenticateWithQuickConnect {Secret}`.
  Expiry arrives as an error on the poll: reset the UI, never retry the same
  secret.
- `POST Sessions/Logout` on sign-out invalidates the token on the server.
- Server validation before sign-in uses `GET System/Info/Public` (no header).
  A remembered session asks it once more when it starts, for the version
  number failure reports carry, unless reporting is off
  ([diagnostics](reference/playback/diagnostics.md#what-leaves-the-device)).
  Its `ServerName` seeds the sign-in screen.

Session expiry:

- An authenticated 401 expires only the account session that made the
  request. Lagoon dismisses playback and opens sign-in for that server,
  keeping username, remembered identity and preferences. Reauthentication
  replaces the token.
- Progress reports use the same path, so a remote revocation during buffered
  playback is caught on the next report. There is no expiry polling and no
  startup probe.
- Outages and 403s keep credentials. A late response cannot expire a newer
  session.

`python3 scripts/test-session-recovery.py` exercises direct and native HLS
playback, remote revocation and sign-in against a loopback synthetic server.

**Servers behind a forward-auth proxy.** Cloudflare Access, Authelia and
Authentik answer before Jellyfin or Seerr does, so the connect screens take
optional custom headers under Advanced, such as a Cloudflare service token.

- `ServerHeaderStore` keeps them in the keychain, one item per host holding
  scopes. While connecting they are host-wide, because connecting tries
  several schemes and ports for the host the viewer typed. Once a server
  answers, `narrow(toServer:)` moves them to its port and path. A Jellyfin
  and a Seerr on one host, at different ports or paths, keep separate
  headers, and a request gets the most specific scope covering it.
- `SessionStore.releaseServerHeaders` removes a server's once no account's
  server and no Seerr saved for one is that server, and every scope on the
  host once nothing on it is: when an account is removed, a Seerr server is
  forgotten, or a server is left before its first sign-in.
- A plain HTTP address that the server or its proxy upgrades to HTTPS on the
  same host is saved as HTTPS (`ServerProbe.baseURL`), so playback, which
  takes the headers from the saved address, carries them too.
- They are sent only over HTTPS and WSS, and never replace a header Lagoon
  sets: `Authorization`, `Cookie`, Jellyfin's token headers and the ones
  URLSession owns are refused, and so is a value with a control character.
- Every request to the host carries them: API calls, sign-in and the server
  probe, images, Top Shelf artwork, trickplay, the socket, downloads, and the
  engine's media requests through `MediaRequestAuthorization.additionalHeaders`.
- `ServerHeaderRedirectGuard` on the app's sessions, and the engine's media
  transport and `BoundedDownload` (images, trickplay and sidecar subtitles, from
  engine 1.1.1), drop them when a redirect leaves the host or HTTPS, and add
  them when an HTTP request is upgraded to HTTPS on the same host. Foundation
  forwards custom headers across hosts on its own, so every session that
  carries them needs this.
- Downloads run on a background session, which follows redirects without
  asking its delegate. So before a transfer that carries the headers starts
  or resumes, `DownloadRedirectCheck` sends a HEAD request that follows
  nothing, and refuses the transfer if the URL redirects off the host or off
  HTTPS, as a proxy that rejects the token does to its login page. What it
  cannot see is a redirect that first appears after the check, while the
  system runs the transfer.
- Diagnostics record method and path only, so a value never reaches a
  report.

## Measuring the connection

Settings → Playback → Maximum Quality on Auto asks before negotiating
(`JellyfinClient.measureConnection`, HEL-262):

- `GET System/Endpoint` answers `IsLocal` and `IsInNetwork` from the address
  the server sees. Either one true means a server on this network, which
  keeps the full envelope and is never probed. Behind a reverse proxy the
  server sees the proxy's address unless its Known Proxies setting lists it,
  so a remote viewer can read as local there.
- `GET Playback/BitrateTest?size=N` returns N filler bytes (the demo server
  rounds up to KiB). It is timed from the first response byte to the last
  through `URLSessionTaskMetrics`, because time to the first byte is mostly
  latency: half a second each on the public demo server. 1 MB first, then
  8 MB when that reads 4 Mbit/s or more, since a short transfer ends before
  TCP ramps up (0.5, 2 and 8 MiB read 8, 24 and 44 Mbit/s on one link).
- Both are probes: a failure keeps today's ceiling and is never reported.
  Results are kept per server for half an hour, or until the device moves to
  another network (`NetworkPathObserver.generation`). A failure is kept for two
  minutes. A reading too slow for the transcode rung's 20 Mbit/s is kept for
  five: one taken far from the router held a whole evening of episodes to a
  transcode, because moving closer is not a network change. A title's page
  starts the measurement, so Play rarely waits on it.

## Library endpoints

| Purpose | Endpoint | Quirk |
| --- | --- | --- |
| Libraries | `Users/{uid}/Views` | filter `CollectionType` to `movies`/`tvshows` |
| Browse/search | `Users/{uid}/Items` | `ParentId`, `IncludeItemTypes`, `SearchTerm`, paged via `StartIndex`/`Limit` |
| Decade choices | `Years` | one item a year, named for it, for `UserId`, `IncludeItemTypes`, `Recursive=true`, optional `ParentId`. Not `Items/Filters`, which returns no years without a `ParentId`, nor `Filters2`, which has none |
| Item detail | `Users/{uid}/Items/{id}` | re-fetched after playback for fresh `UserData` |
| Continue watching | `Users/{uid}/Items/Resume` | `MediaTypes=Video` |
| Next up | `Shows/NextUp?UserId=` | Home uses `EnableResumable=false&EnableRewatching=false`. **Never** for autoplay, see below |
| Recently added | `Users/{uid}/Items/Latest` | **returns a bare array**, not an `Items` wrapper. Leaves watched titles out, see below |
| Seasons/episodes | `Shows/{seriesId}/Seasons` / `…/Episodes?SeasonId=` | seasons ask for `Fields=RemoteTrailers`. Episodes always with `IsMissing=false`, see below |
| The episode after this one | `Shows/{seriesId}/Episodes?startItemId=&Limit=2` | index 1 is the next one |
| Collections | `Users/{uid}/Items?IncludeItemTypes=BoxSet` | **`EnableUserData=false` or it takes 40 s**, see below |
| What is in a collection | `Users/{uid}/Items?ParentId={boxSetId}&Recursive=false` | `SortBy` from the collection's `DisplayOrder`, see below |
| Playlists | `Users/{uid}/Items?IncludeItemTypes=Playlist` | `EnableUserData=false` as for collections. Keep `MediaType=Video` with a `ChildCount`, see below |
| What is in a playlist | `Playlists/{playlistId}/Items?UserId=` | no `SortBy`: the owner's order. A title listed twice comes back twice |
| Queue progress | `DisplayPreferences/lagoon?userId=&client=Lagoon` | read the whole record and write it all back, see below |
| A person | `Users/{uid}/Items/{personId}` | birth date in `PremiereDate`, death in `EndDate`, birthplace in `ProductionLocations`. Dates stay strings |
| What credits a person | `Users/{uid}/Items?PersonIds={personId}&IncludeItemTypes=Movie,Series` | every role, not just acting. `SortBy=PremiereDate,ProductionYear,SortName` descending |
| A person by TMDB id | `Persons?userId=&searchTerm={name}&Fields=ProviderIds` | **`AnyProviderIdEquals` is ignored for people** (12.2 answers with arbitrary ones), so search by name and keep only an exact `ProviderIds.Tmdb` match |

List calls pass `Fields=Overview,Genres,…,OriginalLanguage` through
`JellyfinClient.defaultFields`, because lists omit those fields by default.

**Trailers are provider links.** `RemoteTrailers` (`Url`, optional `Name`)
comes with the item detail. Nearly every entry is YouTube, and a season
almost never has its own, so a series page offers the show's unless the
picked season has one. An entry without a usable `Url` is dropped on its own.
`TrailerLink` prefers an official trailer, then any trailer, then other
clips, then teasers. tvOS has no browser, so there it opens only YouTube
links, as `youtube://watch/<id>` in the YouTube app. iOS opens the web link,
which the YouTube app claims when it is installed. Local trailers
(`LocalTrailerCount`) are not offered yet.

**Recently Added Shows must normalize Latest's groups.** With the default
`GroupItems=true`, a group with one new episode comes back as an `Episode`,
and a multi-episode group as its `Series`. `latestSeries` swaps episode and
season results for their parent series (one `Items?Ids=…&IncludeItemTypes=Series`
request for missing parents) and deduplicates in first-occurrence order, so an
old show with a new episode appears at its latest-addition position.

- Do not replace this with a series `DateCreated` sort.
- Missing parents are dropped, and a failed lookup falls back to Home's last good
  rail.
- Movie libraries use the Latest response as is.

**Latest hides watched titles, and no parameter keeps them.** With `IsPlayed`
unset the server applies the user's own `HidePlayedInLatest` setting, which
is on by default, and `IsPlayed=true` or `false` returns one half only. So
with Show Watched Titles on (Settings › Home Rows,
`HomeSectionPreferenceValues.showsWatched`) Home does not ask Latest at all:

- Movies: `Users/{uid}/Items` for the library with `IncludeItemTypes=Movie`
  and `SortBy=DateCreated,SortName` descending (`recentlyAdded`). On Jellyfin
  12.4 that is the two halves of Latest interleaved by date.
- Shows: the library's newest episodes by `DateCreated`, without user data,
  images or a total, each swapped for its series as above
  (`recentlyAddedSeries`). Episodes come 200 at a time, five pages at most,
  until enough series turn up, since one show's new season can fill a page.
- Genre Spotlight, Ready to Binge and Surprise Me drop their `IsUnplayed`
  filter. Great Movies You Haven't Seen and Series You Haven't Started keep
  it, as their names promise.
- On a series `IsUnplayed` means not finished: one watched episode leaves
  the series in. Series You Haven't Started drops any series with a
  `PlayedPercentage` above zero (`HomeCuratedRows.isUnstarted`) and reads on,
  16 at a time and four pages at most, until the row is full.
- Home re-fetches just these rows when the choice changes
  (`refreshWatchedRows`), not the whole screen.

Off, the default, is Home as it was before the setting: Latest decides, so a
user who turned `HidePlayedInLatest` off on the server still sees watched
titles in Recently Added.

## Collections are folders, and folders are expensive

Measured against a server with 173 collections:

- **Listing costs 38.6 s with user data, 0.25 s without.** A collection's
  `UserData` includes `UnplayedItemCount`, which walks its children. Dropping
  `Fields`, scoping by `ParentId` or shrinking the page did not help.
  `EnableUserData=false` is the whole fix. It is safe because a collection's
  own watched state is never drawn. The query for titles inside a collection
  keeps user data and answers in 50 ms.
- **Most collections are empty.** Metadata scrapes create a collection for a
  whole franchise when the library holds one film of it. 35 of 173 had
  anything, 18 had more than one title. `ChildCount` survives
  `EnableUserData=false`, so `CollectionShelf.minimumTitles` filters stubs
  without a request per collection.
- **Artwork is patchy.** 11 of those 18 had no landscape image, so Home
  borrows the first title's through `CollectionShelf.artworkSource`.
- **A collection carries its own order.** `DisplayOrder` comes back on the
  collection record and on list results without asking: `SortName` or
  `PremiereDate` (every collection on the test server was `PremiereDate`).
  `collectionSortBy` maps `SortName` to itself and everything else,
  including a server that omits it, to `PremiereDate,SortName`. The page's
  grid and its Play queue both use that order.

## Playlists

- **Audio and video share the endpoint.** A playlist's `MediaType` is its
  first entry's. The demo server's two are both `Audio`. Lagoon keeps
  `Video` playlists with a `ChildCount` above zero (`isVideoPlaylist`).
- **`PlaylistItemId` is not an entry id on 12.2.** It returns the title's own
  `Id`, so a title listed twice comes back twice with identical ids. The
  play queue and the page's grid key entries by position.
- **Artwork is usually missing.** A new playlist has no images until the
  server generates a collage, so cards borrow a title's, as collections do.
- **Display preferences are not Lagoon's alone.** Jellyfin keeps
  account-wide settings in every record's `CustomPrefs` (`skipForwardLength`,
  `skipBackLength`, `enableNextVideoInfoOverlay`, `chromecastVersion`) and
  resets them to defaults when a write leaves them out: a probe that posted
  only its own key moved the skip lengths from 30 s and 10 s to 15 s each.
  A write also replaces the record's custom keys wholesale. So queue
  progress reads the record as untyped JSON, changes its one key
  (`lagoonQueues`) and posts everything else back as it came. Both jaflix
  and the demo (12.2) accept the write, and the record is per user and client,
  so every Lagoon device shares it.
- **The server adds a `Playlists` view** (`CollectionType=playlists`) to
  `Users/{uid}/Views` once a playlist exists, audio ones included. Library
  counts playlists itself instead of trusting it.

## Playback language defaults

- `MediaStream.IsOriginal` decides Original Audio mode. If the server omits
  it, Lagoon uses the item's `OriginalLanguage` (also read from the full item
  request). It never guesses from a stream title or filename.
- `IsDefault`, `IsForced`, `IsHearingImpaired` and `Language` drive the other
  selection modes.
- The server profile holds one audio and one subtitle language. Lagoon's
  ordered primary and fallback choices are local, keyed by server and user.
- Precedence: a manual in-player choice carried into the next episode, then
  the local default, then Jellyfin's default stream.
- ISO 639-2 stream codes and BCP-47/ISO 639-1 preferences, including the old
  bibliographic aliases, normalize to one language before matching.

**`Shows/NextUp` is a rail, not a cursor.** It returns the in-progress episode
when there is one, since `enableResumable` defaults to `true` (checked in the
10.11.11 OpenAPI document).

- Home sets `EnableResumable=false` and `EnableRewatching=false`, because
  started episodes belong in Continue Watching. Jellyfin then omits that
  series rather than skipping ahead, and Lagoon also drops any record with
  progress or `Played=true`.
- The series detail Play button uses a separate `nextUpEpisode` request with
  `EnableResumable=true`, so it resumes.
- Never use NextUp for "what plays after this": a stop report that has not
  landed leaves the finished episode looking in progress, and NextUp returns
  it again.

For the next episode, use `Shows/{seriesId}/Episodes` with
**`startItemId=<current>&Limit=2`**, which returns `[current, next]`
regardless of watch state. With no `SeasonId` it walks the whole series, so a
binge crosses season boundaries. (`adjacentTo` returns siblings instead.)

**Every episode lookup sends `IsMissing=false`.** With "Display missing
episodes" on in a user's settings, the server also lists episodes it has
metadata for and no file. `PlaybackInfo` answers those with no source and
`NoCompatibleStream`, so autoplay rolled into a title that could not start.
With the filter the lists and the next and previous episode skip them, as
they already do for everyone who has the setting off.

**Specials and double episodes.** With "display specials within seasons" on,
the server lists a special inside the season it aired in, by
`AirsBeforeSeasonNumber`/`AirsBeforeEpisodeNumber`, and the series-wide walk
above follows the same order. Lagoon never reorders episodes, so the series
page, autoplay and Up Next agree. A special keeps `ParentIndexNumber` 0 wherever
it appears, which is all its "Special 1" label needs. The `Airs*` fields only
come with `Fields=SpecialEpisodeNumbers` and are not requested.
`IndexNumberEnd` marks a double episode (`E1–2`) and comes without asking.

## Images

`imageURL(for:kind:maxWidth:)` builds `Items/{id}/Images/{type}` URLs with the
image **tag** as a cache-buster, and falls back through parent artwork like the
official clients:

- episode primary → series poster (`SeriesPrimaryImageTag`)
- own backdrop → `ParentBackdropItemId`'s backdrop
- `kind: .thumb`: episode still (Primary), then `Thumb`, backdrops, poster, so
  a title with only a Primary image still fills a landscape card
- a cast entry's `PrimaryImageTag` is often missing even when the person
  has a headshot, so the person page builds it from the person item's own
  `ImageTags.Primary`

Only a `Thumb` has the title printed in it. A landscape card whose artwork
is anything else, or missing, draws the title itself
(`MediaItem.hasTitledArtwork`).

## Downloads

| Purpose | Endpoint | Notes |
| --- | --- | --- |
| Original file | `GET Items/{id}/Download` | gated by the per-user `EnableContentDownloading` policy, and the control is hidden without it |
| Progressive transcode | `GET Videos/{id}/stream.ts` | one MPEG-TS response, playable while incomplete, so a background `URLSession` task can carry a whole transcode. Needs a fresh `playSessionId` per request: the server keys the job on it and would reuse an abandoned job's output |
| Permission and policy fields | `GET Users/Me` | `EnableContentDownloading` and `EnableVideoPlaybackTranscoding` on `UserPolicy`, like `EnableSubtitleManagement` |

- Administrators may always download.
- Unknown or unreachable content-download permission means **no** (unlike
  subtitle management): offering a transfer the server refuses is worse than
  not offering it.
- `canDownloadContent()` and `canTranscodeForDownload()` resolve the flags
  from sign-in's policy or a lazy `Users/Me` refresh. One `Users/Me` answer
  sets all three flags (subtitles too), and concurrent callers share the
  request in flight.
  `cachedContentDownloadingAllowed` and `cachedVideoTranscodingAllowed` answer
  synchronously for menu bodies. `DownloadStore.refreshPermission` warms them
  once per account, since a rail card cannot await one per tap.
- `EnableContentDownloading` decides whether the Download control or submenu
  appears. `EnableVideoPlaybackTranscoding` decides only the qualities:
  Original is always offered, but High and Standard are server transcodes and are
  hidden when the account may not transcode.

## Remote subtitles

Lagoon uses Jellyfin's provider-agnostic remote-subtitle routes, and no client
code knows which provider plugin answered.

| Purpose | Endpoint | Notes |
| --- | --- | --- |
| Search | `GET Items/{itemId}/RemoteSearch/Subtitles/{language}` | ISO 639-2. Apple/BCP-47 preferences are converted to three letters |
| Fetch provider file | `GET Providers/Subtitles/Subtitles/{subtitleId}` | ids are opaque and stay one percent-encoded path component |
| Persist fetched file | `POST Videos/{itemId}/Subtitles` | uploads the validated bytes as base64 to avoid a second provider download |
| Compatibility fallback | `POST Items/{itemId}/RemoteSearch/Subtitles/{subtitleId}` | for provider formats Lagoon cannot parse |

**All four need the per-user `EnableSubtitleManagement` permission, off by
default for non-administrators** since Jellyfin 10.9. Without it they answer
`403` with an HTML body. Lagoon reads `User.Policy.EnableSubtitleManagement`
(from `AuthenticateByName`, or lazily from `Users/Me` for a restored token)
and shows administrator guidance instead of a search. An unreachable server
counts as _permitted_: a network problem is never reported as a permission
problem.

Search and failures:

- Preferred languages are searched **concurrently**, then re-sorted into
  request order to keep each provider's ranking. One language failing does
  not discard another's results. A permission or session failure outranks
  other failures.
- Empty results, missing permission, absent-provider 404s, transport failures
  and download failures are distinct UI states. Automatic mode searches when
  no suitable local track exists, but never downloads silently.
- Classification: 403 permission, 401 expired session, 429 rate limit, 5xx
  provider fault, timeout. "Provider could not supply this file / download
  limit" is only for a provider 404 on the file _and_ nothing attached after
  Jellyfin's save.
- Provider calls time out at 90 s, not the 30 s default, because the server
  fans out to third parties. Retries cover only fast transient errors: not
  timeouts (already 90 s) and not 429 (a limit measured in minutes).
- A 401 or 403 on the direct fetch never falls through to the compatibility
  endpoint, which would spend provider quota to reach the same error.

Provider file limits (shared `BoundedDownload` transport):

- 8 MiB maximum, enforced per chunk as well as on declared length. The same
  cap applies to sidecars and to provider files fetched through Jellyfin.
- HTML/JSON success bodies, truncated transfers and unreadable cues are
  rejected before selecting or saving.
- HTTP errors keep at most 16 KiB of body, but 401/403/429 finish without
  waiting for it.
- The captured-session check still runs first, so an old account's late 401
  cannot expire the current one.
- Oversized and invalid files get explicit errors and never trigger the
  compatibility download.

**Do not trust a 204.** Jellyfin 10.11's `DownloadRemoteSubtitles` swallows
its provider/save exception and still returns 204. So Lagoon fetches the
provider file itself, checks it has readable cues, inserts and selects it in
the running engine, and uploads the same bytes to Jellyfin for later
sessions. That is one provider download, and it works on a read-only library.
There the upload answers 500, since the server cannot write the file. The
subtitle keeps playing and the panel says the server could not save it.
Formats Lagoon cannot parse use the native endpoint plus a PlaybackInfo poll.
Position, renderers, selected audio and Now Playing are not rebuilt. Forced
and hearing-impaired flags are preserved.

**Jellyfin is the only subtitle source.** There is no direct OpenSubtitles
provider: its REST terms require one API key per application and ban asking
users for their own. Settings shows the account's subtitle permission so a
viewer knows to ask their administrator.

## SyncPlay

The server owns a group's state and tells every member _when_, on its own
clock, to unpause, pause, seek or stop. A client that acts on a command
immediately is already wrong. Probed against Jellyfin 12.0.0.

| Purpose | Endpoint | Notes |
| --- | --- | --- |
| Groups | `GET SyncPlay/List` | `[]` with no groups. Also the availability probe, since a server without SyncPlay fails the route |
| Membership | `POST SyncPlay/New {GroupName}`, `Join {GroupId}`, `Leave` | 204 each. The new group's id is **not** in the response. It arrives over the socket as `GroupJoined`, like a join |
| Queue | `POST SyncPlay/SetNewQueue {PlayingQueue, PlayingItemPosition, StartPositionTicks}`, `SetPlaylistItem`, `NextItem`, `PreviousItem` | item ids go up. The group's `PlaylistItemId`s come back in a `PlayQueue` update |
| Transport | `POST SyncPlay/Unpause`, `Pause`, `Stop`, `Seek {PositionTicks}` | nothing happens locally, and the server sends every member a command |
| Readiness | `POST SyncPlay/Buffering`, `Ready` `{When, PositionTicks, IsPlaying, PlaylistItemId}` | the slowest member sets the pace. `SetIgnoreWait {IgnoreWait}` stops this client holding the group up |
| Latency | `POST SyncPlay/Ping {Ping}` | milliseconds, from the clock estimate below |
| Capabilities | `POST Sessions/Capabilities/Full` | **not** needed for command delivery. Sent so the session appears controllable. `SupportedCommands` stays empty until the player handles `GeneralCommand` |

**The socket.** `wss://<server>/socket?api_key=<token>&deviceId=<id>`, built
from `serverRelativeURL("socket")` with the scheme swapped, so a reverse-proxy
base path survives. It is the one first-party URL with the token in its query,
because the handshake was not verified to carry the `Authorization` header.

- Envelope: `{"MessageType", "MessageId"?, "Data"}`. `MessageId` has been
  absent on every SyncPlay message. `Data` can be an object
  (`SyncPlayGroupUpdate`), a bare integer (`ForceKeepAlive`) or a bare string
  (`GroupLeft`), so `ServerSocket` splits the envelope with
  `JSONSerialization` and re-serialises `Data` for the caller to decode.
- An unknown `MessageType` is ignored, never a decoding failure.
- `ForceKeepAlive` carries a timeout in seconds (60 observed). Reply
  `{"MessageType":"KeepAlive"}` at once, then every half-timeout. The server
  echoes it, but neither is forwarded.
- Reconnect backs off 1, 2, 4, 8, 16, 30 s with ±20 % jitter, reset once a
  connection delivers a message.

**Group ids have two spellings.** `GroupId` fields are undashed lowercase hex.
`GroupLeft`'s payload is the dashed form. Compare through
`SyncPlayGroupIdentifier`, never `==`. It also recognises the all-zero
`PlaylistItemId` on the `Stop` a new group receives.

**The clock.** `GET GetUtcTime` returns `{RequestReceptionTime,
ResponseTransmissionTime}`. With the local send and receive instants, that is
NTP's four-timestamp measurement. `ServerClock` keeps the last eight samples
and uses the one with the _lowest_ round trip, never an average: a slow sample
is asymmetric, not noisy. It samples three times a second apart, then once a
minute.

**The timestamp exception.** Those timestamps and SyncPlay's `When`,
`EmittedAt` and `LastUpdate` are wall-clock instants the protocol needs. They
stay `String` on the DTOs and convert only through `JellyfinTimestamp`, which
parses `yyyy-MM-ddTHH:mm:ss[.f{0,7}]Z` by hand (6 and 7 fraction digits appear
in the same response) and writes the seven-digit form back. A non-UTC offset
is refused.

**Permission.** `Users/Me` → `Policy.SyncPlayAccess` is
`CreateAndJoinGroups`, `JoinGroups` or `None`, decoded onto `UserPolicy` with
an `unknown` fallback for a missing answer. Unknown is not a denial: say the
permission could not be checked.

## Seerr title details, cast and recommendations

A Seerr title page reads `movie/{id}` or `tv/{id}`:

- `credits.cast` and `credits.crew` carry TMDB billing, with `profilePath` for
  headshots.
- Age rating comes from a movie's `releases` or a show's `contentRatings`:
  the viewer's region first, US as fallback. Those two blocks are snake_case
  on the wire, unlike the rest of Seerr, so their DTOs carry their own keys.
- "More Like This" is `movie/{id}/recommendations` or
  `tv/{id}/recommendations`. TMDB's `similar` list is keyword-matched and
  weaker, so it is not used. Recommendations load once, and live refresh re-reads
  only the details.
- Discovery titles use their name in type unless a matching Jellyfin item has
  a Logo image.
- Trailers come from `relatedVideos`, TMDB's videos with `type`, `name` and a
  YouTube `url`. Featurettes, clips and behind-the-scenes outnumber trailers,
  so only `type: Trailer` counts, or `Teaser` when there is none, and
  `TrailerLink` picks among them as for Jellyfin. TMDB has no season videos
  here, so a show offers one trailer.

Discover's hero takes trending titles as they come. A result carries
`genreIds`, TMDB ids with no names, so the names come from
`discover/genreslider/movie` and `/tv`. The two lists share ids under
different names, so a title is named from its own type's list. Without
them the info line shows the year alone.

**Query encoding.** Seerr answers 400 to a query value with any reserved
character left raw (`:` or `'` in a title), which Foundation's query items
allow, so `SeerrClient` encodes everything but RFC 3986's unreserved set.

## Seerr people

A person page reads `person/{tmdbId}` for a TMDB person's biography and
`person/{tmdbId}/combined_credits` for their career. Both are camelCase.
`birthday` and `deathday` are `yyyy-MM-dd` and stay strings. A library
person links to TMDB through `ProviderIds.Tmdb`. Without one, the page shows
only the library rail.

Combined credits list one entry per role, cast and crew together, each a
discover result plus `character` or `job`, `genreIds` and `voteCount`.
`mediaInfo` is present only for titles Seerr tracks. The "More from TMDB"
rail:

- keeps movies and shows with a poster, most voted first.
- collapses repeat entries for one title (TMDB ids repeat between movies and
  shows, so the key is type and id).
- drops self-appearances: TMDB's News, Reality and Talk genres (10763, 10764,
  10767), and characters that start with "Self", "Himself", "Herself" or
  "Themselves", which catches award shows and documentaries.
- drops what the library has: Available or Partially Available in
  `mediaInfo`, or a TMDB id among the library rail's titles.

Seerr's search returns people as `mediaType: person` with `profilePath`.
Search shows them in a "People" strip that opens the same page.

## App Transport Security

`LagoonInfo.plist` declares **`NSAllowsLocalNetworking` only**, with no
`NSAllowsArbitraryLoads` (an App Store requirement). Plain-http LAN servers
still work:

- **IP literals** are exempt from ATS entirely.
- **`.local` names** and **unqualified hostnames** (`http://mediaserver:8096`)
  are covered by `NSAllowsLocalNetworking`.
- Cleartext to a fully-qualified public domain is blocked, as intended: a
  remote server must be https.

Apple's documentation and CVE-2023-38596 disagree about the IP-literal
exemption, so it was measured on tvOS 26.2: plain http to `192.168.1.173:8096`
opened a real TCP flow and failed `-1001` with no ATS objection. If a future
OS changes it, point `server.url` at a dead LAN port: `-1001`/`-1004` means
allowed, `-1022` (before any socket work) means blocked.

Discovery order is unchanged: HTTP first for IP/`.local` input, HTTPS first
otherwise. Public-host HTTP candidates stay subject to ATS.

## Server address entry and discovery

Jellyfin and Seerr parse user-entered service roots with
`Shared/Networking/ServerAddress.swift`. An address may include host, port and
reverse-proxy base path.

- Explicit `http://` or `https://` selects exactly that transport and port.
  Discovery never downgrades explicit HTTPS or adds a default port to it.
- Surrounding whitespace and trailing slashes are normalized.
- Schemeless input uses the discovery order above. With no port, Jellyfin also
  tries 8096 and Seerr 5055. Ports go through `URLComponents.port` before the
  path, so `media.example/jellyfin` can become
  `http://media.example:8096/jellyfin`.
- Bracketed IPv6 literals (with or without port) and internationalized
  hostnames work.
- A trailing `/api/v1` on Seerr input is removed once, so the API prefix is
  appended once. Stored URLs are treated as service roots and never stripped
  again, even if the proxy root ends in `/api/v1`.
- Normalization uses `percentEncodedPath`, so an escaped slash in a proxy path
  stays escaped.
- Rejected before discovery: credentials in the URL, query strings,
  fragments, unsupported schemes, malformed escapes, missing hosts, invalid
  ports, internal whitespace.

Sign-in and Seerr settings show the full scheme, host, port and path. HTTP
connections show a warning about password, token and activity exposure before
the sign-in controls, including on restored sign-in screens. Legacy embedded
credentials and query strings are redacted from that display.

Coverage: `ServerAddressTests`, `SeerrClientTests`, `ServerAddressUITests`.
Run the UI journey on fresh simulators with:

```sh
python3 scripts/test-session-recovery.py --server-address
```

The fixture requires proxy paths and checks Jellyfin sign-in and Seerr
discovery. iOS covers typed setup and invalid-input recovery, and tvOS covers
restored sign-in, remote focus and a restored Seerr pairing. The HTTPS
disclosure check is a UI check, not a TLS test. Physical-network acceptance is
still owed.

### Finding servers on the local network

The connect screen lists the servers that answer Jellyfin's client discovery
(`Shared/Networking/ServerDiscovery.swift`), above the address field.

- Lagoon sends `who is JellyfinServer?` over UDP to port 7359, at the limited
  broadcast `255.255.255.255` and at each IPv4 interface's own broadcast
  address, because iOS does not always route the limited one. It sends again
  after 1 s and 3 s, so a server still answers once the viewer allows local
  network access, and listens for 6 s.
- Each server replies with JSON: `Id`, `Name` and `Address`, its own idea of
  its URL, plus `EndpointAddress`, which Lagoon ignores. One entry per `Id`.
  A missing or non-HTTP `Address` falls back to the sender's IP on port 8096.
  A reply with neither `Id` nor `Address` is not a server.
- Picking a server puts its address in the field and connects through the
  normal path, so the probe, proxy headers and errors are the typed ones.
- On a physical iPhone or iPad the broadcast needs the multicast networking
  entitlement (`com.apple.developer.networking.multicast`), which Apple granted
  on request. Only device builds for iOS carry it, through
  `Lagoon-iOS.entitlements`. Without it the send fails with "No route to host"
  and the list stays empty. Apple TV and the simulators need no entitlement.
- Servers in Docker on bridge networking or on another subnet never hear the
  broadcast. Typing the address covers them.

Coverage: `ServerDiscoveryTests` decodes replies and runs a search against a
loopback responder.

## Home Screen Sections plugin

An optional server plugin. Without it the route 404s and Home uses Lagoon's
own rails.

- `GET HomeScreen/Sections?userId=` returns the section **catalogue**.
- `GET HomeScreen/Section/{sectionKey}?userId=&additionalData=` returns one
  section's items as an ordinary `ItemsPage`.

**The catalogue is not a layout.** It returns every section type the plugin
knows (Books, Music and Jellyseerr included, even on a movies-and-TV server),
each with `OrderIndex` 999. The admin's enabled set is not readable anywhere
(`HomeScreen/UserSettings`, `/Settings`, `/Config` and `/Users/{id}/Settings`
404, and `DisplayPreferences/usersettings` has no `homesection*` keys).

**A section can have several instances.** `Starring`, `DirectedBy`,
`BecauseYouWatched`, `Genre`, `Studio`, `Decade` and `RecentlyAddedInLibrary`
each come once per person, title, genre or library, told apart by
`AdditionalData` (a person's or library's id, a genre name, a decade) and
named by their own `DisplayText` ("Starring Mark Hamill"). Without
`additionalData` the section fetch returns nothing. The plugin picks the
instances and can repeat one (two identical `Genre`/`Drama` entries), so
`HomeSection.id` is the section plus its data, and duplicates of it are
dropped. Home draws one rail per instance. Settings shows one row per section
type, named from its key ("Because You Watched"), and that row's place and
switch cover all its instances, since which actors appear changes.

Rendering it wholesale would repeat rows: the same server offers
`ContinueWatching`, `NextUp` and `ContinueWatchingNextUp`, plus `LatestMovies`,
`RecentlyAddedMovies` and `RecentlyAddedInLibrary` (one per library, like
Lagoon's own Recently Added rows). So `HomeViewModel.nativelyCoveredSections`
drops every section Lagoon already draws, and only the rest is appended.

Show Watched Titles is stored with the arrangement, per server and user, but
is its own choice: Reset to Lagoon Default restores the order and keeps it.

Arrangement (Settings › Home Rows):

- One ordered list covers native and plugin rows, so a plugin row can sit
  anywhere. With no stored arrangement, Lagoon's default order applies and
  remaining plugin sections follow it. Once the viewer arranges rows, that
  order wins and hides what it leaves out.
- Natively covered sections are never offered, so an arrangement cannot bring
  back a duplicate.
- Keyed by server and user. A catalogue entry found after plugin rows were
  arranged starts hidden, but for an account that only ever hid native rows it
  starts shown.
- Rows are never pruned: a failed `homeSections()` returns an empty
  catalogue, and pruning would erase the order the first time the server was
  slow.
- A row added by a later Lagoon build is inserted at its designed place, not
  appended after the plugin rows.

Titles from Sonarr, Radarr, Lidarr, Readarr and Seerr (`UpcomingShows`,
`UpcomingMovies`, `Discover`, `DiscoverMovies`, `DiscoverTV` and the rest)
come back in the same `BaseItemDto` shape, but none is in the library. Their
`Id` is random on every request (Upcoming) or all zeros (Discover), so
Jellyfin artwork and item pages for them 404. They are told apart by a source
id in `ProviderIds` (`SonarrEpisodeId`, `RadarrMovieId`, `LidarrAlbumId`,
`ReadarrBookId`, `Jellyseerr`), which also names them stably:

- The poster is `ProviderIds.<Source>Poster`: `/HomeScreen/CachedImage/…`,
  resolved like any server-relative route, or an absolute URL. The endpoint
  needs no token.
- `FormattedDate` is the plugin's own countdown text. Seerr titles carry
  `SourceType` (`movie`/`tv`) and a `PremiereDate` of `1970-01-01` when Seerr
  has none.
- They become `ExternalSectionItem`s and never join the hero.
  `ExternalSectionRail` draws them 16:9 like Home's other rails, and each
  opens the same Seerr page as Discover once `HomeViewModel` has found it in
  Seerr:
  - Seerr's own titles carry their TMDB id. The backdrop comes from the list
    the plugin read (`Discover` is `discover/trending`, `DiscoverMovies` and
    `DiscoverTV` are `discover/movies` and `discover/tv`), or from
    `movie/{id}` / `tv/{id}` for a title that list no longer holds.
  - Sonarr's and Radarr's carry only their own ids, so Seerr's `search`
    finds them: same kind, same title once case, accents and punctuation are
    dropped, and for a Radarr movie the same year. The first such result
    wins, as Seerr ranks by popularity. No match leaves no page.
  - Each title is looked up once per Seerr session.
  - Signed out, Seerr shows no title at all (`movie/{id}` answers 401), so a
    card shows the plugin's poster cropped and opens `SeerrSignInGate`:
    Seerr's sign-in, its address field filled from `ProviderIds.JellyseerrRoot`
    when the account has no Seerr server yet (only Seerr's own titles carry
    it), then the title's page in its place. Music
    and books, which Seerr does not hold, open nothing.

On a plain movies/TV server this correctly shows **nothing** new, but it matters
with Jellyseerr requests, My List, Discover or custom collection sections. All
28 sections resolve in about 1.8 s concurrently (empties about 0.1 s each), so
they load eagerly.

### Top 10 rows

- Source: Seerr's authenticated `discover/movies` and `discover/tv`, trending
  merged ahead of popular.
- A bounded, paginated library scan intersects each list with the user's
  Jellyfin items by exact `ProviderIds.Tmdb` match within the same movie or TV
  catalogue. Duplicate editions and repeated ids take one slot.
- Fewer than four matches omits the row, and so does an unconfigured Seerr
  connection. Rows contain only playable library items, with no title or year
  guessing.
- Top 10 loads independently, so a slow catalogue never delays the native
  shelves.
- Legacy Home Screen Sections Manager sections still work, and its ranked-section
  API is not needed.

This approximates popularity. It is not a personal `PlayCount` substitute.

## Testing without a home server

The public demos use user `demo` with an empty password:

- `https://demo.jellyfin.org/stable`: the supported 10.x baseline.
- `https://demo.jellyfin.org/unstable`: the Jellyfin 12 pre-release
  (`12.0.0`).

Both work for sign-in, navigation and playback regression runs, but their
libraries can change.
