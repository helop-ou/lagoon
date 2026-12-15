# Playback

All media plays through the `PlayerEngine` protocol and Lagoon's
sample-buffer engine, and the UI talks only to the protocol. Never add an
AVPlayer or mpv path. Implementation details are in the [engineering
notes](reference/playback/README.md).

## Ownership and pipeline

```text
PlaybackController
  ├─ Jellyfin negotiation, subtitles and system media
  ├─ PlaybackReportingSession → start/progress/stop and report ledger
  ├─ PlaybackSuccessorPreparation → next title negotiation
  ├─ PlaybackDiagnosticsSampler → optional HUD and decode trace
  ├─ PlaybackIncidentMonitor → opt-in incident sampling
  └─ PlayerEngine (LagoonEngine package)
       → a picture, a clock, a byte cache, and a verdict when it fails
```

Playback lives in `Lagoon/Features/Playback/`. `PlaybackController.swift`
owns the session, and `Views/VideoPlayerView.swift` retains it with `@State`.
Surfaces, controls, overlays and PiP presentation are in `Views/`.

Demux, decode and render are **not in this repository**. The `LagoonEngine`
package knows nothing of Jellyfin, accounts or SwiftUI: it takes a media
source, track metadata and an optional credential, and returns a picture and
a verdict. Start at [the engine
guide](https://github.com/helop-ou/lagoon-engine/blob/main/docs/engine.md).
This repository decides what to hand it and what to do with what comes back.

What the player shows about a title is declared here too, and the engine
never sees it. `PlayerItemInfo`, `PlayerChapter` and `NextUpEpisode` are in
`Session/`. `MediaSegment` and `TrickplaySource` are in
`Lagoon/Shared/Models/`, because the Jellyfin client builds them.

## Network transport

The engine owns the transport: every HTTP open goes through URLSession, and
its libavformat has no network stack. The app supplies the credential.

- Build media authorization in the shared helpers and pass it with the
  request. Credentials go in the authorization header, never in the URL.
- Endpoint and cross-origin rules stay in the shared authorization helpers,
  not at call sites.
- `BoundedDownload`'s size caps are a transport safeguard, unrelated to the
  offline [Downloads](#downloads) feature.

## Stream resolution

`DeviceProfile` advertises the device's codec envelope. Negotiation and the
failure-driven delivery ladder go direct play → remux → video transcode.

- Only the transcode rung has the 1080p ceiling.
- Both remux and transcode require the server's `TranscodingUrl`. Ignore
  `SupportsDirectPlay` and `SupportsDirectStream` on those attempts. Without
  a playlist, stop with `noRoute` so the player cannot reopen the same file.
- Moving down a rung keeps the failure cause and the resume position.
- **Descend only on the engine's verdict about the samples.** `.undecodable`
  skips remux and is one-way: it costs a reload, the embedded subtitle tracks
  and server CPU per viewer, so a failure that says nothing about the
  bitstream must never reach it.
- **A `.delivery` verdict never skips to the re-encode.** It goes to remux
  first, and only a remux that fails too, for either cause, falls to the
  transcode.
- **A source that refused ends the ladder.** When the engine reports what
  the network answered (`PlaybackEngineFailure.transport`), a 401, 403, 404
  or 410, an untrusted certificate, no network or an unreachable host stops
  the ladder at once (`PlaybackSourceRefusal`). Every rung comes from the same
  server with the same sign-in over the same network, so each would fail the
  same way. The viewer is told what they can do instead. A 5xx, a timeout or
  a dropped connection still descends.
- **A start that stops getting anywhere ends in an error, not a rung.** The
  engine has no stall detection before its first frame, so the controller's
  start watchdog gives up and reports `playback.startStalled`. Give the
  transport time to retry before declaring the start idle. Only an engine
  failure can advance the ladder. See the [diagnostics
  reference](reference/playback/diagnostics.md#detectors-and-thresholds).

The engine guards its own verdicts: a reclaimed decode session is rebuilt,
not reported undecodable, and a just-flushed renderer refuses a non-keyframe.
See the engine's [stream recovery
notes](https://github.com/helop-ou/lagoon-engine/blob/main/docs/reference/stream-recovery.md).

Codecs:

- Progressive H.264: decoded ahead through VideoToolbox, and the compressed
  sample-buffer path only when no session can be made.
- Interlaced H.264: software decode, deinterlaced on the GPU at field rate,
  on the stream's probed field order, never the server's flag.
- HEVC: decoded ahead through VideoToolbox.
- AV1: hardware where available, the repo-built dav1d otherwise.
- Other supported legacy codecs: bounded software decode.
- E-AC-3 JOC keeps its compressed Atmos path. TrueHD decodes to lossless LPCM
  without its Atmos objects.
- Codec limits and HDR routing live in the profile and decode policy, never
  in views.
- iOS metered-path limits apply to static and streaming bitrate offers and can
  be overridden in Playback settings.
- Maximum Quality (Auto by default) caps a remote server below its measured
  link unless the link reads fast, and repeated stalls offer the viewer a lower quality. Neither moves
  the delivery ladder. See [what a remote link is
  offered](reference/playback/stream-resolution.md#what-a-remote-link-is-offered).
- **Every transcode is said on screen** (`PlaybackTranscodeNotice`), once the
  picture is up. When only a cap made the server convert a file this device
  plays as it is, the corner offers Play Original, which re-negotiates the
  item with every cap off. Any other reason is information only, every time.
  A remux copies the picture and sound and says nothing. See [telling the
  viewer](reference/playback/stream-resolution.md#telling-the-viewer-about-a-transcode).

**HDR10+ needs no code.** VideoToolbox attaches the dynamic metadata to each
decoded frame (an undocumented `HDR10PlusData` attachment with the T.35
payload, country code 0xB5 first), it rides through the queues, and tvOS
engages HDR10+ on a capable display. Verified on an Apple TV 4K (3rd
generation) with an HDR10+ panel: `HDR10Plus` and `DOVIWithHDR10Plus` titles
badge HDR10+, `DOVIWithHDR10` badges plain HDR. A display without Dolby Vision
falls back to the base layer and still uses the HDR10+ metadata, so no
display-capability check is needed. When checking by eye:

- Screen mirroring from the Apple TV disables HDR output, so any badge read
  with it on is meaningless.
- The panel shows no badge in Filmmaker Mode.

**Dolby Vision outside the spec direct-plays only over an HDR10 base layer.**
Jellyfin calls it `DOVIInvalid`: profile 8.6, or colour tags that disagree
with the profile. No profile condition sees the transfer, so the profile
accepts the range and `DolbyVisionBaseLayer` refuses direct play unless the
transfer is PQ, sending the rest to the remux rung. The engine signals 8.6 as
8.1, because VideoToolbox will not open an 8.6 session.

Subtitles come from embedded streams or Jellyfin's permission-gated routes,
and there is no direct provider login. Disc images use the app's bounded byte
source and UDF handling.

See [negotiation and
delivery](reference/playback/stream-resolution.md#stream-resolution), [disc
images](reference/playback/stream-resolution.md#disc-images) and [decode
details](https://github.com/helop-ou/lagoon-engine/blob/main/docs/reference/decode.md).

### Audio track selection

`TrackSelectionPolicy` picks automatically: the viewer's audio mode, then
preferred languages, then Jellyfin's default. Some releases defeat all three
(The 100's season-one remux has five untagged audio streams, four identical
DTS 5.1, and the default is the first, Russian). There, the viewer's
correction decides.

Within the language the mode picks, the main track comes first, a described
track second and commentary last, and Jellyfin's default moves to the main
track in its own language when it names one of the others. Jellyfin passes no
flag for either kind, so both are read from `MediaStream.title`. When the
system's Audio Descriptions setting is on, the described track comes first
instead, but never from another language. Carry and memory still apply on
top, so a viewer who picks the commentary keeps it.

`AudioTrackMemoryStore` keeps one audio choice per series (per item for a
film) per account, written through to `UserDefaults` so it survives closing
the player.

Recording:

- Record when the viewer chooses, from the engine's `onTrackSelectionChanged`.
  Only `selectAudioTrack` fires it, and only the track panel and system
  now-playing menu call that, so every stored value is deliberate.
- Never read the selection back at exit: by then the scope, layout and engine
  may belong to the next episode.
- The write is guarded to the current engine and skipped when the engine's
  track count differs from the server's layout. A remux or transcode rung
  delivers one track where the source lists several, so ordinals do not
  transfer.
- Choosing what automatic selection would have picked _forgets_ the override,
  so later preference changes still apply.

`AudioTrackMemoryPolicy` applies it as a ladder: a description naming exactly
one track, then the remembered position if the layout fingerprint is
unchanged, then the first track in the right language. Ambiguity is a
failure, not a coin flip. Position only decides between identically tagged or
untagged tracks, never against a specific description, and a re-tagged
release or added commentary track retires it.

Match on `MediaStream.title`, never `displayTitle`: Jellyfin builds the
latter from codec and layout, so all four DTS tracks display as
`DTS-HD MA - 5.1`. The engine appends the position to colliding track names so
rows can be told apart and recognised later.

### Subtitle track selection

The same ladder, in subtitle ordinals: embedded tracks, then external ones,
with 0 meaning none. `SubtitleTrackMemoryStore` keeps one choice per series
per account under its own key. Both keys are in
`AccountLocalData.perAccountKeyPrefixes`, so forgetting the account forgets
the choices. Both stores are `TrackMemoryStore` (re-read,
merge, evict, persist), but the policies stay separate because layout shape
differs and off is a valid answer.

- **Off is stored like any other choice.** It is the choice a server default
  most often overrules, and it describes no track, so no layout change
  retires it.
- A subtitle layout's shape includes forced, hearing-impaired and external,
  the distinctions a release makes between same-language tracks.
- Subtitle search appends tracks mid-episode, so the write requires at least
  as many engine tracks as the captured layout, not exactly as many, and
  refuses an ordinal pointing at an appended track.
- **System Setting follows the device's caption display type**: Forced Only,
  Always On or Automatic. Within it the viewer's language comes before the
  full-dialogue preference, so a signs-titled track in their language beats
  a full track in another.
- **Closed captions are a choice, not a track in the layout.** The engine
  finds the captions carried in the video (CEA-608) only when the first one
  is read, which can be minutes in, and then lists them last, as Closed
  Captions. Jellyfin reports no stream for them. So choosing them is
  remembered and carried as captions (`RememberedSubtitleChoice.isClosedCaptions`,
  `Carry.subtitleClosedCaptions`), never by ordinal, and the title starts on
  whatever it would have started on. `PlayerClosedCaptions` picks them when
  they turn up, unless the viewer has changed subtitles since.
- **Settings that always show subtitles ask for captions where no track
  exists**: Always, or System Setting with the device on Always On, on a
  title with no subtitle stream. Captions picked that way are automatic, so
  they are not remembered, and turning them off is.

### The track plan

`PlaybackTrackPlan` owns one attempt's selection and is rebuilt with every
engine. It applies, lowest first: automatic selection, the choice carried
from the previous episode, the choice remembered for the show, then the bench
hook. It also holds what recording a later choice needs: the scope, the
layouts and what automatic selection picked. `PlaybackTrackPlanTests` pins the
order, so keep it.

The carry matches audio on the file's `title` and subtitles on Jellyfin's
`displayTitle`. The difference is deliberate: a subtitle's display title names
its forced and SDH flags, which tell same-language tracks apart.

## Lifecycle and memory

These are the app's obligations. The engine's own (two-phase stop, never
reviving a stopped engine, queue watermarks, decoded-frame budgets) are in
[the engine
guide](https://github.com/helop-ou/lagoon-engine/blob/main/docs/engine.md#lifecycle).

- **The controller owns the engine. Player views hold it through
  `@PlayerEngineRef`, and view builders and gesture closures never capture an
  engine strongly**: SwiftUI can keep old view values after an episode
  handoff. The engine cannot enforce this, and it has regressed most often.
- Network reporting never blocks dismissal.
- An episode hand-off, a Watch Together item change and a delivery fallback
  replace the engine through one `restart`: stop with the surface kept, wait
  for the outgoing engine to release the display layer, then start. If it
  does not, the player stops with an error rather than attaching a new engine
  to a layer the old one still owns.
- The byte cache belongs to the engine. `prepare` takes an item ID and a
  delivery and decides whether to cache. `stageSuccessor` warms the next
  episode. `bufferState` feeds the scrub bar. Nothing here builds a cache
  session or runs a fill loop. The engine enforces one active scope and at
  most one staged successor across engine replacements. Exit, failure,
  account replacement and handoff retire scopes. The cache is transient, not
  an offline library.
- Do not replace queue ownership with unstructured tasks during a file
  reorganization.

### Downloads

Before negotiating or consulting a prepared successor, the controller asks
`DownloadStore` whether the item is a finished download. If so, playback
starts without the network: no negotiation, `playbackInfo` or `streamURL`, just
direct play from the file on disk, with no cache scope in front of it.

- **Track metadata.** An original-quality download is the source file, so its
  stream list drives audio and subtitle selection as usual. A High/Standard
  download is a server transcode (different container, one audio track, no
  external subtitles), so the controller passes empty track metadata. The
  engine and selection policies fall back to what the file demuxes to, and only
  language and title labels are lost.
- **No chapters, trickplay or skip segments offline.** Those requests are
  skipped, not awaited, because an unreachable server would burn the full
  request timeout before the engine starts. This is an accepted gap.
- **The start report is not awaited** for a download, so an unreachable
  server never delays the progress loop, HUD or next-up warm-up.
- **Position.** A download resumes from its locally recorded point, not the
  server's. Start from beginning still starts at 0. Stopping records the
  position with `DownloadStore.recordPosition`, cleared in the last 2% of the
  runtime.
- A failed stop can queue a `PendingPlaybackReport` for any item while the
  original sign-in and download manifest are still active. Flush these on
  reconnect only for the matching server and user.

### Group transport hooks

The engine exposes four hooks for server-driven transport: `clockPosition`,
`play(atHostTime:)`, `setCorrectionRate(_:)` and `onSeekReady`. [The engine
guide](https://github.com/helop-ou/lagoon-engine/blob/main/docs/engine.md#driving-the-clock-from-outside)
states their contracts. Two matter constantly here:

- `clockPosition` is the synchronizer's clock, never the optimistic position
  a seek sets before anything is demuxed. A Buffering report must carry it.
- `setCorrectionRate(_:)` is not `rate`. `rate` stays the viewer's choice and
  is what the speed row and Now Playing show.

The controller is the boundary, and a group driver never holds the engine.

- It starts playback with `start(startPosition:startPaused:)`. The server's
  position outranks every resume rule, and a member can wait primed and
  paused until the group starts.
- It drives `playGroup(atHostTime:)`, `pauseGroup()`, `seekGroup(to:)` and
  `setCorrectionRate(_:)`, reads `clockPosition`, and listens to
  `onEngineReady` and `onClosed`.
- Group transport is separate from viewer controls, so the driver can turn
  the viewer's Play and Pause into group requests without recursing into
  itself.
- The wiring lives in `start`, so episode handoff and delivery fallback carry
  it to the successor engine.

### Watch Together (SyncPlay)

`SyncPlayStore` (`Lagoon/Features/SyncPlay/`) owns membership: socket, clock,
group, queue. `GroupPlaybackDriver` owns everything that touches playback,
holding the controller weakly and the engine not at all.

- **The viewer's transport is a request.** Play, pause, seek, skips, scrub
  commit and the lock screen go to `groupTransport`. Nothing moves locally, and
  the server's echo moves every member. Audio track, subtitles, audio delay
  and speed stay local.
- **A report says where the engine is, not where it was.** `beginPlayback`
  anchors the clock before announcing the end of buffering. A Ready more than
  half a second off earns a corrective `Seek`, and a wrong report stalls the
  room.
- **Open the socket before joining.** Joining mid-handshake loses
  `GroupJoined` and the `PlayQueue` update, and the member never hears from
  the group again.
- **Leaving the player is not leaving the group.** `onClosed` posts
  `SetIgnoreWait(true)`, and `rejoinPlayback()` reopens where the group is now,
  not where the last command pointed.
- **Waiting is not buffering.** A member primed and paused at the group's
  position is not stalled, and the spinner says so.
- Drift is corrected by `SyncCorrectionPolicy`: nothing under 60 ms, a rate
  nudge through `setCorrectionRate` up to 1.5 s, a seek beyond. Never by
  changing the viewer's `rate`.

To verify with two members: `-debug.syncPlayJoinGroup <name>` joins after the
regression bootstrap, and `-debug.playbackHUD YES` shows the `Sync:` line.

Opening, command handling, `SyncPlayGroupSession`'s refusal rules, the sheet
and panel tab, notices and account switching are in [Watch
Together](reference/playback/watch-together.md).

### The player's Observation scope

Observation subscribes to the reads that actually run, so:

- The player root never reads `timePosition`, current subtitle values or other
  tick-rate state in its body, modifier IDs or animation values. Those reads
  belong in small overlay leaves. The engine's `bufferState` counts: it grows
  all through playback, and read by `VideoPlayerView` to pass down to the
  scrubber it redrew the whole player about three times a second. The
  scrubber and the regression probe read it themselves.
- Return before reading the playhead when there is no applicable segment or
  successor, and avoid position reads in the hidden timeline.
- The panel host's `Equatable` boundary separately shields its interior.
  Keep both boundaries.

See the [scope
measurements](reference/playback/controls-and-reporting.md#the-players-observation-scope)
and the engine's [memory
notes](https://github.com/helop-ou/lagoon-engine/blob/main/docs/reference/frame-loss-bench.md).

## Progress reporting

- `Sessions/Playing` once, progress every 10 seconds, and
  `Sessions/Playing/Stopped` exactly once after capturing the final position.
  Use the `Ticks` helpers.
- A reporting failure never interrupts playback.
- Bind reports to the sign-in that began playback. Recheck it across waits
  and close the ledger even when a profile change discards a pending stop.
  On iOS, the download store's generation also guards local writes across a
  switch away and back to the same profile.
- Presenting screens await `client.playbackReports.settle()` before fetching
  watch state after dismissal. API cache bypass and `MediaItem` value equality
  are both needed for the new resume point to reach the UI.
- Test far enough into a title to pass the server's resume threshold.

See [reporting
details](reference/playback/controls-and-reporting.md#progress-reporting).

## Controls and presentation

**The rail:** a `.glassEffect(.clear)` capsule behind the played and buffered
fills, on both platforms. The glass is a static full-width shape, so the
playhead's 0.1 s updates move only the fills. It keeps one height,
`Metrics.scrubberHeight`, so it is easy to see and to drag. Glass over live
video costs the compositor, so bench any change to it.

**Audio options:** the panel's Audio tab keeps Audio Delay and, when the
title has subtitles, Subtitle Offset side by side, both 0.1 s steps.
Positive shows subtitles later, and text, bitmap and styled tracks all move.
An offset fixes a subtitle file rather than one viewing, so
`PlayerSubtitleOffset` keeps it per item while the app runs
(`SubtitleOffsetMemory`) and gives it to every engine the controller makes
for that item: a fallback rung, a replay or a reopened player starts in
step.

**Subtitle sync:** a side-loaded subtitle syncs itself to the audio, usually
within 2 to 3 minutes, unless Settings, Subtitles, Sync to Audio is off. A
two-core device (the Apple TV HD) never listens, as it would cost about a
tenth of a core beside playback, and hides the setting
(`SubtitleSyncSupport`). The
engine does the listening and decides when the subtitles move; see the
engine guide's Subtitle sync. The app only turns it on, tells the viewer and
remembers the result:

- `SubtitleSyncNoticeToast` speaks when the subtitles move, saying the whole
  shift from the file's own timing ("Subtitles now appear 1.2 s later"), so a
  later move reads like the first. Listening starting, a later move under
  0.5 s and a restored timing say nothing. The toast is a leaf that reads
  `subtitleSync` in its own body, and never takes focus.
- A sync the viewer asked for with Sync to Audio
  (`PlayerSubtitleSync.isRequested`) also says how it ended when nothing
  moved: "Subtitles are already in sync", or "Couldn't sync these
  subtitles" when the engine gives up (`subtitleSyncGaveUp`). An automatic
  sync stays quiet about both.
- When the engine pauses listening because playback is under strain
  (`subtitleSyncPaused`), a sync the viewer asked for says "Subtitle sync
  paused to keep playback smooth" the first time for an item while the app
  runs (`PlayerSubtitleSync.announcesPause()`), and never when it listens
  again. The panel says so until a timing is found, then shows the timing.
- The Subtitles tab shows the state under the track list, with Undo Sync once
  the subtitles have moved. Undo returns the file to its own timing for the
  rest of the app's run. Subtitle Offset still nudges on top of a synced
  timing.
- Sync to Audio, in the same place, asks the engine to sync the selected
  file whatever the setting says (`requestSubtitleSync`). It is offered for a
  side-loaded file nothing is syncing: the setting is off, the viewer undid
  it, or 15 minutes found no match, which the tab says as "No match found"
  (`SubtitleSyncText.offersRequest`). A request takes an undo back and an
  undo the request, and `SubtitleSyncMemory` keeps the request with the
  file, so the next engine for the item listens to it again. Embedded tracks
  are not offered it: the engine syncs side-loaded files only.
- Each file keeps its own result. The engine brings a file's timing back when
  the viewer switches back to it, and `PlayerSubtitleSync` keeps the timing
  or the undo per item and file while the app runs (`SubtitleSyncMemory`),
  as the offset is kept, and hands it to the next engine for that item. It
  names a file by source and Jellyfin stream index, not by engine track
  number, which shifts between direct play and HLS.

**Sound:** Night Mode, Dialogue Boost and the channel limit (Off, 5.1,
Stereo) live behind the player's own Sound button, not in the panel: in the
iOS toolbar beside Info, and on the tvOS row. On both it is a UIKit `UIButton`
with a system `UIMenu` (`PlayerRowMenuButton`), which reports when it opens:
a SwiftUI `Menu` does not, so the iPhone's controls faded under an open menu
and took it with them. The channel limit is in Settings, Audio too, since it
suits the room. A limit changed in the player is kept as the preference. All
three are per-account preferences
(`TrackPreferenceValues`), become the engine's `AudioShaping`, and are set
before `prepare` so a title opens shaped. A toggle in the player applies at
once with a short re-demux and is kept for the next title. While any of them
is on, audio decodes on the device, so Atmos plays without its height
channels, which Settings, Audio says.

Two more live only in Settings, Audio, because they suit the room and not a
moment. Keep Subwoofer Channel has the engine mix the LFE into a stereo
downmix, which drops it otherwise, for speakers with a subwoofer behind a
stereo connection. It is offered only with the limit at Stereo, and by itself
decodes nothing. Raise Quiet Films gives the engine a loudness target of
-24 LUFS, where television is mixed: a film that measures quieter is lifted
towards it, by 12 dB at most, and a louder title is left alone. It decodes
on the device like the rest. A toggle in the player keeps both.

**Episodes:** the season of the playing episode, or every entry of a
collection or playlist, with the playing one marked (`PlayerEpisodeList`).
`PlayerNeighbours` resolves it, and the title the previous button goes to,
for each title the controller starts. A season is fetched once after the
title starts and kept for the player's life, so moving through it needs no
new request. Choosing a row plays it through
the same hand-off as previous and next, and in a list moves the queue there,
so next follows on from it. A movie outside a list has no button, and neither
does a Watch Together group, where the group changes the item.

**Picture in Picture** is a button in the player, not the panel: in the iOS
toolbar and the tvOS row, shown only while it can start or stop
(`PlayerPictureInPictureButton`).

**Zoom to fill** is touch only. The picture rests at one of two sizes, as in
the system player: fit, the whole picture with bars where the shapes differ,
and fill, scaled until it covers the screen with its edges cut off
(`PlayerPictureScale`). A pinch moves it through every size between the two:
the picture follows the fingers, gives a little past either end, and settles
on the other size once the fingers have carried it a third of the way there
(`PlayerPicturePinch`). A toolbar button does the same for someone who
cannot pinch. So that there is a size in between to show, the layer always
fits (`resizeAspect`) and fill is that picture scaled up
(`PlayerPictureZoomSurface`), never `resizeAspectFill`, which has only the
two states. The scale comes from the layer's own size, out to the screen's
edges: the view around it stops at the safe area, and measuring that left
bars on every side. The pinch's live size is read in that one small view, so
a pinch redraws it and not the player. The pinch sits on the whole player
beside what its children take, since two fingers land on the transport as
often as on free picture, and it holds the swipe down off for a moment
(`PlayerPinchGuard`): one finger of a pinch can travel far enough to look
like the swipe that minimizes. The choice is kept on the device
(`playback.pictureScale`), not per account, because it suits the screen. The
player holds it as view state and stores it by hand: `@AppStorage` delivers
a change after the animation that made it, so the button's zoom jumped and a
pinch let go halfway snapped the rest. Fill
is on offer only where it changes the picture and still shows at least half
of it, so a remembered fill waits while a phone is held upright, and the
button hides there. Subtitles keep the layout they have in fit: a cropped
picture must not take a subtitle off the screen with it, at the cost of an
authored sign no longer sitting exactly on the zoomed picture. tvOS always
fits.

**iPhone and iPad controls:**

- A surface tap toggles the transport. Centre play/pause and ±10 s buttons use
  `.glass(.clear)`.
- While playing, controls fade after four seconds idle. Paused playback,
  VoiceOver and an active fold keep them up (with the options sheet closed):
  `PlayerTransportVisibility`. Hidden controls
  disable hit testing and are accessibility-hidden. The layout stays mounted,
  so fading and toolbar safe-area changes cannot shift the centre cluster.
- Double-tapping either half seeks 10 s without revealing controls. Repeats
  within the 700 ms feedback window add up, and changing direction resets.
- Dragging the timeline previews trickplay and commits on release. Skip and Up
  Next take direct taps. Close, Episodes, Sound, Zoom, Picture in Picture and
  Info are in the native toolbar. Episodes opens a native list in a popover (a
  sheet on a phone), Sound a native menu. The options sheet suppresses surface
  interaction.
- Previous and next sit outside the ±10 s buttons, in the same clear glass,
  when the queue has a title on either side (`PlayerEpisodeButtons`). A
  missing side keeps its slot, so play/pause stays centred. Next takes Up
  Next's path, previous the same hand-off backwards, and neither shows in a
  Watch Together group.
- Swipe up over free video opens the options panel. Swipe down drags the whole
  player and, past the threshold, minimizes it into Picture in Picture (or
  closes it where PiP is unavailable). The timeline drag and every button win
  over the swipe.
- The player follows device orientation and never forces a rotation. Audio
  uses movie-playback behavior: volume keys control output, and Silent Mode
  does not mute.

**A partly folded iPhone Duo** gives the picture one side of the fold and the
controls the other (`FoldSplit`, read by `onFoldSplitChange` on the player's
own stack). The controls then have no picture under them to uncover, so they
stay up for as long as the fold is active.

- Folded like a laptop, the picture is above the fold with its subtitles,
  spinner and seek feedback, and the transport and the centre buttons are
  below. The toolbar's buttons move to the bottom bar, since above the fold
  they would lie over the picture for good. A skip, Up Next, quality or
  transcode prompt lies over the picture's corner, clear of the subtitles: the
  half below has no room for one beside the centre buttons.
- Folded like a book, the picture is before the fold and everything else is
  after it, laid out as on a phone held upright.
- The layout is the player's own and not `ArrangementView`'s. Only insets
  change with the pose, so the video surface keeps its place in the view tree
  and the engine never notices a fold, and `foldFramesOverride` can stand in
  for the fold in `PlayerFoldSnapshotTests`.
- Loading, a failure and the spinner between episodes take the picture's side
  (`onFoldSide`).
- Checked only with a stand-in fold. The poses themselves need DeviceHub or a
  device, since no simulator command folds one.

**Background (iOS).** Locking the phone or leaving the app keeps playing under
the `audio` background mode. The picture is dropped until the scene returns,
unless PiP shows it. AirPlay does not keep it: the sample-buffer layer sends
an AirPlay receiver audio only, and only mirroring carries the picture. Lock screen controls drive the engine. Skip
and Up Next are decided by `PlaybackAutomation` off the engine's clock, never
in a view body, so intros are skipped and the next episode starts with the
screen off. tvOS pauses on background, drops the picture and restarts it on
return, as a phone does. See [system
integration](reference/playback/system-integration.md).

**Countdowns:**

- Action and visible fill share a monotonic deadline, and only the fill
  redraws, so a newly mounted overlay shows elapsed progress at once.
- Countdowns run on wall time and can fall due during a stall. A skip due
  while buffering waits until the picture moves (seeking would spend the
  buffer the stall is waiting on), and is taken only if the playhead is still
  inside the segment. Select and a tap go straight through.
- In a list queue (a collection or playlist) the Up Next card still appears
  at the credits, but its countdown waits for the file's last seconds, so a
  scene after a movie's credits plays. Its bar follows the playhead from the
  card to the end of the file instead of the deadline, so it never sits empty
  through the credits or restarts when the final countdown begins.
- An accepted hand-off keeps its card through `playNext` while the successor
  prepares, so the offer never looks withdrawn.

**Still watching:**

- Ask If Still Watching is off until the viewer turns it on in Settings,
  Playback, and applies only where the next episode plays automatically.
- `StillWatchingWatch` counts the items autoplay has started since the last
  input. Once three have played and 90 minutes have passed, the next Up
  Next card gives way to a question and nothing counts down behind it. Both
  have to pass, as in Jellyfin's own prompt, so a run of short episodes is
  not asked about every half hour.
- Keep Watching starts the count over and brings the card and its countdown
  back. Stop makes the episode the last one, as Back on the card does.
  Don't Ask Again turns the setting off. Unanswered, the file ends and the
  player closes.
- Input is any press or touch in the player, the viewer choosing an episode,
  and a transport command from the lock screen or Control Centre. A timed
  skip is not: it seeks through the same call, so the count is taken where
  the commands arrive and not where they land.
- A Watch Together group is never asked. The server starts the next item for
  everyone, so one member's silence could not hold it.

**tvOS presentation:**

- Each screen presents its own `fullScreenCover(item:)`, and the tab root
  has one for a Top Shelf pick and a group start.
- A new `PlayerItem` on a cover that is already up is a new player. A Top
  Shelf pick sends one while a title plays. tvOS then presents the cover
  again: `VideoPlayerView` disappears, which closes its controller, and
  appears again with the same state. A closed controller refuses to start,
  so the view's task gives that appearance a fresh `PlaybackController`.
  Without it the screen stayed on a frozen picture or on Loading until Back.

**iOS presentation:**

- A screen only _requests_ playback through `playerPresentation`. The single
  `playerPresentationHost` at the tab root, `PlayerPresentationHub`, presents
  it and keeps the hosting controller across PiP.
- The swipe down requests PiP, and only PiP's successful start callback hides
  fullscreen. Restore reuses the same controller. Closing PiP or withdrawing
  the request cleans up, and `onDismiss` still reaches the requesting screen.
- PiP shows only the display layer, so the subtitle overlay is gone there.
  While the window shows, `SampleBufferPictureInPicture` has the engine draw
  the chosen subtitles into the frames (`setPictureInPictureSubtitles`) in the
  viewer's subtitle look (`SubtitlePreferencesStore.burnedInStyle`), moves
  that to the next engine on a handoff inside the window, and turns it off
  when the window closes or the player goes. On H.264 with subtitles on, the
  engine re-demuxes as the window opens, a short rebuffer.
- **Never present the host from inside a `NavigationStack` destination.** A
  presenter in a pushed detail page closed the player about a second after it
  opened, from any detail page.
- The host is presented `.overFullScreen`. `.fullScreen` removes the
  presenting hierarchy and re-runs the `.task`s beneath, including the
  regression bootstrap.
- Physical PiP, background and caption acceptance are still open.

**tvOS:**

- The video surface owns focus. Select prioritizes scrub, Skip, Up Next, the
  lower-quality offer, Play Original, then play/pause.
- Up, the one free direction, moves focus to the row of glass buttons above
  the scrubber, beside the title: previous, Episodes, Sound, Picture in
  Picture and next, each only where it has something to do. The speed,
  when it is not 1, and a pause mark sit before the row, centred on its
  buttons. Down or Back
  returns it to the surface, and the transport stays up while a button has
  focus. Episodes and Sound are UIKit buttons whose system menus open above
  them. Episodes is a single-selection menu, which is what has tvOS open it
  focused on the playing episode and not on the season's first. Back closes
  a menu. A row button and an open menu take their own
  Select, so the gate does not arm while one has focus. See
  [putting controls in the
  transport](reference/playback/controls-and-reporting.md#putting-controls-in-the-transport-tvos). `MenuPressGate` takes Select from the responder chain, never
  from the surface's `onTapGesture`: on a Siri Remote the click's touch lets
  `onMoveCommand`'s swipe gesture swallow the tap.
- **A light Siri Remote touch is a separate input that reveals controls. It
  never becomes Select.**
- Menu cancels scrubbing, then dismisses a skip, Up Next, lower-quality or
  transcode prompt in any mode, then leaves the button row, then closes the
  panel, then exits. While a row menu is open Back is the menu's alone.
- In Automatic mode a first Back on Up Next means "not yet": the card returns
  for the last five seconds and the episode still rolls on. Only a Back
  during that final countdown, or in card mode, stops autoplay.
- Keep the mounted panel and remote command ordering intact.

See [remote
reveal](reference/playback/controls-and-reporting.md#siri-remote-transport-reveal)
and [tvOS
gotchas](reference/playback/controls-and-reporting.md#player-view-gotchas-learned-the-hard-way-on-tvos).

## Diagnostic reporting

Unexpected playback and request failures report automatically through
`Diagnostics.shared`: a vendor-neutral hub with a rolling history and an
app-owned Sentry envelope transport. There is no SDK.

- Only keys in `DiagnosticSchema.fields` leave the device. A title, URL,
  message or `localizedDescription` handed to it is dropped and counted.
- A new failure path gives `PlaybackEngineFailure` a `PlaybackFailureDetail`
  with stage, error domain and code, and never rely on its message.
- Record the moment with `Diagnostics.record`, and report with a fingerprint
  that never varies per occurrence.
- Keep `record` cheap and off the pump queues. The hub already runs the sink
  on its own queue.

Detectors, thresholds, limits, tester controls and Sentry setup are in the
[diagnostics reference](reference/playback/diagnostics.md).

## Regression checks

- Build both platforms and run the relevant logic tests.
- `TouchPlayerUITests` covers iPhone/iPad touch and auto-hide.
  `PlayerRegressionUITests` covers remote input, reporting, handoff and
  teardown. Both pass on the simulator, but physical checks are still owed.
- The [regression lane reference](reference/regression-lane.md) covers what a
  journey may assume about server and simulator state, and the resolver flags
  that open a title by property.
- XCTest can see faded buttons and nonzero frames despite
  `accessibilityHidden`. For auto-hide, assert the launch-gated `transport`
  state, toolbar disappearance and screenshots together. Use full-screen
  screenshots for landscape, because app screenshots can be cropped.
- Simulator evidence does not establish physical VoiceOver or PiP acceptance.

Measurement:

- Background fill: `scripts/fill-bench.sh` plays one title hands-off on a
  simulator and reports cached and network megabytes over time from the decode
  trace, to compare two builds on the same asset and link.
- Performance: `scripts/framedrop-bench.sh` and
  `scripts/playback-lifecycle-bench.sh`. Compare the same fixture, scene,
  media-time window, build configuration and display path over at least three
  untouched runs. On device, compare Release builds without coverage or
  diagnostic overlays.
- Keep physical full-film, captions/HDR and teardown acceptance separate from
  simulator results.

See the [frame-loss
procedure](reference/playback/frame-loss-bench.md#frame-loss-bench).
