# Changelog

The release notes for every build of Lagoon, newest first. The app bundles
this file and shows the installed build's notes as What's New, and each
GitHub release carries its build's section.

They are written for someone watching rather than someone reading the
diff. They say what changed on screen and leave out refactors, tests and
documentation, so a build that changed nothing a viewer would notice has no
entry here. The commit log is the record of everything else.

A pull request with a change a viewer would notice adds one line under
Unreleased, in its category: New features, Improvements or Bug fixes, in
that order. The release workflow's prepare action turns Unreleased into the
next build's entry. Never edit a shipped entry.

The number in brackets is the build, which is what identifies a binary: it
is what About shows, what a release tag carries, and what to quote in a bug
report. One marketing version spans many builds.

## Unreleased

## 1.3.1 (129)

December 2026

**A quick christmas patch incoming! Enjoy improved loading, improved playback and clearer subtitle sync notifications.**

### Improvements

- Subtitle sync's notices say how far the subtitles moved, and no longer appear when sync starts or pauses on its own. A sync you start from the Subtitles panel tells you if it can't find a match.
- On iPhone, a Seerr request's page puts its main action, such as Approve, in a wide button like a title page's Play, with the others centred beneath it. Each confirmation points at the button that opened it.

### Bug fixes

- When a video fails to play directly, Lagoon tries the alternative stream your server offers.
- Switching profiles during playback keeps your progress and resume point with the right profile.
- On Apple TV, pressing up from an episode near the end of a series page's row moves to the seasons and buttons above it. Focus used to stay on the episode.
- A series page whose episodes fail to load says so and offers Try Again. It used to show an empty row until you left the page.
- Home shows your library rows while it waits for extra rows from the Home Screen Sections plugin.
- When the Seerr server ends your session, Discover asks you to sign in again straight away. It used to show an error whose Try Again kept failing.
- On iPhone and iPad, a download started from a poster's long-press menu says why it couldn't start, and asks before a large one, as a title page's download button does. It used to fail without a word.
- Playback gives a slow or briefly unreachable server time to recover before showing a startup error.

## 1.3.0 (128)

December 2026

**Don't you hate out of sync subtitles? I sure do. This release brings automatic subtitle sync, bug fixes and improvements. Happy last month of 2026!**

### New features

- Subtitles that come from outside the video now sync themselves to its audio while you watch, usually within a few minutes. A short notice says when they move, and you can undo it in the player's Subtitles. Turn it off in Settings, Subtitles. If playback starts to struggle, sync pauses and says so. Not on the Apple TV HD, which needs all its power for playback.
- Lagoon can ask whether you are still watching. After three episodes and 90 minutes without a press or a touch, it asks before playing the next one, and stops if nobody answers. Off until you turn it on in Settings, Playback.
- Raise Quiet Films, in Settings, Audio, brings a film mixed much quieter than television up to a normal level. Louder titles are left alone. Like Night Mode, it plays Dolby Atmos without its height channels while it is on. Off until you turn it on.
- Keep Subwoofer Channel, in Settings, Audio, keeps the bass channel when Channel Limit is Stereo, for speakers with a subwoofer behind a stereo connection.

### Improvements

- On Apple TV, the player's Episodes list opens on the episode that is playing instead of the first of the season.
- On Apple TV, the pause mark in the player lines up with the buttons beside it.
- Sync to Audio in the player's Subtitles syncs one subtitle file when you ask, with the setting off or after an Undo, and says when it found no match.
- Diagnostic reports say what kind of audio output a title played into, such as HDMI or Bluetooth, how many channels it takes, and whether the track has Dolby Atmos, so a sound fault on one setup can be traced. The name of a device is never sent.

### Bug fixes

- A film or episode whose picture ends before its sound now plays to the end. Playback used to pause for a few seconds at the last picture.
- Picking a title on the Apple TV's Top Shelf while another one is playing now plays it. The player used to stay on a frozen picture until you pressed Back.

## 1.2.0 (126)

November 2026

**Pinch to fill your screen, with brighter HDR and fixes for subtitles and sound.**

### New features

- Pinch out on the picture on iPhone and iPad to fill the screen, and pinch in to see the whole picture again. A button in the player does the same, and your choice is remembered.

### Improvements

- Sentry diagnostic reports say which version of Jellyfin your server runs, so a failure on the server's side can be traced. Nothing else about the server is sent, this helps me figure out issues that may be related to certain Jellyfin server versions and their API-s. You can disable diagnostics completely if you feel uncomfortable having your server Jellyfin version being reported.
- HDR10 films that carry their brightness information only inside the video now pass it to the TV, so they show the brightness and colour they were mastered with.
- Films and episodes that carry fonts or cover art inside the file start sooner.

### Bug fixes

- A film left paused while the Apple TV went Home or to sleep no longer comes back as a playback error.
- Subtitles on 4K HDR Blu-ray films are white instead of grey.
- Dolby Digital sound that Lagoon decodes itself, such as with Dialogue Boost on, now plays as loud as it should. It used to come out quieter and flatter.

## 1.1.1 (125)

November 2026

**Dispatching a quick fix for audio issues and player scrubber navigation!**

### Bug fixes

- In the Apple TV player, Up on the remote reaches the buttons above the scrubber.
- Films with 5.1 AAC sound play with their sound. They were silent, and the picture stopped every few seconds. HE-AAC sound, which failed at the start, plays too.
- Dolby Digital Plus sound with Atmos plays on a device that cannot decode Atmos. It used to fail at the start.

## 1.1.0 (124)

November 2026

**Say yes to better error messages and improved icon placement.**

### New features

- Settings, About links to Lagoon's public beta. On Apple TV it shows a code to scan.

### Improvements

- A title no longer starts on a commentary or audio description track when the main audio is in the same language. Turn on Audio Descriptions in Accessibility settings to start on the described track instead.
- The buttons above the scrubber in the Apple TV player are now one size, with symbols to match.
- What's New no longer opens by itself after an update. It stays in Settings, About.
- The subtitle panel says when your server could not save a subtitle you downloaded, so you know it will not be there next time.

### Bug fixes

- Autoplay and the episode lists skip episodes your server has no file for, which could not start.

## 1.0.0 (123)

November 2026

**New themes, easter eggs and bug fixes that improve your experience.**

### New features

- Closed captions carried inside the video, as TV recordings often have, appear in the Subtitles list once the first one arrives. Lagoon remembers the choice for the show, and turns them on by itself when you always want subtitles and the title has no other track.
- A new install asks four short questions after the first sign-in: your theme, the audio and subtitles a title starts with, how subtitles look, and whether to send diagnostic reports. Each already has an answer, and the setup can be skipped.
- A Winter theme in Settings, Appearance: icy blue over a winter night, with frost in the corners and snow falling behind every page.
- Seasonal Themes in Settings, Appearance: Spooky through October and Winter from 1 December to 6 January, over the theme you chose, which returns afterwards. Turn it off to keep your own theme all year.
- Settings, Home Rows has a Show Watched Titles switch, which keeps what you have already watched in Recently Added and the rows Lagoon picks for you. Handy if you like to rewatch.

### Improvements

- On a partly folded iPhone Duo, titles, buttons and poster grids stay clear of the fold.
- On a partly folded iPhone Duo, the player shows the picture on one side of the fold and keeps its controls on the other, where they stay on screen.
- Cards on Home mark what you have watched with a check, and a series you have started with the number of episodes left.

### Bug fixes

- Night Mode, Dialogue Boost and a channel limit chosen in the player are kept when you next change something in Settings. Settings used to put the old values back.
- Series You Haven't Started no longer lists a series you have begun.
- A card whose picture has no title in it now shows the title, so no row is left with unnamed pictures.
- A lower quality you accepted after stalls now holds for the next episode too. It used to start at full quality again.
- The Library's Decade filter lists the decades your library has. It used to come up empty unless a single library was chosen.
- Removing an account also forgets the audio and subtitle choices Lagoon remembered for it.
- Seasonal themes arrive on the right days on a device that keeps another calendar, such as the Buddhist or Islamic one.

## 0.9.0 (121)

November 2026

**The player gets its own buttons, Night Mode and Dialogue Boost, and smoother playback on Apple TV.**

### New features

- What's New shows what changed in the version you just installed, once after each feature update, and any time from Settings, About.
- A new install opens with a short welcome, and after the first sign-in offers to connect Seerr, which you can skip.
- Setup lists the Jellyfin servers on your local network, so you can pick yours instead of typing its address.
- The player says when the server converts what you're watching, and when a quality limit was the only reason, offers to play the original instead.
- Settings, About links to Lagoon's source code on GitHub. On Apple TV it shows a code to scan.
- Subtitles keep showing in Picture in Picture, in your chosen subtitle style.
- Subtitles that run early or late can be moved from the player's Audio tab, and the title keeps the fix while Lagoon runs.
- Night Mode and Dialogue Boost in the player's Audio tab make quiet speech easier to follow, and Settings, Audio can limit sound to 5.1 or stereo for TV speakers and headphones.
- The player has its own buttons: previous and next, an Episodes list to jump to another episode or list entry, Sound with Night Mode, Dialogue Boost and the channel limit, and Picture in Picture. On Apple TV, press up to reach them.

### Improvements

- On a fast connection to a server elsewhere, Auto quality plays the original file, however high its bitrate, instead of asking the server for a smaller version.
- On Apple TV 4K, H.264 video plays without the dropped frames it used to have.
- Interlaced video, such as recorded TV, moves more smoothly.
- Seeking lands sooner.
- A server far away fills the buffer faster.
- Choosing image subtitles shows the current line at once, without the picture pausing.
- Coming back to a playing title brings the picture back without interrupting the sound.
- When the server refuses your sign-in, can't find the file or can't be reached, or the device is offline, the player says so straight away instead of retrying the title in other formats first.
- More video plays straight from the server instead of being converted: H.264 and HEVC with richer 4:2:2 or 4:4:4 colour.
- VP9 videos up to 4K play straight from the server on devices that decode them in hardware, such as Apple TV 4K, instead of being converted.

### Bug fixes

- Subtitles in the system's caption style show in the system font again, not Times New Roman.
- On iPhone and iPad, the Lower Quality button in the prompt that appears when playback keeps pausing is now readable.
- On Apple TV, requesting a movie or show keeps the focus on the button you pressed, so Back returns to the previous page instead of leaving the app.
- MKV files without a seek index seek quickly instead of reading from the start.
- H.264 files that lost their frame order no longer stutter.
- A title no longer hangs forever when the server stops sending.
- On AirPlay, the sound comes back after a seek.
- Image subtitles that declare no size appear in the right place.
- A damaged Dolby Vision title no longer closes Lagoon.
- On Apple TV, a title waits for the TV to finish switching its picture mode before it starts, so its first seconds are no longer lost to a black screen.

## 0.8.1 (120)

November 2026

**Dolby Vision 8.6 titles play straight from the server, and subtitle-heavy episodes start again.**

### Improvements

- Dolby Vision profile 8.6 titles play straight from the server, keeping their embedded subtitles and starting sooner.

### Bug fixes

- Episodes with many subtitle tracks no longer get stuck loading when the server converts the stream.

## 0.8.0 (119)

November 2026

**A richer Home banner, trailers for Seerr titles, and a new look for Baby Pink.**

### New features

- The banner on Home and Discover shows the year, genres, runtime, age rating and score, and how much is left of something you've started.
- Titles from Seerr have a Trailer button too, including ones not in your library yet.
- A show you've started shows how many episodes you have left on its poster.
- On Apple TV, the time sits beside your profile picture at the top of the screen.

### Improvements

- On iPhone and iPad, the banner darkens only behind its text and leaves the description to the title's page, so more of the artwork shows.
- Baby Pink has new colours: soft orchid over deep plum, and posters keep their own colours.
- Discover, Library and the Settings categories have new icons, and favourites are now a heart.
- On Apple TV, posters and cards are a little larger. On iPad, rails and grids have a little more room between cards and rows.
- On iPhone Duo, Lagoon uses its wide layouts when the phone is open, and Search opens its field when it is closed.
- With Maximum Quality on Auto, a slow connection is checked again after five minutes, so moving closer to the router brings back full quality sooner.
- On Apple TV, choosing seasons to request opens a larger panel, with Request and Cancel below the seasons.

### Bug fixes

- On cellular or a slower connection, a video small enough for the quality limit plays in its original quality instead of being converted.
- Starting a video on Apple TV no longer shows a Now Playing notification.
- VoiceOver no longer reads icon names or unlabelled pictures on Discover, in Settings and in the player.
- At the largest text sizes, the Playlists and Downloads rows in Library keep their titles whole.
- On iPhone and iPad, genre names sit in the middle of their cards, as they do on Apple TV.
- About Lagoon on the sign-in screen is easier to tap.

## 0.7.1 (118)

October 2026

**Faster resume, no more endless spinner for some video starts.**

### Improvements

- Resuming a video your server converts for playback starts about a second sooner.

### Bug fixes

- In a collection or playlist, the Up Next bar fills as the credits roll instead of staying empty until the last seconds.
- A video that stops loading before it starts now shows an error instead of a spinner that never goes away.

## 0.7.0 (117)

October 2026

**Play a whole collection or playlist in a row, rolling into the next title like episodes do.**

### New features

- Collections have Play, Resume and From Beginning, and play their titles one after another in the collection's own order.
- Your Jellyfin playlists appear on Home below Collections and in Library, and play in the order you arranged them, movies and episodes mixed.
- Between movies, Up Next waits for the very end of the film, so a scene after the credits still plays.
- Continue Watching and Next Up remember where you are in a collection or playlist, on every device, and pick the list up from there.

### Improvements

- Up Next shows a movie's title and year, and names the show when an episode follows something else.
- The player's glass timeline is slightly thinner, so it sits lighter over the picture while staying easy to scrub.

### Bug fixes

- Home Screen Sections rows from Sonarr, Radarr and Seerr show their artwork like Home's other rows, and their titles open the same Seerr page as Discover, asking you to sign in to Seerr first if you haven't.
- Seerr search finds titles with a colon or an apostrophe, such as Law & Order: Special Victims Unit.
- Home Screen Sections rows such as Starring, Directed By, Because You Watched and Genre are no longer missing, with one row for each actor, title or genre the server picks.

## 0.6.0 (116)

October 2026

**Cast and crew open a page about them, with what else of theirs is in your library.**

### New features

- Choose anyone in a title's Cast and Crew to see their photo, birth date and biography, and every movie and show in your library they worked on.
- With Seerr connected, a person's page also lists their other movies and shows from TMDB, ready to request.
- Cast and crew on Seerr title pages, and people in Seerr search results, open their page too.

### Improvements

- Cast and Crew lists everyone credited, including people without a photo, and scrolls on Apple TV.
- The player's timeline is a thicker glass bar that is easier to see and to scrub.

## 0.5.2 (115)

October 2026

**Downloaded episodes are labelled like the rest of the app, and profiles keep their place in Who's Watching.**

### Bug fixes

- On iPhone and iPad, a downloaded episode without a season or episode number shows the same label as in the library, such as E4 or Special, instead of none.
- Renaming a profile or changing its picture on the server no longer moves it down Who's Watching.
- Cancelling a Seerr request or unblocking a title no longer shows a web page error after the server has done it.

## 0.5.1 (114)

October 2026

**A clearer sign-in on iPhone and iPad, and subtitles chosen by System Setting stay in your language.**

### New features

- Settings › Playback › Maximum Quality. On Auto, Lagoon checks the connection to a server away from home before playing and asks for a smaller version when the original would keep pausing. At home nothing changes. Or choose a fixed maximum.
- When playback keeps pausing to load, the player offers a lower quality that carries on from the same moment.

### Improvements

- Signing in on iPhone and iPad is easier to follow: the fields sit together in one card like the system's own sign-in, the screen is centred, and Sign In stands out.
- On iPad, the sign-in fields and buttons keep a comfortable width instead of stretching across the screen.
- Who's Watching opens full height when your profiles are on more than one server, so every profile and Add Profile are in view.
- The player's Info panel names audio formats the same way as the title's page, such as TrueHD 7.1.
- Settings › Advanced on iPhone and iPad offers Buffer Transcoded Playback, as on Apple TV.
- Settings on iPhone and iPad open choices such as subtitle size and edge in a menu on the row, instead of a page for each one. Languages still open their own list.

### Bug fixes

- With subtitles on System Setting, a track in your language is no longer passed over for one in another language when yours is named Signs & Songs or similar.
- On iPhone, a series page keeps its buttons on one row with the season picker below, instead of stacking them down the screen.
- Profile names in Who's Watching no longer cut off at larger text sizes.
- On iPhone, Discover's Connect Seerr prompt sits in the middle of the page and stays inside its margins at larger text sizes.
- On iPhone and iPad, a series page's season picker always draws as a button, instead of sometimes showing as bare text.
- On iPhone, a video in Picture in Picture, or left playing with the phone locked, keeps its original quality instead of switching to a converted stream after a few minutes, and no longer stops playing.

## 0.5.0 (113)

October 2026

**A Spooky theme for October, styled anime subtitles, and servers behind an access proxy.**

### New features

- A Spooky theme joins Settings › Appearance: pumpkin orange over midnight, with cobwebs in the corners and a ghost or two.
- Through October, profiles that never chose a theme wear Spooky. Choose Lagoon in Appearance to keep it.
- Servers behind an access proxy such as Cloudflare Access, Authelia or Authentik connect: add the proxy's headers under Advanced when connecting to Jellyfin or Seerr.
- Styled subtitles, common in anime, look as their authors made them: karaoke, signs placed on screen, and the fonts the file carries, from the file or from a separate .ass file.
- Episodes with a scene after the credits offer Skip Credits, which lands on the scene, following your Skip Intros, Recaps & Credits setting. Up Next waits until the scene ends.

### Improvements

- 10-bit H.264 (Hi10P) videos, common in older anime releases, play directly instead of being converted by the server.
- Specials read Special 1 instead of S0 E1, and double episodes show both numbers, such as S14 E1–2, on episode cards, in the player and on the Up Next card.
- Watching a dub in your own language, a subtitle track named Signs & Songs or Forced is picked automatically even when the file doesn't flag it as forced, so signs and song lyrics are translated.
- Switching to a subtitle track built into the file shows the line already on screen straight away, without a pause in the picture.

## 0.4.0 (112)

September 2026

**Watch a title's trailer, and see what each profile is in the middle of.**

### New features

- Movie and show pages have a Trailer button that opens the trailer in YouTube.
- Who's watching? shows what each profile is in the middle of under its name.

### Improvements

- Artwork fades in as it loads instead of popping in.
- Switching profiles plays the new profile's theme animation once the picker has closed, instead of a clipped flash of the new colours.
- Genre cards soften and dim their artwork, so the genre name stays readable over colourful posters.
- On Apple TV, the profile button sits beside Refresh at the top left, one press left from Home instead of past Settings.
- Home Rows no longer offers Recently Added in Other Libraries, a row that never showed anything.

### Bug fixes

- Dolby Vision titles with gaps in their metadata play smoothly in full quality instead of freezing or switching to a transcode at the same point every time.
- More kinds of damaged video, including H.264, AV1 and VP9 titles, play through the damage instead of switching to a transcode.
- A short Wi-Fi or server outage no longer stops playback or switches to a transcode, and the video plays on from what it has buffered.
- TrueHD, DTS and FLAC audio that changes channel layout or sample rate partway through no longer crashes playback or plays too fast.
- TV recordings play: MPEG-TS files with AAC audio no longer stop a second in, and recordings that switch between SD and HD keep playing.
- Resuming a title that falls back to another playback mode keeps your place instead of starting over and clearing Continue Watching.
- In Discover, a show that is available or still downloading offers Request More Seasons while any season is left to request.

## 0.3.0 (111)

September 2026

**Switch profiles from anywhere, grouped by server.**

### New features

- Who's watching? groups profiles by server, shows whether each server is online, and puts the profile you used last first.
- On Apple TV, a profile button at the top right, past Settings, opens Who's watching? and Back returns you to where you were.
- On iPhone and iPad, the Settings tab shows your profile picture, and Settings starts with Switch Profile.

### Improvements

- Dismissing Up Next no longer cancels it: the card returns for the last five seconds and the next episode still plays.
- 4K AV1 and VP9 titles use far less memory on Apple TV.

### Bug fixes

- On Apple TV, a single click on Skip Intro or Up Next works, and it no longer takes a double click.
- A title with a few damaged frames keeps playing instead of going black and switching to a transcode.
- Poster grids on iPhone stay three across when the text size is smaller than the default.

## 0.2.2 (110)

September 2026

**Back answers the Skip Intro and Up Next prompts.**

### Improvements

- On Apple TV, Back dismisses the Skip Intro and Up Next prompts in every mode, and a second Back closes the player.
- Genre, collection, cast and title artwork is sharper on iPhone.

### Bug fixes

- When the next episode lacks the subtitle language you were watching, Lagoon follows your subtitle setting instead of the server's default.
- The focus highlight is no longer cut off on the genre, collection and recent search rows on Apple TV.
- Removing an account also forgets its library sort and filters.
- A Watch Together title change that cannot start shows an error instead of freezing.

## 0.2.1 (109)

September 2026

**Lagoon opens to external testers.**

### Improvements

- The first build for testers outside the team. The app itself is unchanged from 0.2.1 (108).

## 0.2.1 (108)

September 2026

**Smoother playback for some films and episodes on Apple TV.**

### Improvements

- Lagoon now says when a Seerr server sits behind a sign in proxy such as Cloudflare Access, instead of reporting an unreadable response. Connecting through one is not supported yet.

### Bug fixes

- Some 23.976 fps films and episodes no longer judder on Apple TV: the TV now switches to the right frame rate for them.

## 0.2.0 (107)

September 2026

**Privacy policy and support pages in Settings.**

### New features

- Settings, About and the sign in screens link Lagoon's privacy policy and support page. On Apple TV, scan the code to open them on your phone.

## 0.1 (106)

September 2026

**Home is yours to arrange.**

### New features

- Reorder and hide every Home row, including Home Screen Sections plugin rows, in Settings, Home Rows.

### Improvements

- Home opens with Continue Watching, Next Up and what is new in each library.
- Recently Added is split into separate Movies and Shows rows.
- Lagoon remembers your subtitle choice for a series, including none.
- Skip Intro waits for the picture to move again, so a slow connection no longer rebuffers.

### Bug fixes

- A struggling episode no longer switches to a server transcode partway through.
- Sign Out on Apple TV works, after asking you to confirm.
- Signing out of your last account returns you to the server screen.
- Change Server on the sign in again screen now removes that account.

## 0.1 (105)

September 2026

**The audio track you pick is the one that keeps playing.**

### Improvements

- Audio tracks with identical names show their position so they can be told apart.

### Bug fixes

- Lagoon remembers the audio track you pick for a series, so poorly labelled releases stop starting in the wrong language.

## 0.1 (104)

September 2026

**Search stops leading to a dead end.**

### Bug fixes

- A search with no matches no longer offers an empty Show All page.
- Watch Together on Apple TV opens as a proper panel with a clear name field.

## 0.1 (103)

September 2026

**Jellyseerr search stops coming up empty.**

### Bug fixes

- Seerr search no longer comes up empty when a result is a film collection.
- A film no longer drops to a lower quality stream after the app has been in the background.

## 0.1 (102)

September 2026

**Skip Intro and Next Episode show how long is left.**

### Bug fixes

- The Skip Intro and Next Episode buttons fill up as their countdown runs.

## 0.1 (101)

September 2026

**Readable focused buttons on Apple TV.**

### Bug fixes

- Focused buttons and settings on Apple TV keep their text readable.

## 0.1 (100)

September 2026

**Downloads, Watch Together, themes and a new look for film pages.**

### New features

- Download films and episodes to iPhone or iPad and watch them offline. Needs the server's Allow media downloading permission.
- Watch Together: start or join a group from a title's page and watch in sync with others on your server.
- A Baby Pink theme, chosen per profile in Settings, Appearance.
- On iPhone and iPad, playback continues when you lock the screen or leave the app.
- 1080i and 576i TV recordings play directly and are deinterlaced on the device.

### Improvements

- Redesigned film and series pages on iPhone and iPad, with full width artwork and a large Play button.
- Series pages open on the episode to watch next.
- Seerr title pages match Lagoon's film and series pages.
- Home can show Top 10 Movies and Top 10 Shows from Seerr's trending lists.
- Changelog notes are grouped into New features, Improvements and Bug fixes.

### Bug fixes

- Switching seasons quickly no longer shows the wrong episode list.

## 0.1 (99)

September 2026

**Your Jellyfin profile picture shows up in Lagoon.**

### Improvements

- The account picker and Settings show your Jellyfin profile picture.

## 0.1 (98)

September 2026

**4K buffers ahead properly, and image subtitles stop piling up.**

### Improvements

- A failed watched or favorite change now says so instead of silently reverting.
- On a full width iPad, film and series pages keep their details in a column beside the artwork.

### Bug fixes

- 4K films played directly buffer ahead at your connection's full speed.
- Image subtitles no longer pile up in memory over a long film.
- Scrubbing backwards right after another jump lands where you asked.

## 0.1 (97)

September 2026

**The iPhone and iPad player stays open, and gets swipe controls.**

### Improvements

- The iPhone player no longer forces landscape.
- Swipe down for Picture in Picture, or up for subtitles, audio and speed.
- Three posters per row on iPhone, more in landscape and on iPad.
- Films played directly buffer ahead at full speed and survive brief network drops.

### Bug fixes

- The player no longer closes itself when started from a title page, Library, Search or Discover on iPhone or iPad.

## 0.1 (96)

September 2026

**Playback problems report themselves.**

### New features

- When playback fails or stalls, Lagoon sends a short technical report with no account, server or title details. Turn it off in Settings, Advanced, Diagnostic Reports.

## 0.1 (95)

September 2026

**No more blank cards for titles that only have a poster.**

### Bug fixes

- Titles with only a poster show it on Home rows instead of a blank card.

## 0.1 (94)

September 2026

**Touch controls for the iPhone and iPad player.**

### New features

- Double tap either side of the video to skip ten seconds.
- Closing the player continues in Picture in Picture.

### Improvements

- A large centered play button with ten second skips, and controls that fade while playing.
- The volume keys control the film, and the Silent switch no longer mutes it.

### Bug fixes

- Watching episodes back to back no longer builds up memory.

## 0.1 (93)

September 2026

**A roomier subtitle search and smoother episode handoffs.**

### Improvements

- Subtitle search opens a full list of results.
- Smoother player controls during playback.
- Fewer dropped frames on HDR and Dolby Vision with subtitles on Apple TV.

### Bug fixes

- Play Next no longer drops you back to browsing, and starts the next episode sooner.
- A downloaded subtitle carries over to the next episode.

## 0.1 (92)

September 2026

**Dolby Vision for disc remuxes, and transcoding behind proxy paths.**

### New features

- Dolby Vision profile 7 titles, such as UHD Blu-ray remuxes, play as Dolby Vision on Apple TV.
- Settings, About lists the open source components Lagoon uses.

### Improvements

- Home always has featured titles.
- Subtitle search goes through your Jellyfin server only, and the OpenSubtitles settings are gone.

### Bug fixes

- Servers behind a proxy path such as example.com/jellyfin can transcode and load external subtitles.

## 0.1 (91)

September 2026

**Safer account switching and easier server setup.**

### Improvements

- Changing subtitle tracks keeps the current one until the new one is ready, with Retry if it fails.
- An expired sign in takes you back to sign in, keeping your accounts and settings.
- Sign in warns when a server uses unencrypted HTTP.
- iPhone and iPad explain how to allow local network access when it is blocked.

### Bug fixes

- Switching accounts no longer carries over searches, Seerr sign ins or Top Shelf links.
- Removing an account also clears its searches, preferences and Seerr sign in.
- Server addresses with proxy paths, custom ports and IPv6 work.
- HTTPS playback checks the server's certificate.

## 0.1 (90)

September 2026

**Swipeable featured titles and cleaner Home rows.**

### New features

- Swipe through featured titles on Home and Discover, or press Left and Right on Apple TV.

### Improvements

- Next Up only shows episodes you have not started.
- Recently Added shows a series once, not every new episode.
- Larger posters and buttons on iPhone and iPad.

## 0.1 (89)

September 2026

**One Library, fuller search, and a more comfortable iPhone.**

### New features

- Movies and shows share one Library tab.
- Sort and filter the Library by genre, decade, unwatched, favourites and 4K.
- See All for Jellyfin and Seerr search results.

### Improvements

- iPhone and iPad layouts adapt to the screen and to larger text.
- Sharper artwork on high resolution screens.
- Settings on iPhone and iPad is split into separate pages.
- The iPhone and iPad player uses standard controls, with speed and audio delay options.
- Partly available Seerr titles open in Lagoon.

## 0.1 (88)

September 2026

**Rows pick up the colour of what you are looking at.**

### New features

- With the controls showing, tap the Siri Remote touch surface to see when the film will end.

### Improvements

- Focused artwork on Apple TV casts a glow in its own colours.

## 0.1 (87)

September 2026

**Pages stay current, and the Siri Remote feels at home.**

### Improvements

- Home, Movies, Shows and Discover stay current, with pull to refresh on iPhone and iPad and a refresh button on Apple TV.
- Pending Seerr requests update on their own.
- A light tap on the Siri Remote shows the controls without pausing.

### Bug fixes

- Resume and Continue Watching update as soon as you stop watching.
- Jellyfin 12 preview servers no longer reject Lagoon's video and subtitle links.

## 0.1 (86)

September 2026

**Remuxed and transcoded titles no longer lose their sound every few seconds.**

### Improvements

- Playback Details shows audio and video buffer health.

### Bug fixes

- Remuxed and transcoded titles no longer drop their sound every few seconds.

## 0.1 (85)

September 2026

**4K AV1 plays smoothly on Apple TV.**

### Improvements

- Software decoded HDR is converted on the GPU.

### Bug fixes

- 4K HDR AV1 no longer starts dropping frames half a minute in.

## 0.1 (84)

September 2026

**More of the Apple TV works on 4K AV1 at once.**

### Improvements

- The AV1 decoder works on more frames at once, for a faster decode.

## 0.1 (83)

September 2026

**4K AV1 shows in SDR on Apple TV, the way it has to be.**

### Improvements

- Software decoded HDR shows in SDR on Apple TV, which cannot present it as HDR. iPhone and iPad keep HDR.

## 0.1 (82)

September 2026

**4K AV1 frame preparation spreads across more cores.**

### Improvements

- Preparing decoded frames for display uses several cores instead of one.
- Playback Details shows the full cost of each frame.

## 0.1 (81)

September 2026

**AV1 falls back instead of failing.**

### Improvements

- Most decoder test switches are removed.

### Bug fixes

- AV1 files the system refuses to decode play with Lagoon's own decoder.

## 0.1 (80)

September 2026

**A test switch for decoding AV1 with the system.**

### New features

- Decode AV1 with the System Decoder, in Settings, Advanced, for testing. Turn it off if AV1 files stop playing.

## 0.1 (79)

September 2026

**A newer AV1 decoder.**

### Improvements

- AV1 decoding moves to dav1d 1.5.4, which spreads work across cores better.

## 0.1 (78)

September 2026

**Playback details say how many processor cores are decoding.**

### Improvements

- Playback Details shows how many cores are decoding, and Settings, Advanced can change it.

## 0.1 (77)

September 2026

**A way to measure what film grain costs the decoder.**

### New features

- Skip Film Grain, in Settings, Advanced, measures what AV1 film grain costs. It changes the picture, so it is for testing.

## 0.1 (76)

September 2026

**Playback details say what decoding a frame actually costs.**

### New features

- Playback Details shows each frame's decode cost against its time budget.

## 0.1 (75)

September 2026

**AV1 decodes several times faster.**

### Improvements

- AV1 decodes several times faster on every device, with no change to the picture.

## 0.1 (73)

September 2026

**Software decoded video reads and decodes at the same time.**

### Improvements

- Software decoded video, such as AV1, VP9 and MPEG-2, reads and decodes in parallel for a steadier frame rate.
- Playback Details separates decoding, converting and reading time.

### Bug fixes

- 4K software decoded films no longer hold a gigabyte of frames in memory.

## 0.1 (72)

September 2026

**4K AV1 plays on the device.**

### New features

- 4K AV1 plays on the device instead of being converted by your server.

### Improvements

- Software decoding uses every core, about eight times faster for 4K AV1.

## 0.1 (71)

September 2026

**A film from a disc starts at the beginning, and the scrubber works.**

### Bug fixes

- Disc images and TV recordings start at the beginning, and the scrubber works.

## 0.1 (70)

September 2026

**Disc images play from the disc, Blu-ray and DVD alike.**

### New features

- DVD images play directly from the disc.
- Lagoon deinterlaces MPEG-2 itself, so DVDs and older recordings no longer need the server.

### Bug fixes

- Blu-ray images play, with their original soundtrack.

## 0.1 (69)

September 2026

**A film kept as a Blu-ray disc image now plays straight from the disc.**

### New features

- Blu-ray images play the main feature directly, keeping a TrueHD or Atmos soundtrack.

### Improvements

- DVD images and disc folders go straight to the server, so they start sooner.

## 0.1 (68)

August 2026

**On an iPhone or iPad, cellular no longer means downloading the whole film.**

### New features

- A Full Quality on Cellular switch in Settings, for fast unmetered connections.

### Improvements

- On cellular or a hotspot, Lagoon asks the server for a smaller version instead of the original file.

## 0.1 (67)

August 2026

**Fixes the constant buffering from the last build.**

### Bug fixes

- Films no longer stop to buffer every few seconds, a regression in 0.1 (66).

## 0.1 (66)

August 2026

**More 4K films play directly, and lost sound shows as buffering.**

### Improvements

- When the sound runs out because a film arrives too slowly, Lagoon shows buffering instead of playing on in silence.
- Films your server converts keep more sound in reserve.

### Bug fixes

- Some 4K releases that fell back to a server transcode now play directly. Worth retrying any that did.

## 0.1 (65)

August 2026

**A film your server has to convert keeps playing instead of stalling.**

### Improvements

- Fallback transcodes are requested at 1080p instead of 4K, so most servers keep up.
- Playback Details shows which delivery was used and why.

## 0.1 (64)

August 2026

**A switch for chasing sound that cuts out.**

### New features

- Buffer Transcoded Playback, in Settings, Playback Diagnostics, for converted titles whose sound cuts out.

### Improvements

- Playback Details shows buffered sound in seconds.

## 0.1 (63)

August 2026

**Control Center stops blanking the picture, and more of your files play untouched.**

### New features

- WMV3 video in MKV or AVI, MP2 and Apple Lossless play directly.

### Bug fixes

- Opening Control Center during a film no longer blanks the TV.
- Recent searches keep what you searched for, not every letter typed.

## 0.1 (62)

August 2026

**Collections, and the new Home rows open the title you picked.**

### New features

- A Collections row on Home, and collections in Search.
- Empty and single title collections are hidden.

### Bug fixes

- Picking from the new Home rows opens the title instead of playing it.

## 0.1 (61)

August 2026

**Top Shelf artwork is kept where an Apple TV allows it.**

### Bug fixes

- Top Shelf artwork is saved where Apple TV allows it.

## 0.1 (60)

August 2026

**The Top Shelf artwork can be drawn on an HDR television.**

### Bug fixes

- Top Shelf artwork works on HDR televisions.

## 0.1 (59)

August 2026

**Eight new rows on Home, in an order that reads.**

### New features

- Eight new Home rows, including Because You Watched, Movies in 4K, Ready to Binge and Surprise Me.

### Improvements

- Home groups what you are watching, then movies, then shows.
- Rows with too little in them hide.

### Bug fixes

- Drawing Top Shelf artwork no longer stalls the app.

## 0.1 (58)

August 2026

**Still chasing the Top Shelf.**

### Bug fixes

- The Top Shelf fills in with whatever titles are ready, instead of nothing.
- Continue Watching updates as soon as you stop watching.

## 0.1 (57)

August 2026

**The Top Shelf works.**

### New features

- The Top Shelf shows up to eight titles you were watching, with artwork, a summary, time left and quality badges.
- Play resumes where you stopped, and More Info opens the title in Lagoon.

## 0.1 (56)

August 2026

**Search moves out, and Discover fills the screen.**

### New features

- Search has its own tab and remembers recent searches.
- Discover has a hero banner and eight rows, in your Seerr administrator's order.
- A request that has arrived opens straight into Lagoon.
- Unblock titles on your Seerr blocklist from Lagoon.

### Improvements

- Requests show download progress and the quality they will be fetched at.

### Bug fixes

- Requests show their real status instead of always pending.

## 0.1 (55)

August 2026

**Play at your own speed.**

### New features

- Playback speed from half to double, keeping voices at their pitch.
- Positioned and styled subtitles appear where and how they were authored.
- 10-bit AV1 and VP9 play directly.
- MPEG-2, LPCM and DVB subtitles play directly, covering most DVD rips and recordings.
- Spatial Audio for stereo soundtracks on AirPods.

### Improvements

- A new app icon and look.

### Bug fixes

- Starting a film after a failed one no longer waits fifteen seconds.
- A failed film no longer leaves your server converting it.

## 0.1 (54)

August 2026

**Playback recovers instead of giving up.**

### Improvements

- A film that will not play retries another way instead of showing an error.
- Lost sound is rebuilt instead of playing on in silence.

### Bug fixes

- Pausing near the start buffers as far ahead as it should.

## 0.1 (53)

August 2026

**Subtitle errors say what the server said.**

### Bug fixes

- A failed subtitle download shows your server's reason.

## 0.1 (52)

August 2026

**Subtitle search works for server administrators again.**

### Bug fixes

- Subtitle search works again for Jellyfin administrators.

## 0.1 (51)

August 2026

**Seerr signs itself in.**

### New features

- Discover signs in to Seerr with your Jellyfin account.

## 0.1 (50)

August 2026

**Playback, subtitles and requests.**

### New features

- Fetch subtitles from OpenSubtitles when your Jellyfin account cannot. Add a key in Settings, Subtitles.
- An About screen with this changelog.

### Improvements

- Seerr requests are a poster grid, each with its own page.
- Builds before 50 are not listed.

### Bug fixes

- Long films no longer start stuttering partway through.
- Subtitle errors name the real cause.
- Subtitles that are not UTF-8 display correctly.

## 0.1 (1)

August 2026

**First TestFlight build.**

### New features

- Lagoon's own playback engine, with no AVPlayer.
- Direct play for H.264, HEVC, VC-1 and MPEG-4, so fewer titles transcode.
- HDR10 and Dolby Vision with display matching, and Dolby Digital, Atmos and TrueHD passthrough.
- Embedded, external and searchable subtitles.
- Trickplay scrubbing, intro skipping and autoplay into the next episode.
- Home, library browsing, search and a Top Shelf extension.
- Browse and request titles from Seerr.

