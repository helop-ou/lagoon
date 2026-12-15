# Diagnostic reporting

Automatic, privacy-bounded reports of playback and request failures, so
intermittent problems surface without tester reports. The rules for changing
the player are in the [playback
guide](../../playback.md#diagnostic-reporting). This page covers the schema,
detectors, limits and Sentry setup.

## Decision

- Reports go to hosted Sentry: organisation `helop-ou`, project `lagoon`, EU
  ingest, free Developer plan.
- No `sentry-cocoa` SDK. The app builds every byte and posts it to the
  [envelope endpoint](https://develop.sentry.dev/sdk/data-model/envelopes/).
  Owning the payload is the privacy guarantee and keeps the dependency count
  at one. GlitchTip speaks the same protocol, so switching is a new DSN.
- Apple's crash reporting stays the crash path. No stacks or dSYMs go out for
  nonfatal incidents.

## Architecture

```text
Lagoon/Shared/Diagnostics/            vendor-neutral core
  DiagnosticSchema      allowlisted field keys and kinds; validation
  DiagnosticEvent       history entry: code, uptime, validated fields
  DiagnosticHistory     bounded ring buffer (240 events, 90 s window)
  DiagnosticIncident    a report: code, fingerprint, fields, history snapshot
  IncidentSuppressor    client-side limits per fingerprint, per hour, per process
  DiagnosticsHub        record/report; lock-protected; DiagnosticSink protocol
  DiagnosticContext     build, OS, device model, environment
  DiagnosticRouteTemplate / DiagnosticNetworkClassifier
Lagoon/Shared/Diagnostics/Sentry/     app-owned adapter
  SentryDSN, SentryEnvelope, SentryTransportPolicy, SentryTransport
  DiagnosticsConfiguration            DSN and launch wiring
Lagoon/Features/Playback/Diagnostics/PlaybackIncidentMonitor.swift
  PlaybackFreezeDetector, PlaybackDegradationPolicy, the per-attempt monitor
Lagoon/Shared/Networking/APIDiagnostics.swift  request/decode failure classification
```

- `DiagnosticsHub.record` is a lock and an array append, callable from any
  thread.
- `setAmbientFields` publishes the playback attempt's identity and facts, so
  every incident before the attempt ends carries the same codec and delivery
  tags, whether the engine or the controller reports it. On iOS it also
  carries the display state (`appState`, `pictureInPicture`, `airPlay`,
  `videoSuspended`), republished whenever the app changes state, PiP starts or
  stops, or the route changes, so a background session fault says what showed
  the picture. It also carries `networkBitrate`, the engine's measure of what
  the link delivers while busy, in bit/s like the title's `bitrate`. The
  monitor refreshes it each sample (every two seconds while reporting is on)
  when it moves by 100 kbit/s, so the engine's own stall reports say whether
  the link could carry the title (HEL-262).
- `report` validates fields, checks the suppressor, snapshots history and
  hands the incident to the sink, which serialises and writes on its own
  utility queue. Nothing else runs on a playback path.
- The engine records seek, track switch, stall begin/end, renderer recovery,
  cache fallback and finish, and reports renderer recoveries, stalls and
  subtitle load failures.
- `PlaybackController` owns a `PlaybackIncidentMonitor` per attempt and
  reports start failures, fallbacks, terminal failures, handoff failures,
  frozen playback and degraded sessions.
- Both API clients call `APIDiagnostics` from their shared request path.

## What leaves the device

Only fields in `DiagnosticSchema.fields` can appear. Each key has a kind:
`int`, `double`, `bool`, a closed `choice`, a `choiceList` of distinct members
of a closed set, a `token`, a `route` template of letters and `{id}`, or a
`version` of two or three numeric labels. A token matches `[A-Za-z0-9._,-]`, is at most 48 bytes,
and is refused if it looks like a hostname or IPv4 address. A value that does
not fit is dropped and counted in `schemaRejected`, so a call-site mistake is
visible rather than shipped.

**Sent:** app build and version, engine (`lavf` version), OS name and version,
device model class, simulator flag, distribution environment, delivery rung,
play method, container, codec names, profile, range, dimensions, bit depth,
frame rate, bitrate, the bitrate offered to the server and which cap bounded
it (`none`, `auto`, `setting`, `metered`, `lowered`), Auto's measured link
rate, Jellyfin's transcode reason names, output paths, position and rate, queue depths, audio
lead, stall and starvation counters, dropped and corrupted frame counts,
memory footprint and headroom, thermal state, app state, error domain and
code, the domain and code of the error underneath it, HTTP status and method,
route template, the Jellyfin server's version number, stage, cause, recovery reason,
outcome, relative timings, the kind of each audio output in use (`hdmi`,
`airPlay`, `bluetooth`, `headphones`, `speaker`, `other`, `none`) and how many
channels the route takes, whether the server lists the audio track as Dolby
Atmos, and for an audio route change its reason and the kind of output it
left and reached.

**Never sent:** account or user identifiers, install identifiers, media titles
or item identifiers, server addresses, credentials, request or response bodies
and headers, search terms, subtitle text, `localizedDescription` or `userInfo`
of any error, the name of an audio device (it is often its owner's name),
screenshots, or a `user` object. Reports count occurrences, not
affected testers. Sentry still sees the submitting IP at the edge, so the
project setting *Prevent Storing of IP Addresses* must stay on.

**The server's version** (`serverVersion`, `10.11.4`) rides on Jellyfin
request failures and on every report of a playback attempt, because a 404 or
a refused `PlaybackInfo` cannot be read without it: in November 2026 two
viewers' servers answered `Years` with 404 while both demo servers answered
200, and nothing in the reports told the servers apart. It is the server's
own word, from `System/Info/Public`, so it is the one field a stranger's
machine writes. The `version` kind takes digits and dots only, and stops at
three labels because a fourth would admit an IPv4 address. A server that
answers anything else there loses the field and adds one to
`schemaRejected`. The connect probe supplies it for a new server. A
remembered session asks once when it starts
(`JellyfinClient.refreshServerVersion`), and not at all while reporting is
off. Seerr's version is not sent.

**Where the sound goes** (`audioOutput`, `outputChannels`, `audioAtmos`) rides
on every report of a playback attempt, because a jammed audio renderer cannot
be read without it: in December 2026 two Apple TVs jammed on 5.1 E-AC-3 from
the first second of a title, and nothing in the reports said what they played
into or whether the track carried Atmos. `audioOutput` is the kind of each
output in use, from the closed list a route change uses. `outputChannels` is
the audio session's channel count for that route. `audioAtmos` is whether the
server's profile for the audio track names Dolby Atmos, and like `audioCodec`
it describes the track the attempt began on. The output is read when the
attempt begins, when playback is ready and at every sample, so a report is at
most two seconds behind a route change.

`DiagnosticPrivacyTests` runs the real assembly with synthetic sensitive
values (hostname, token, user id, item id, title, cookie name, prose) and
asserts none reach the envelope bytes.

## Codes

`DiagnosticEventCode` names the history events: `playback.start`, `.ready`,
`.play`, `.pause`, `.seek`, `.track`, `.subtitleLoadFailed`, `.stallBegin`,
`.stallEnd`, `.rendererRecovery`, `.cacheFallback`, `.sample`, `.fallback`,
`.handoffBegin`, `.handoffEnd`, `.finished`, `.stop`, `.failure`,
`.startup` (milliseconds to each step and the first frame), `.slowStart`
(nothing back from the source five seconds in), `.subtitleSync` (what
subtitle sync came to: `outcome` is `synced`, `moved`, `jumped` or `gaveUp`,
with `heardSeconds`, and for a timing `offsetMs`, `scale`, `zScore` and
`speechSeconds`, all numbers), `engine.unknown` (an engine
event this build has no code for yet), `audio.interruption`, `audio.route`, `api.failure`, `api.sessionExpired`,
`app.memoryWarning`, `app.thermal`, `app.foreground`, `app.background`.

`DiagnosticIncidentCode` names the reports and their fingerprints:

| Code | Level | Fingerprint variant | Fires when |
| --- | --- | --- | --- |
| `playback.startFailed` | error | stage, error domain, code | negotiation or engine start threw, but not when the viewer left (`CancellationError`, or URLSession's `-999` while the start task or controller was cancelled). Also the previous engine not letting go within 15 s, at any start, fallback or next episode (stage `start`) |
| `playback.fallback` | warning / error | cause, stage, domain, code, `afterTrackSwitch` | reported once the next rung has a verdict: `recovered` (warning, with the reload time in `elapsedMs`), `failed`, or `cancelled` by the viewer, also while the next rung is still negotiating |
| `playback.failed` | error | same as fallback | the ladder is spent |
| `playback.rendererRecovery` | warning | reason, domain, code | audio renderer replaced, video renderer flushed, restart-point retry |
| `playback.stall` | warning | `reprime`/`sustained`/`frequent`, cause | a stall reprimed, lasted ≥ 8 s, or three stalls inside 60 s |
| `playback.frozen` | error, warning for `interrupted` | `playhead` / `picture` / `interrupted` | playhead unchanged ≥ 8 s, frames not presented ≥ 8 s while the clock runs, or a title an audio interruption paused still paused 15 s later |
| `playback.degraded` | warning | sorted reasons | session ended over thresholds |
| `playback.subtitleLoadFailed` | warning | stage, domain, code | an external subtitle did not load. A refused download adds the server's status as `httpStatus`, a number and nothing else |
| `playback.handoffFailed` | error | none | next-episode handoff outcome `failed` |
| `playback.startStalled` | error | `noProgress` / `tooSlow` | idle for 30 s (60 s during a network open on engine 2.4.0), or no first frame after 120 s |
| `api.requestFailed` | warning (5xx) / error | client, route token, status or domain+code | non-2xx, or a transport error that is not expected |
| `api.decodeFailed` | error | client, route token, kind, key | a 2xx body the app could not decode |
| `engine.unknown` | the engine's | the engine's variant | an engine incident this build has no code for yet; none of the engine's current ones lands here |

Sentry groups on the fingerprint verbatim: `[code] + variant`. The build is a
tag and part of the release, but the fingerprint excludes it. Values that
vary per occurrence (positions, durations) never enter a fingerprint.

A system error is often generic: AVFoundation's `-11800` only says something
failed. The engine also reports the error at the bottom of its chain, as
`underlyingDomain` and `underlyingCode`, from engine 2.1.0 on.
Both stay out of the fingerprint, so an issue keeps its group, and both are
tags, so `underlyingCode:-12860` finds the reports with one cause.

A read that failed on the network is libavformat's `-5` (EIO) whatever the
network said. `playback.fallback` and `playback.failed` add the engine's
record of the answer: the server's status as `httpStatus`, or a URL error as
`NSURLErrorDomain` and its code underneath, unless the engine named an
underlying error of its own. So when a refused sign-in, a missing file or a
lost network ends the ladder early, `playback.failed` says which.

An answer from the server that cannot play is the domain
`JellyfinError.unplayable.<reason>`, where `UnplayableReason` is a closed
choice: `noSource` (no file, as for a missing episode), `notAllowed`,
`rateLimited`, `refused` (any other server code) or `noRoute` (a source with
no direct play, direct stream or transcode address). Each reason is its own
issue.

A stage is a string in the fingerprint, so renaming one splits its issue in
two. The engine names the stages it fails at: `open`, `seek`, `read`,
`decode`, `videoRenderer`, `audioRenderer` and `subtitle`. The app adds its
own in `PlaybackFailureDetail+AppStages.swift`: `negotiate`, `start` and
`unknown`, for an engine failure that names no stage.

## Detectors and thresholds

- **Freeze** (`PlaybackFreezeDetector`), sampled every 2 s. Progress is
  expected when not paused, not buffering, rate > 0, app active, no seek in
  the last 3 s, and more than 2 s remaining. Under those conditions:
  - position moves ≤ 0.05 s for 8 s → one `playback.frozen` (`playhead`)
  - position advances but the renderer's frame count does not for 8 s → one
    `playback.frozen` (`picture`)
  Matching progress resets it.
  A third case needs no progress to be expected. An audio interruption
  pauses the title until the system says to resume, and the system may never
  say so, or may end the interruption without it. Paused that way for 15 s
  with the app in front → one `playback.frozen` (`interrupted`), a warning,
  until the title plays again. A pause the viewer made, a pause for earphones
  taken out, and time away from the app never count. The freeze reports found
  no cause for a start that sat on its first picture after the HDMI link
  dropped during a display mode switch, which this and the output kinds on
  `audio.route` are there to explain.
- **Stall**: the engine records begin/end. A reprime (clock held at 0 for
  `StallRecoveryPolicy.reprimeAfter`, 5 s) or a resume after ≥ 8 s reports
  `playback.stall`. Three stalls within 60 s report once per attempt as
  `frequent`.
- **Start** (`PlaybackStartWatchdog`), sampled every 2 s from the engine's
  install to its first frame. Startup phase changes, switching from cached
  to uncached, bytes served, video intake and both queues count as progress.
  Engine 2.4.0 cannot signal a retry. During a network connection, container
  open or probe, allow 15 s for a request, 30 s of retries from its first
  failure and 15 s for the last request. Local files and priming keep the
  30 s idle limit. With live retry reporting, an active retry resets the idle
  clock. The 120 s ceiling always applies. Time away restarts both clocks.
  A verdict reports `playback.startStalled` with `position`, `elapsedMs` and
  `bytesRead`. A retry still active at the ceiling adds `httpStatus` or the
  URL error domain and code. The attempt ends without advancing the ladder.
- **Degraded** (`PlaybackDegradationPolicy`, at stop, for sessions that did
  not fail, with ≥ 30 s played). Reasons: `droppedFrames` (≥ 60 dropped and
  ≥ 0.5% of frames), `stalls` (≥ 3), `reprimes` (≥ 1), `audioStarvation`
  (≥ 5). Frozen and renderer-recovery counts ride along as fields. An attempt
  that started with reporting off, or opted out midway, gets no summary,
  since its counters cannot be judged against partial playing time. Healthy
  sessions send nothing.
- **Samples**: every third tick (6 s) writes `playback.sample` with queue
  depths, audio lead, counters, memory, thermal and app state, so an
  incident's attachment covers about the last minute.
- **API**: expected conditions are recorded, not reported: cancellation,
  offline, lost connection, timeout, unreachable host, DNS failure, and HTTP
  401, 403, 304. Everything else is an incident. A request whose failure is an
  answer (an optional plugin route like `HomeScreen/Sections`, a newer-server
  endpoint like `MediaSegments`) passes `probe: true` to `JellyfinClient.get`
  and is never reported.

## Limits

- History: 240 events, trimmed to the 90 s before the incident.
- Suppression (`IncidentSuppressor.Limits.standard`): 3 reports per
  fingerprint per hour, 30 per hour in total, 120 per process. Suppressed
  repeats fold into `occurrences` on the next report of that fingerprint.
- Transport (`SentryTransportPolicy.standard`):
  - at most 20 envelopes pending on disk (oldest dropped), 256 KiB each, one
    upload in flight
  - backoff 30 s, doubling to 1 h, on transport or 5xx failures
  - `X-Sentry-Rate-Limits` honoured on every status including 200. `429`
    falls back to `Retry-After`, and other 4xx envelopes are discarded
  - pending envelopes live in Caches/`Diagnostics/pending` and retry at
    launch, on the next submit, on foreground, or when the backoff timer fires
  - turning reporting off discards the queue and stops uploads, and nothing
    recorded before the switch leaves the device after it

## Tester controls and disclosure

Settings → Advanced → Diagnostic Reports → *Send Diagnostic Reports* controls
`diagnostics.reportingEnabled`.

- **Off means off:** history stops, the playback sampler stops, and the
  pending queue is discarded. Switching off mid-playback cancels the sampler's
  timer. Switching back on resumes the same attempt with fresh freeze and
  frequent-stall windows. An in-flight renderer metrics request may finish, but
  none start while opted out.
- HUD, decode trace and benchmark sampling have their own controls.
- While on, the renderer metrics load runs every two seconds, asynchronously,
  with no SwiftUI body reads. It had no measurable effect on frame delivery on
  Apple TV (see [physical device
  verification](#physical-device-verification)).
- Release builds default on. Debug builds default off so development never
  spends quota. `-diagnostics.reportingEnabled YES` turns a debug run on.
- The footer under the toggle states what a report contains.
- `PrivacyInfo.xcprivacy` declares *Other Diagnostic Data* and *Performance
  Data*, not linked and not used for tracking. App Store Connect's privacy
  answers must match.
- Retention is the Developer plan's 30-day lookback (per sentry.io/pricing).
  The Settings footer states the same number and must track it.

## Sentry setup

- **DSN.** A client key that can only submit to this project. It is injected
  at build time, never tracked: the `LAGOON_SENTRY_DSN` build setting lands in
  Info.plist and `DiagnosticsConfiguration` reads it back.
  `-diagnostics.sentryDSN` overrides it for a capture run. A build with no DSN
  (every ordinary checkout) has no sink and reports nothing.
  `scripts/upload-testflight.sh` requires the variable.
- **IP addresses.** Project → Settings → Security & Privacy → *Prevent
  Storing of IP Addresses* is on. No scrubbing rules are relied on. The app
  never sends the fields they would scrub, nor a `user` or `request` object.
  Events declare `platform: native`, because for `platform: cocoa` Sentry
  fills `user.ip_address` from the connection and derives a location (this
  happened while the setting was off). So the setting is a second line of
  defence. `SentryEnvelopeTests` pins the platform.
- **Quota.** Developer plan, 5,000 errors a month, one seat. Check Settings →
  Subscription monthly. The client-side limits cap a worst case at a few dozen
  reports per process.
- **Finding reports.** Issues, filtered by `release`, `build`, `videoCodec`,
  `delivery`, `stage`, `route`. `cap` and `transcodeReasons` say why a title
  transcoded. Each event has `extra` with every field and a
  `history.json` attachment (`t` in seconds relative to the incident,
  negative before it).
- No `sentry-cli`, dSYM upload or source maps. Stack traces for any failure
  class would need their own decision.

## Verifying

Unit tests: `DiagnosticSchemaTests`, `DiagnosticHistoryTests`,
`IncidentSuppressorTests`, `DiagnosticsHubTests`,
`DiagnosticRouteTemplateTests`, `SentryEnvelopeTests`,
`SentryTransportPolicyTests`, `PlaybackFreezeDetectorTests`,
`PlaybackDegradationPolicyTests`, `PlaybackIncidentMonitorTests`,
`PlaybackFailureDetailTests`, `DiagnosticPrivacyTests`.

Inspect payloads without touching Sentry:

```sh
scripts/diagnostics-capture-server.py --port 8765 --out /tmp/lagoon-diagnostics
xcrun simctl launch <udid> ee.helop.lagoon \
  -diagnostics.reportingEnabled YES \
  -diagnostics.sentryDSN http://key@127.0.0.1:8765/1 \
  -debug.regressionFailFirstDelivery delivery
```

Play any direct-play title: four seconds in, the hook injects a delivery
failure, the ladder falls to remux, and a `playback.fallback` envelope lands
in the output directory as `*.event.json` and `*.history.json`. Closing the
player after thirty seconds exercises the stop path. `--status 429` and
`--status 500` exercise rate limiting and backoff. Read the JSON for anything
that should not be there.

On a paired Apple TV:

- Start the server with `--bind 0.0.0.0` and point the DSN override at the
  Mac's address (`NSAllowsLocalNetworking` permits plain HTTP).
- Launch a Debug build with `xcrun devicectl device process launch --console
  --terminate-existing ee.helop.lagoon -- <arguments>`.
  `-debug.playerRegression YES -debug.regressionBootstrapPublicDemo YES
  -debug.regressionFindPlayable YES` signs into the demo in memory and picks a
  title.
- Injection hooks are Debug-only (a Release build can only send real
  incidents): `-debug.regressionFailFirstDelivery delivery|undecodable`, and
  `-debug.simulateDeliveryStall YES` with
  `-debug.starvationInjectionDelaySeconds` and
  `-debug.starvationInjectionDurationSeconds`.
- Transport logs are `os_log` and do not reach the devicectl console. `xcrun
  devicectl device copy from --domain-type appDataContainer
  --domain-identifier ee.helop.lagoon --source Library/Caches/Diagnostics`
  shows whether the pending queue drained.
- Sentry's edge answers 200 to any key, so acceptance means the event appears
  under Issues.

### Physical device verification

Apple TV 4K (3rd generation), tvOS 26.6, Debug build, capture server on the
Mac, public demo. No envelope contained the demo host, the Mac's address,
server names, item ids, titles, the account name, `Authorization`,
`MediaBrowser` or `localizedDescription`.

| Scenario | Injection | Result |
| --- | --- | --- |
| Healthy session | 70 s window | no envelope |
| Recovered fallback | `regressionFailFirstDelivery delivery` | `playback.fallback` (`delivery`), `outcome=recovered`, `elapsedMs=4304`, to remux |
| Undecodable fallback | `regressionFailFirstDelivery undecodable` | `playback.fallback` (`undecodable`), `outcome=recovered`, transcode rung in 6.8 s |
| 12 s delivery suspension | `simulateDeliveryStall`, 4 s audio lead | ~6 s stall, no reprime: no envelope (below thresholds, as designed) |
| 30 s delivery suspension | same, 30 s | `playback.stall` (`reprime`, `video`), then at exit `playback.degraded` (`reprimes`) |
| API failure | synthetic server returning 500 | `api.requestFailed` (`jellyfin`, `QuickConnect.Enabled`, `status500`) |

An exhausted ladder could not be forced against the demo, which serves every
rung. A production-DSN run drained the pending queue within 40 s and the event
appeared under Issues.

**Reporting on vs off** (Release, 4K Dolby Vision profile 8, 600 s in, two
interleaved pairs): 0 dropped frames in every run, footprint within 2 MB. This
is the sampler's cost over an already instrumented run. CPU and energy with
the bench off were not measured.

Not yet verified: a physical iPhone, and a Release build sending a naturally
occurring incident.
