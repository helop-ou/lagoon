# Architecture

Lagoon is one SwiftUI app target for tvOS 26 and iOS 26, plus a tvOS Top
Shelf extension, unit tests and UI tests. The filesystem-synced app group picks
up new Swift files automatically. The only dependency is the `LagoonEngine`
package, pinned to a tagged version in `Package.resolved` so each build records
its engine.

[Coding standards](standards.md) owns folder conventions and rules for new
code.

## Project layout

| Location | Responsibility |
| --- | --- |
| `Lagoon/App/` | App entry, root composition, navigation, refresh coordination, Top Shelf publishing |
| `Lagoon/Features/Accounts/` | Connection, sign-in, account selection and session ownership |
| `Lagoon/Features/{Home,Library,Discovery,Detail,Search,Settings}/` | Feature screens, models and local helpers |
| `Lagoon/Features/Playback/` | The controller, and the audio session the player owns |
| `Lagoon/Features/Playback/{Session,Automation,Tracks}/` | The delivery ladder, server reporting, the play queue and successor negotiation, what happens when a title ends, and per-attempt track selection and remembered choices |
| `Lagoon/Features/Playback/{Views,Subtitles,Diagnostics}/` | Player presentation, subtitle search and preferences, optional sampling |
| `Lagoon/Features/Downloads/` | Offline downloads: the store, its background session, and the Downloads screens (iOS only) |
| `Lagoon/Features/SyncPlay/` | Watch Together: group membership, the pure session reducer, and the driver that runs playback from a group |
| `Lagoon/Shared/UI/` | Visual components, design tokens, artwork and presentation helpers shared across features |
| `Lagoon/Shared/Networking/` | Jellyfin/Seerr clients, request authorization, bounded downloads and image cache |
| `Lagoon/Shared/Models/` | Shared wire DTOs and values |
| `Lagoon/Shared/Persistence/` | Credential storage, account data cleanup and legacy storage cleanup |
| `Lagoon/Shared/Diagnostics/` | Diagnostic schema/history/reporting and Sentry transport |
| `LagoonTopShelf/` | Credential-free Top Shelf extension |
| `LagoonTests/`, `LagoonUITests/` | Pure logic, integration, platform journeys and shared UI-test support |

Feature-owned state stays with its feature, even when another feature shows
its controls. Settings binds to the playback and Home preference stores rather
than keeping a copy.

`Shared` never names a type a feature declares. A contract both sides speak,
such as `LibrarySelection`, `PlaybackDelivery` or `StoredAccount`, lives in
`Shared`. Feature state reaches shared views the other way round: the app
injects the active `JellyfinClient`, the Downloads store as
`ItemDownloadPresenting` and the player as `PlayerCoverState` through the
environment, and Downloads sets `ImageCache.localArtworkURL` at launch.

Home's row order is data. `HomeSectionPreferenceResolver` owns the default
order, the viewer's arrangement and which rows are hidden. `HomeView` draws
one row per resolved identifier. A new row needs both an entry in the
resolver's list and a branch to draw it, and the unit suite fails if either is
missing. [Home Screen Sections](jellyfin-api.md#home-screen-sections-plugin)
rows join that arrangement as discovery content. First load and refresh
publish the native rows independently. The plugin catalogue and its sections
share a ten-second deadline. A timeout preserves existing rows, and only the
latest request for the current sign-in and arrangement can change them.

## State and ownership

- `@Observable` stores are owned with `@State` where their lifetime begins.
  The default isolation is `MainActor`, and DTOs and other off-actor values are
  `nonisolated`.
- Async loading runs from stable `.task(id:)` roots, so a loading-state change
  never cancels its own work. Late results are dropped on account, query or
  filter changes.
- `SessionStore` owns the one `TrackPreferencesStore` and the one
  `SubtitlePreferencesStore`, and points them at the active account.
  Settings, the player and the setup read those two. Each store saves its
  whole record on a change, so a screen that made its own would save a stale
  copy over what another screen wrote.
- `SessionStore` owns the active account and its `SeerrSessionStore`.
  `RootView` switches between connection phases, which are states, not pushed
  destinations:

```text
welcome → needsServer → needsSignIn → settingUp → offeringSeerr → signedIn
                              ↑                                       ↓
                           choosingAccount ←──────────────────────────┘
```

- A fresh install opens on `welcome`. Change Server and signing out of the
  last account go to `needsServer`, never back to the welcome.
- `settingUp` follows only the install's first sign-in. Add Account, signing
  in again and every later account go straight to `signedIn`.
  `SetupWizardView` asks four things, a step each (`SetupStep`): the theme
  and Seasonal Themes, the audio and subtitles a title starts with, how
  subtitles look, and whether to send diagnostic reports. Each step shows the
  setting's current value and writes straight to the store its Settings page
  uses, so Continue alone changes nothing and Skip Setup leaves at once.
  Nothing records that the setup was seen: an install that is quit halfway
  opens on Home next time. On tvOS Continue holds the focus and Menu goes
  back a step.
- `offeringSeerr` comes after the setup, and only when the server has no
  Seerr address yet. Its screen connects Seerr with the Jellyfin sign-in, and
  Settings keeps the full setup.
- The regression bootstrap never makes a first sign-in, so
  `-debug.setupAtLaunch YES` opens the setup after it in a DEBUG build.

Accounts:

- An account is a server/user pair, keyed `{serverURL}|{userId}`.
  UserDefaults holds account metadata and the active account ID, and Keychain
  holds each token and the install's device ID.
- Launch restores the last usable account. Keep the idempotent legacy token
  migration.
- Add Account uses a separate draft session seeded with the current server
  but no credentials. A successful, current verification commits and
  activates it. Cancel leaves the active Jellyfin and Seerr sessions intact.
- "Who's watching?" is the `choosingAccount` phase at launch and after
  sign-out. The tvOS profile button, Settings' Switch Profile and, on iOS,
  the row under the profile at the top of Settings open the same
  `AccountPickerView` over the app through `openProfilePicker` (a
  full-screen cover on tvOS, a sheet on iOS), leaving
  the active account in place: Back or choosing it again closes the picker,
  and Add Profile or choosing another profile closes it before the draft
  session opens or the switch happens. Profiles group by server
  (`ProfileGrouping`), most recently activated first. Activation stamps
  `lastUsedAt`, so compare accounts by `id`, never whole. Under each name the
  picker shows what that profile is watching: one `Items/Resume` per profile
  with its own token (`SessionStore.latestResume(for:)`), sent only once its
  server answered the status probe, off the active session so a rejected
  token never starts a re-sign-in, and filled in as answers land.
- Sign-out revokes and forgets the account and clears its local data.
- Seerr sessions are scoped to the Jellyfin account and the Seerr origin.

`SyncPlayStore` sits in `SessionStore` beside `SeerrSessionStore` and follows
the active account through `synchronizeAccountContext()`. A group belongs to
the account that joined it, so switching accounts or signing out leaves it.
`RootView` injects the store, and the iOS UIKit player host injects it again
because that presentation rebuilds the environment. The store owns membership
(socket, clock, group, queue), and `GroupPlaybackDriver` owns playback and holds
`PlaybackController` weakly, never an engine. See [Watch
Together](playback.md#watch-together-syncplay).

`DownloadStore.shared` (iOS only) is the single owner of offline downloads:
the per-account manifest, the background `URLSession` and each file's artwork.

- `SessionStore` activates it on restore, switch and sign-out. Removing an
  account removes its downloads.
- The delegate runs on `OperationQueue.main`, so commands and callbacks share
  MainActor ownership. Completion checks the attempt, keeps the temporary file
  and persists the manifest before the callback returns.
- The active account uses its observed manifest, inactive ones their stored
  manifest. Generation and attempt checks guard anything that suspends.
- `DownloadArtworkIndex` is a separate lock-protected snapshot for background
  image loaders.
- A card's menu closes before its download is decided, so the store keeps
  that download's alerts in `menuPrompts` and `RootView` presents them. An
  alert from the root cannot show over a sheet or cover, so a card with the
  download menu never sits in one.

## Refresh and navigation

- Only `RootView` observes foreground transitions. It advances the shared
  `ServerSyncState.generation`, and each screen reconciles its own data.
- `ServerRefreshModifier` adds manual refresh and a five-minute cadence to the
  visible, active root browse destination. `MainTabView` gates it by selected
  tab and navigation path, and Home also suspends it while playback is presented.
  Hidden tabs and content behind details never poll.
- A failed refresh keeps existing content, focus, loaded page depth and the
  last good snapshot.
- Seerr's detail refresh is separate: 30 seconds while pending approval,
  10 seconds while downloading or importing. Requests are sequential, stop
  when the detail goes inactive or terminal, and reconcile at once after
  foregrounding or moderation. Static metadata stays out of that loop.
- Home, Discover, Library, Search and Settings are stable tabs. Route identity
  belongs to `ContentNavigationRoute`. `MediaItem` keeps value equality so
  updated progress and metadata reach SwiftUI.
- Every browse stack registers both route enums and keeps a heterogeneous
  `NavigationPath`: a person page's TMDB titles open Seerr pages from Home
  and Library too, and a typed `[ContentNavigationRoute]` path silently drops
  a Seerr push. The person page is reachable
  from both, `.person(Person)` for a library person and
  `SeerrNavigationRoute.person` for a TMDB one. `PersonPageModel` links the
  two through the TMDB id.
- After playback dismissal, the underlying screen refreshes only once
  `client.playbackReports.settle()` returns, but the dismissal itself never
  waits for that report.
- Queue progress, the collections and playlists a viewer is working
  through, lives on the server in Lagoon's display preferences
  (`QueueProgressRecord`), so every device shares it. The player records an
  entry whenever a list entry starts. Home reads it beside Continue Watching
  and Next Up, on load and in `refreshProgress`, and asks the server's watch
  state what each entry means (`QueueProgressResolver`): a part-watched
  title's card gets the list's label and continues the list, the next title
  joins Next Up by when it was last watched, and a finished list is
  forgotten. Top Shelf stays the server's Continue Watching, where a
  part-watched list title already appears, but it carries no list context.

## Reusable components

Use these before writing a screen-specific copy:

| Need | Existing implementation |
| --- | --- |
| Poster and landscape cards, horizontal browsing | `MediaCards.swift`, `MediaRail.swift` |
| Item, series, collection, and Seerr detail composition | `DetailPageScaffold`, `DetailHeader` and `DetailMetadataHeader`, `DetailActionLayout` with `DetailLayout`, `DetailCircleButton`, `TitleArtView`, `CastStrip` (Jellyfin people or Seerr `CastCredit`s, each opening their person page), each in its own file in `Shared/UI/`, and `DetailPlayActions` in `Features/Detail/` (Play or Resume, From Beginning and a caption) for the film and collection pages |
| Adaptive actions, metadata wrapping, poster sizing | `AdaptiveActionStack`, `MetadataFlowLayout`, `PosterLayout` |
| Loading, retry, and failure presentation | `LoadingView`, `InlineRetryView`, `ErrorStateView` |
| Artwork and palette loading | `CachedAsyncImage`, `ImageCache`, `ArtworkPalette` |
| Theme colours and the profile's theme choice | `Theme`, `ThemePalette`, `ThemeStore`, `ThemeBloomOverlay` in `AppTheme.swift` and `ThemeBloomView.swift` |
| Foreground/manual refresh | `ServerSyncState`, `ServerRefreshModifier` |
| Shared playback with platform presentation | `PlayerEngine`, `playerPresentation`, player overlay views |

Keep a component in its feature until several callers need the same
behavior. Shared business state belongs in an owner, not a generic view
wrapper. [Design system](design-system.md) owns the visual rules.

## tvOS invariants (violating these regresses real bugs)

- Every screen needs a focusable element, or Menu can exit the app.
- A screen that must open on one control sets its focus state when it
  appears, as the setup does for Continue. `defaultFocus` alone is honored
  on tvOS 27 and not on tvOS 26, which opens on a row nearer the middle, so
  check a focus journey on both.
- The collection and playlist page claims focus back for its actions when
  the player closes. There the shared `restoresFocusAfterPlayer` reset left
  focus on the tab bar with the remote dead. Film and series pages do not
  need it.
- A focused button that changes what it is stays one button. Disabling it,
  or swapping it for another view, gives the focus away to the tab bar, and
  Back then leaves the app. The Seerr title page's primary action is one
  button for Request, the request in flight and the status it becomes
  (`SeerrPrimaryAction`), and a second press while the request runs is
  ignored instead of the button being disabled.
- Keep `.scrollClipDisabled()` and rail focus padding. Episode rails stay
  mounted while seasons switch, so focus and layout survive loading.
- The hero's focused control sits outside its `.id()`-keyed, transitioning
  artwork, so Left/Right changes content without replacing focus.
- `.searchable` goes on Search's content, never on the navigation stack or a
  browse screen.
- Refresh moves with the native tab chrome. Its measuring control stays
  mounted but inert over pushed details, the offset lives at tab scope, and
  Down from Refresh goes to Home's hero. It must never stay hittable over
  lower rails.
- The profile button sits beside Refresh at the top left, on the tab bar's
  side of it, with the time inside its glass before the portrait, as on the
  Apple TV Home Screen. The time is part of the button, not a second focus
  target. It is on the same `TopChromeButton`: focusable only while the tab
  bar or a top chrome control has focus, and one Left from Home, the first
  tab. The tab bar claims every sideways move in the top chrome and SwiftUI
  ignores a UIKit focus request, so Left to Refresh and Right back are
  cancelled in `shouldUpdateFocus` and taken through `FocusState`, as Down
  is. At the top right it was reached only Right from Settings, the last
  tab, so from Home every tab lay in between. Refresh's slot stays mounted
  where Refresh is hidden, so the button keeps its place. It shows over
  every content tab's root and every Settings page
  (`MainTabView.showsProfileButton`), and like Refresh, a pushed detail hides it
  and swaps its identifier to `profile.button.inactive`. Focusing a tab
  selects it, so it is reached only from Home, and Down goes to Home's hero,
  never sideways to the tab bar. tvOS does not restore focus after a cover
  closes, so the button takes focus back itself when the picker it opened is
  dismissed (`TopChromeButton.reclaimsFocusAfterPresentation`).
- Top Shelf reads a sanitized local snapshot and artwork. The extension gets
  no credentials and makes no network calls. Keep its extension product type
  and `_NSExtensionMain` entry point.

Touch and remote input rules are in
[Playback](playback.md#controls-and-presentation). Top Shelf composition, Seerr
status and Discover's rail layout are in the [engineering
notes](reference/architecture.md).

## Refactoring priorities

- Extractions follow queue and resource ownership. Line count alone never
  justifies splitting a coupled implementation.
- Keep the [playback invariants](playback.md#lifecycle-and-memory). Validate
  an ownership change with dismissal and replay, episode handoff, PiP and
  hardware performance, plus both builds and the tests.
