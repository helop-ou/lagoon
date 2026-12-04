import LagoonEngine
import MediaAccessibility
import OSLog
import SwiftUI

/// Bench hook: only the video surface, to test what chrome over HDR costs.
/// File scope because a generic view cannot hold a static stored property.
private let benchBareSurface = UserDefaults.standard.bool(forKey: "debug.benchBareSurface")

/// Bench hook: keeps the transport up, to measure what chrome costs.
private let benchPinnedTransport = UserDefaults.standard.bool(forKey: "debug.benchPinnedTransport")

/// Full-screen player: transport, overlays and the options panel. Talks only
/// to `PlayerEngine`.
///
/// **Never read `timePosition`, `currentSubtitle*` or other tick-rate engine
/// state in this body.** One such read re-hosts `MenuPressGate`'s whole tree
/// every tick. Child overlays read them in their own bodies. Handler and task
/// closures are not body reads.
///
/// tvOS: the surface must stay focusable, or Menu quits the app.
/// `MenuPressGate` takes Menu at the UIKit layer (`onExitCommand` never fires
/// in a fullScreenCover on tvOS 26): cancel scrub, else dismiss a skip or Up
/// Next prompt, else close panel, else exit.
struct CustomPlayerView<Surface: View>: View {
    @PlayerEngineRef var engine: any PlayerEngine
    /// Changing it resets episode chrome but keeps this view and its UIKit
    /// video surface in place.
    let playbackIdentity: String
    /// Lets tests assert UIKit kept the render surface across an episode.
    var playerSurfaceIdentity = ""
    var handoffMilliseconds: Double? = nil
    var playbackMethod: PlayMethod = .directPlay
    /// Jellyfin reports `Transcode` for both remux and re-encode. The probe
    /// needs this to tell them apart.
    var deliveryRung: PlaybackDelivery = .negotiated
    let info: PlayerItemInfo
    /// Skip and Up Next, decided off the engine's clock by the controller.
    let automation: PlaybackAutomation
    /// Where play, pause and seek go. A SyncPlay group sends them to the
    /// server. Nil means straight to the engine.
    var transport: PlayerTransportActions? = nil
    let onDismiss: () -> Void
    var onPanelToggle: ((Bool) -> Void)? = nil
    /// Bumped by the host (iOS swipe up) to open the options panel.
    var openPanelRequest = 0
    var nextUp: NextUpEpisode? = nil
    var isPictureInPicturePossible = false
    var isPictureInPictureActive = false
    var onTogglePictureInPicture: (() -> Void)? = nil
    /// A value, not a store: the player root must not read a store.
    var together: PlayerTogetherState? = nil
    var onLeaveGroup: (() -> Void)? = nil
    var onSetIgnoreWait: ((Bool) -> Void)? = nil
    var isWaitingForGroup = false
    var subtitleStyle: SubtitleRenderStyle = .fallback
    var subtitleSearch: SubtitleSearchCoordinator? = nil
    var adjustments: PlayerAdjustments? = nil
    /// A lower quality after repeated stalls, nil where nothing offers one.
    var qualityOffer: PlaybackQualityOffer? = nil
    /// Next goes through Up Next's path, so a group or a countdown sees it.
    var episodeButtons: PlayerEpisodeButtons? = nil
    var onPreviousEpisode: (() -> Void)? = nil
    /// Nil hides the Episodes button.
    var episodeList: PlayerEpisodeList? = nil
    var onPlayEpisode: ((PlayerEpisodeList.Row) -> Void)? = nil
    /// The server converting what plays, nil where nothing says so.
    var transcodeNotice: PlaybackTranscodeNoticePrompt? = nil
    /// The viewer's choice between the whole picture and a filled screen.
    /// Touch only: nil `onSetPictureScale` leaves the picture fitted.
    var pictureScale: PlayerPictureScale = .fit
    var onSetPictureScale: ((PlayerPictureScale) -> Void)? = nil
    /// Two fingers are pinching, so the host's swipe down must not act.
    var onPinch: (() -> Void)? = nil
    @ViewBuilder let surface: () -> Surface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    private struct SeekFeedback: Equatable {
        let forward: Bool
        let token: Int
        /// Stacked iOS double-tap total. Always 10 on tvOS.
        var seconds: Int = 10
    }

    @State private var controlsVisible = true
    /// Shows the finish clock time instead of the remaining time.
    @State private var showsEndTime = false
    @State private var interactionToken = 0
    @State private var panelOpen = false
    @State private var selectedTab: PlayerPanelTab = .info
    @State private var seekFeedback: SeekFeedback?
    @State private var showsBuffering = false
    /// The virtual playhead while scrubbing, nil otherwise.
    @State private var scrubTarget: Double?
    /// Regression-probe evidence only.
    @State private var lastCommittedScrubTarget: Double = -1
    /// Steps in the current input run. The step size accelerates on it.
    @State private var scrubRunLength = 0
    @State private var scrubStepToken = 0
    /// Chapter hops get a different self-commit window than steps.
    @State private var scrubHopped = false
    @State private var trickplay: TrickplayLoader?
    @FocusState private var playerFocus: PlayerControlFocus?
    #if os(iOS)
    @State private var episodeListOpen = false
    #endif
    @State private var rowMenus = PlayerRowMenus()
    #if os(tvOS)
    @Namespace private var panelFocusScope
    @Environment(\.resetFocus) private var resetFocus
    #endif
    #if os(iOS)
    /// Splits double-taps into back and forward halves.
    @State private var surfaceWidth: CGFloat = 0
    /// The picture's layer out to the screen's edges, not the view around
    /// it, which stops at the safe area. Its shape decides what fill changes.
    @State private var pictureSurfaceSize: CGSize = .zero
    @State private var picturePinch: PlayerPicturePinch?
    @State private var pictureZoom = PlayerPictureZoom()
    /// Falls back by itself when the system takes a pinch away, which never
    /// reaches the gesture's end.
    @GestureState private var isPinching = false
    /// A partly folded iPhone Duo: the picture takes one side of the fold
    /// and the controls the other.
    @State private var foldSplit: FoldSplit?
    #endif
    @State private var panelRevealSignpostActive = false
    private let panelSignpostID = OSSignpostID(log: PlaybackPerformance.log)

    private var panelMotion: Animation? {
        reduceMotion ? nil : .spring(duration: Motion.fast, bounce: 0.05)
    }
    private var transientScaleTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9))
    }
    private var panelSlideDistance: CGFloat { 720 }

    var body: some View {
        #if os(tvOS)
        MenuPressGate(onMenu: {
            handleMenu()
        }, canTakeSelect: {
            // The row's buttons and their menus take their own press.
            !panelOpen && !isOnTransportControl
        }, onSelect: {
            handleSelect()
        }, onRemoteTouchTap: {
            handleRemoteTouchTap()
        }) {
            playerContent
        }
        .ignoresSafeArea()
        #else
        NavigationStack {
            playerContent
                // Toolbar visibility changes the safe area. Keep the video
                // and centre controls from moving.
                .ignoresSafeArea(.container, edges: .top)
                .toolbar {
                    ToolbarItem(placement: isStackedFold ? .bottomBar : .cancellationAction) {
                        Button("Close", systemImage: "xmark", role: .close, action: onDismiss)
                            .accessibilityIdentifier("player.close")
                    }
                    if isStackedFold {
                        ToolbarSpacer(.flexible, placement: .bottomBar)
                    }
                    ToolbarItemGroup(placement: isStackedFold ? .bottomBar : .topBarTrailing) {
                        if let episodeList {
                            Button("Episodes", systemImage: "list.and.film") { episodeListOpen = true }
                                .accessibilityIdentifier("player.episodes")
                                .popover(isPresented: $episodeListOpen) {
                                    PlayerEpisodeListSheet(list: episodeList, onSelect: playEpisode)
                                        .presentationDetents([.medium, .large])
                                        .frame(idealWidth: EpisodePopoverMetrics.width, idealHeight: EpisodePopoverMetrics.height)
                                }
                        }
                        // A system menu that says when it opens, so the
                        // controls stay up while it does.
                        PlayerRowMenuButton(
                            id: PlayerSoundOptions.menuID,
                            title: String(localized: "Sound"),
                            systemImage: PlayerSoundOptions.systemImage,
                            accessibilityIdentifier: "player.sound",
                            menuKey: PlayerRowMenuContent.soundMenuKey(soundOptions),
                            menus: rowMenus,
                            makeMenu: { PlayerRowMenuContent.soundMenu(soundOptions) },
                            onMoveDown: {}
                        )
                        if let pictureScaleButton {
                            Button(pictureScaleButton.title, systemImage: pictureScaleButton.systemImage) {
                                withAnimation(pictureZoomMotion) {
                                    onSetPictureScale?(pictureScaleButton.target)
                                }
                                pokeControls()
                            }
                            .accessibilityIdentifier("player.pictureScale")
                        }
                        if let pictureInPictureButton {
                            Button(
                                pictureInPictureButton.title,
                                systemImage: pictureInPictureButton.systemImage,
                                action: togglePictureInPicture
                            )
                            .accessibilityIdentifier("player.pictureInPicture")
                        }
                        Button("Info", systemImage: "info.circle", action: openPanel)
                            .accessibilityIdentifier("player.info")
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar, .bottomBar)
                .toolbar(transportVisible ? .visible : .hidden, for: .navigationBar)
                .toolbar(transportVisible && isStackedFold ? .visible : .hidden, for: .bottomBar)
        }
            .sheet(isPresented: $panelOpen, onDismiss: closePanel) {
                panel
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: openPanelRequest) { _, _ in
                guard !panelOpen else { return }
                openPanel()
            }
        #endif
    }

    /// Must stay free of tick-rate reads. Computed properties below that read
    /// `engine.timePosition` are for handlers only.

    private var playerContent: some View {
        ZStack {
            videoSurface

            if !benchBareSurface {
                PlayerSubtitleOverlay(
                    engine: engine,
                    style: subtitleStyle,
                    onDisplayedCaption: reportDisplayedCaption
                )
                .foldInset(pictureInsets)

                if case .failed = engine.subtitleLoadState, !panelOpen {
                    VStack {
                        Label("Subtitles couldn't load. Open Subtitles to retry or choose another track.", systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .padding(Metrics.Space.l)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Metrics.cardCornerRadius))
                            .padding(.horizontal, Metrics.screenGutter)
                            .padding(.top, Metrics.Space.xl)
                            .accessibilityIdentifier("player.subtitleLoad.notice")
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .foldInset(pictureInsets)
                }

                // Animations here are value-driven only: withAnimation and
                // transitions don't survive the MenuPressGate hosting boundary.
                Group {
                    if showsBuffering || isWaitingForGroup {
                        // Without the reason, a paused group member
                        // looks stalled.
                        VStack(spacing: Metrics.Space.m) {
                            ProgressView()
                                .tint(.white)
                            if isWaitingForGroup {
                                Text("Waiting for the group")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("player.together.waiting")
                            }
                        }
                        // Waiting keeps the paused touch play button in
                        // this spot, so drop below it.
                        .offset(y: waitingDrop)
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: Motion.fast), value: showsBuffering)
                .animation(.easeInOut(duration: Motion.fast), value: isWaitingForGroup)
                .foldInset(pictureInsets)

                Group {
                    if let feedback = seekFeedback {
                        seekIndicator(feedback)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: Motion.fast), value: seekFeedback)
                .foldInset(pictureInsets)

                PlayerSkipOverlay(automation: automation, reduceMotion: reduceMotion, onSkip: skip)
                    .foldInset(promptInsets)

                PlayerNextUpOverlay(
                    automation: automation,
                    episode: nextUp,
                    reduceMotion: reduceMotion,
                    hint: hint
                )
                .foldInset(promptInsets)

                if let qualityOffer {
                    PlayerQualityOfferOverlay(
                        offer: qualityOffer,
                        isSuppressed: isQualityOfferSuppressed,
                        reduceMotion: reduceMotion
                    )
                    .foldInset(promptInsets)
                }

                if let transcodeNotice {
                    PlayerTranscodeNoticeOverlay(
                        prompt: transcodeNotice,
                        isSuppressed: isTranscodeNoticeSuppressed,
                        reduceMotion: reduceMotion
                    )
                    .foldInset(promptInsets)
                }

                PlayerTransportOverlay(
                    engine: engine,
                    info: info,
                    isVisible: transportVisible,
                    scrubTarget: scrubTarget,
                    showsEndTime: showsEndTime,
                    showsPanelHint: showsPanelHint,
                    trickplay: trickplay,
                    onScrubPreview: { seconds in
                        scrubTarget = seconds
                        pokeControls()
                    },
                    onCommitScrub: { seconds, resume in
                        commitScrub(to: seconds, resume: resume)
                    },
                    onCancelScrub: cancelScrub,
                    onPoke: pokeControls,
                    controls: transportControls
                )
                    .opacity(transportVisible ? 1 : 0)
                    // A faded overlay still hit-tests and would swallow
                    // drags. On tvOS only the control row takes focus, and
                    // only while the transport is up.
                    #if os(tvOS)
                    .allowsHitTesting(transportVisible)
                    #else
                    .allowsHitTesting(transportVisible)
                    .accessibilityHidden(!transportVisible)
                    #endif
                    .animation(
                        controlsVisible ? .easeOut(duration: Motion.fast) : .easeInOut(duration: Motion.slow),
                        value: controlsVisible
                    )
                    .animation(.easeInOut(duration: Motion.fast), value: engine.isPaused)
                    .animation(.easeInOut(duration: Motion.fast), value: panelOpen)
                    .foldInset(controlsInsets)

                #if os(iOS)
                // Shares the bottom bar's visibility so both fade together.
                PlayerTouchTransportCluster(
                    engine: engine,
                    onSkip: { forward in
                        requestSeek(by: forward ? TouchSeekPolicy.step : -TouchSeekPolicy.step)
                        showSeekFeedback(forward: forward)
                        pokeControls()
                    },
                    onTogglePlayPause: {
                        requestTogglePause()
                        pokeControls()
                    },
                    episodes: episodeButtons,
                    onPrevious: previousEpisode,
                    onNext: nextEpisode
                )
                .opacity(transportVisible && !isScrubbing ? 1 : 0)
                .allowsHitTesting(transportVisible && !isScrubbing)
                .accessibilityHidden(!transportVisible || isScrubbing)
                .animation(.easeInOut(duration: Motion.fast), value: controlsVisible)
                .animation(.easeInOut(duration: Motion.fast), value: isScrubbing)
                // Beside a fold, centred in what the transport leaves free.
                .padding(.bottom, isFoldSplit ? PlayerCornerMetrics.bottomInset : 0)
                .foldInset(controlsInsets)
                #endif

                // Stays mounted and slides by offset: no insertion transition
                // survives MenuPressGate's rootView reassignment. Disabled
                // while closed to keep its buttons out of focus.
                #if os(tvOS)
                panel
                    .focusScope(panelFocusScope)
                    .offset(y: panelOpen ? 0 : -panelSlideDistance)
                    .opacity(panelOpen ? 1 : 0)
                    .disabled(!panelOpen)
                    .animation(panelMotion, value: panelOpen)
                #endif

            }
        }
        .background(Color.black.ignoresSafeArea())
        .alert("Still Watching?", isPresented: stillWatchingQuestion) {
            Button("Keep Watching") { automation.keepWatching() }
            Button("Don’t Ask Again") { automation.stopAskingIfStillWatching() }
            Button("Stop", role: .cancel) { automation.stopWatching() }
        } message: {
            if let nextUp {
                Text("Up next: \(nextUp.title)")
            }
        }
        #if os(iOS)
        // On the whole player, beside what its children take: two fingers
        // land on the transport as often as on free picture.
        .simultaneousGesture(pinchGesture)
        .onChange(of: isPinching) { _, pinching in
            guard !pinching, picturePinch != nil else { return }
            picturePinch = nil
            withAnimation(pictureZoomMotion) { pictureZoom.live = nil }
        }
        .environment(\.playerCornerPromptClearsTransport, !isStackedFold)
        .onFoldSplitChange { split in
            foldSplit = split
            pokeControls()
        }
        #endif
        #if os(tvOS)
        .onPlayPauseCommand {
            traceInput("playPause via=onPlayPauseCommand")
            if let target = scrubTarget {
                commitScrub(to: target, resume: true)
            } else {
                requestTogglePause()
                pokeControls()
            }
        }
        #endif
        // A selection on a vanished tab leaves the panel blank.
        .onChange(of: together == nil) { _, hasNoGroup in
            if hasNoGroup, selectedTab == .together { selectedTab = .info }
        }
        .onChange(of: playerFocus) { _, focus in
            if case .tab(let tab) = focus {
                // Don't animate: it interpolates the whole card on every
                // arrow press.
                selectedTab = tab
            }
            // Each move along the row starts the dwell over.
            if focus?.isTransportControl == true { pokeControls() }
        }
        #if os(tvOS)
        .onChange(of: rowMenus.focusedID) { _, id in
            if id != nil { pokeControls() }
        }
        #endif
        .task(id: interactionToken) {
            try? await Task.sleep(for: .seconds(4))
            // Never while a control has focus: hiding it would strand focus.
            #if os(iOS)
            guard !episodeListOpen else { return }
            #endif
            guard !Task.isCancelled, !panelOpen, !engine.isPaused, !isScrubbing, !isOnTransportControl,
                  !rowMenus.isPresented, !benchPinnedTransport else { return }
            controlsVisible = false
        }
        // Only show the spinner when buffering persists.
        .task(id: engine.isBuffering) {
            if engine.isBuffering {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                showsBuffering = true
            } else {
                showsBuffering = false
            }
        }
        .task(id: seekFeedback?.token) {
            guard seekFeedback != nil else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            seekFeedback = nil
        }
        .task(id: playbackIdentity) {
            resetForPlaybackIdentity()
        }
        .onChange(of: scrubTarget) { _, target in
            if let target { trickplay?.update(to: target) }
        }
        .onDisappear {
            reportDisplayedCaption(nil)
        }
        // Two quiet beats after the last press: the first ends the
        // acceleration run, the second commits the scrub on its own so a lone
        // press still works as a ±10 s skip.
        .task(id: scrubStepToken) {
            guard isScrubbing else { return }
            try? await Task.sleep(for: ScrubMetrics.runExpiry)
            guard !Task.isCancelled else { return }
            scrubRunLength = 0
            try? await Task.sleep(for: scrubHopped ? ScrubMetrics.chapterSelfCommit : ScrubMetrics.selfCommit)
            guard !Task.isCancelled, let target = scrubTarget else { return }
            // Only an explicit Select/Play resumes.
            commitScrub(to: target, resume: false)
        }
    }

    private func seekIndicator(_ feedback: SeekFeedback) -> some View {
        PlayerSeekIndicator(forward: feedback.forward, seconds: feedback.seconds)
            .transition(transientScaleTransition)
    }

    // MARK: - Surface & remote commands

    private func handleMenu() {
        traceInput("menu")
        automation.noteViewerInput()
        if isRowMenuPresented {
            // Back belongs to the open menu, never to the player under it.
            PlayerInputTrace.log("menu -> row menu")
        } else if isScrubbing {
            cancelScrub()
        } else if automation.dismissSkip() {
            // A visible prompt is a layer above the player: Back answers it
            // before it leaves.
            PlayerInputTrace.log("menu -> dismiss skip")
        } else if automation.dismissNextUp() {
            // Same rule as the skip pill.
            PlayerInputTrace.log("menu -> dismiss up next")
        } else if !isQualityOfferSuppressed, qualityOffer?.dismiss() == true {
            PlayerInputTrace.log("menu -> keep quality")
        } else if !isTranscodeNoticeSuppressed, transcodeNotice?.dismiss() == true {
            PlayerInputTrace.log("menu -> dismiss transcode notice")
        } else if isOnTransportControl {
            PlayerInputTrace.log("menu -> surface")
            returnFocusToSurface()
        } else if panelOpen,
                  selectedTab == .subtitles,
                  let subtitleSearch,
                  subtitleSearch.isBrowsingResults {
            subtitleSearch.closeResults()
            playerFocus = .track("subtitle-search")
        } else if panelOpen {
            closePanel()
        } else {
            PlayerInputTrace.log("menu -> close player")
            onDismiss()
        }
    }

    /// `debug.playerInputTrace`: the state an input found. Arguments are only
    /// built when the flag is on.
    private func traceInput(_ input: String) {
        PlayerInputTrace.log(
            "\(input) segment=\(automation.activeSegment?.id ?? "none") skipMode=\(automation.skipMode.rawValue)"
                + " nextUp=\(automation.showsNextUp ? 1 : 0) autoplay=\(automation.autoplayMode.rawValue)"
                + " panel=\(panelOpen ? 1 : 0) scrubbing=\(isScrubbing ? 1 : 0) focus=\(String(describing: playerFocus))"
        )
    }

    /// A light touch-surface tap only reveals the transport. It must never
    /// act as Select: no play, scrub, skip or Up Next changes.
    private func handleRemoteTouchTap() {
        traceInput("touch-tap")
        guard !panelOpen else { return }
        if transportVisible {
            showsEndTime.toggle()
        }
        pokeControls()
    }

    #if os(iOS)
    /// Seeks ±10 s without revealing the transport, which would fight
    /// repeated double-taps.
    private func handleTouchSeek(at point: CGPoint) {
        guard !panelOpen, !isScrubbing else { return }
        let forward = point.x >= surfaceWidth / 2
        requestSeek(by: forward ? TouchSeekPolicy.step : -TouchSeekPolicy.step)
        // Same-side double-taps within the glyph's window stack (10, 20, 30 s).
        let total = TouchSeekPolicy.accumulated(
            previous: seekFeedback?.seconds,
            sameDirection: seekFeedback?.forward == forward
        )
        showSeekFeedback(forward: forward, seconds: total)
    }

    /// The picture follows two fingers between its two sizes and settles on
    /// one of them when they lift: out for fill, in for fit, as in the
    /// system player.
    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($isPinching) { _, pinching, _ in pinching = true }
            .onChanged { value in
                onPinch?()
                guard !panelOpen, onSetPictureScale != nil else { return }
                if picturePinch == nil {
                    picturePinch = PlayerPicturePinch(
                        start: appliedPictureScale,
                        video: engine.videoSize,
                        surface: pictureSurfaceSize
                    )
                }
                guard let picturePinch else { return }
                pictureZoom.live = picturePinch.magnification(pinch: value.magnification)
            }
            .onEnded { value in
                onPinch?()
                guard let pinch = picturePinch else { return }
                picturePinch = nil
                let settled = pinch.settled(pinch: value.magnification)
                withAnimation(pictureZoomMotion) {
                    pictureZoom.live = nil
                    if settled != pictureScale { onSetPictureScale?(settled) }
                }
            }
    }

    private var pictureZoomMotion: Animation? {
        reduceMotion ? nil : .spring(duration: Motion.fast)
    }
    #endif

    /// What the picture shows: the choice, where it leaves most of the picture.
    private var appliedPictureScale: PlayerPictureScale {
        #if os(iOS)
        pictureScale.applied(video: engine.videoSize, surface: pictureSurfaceSize)
        #else
        .fit
        #endif
    }

    /// The layer always fits the picture, and fill is that picture scaled
    /// up, so a pinch has every size between the two to move through.
    @ViewBuilder
    private var scaledSurface: some View {
        #if os(iOS)
        PlayerPictureZoomSurface(
            zoom: pictureZoom,
            resting: restingPictureMagnification
        ) {
            surface()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { pictureSurfaceSize = $0 }
        }
        #else
        surface()
        #endif
    }

    private var videoSurface: some View {
        scaledSurface
            .ignoresSafeArea()
        #if os(tvOS)
            // Stays focusable during the panel animation so the cover is
            // never focusless, and `onMoveCommand` bridges the first command.
            .focusable()
            .focused($playerFocus, equals: .surface)
        #endif
            // A modifier so its tick-rate reads stay out of this body.
            .modifier(
                PlayerRegressionValue(
                    engine: engine,
                    info: info,
                    playbackIdentity: playbackIdentity,
                    playerSurfaceIdentity: playerSurfaceIdentity,
                    playbackMethod: playbackMethod,
                    deliveryRung: deliveryRung,
                    handoffMilliseconds: handoffMilliseconds,
                    nextUpCardStart: automation.nextUpCardStart,
                    isNextUpSuppressed: panelOpen || isScrubbing || automation.nextUpAnswer == .stay
                        || automation.asksStillWatching,
                    isScrubbing: isScrubbing,
                    isTransportVisible: transportVisible,
                    pictureScale: appliedPictureScale,
                    pictureMagnification: restingPictureMagnification,
                    pictureSurfaceSize: pictureSurfaceSizeForProbe,
                    lastCommittedScrubTarget: lastCommittedScrubTarget,
                    panelOpen: panelOpen,
                    selectedTab: selectedTab,
                    focus: playerFocus,
                    trickplay: trickplay
                )
            )
            .onChange(of: panelOpen || isScrubbing, initial: true) { _, suppressed in
                automation.isSuppressed = suppressed
            }
        #if os(tvOS)
            .onMoveCommand { direction in
                if panelOpen {
                    // tvOS can keep focus on the surface until the tabs slide
                    // in. Send this first command to the intended tab.
                    let tabs = PlayerPanelTab.offered(inGroup: together != nil)
                    if direction == .left || direction == .right,
                       let index = tabs.firstIndex(of: selectedTab) {
                        let delta = direction == .right ? 1 : -1
                        let targetIndex = min(max(index + delta, 0), tabs.count - 1)
                        let target = tabs[targetIndex]
                        selectedTab = target
                        playerFocus = .tab(target)
                    } else {
                        playerFocus = .tab(selectedTab)
                    }
                    return
                }
                // A move the row left unhandled reaches the surface. It must
                // neither scrub nor open the panel under the row.
                if isOnTransportControl { return }
                switch direction {
                // Left/right scrub, playing or paused. A lone press
                // self-commits as a 10 s skip.
                case .left where canScrub:
                    stepScrub(direction: -1)
                case .right where canScrub:
                    stepScrub(direction: 1)
                // No duration (live): blind ±10 s.
                case .left:
                    requestSeek(by: -10)
                    showSeekFeedback(forward: false)
                case .right:
                    requestSeek(by: 10)
                    showSeekFeedback(forward: true)
                // Mid-scrub, up/down hop chapters rather than opening the
                // panel over a virtual playhead.
                case .up where isScrubbing:
                    jumpChapter(direction: 1)
                case .down where isScrubbing:
                    jumpChapter(direction: -1)
                case .up:
                    focusControlRow()
                case .down:
                    openPanel()
                default:
                    break
                }
                pokeControls()
            }
        #endif
        #if os(iOS)
            // Must precede the single-tap gesture so the double-tap wins.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { surfaceWidth = $0 }
            .onTapGesture(count: 2, coordinateSpace: .local) { point in
                handleTouchSeek(at: point)
            }
            .onTapGesture {
                guard !panelOpen else { return }
                if controlsVisible {
                    controlsVisible = false
                } else {
                    pokeControls()
                }
            }
            // After the gestures and the safe area: the picture stops at the
            // fold, and a tap beside it is not a tap on the picture.
            .padding(foldSplit?.before ?? EdgeInsets())
        #endif
    }

    #if os(tvOS)
    /// Select: commit scrub, Skip, Up Next, the lower quality, the original,
    /// then play/pause. MenuPressGate delivers it, never the surface's
    /// `onTapGesture`.
    private func handleSelect() {
        traceInput("select via=pressesEnded")
        guard !panelOpen, !isOnTransportControl else { return }
        if let target = scrubTarget {
            commitScrub(to: target, resume: true)
        } else if let segment = automation.activeSegment, automation.skipMode != .instant {
            // Not focusable: taking focus would move `onMoveCommand`
            // off the surface and break scrubbing.
            PlayerInputTrace.log("select -> skip")
            skip(segment)
        } else if automation.showsNextUp {
            // Not focusable either, and for the same reason.
            PlayerInputTrace.log("select -> play next")
            automation.playNext()
        } else if let qualityOffer, qualityOffer.isVisible, !isQualityOfferSuppressed {
            PlayerInputTrace.log("select -> lower quality")
            qualityOffer.accept()
        } else if let transcodeNotice, transcodeNotice.notice?.offersOriginal == true, !isTranscodeNoticeSuppressed {
            PlayerInputTrace.log("select -> play original")
            transcodeNotice.playOriginal()
        } else {
            PlayerInputTrace.log("select -> toggle pause")
            requestTogglePause()
            pokeControls()
        }
    }
    #endif

    private func pokeControls() {
        controlsVisible = true
        interactionToken += 1
        automation.noteViewerInput()
    }

    /// Every answer changes what the automation asks, so the system's own
    /// write has nothing to do. Not over an open row menu: only one
    /// presentation can be up.
    private var stillWatchingQuestion: Binding<Bool> {
        Binding(
            get: { automation.asksStillWatching && !isRowMenuPresented },
            set: { _ in }
        )
    }

    /// The hierarchy survives autoplay. Clear only per-item state and keep
    /// the display layer for a seamless engine swap.
    private func resetForPlaybackIdentity() {
        controlsVisible = true
        showsEndTime = false
        interactionToken += 1
        panelOpen = false
        onPanelToggle?(false)
        selectedTab = .info
        seekFeedback = nil
        showsBuffering = false
        scrubTarget = nil
        lastCommittedScrubTarget = -1
        scrubRunLength = 0
        scrubStepToken += 1
        scrubHopped = false
        trickplay = info.trickplay.map(TrickplayLoader.init(source:))
        reportDisplayedCaption(nil)
        #if os(tvOS)
        playerFocus = .surface
        #endif
    }

    private func showSeekFeedback(forward: Bool, seconds: Int = 10) {
        seekFeedback = SeekFeedback(forward: forward, token: (seekFeedback?.token ?? 0) + 1, seconds: seconds)
    }

    /// Custom renderers must report on-screen captions to Media
    /// Accessibility. An empty array clears it.
    private func reportDisplayedCaption(_ text: String?) {
        let strings: NSArray = text.map { [$0] } ?? []
        MACaptionAppearanceDidDisplayCaptions(strings)
    }

    // MARK: - Scrub mode

    private var isScrubbing: Bool { scrubTarget != nil }

    /// Clears the iOS centre cluster. tvOS has none.
    private var waitingDrop: CGFloat {
        #if os(iOS)
        isWaitingForGroup && foldSplit == nil ? Metrics.Space.section * 2 : 0
        #else
        0
        #endif
    }

    private var transportVisible: Bool {
        PlayerTransportVisibility(
            isRevealed: controlsVisible,
            voiceOver: voiceOverEnabled,
            isPaused: engine.isPaused,
            isScrubbing: isScrubbing,
            isFoldSplit: isFoldSplit,
            panelOpen: panelOpen
        ).isVisible
    }

    private var isFoldSplit: Bool {
        #if os(iOS)
        foldSplit != nil
        #else
        false
        #endif
    }

    /// Below a fold the toolbar's buttons join the controls. Above it they
    /// would lie over the picture for as long as the pose lasts.
    private var isStackedFold: Bool {
        #if os(iOS)
        foldSplit?.isStacked == true
        #else
        false
        #endif
    }

    /// Below a fold the controls' side has no room for a prompt beside the
    /// centre buttons, so it lies over the picture's corner, as on any phone.
    private var promptInsets: EdgeInsets? {
        isStackedFold ? pictureInsets : controlsInsets
    }

    private var pictureInsets: EdgeInsets? {
        #if os(iOS)
        foldSplit?.before
        #else
        nil
        #endif
    }

    private var controlsInsets: EdgeInsets? {
        #if os(iOS)
        foldSplit?.after
        #else
        nil
        #endif
    }

    /// Deliberately not gated on pause.
    private var canScrub: Bool {
        engine.duration > 0
    }

    private func stepScrub(direction: Double) {
        let origin = scrubTarget ?? engine.timePosition
        let step: Double = switch scrubRunLength {
        case ..<4: 10
        case 4..<10: 30
        default: 60
        }
        let limit = engine.duration > 0 ? engine.duration : origin + step
        scrubTarget = min(max(origin + direction * step, 0), limit)
        scrubRunLength += 1
        scrubHopped = false
        scrubStepToken += 1
    }

    /// `resume` is an explicit Select/Play. Drags and the timeout keep the
    /// play state.
    private func commitScrub(to target: Double, resume: Bool) {
        lastCommittedScrubTarget = target
        endScrub()
        requestSeek(to: target, resume: resume)
        pokeControls()
    }

    // MARK: - Transport intentions
    //
    // The engine is read through `@PlayerEngineRef` at the press, never
    // captured.

    private func requestTogglePause() {
        guard let transport else {
            engine.togglePause()
            return
        }
        transport.togglePause()
    }

    private func requestSeek(by seconds: Double) {
        guard let transport else {
            engine.seek(by: seconds)
            return
        }
        transport.seekBy(seconds)
    }

    private func requestSeek(to seconds: Double, resume: Bool = false) {
        guard let transport else {
            // Resume before seeking: unpausing after fights the engine's
            // synchronizer re-anchor.
            if resume, engine.isPaused { engine.togglePause() }
            engine.seek(to: seconds)
            return
        }
        transport.seek(seconds, resume)
    }

    private func cancelScrub() {
        endScrub()
        pokeControls()
    }

    private func endScrub() {
        scrubTarget = nil
        scrubRunLength = 0
        scrubHopped = false
        // Trickplay keeps its last frame on purpose.
    }

    /// Backwards lands on the current chapter's start first, like track
    /// skip-back.
    private func jumpChapter(direction: Int) {
        let origin = scrubTarget ?? engine.timePosition
        let target = direction > 0
            ? info.chapters.first { $0.start > origin + 0.5 }
            : info.chapters.last { $0.start < origin - 3 }
        guard let target else { return }
        scrubTarget = min(max(target.start, 0), engine.duration)
        scrubRunLength = 0
        scrubHopped = true
        scrubStepToken += 1
    }

    // MARK: - Skip intro / recap and Up Next

    private func skip(_ segment: MediaSegment) {
        automation.skip(segment)
        pokeControls()
    }

    /// The corner is the skip pill's or Up Next's first, and nothing in it
    /// shows over the panel or a scrub.
    private var isQualityOfferSuppressed: Bool {
        panelOpen || isScrubbing || automation.showsNextUp
            || (automation.activeSegment != nil && automation.skipMode != .instant)
    }

    /// After the lower-quality offer too: answering stalls matters more
    /// than how the stream got here.
    private var isTranscodeNoticeSuppressed: Bool {
        isQualityOfferSuppressed || qualityOffer?.isVisible == true
    }

    private var hint: LocalizedStringKey {
        #if os(tvOS)
        "Select to play now · Back to stay"
        #else
        "Tap to play now"
        #endif
    }

    private func openPanel() {
        if !panelRevealSignpostActive {
            panelRevealSignpostActive = true
            os_signpost(
                .begin,
                log: PlaybackPerformance.log,
                name: "Player Panel Reveal",
                signpostID: panelSignpostID
            )
        }
        panelOpen = true
        onPanelToggle?(true)
        // defaultFocus doesn't run for a mounted panel, and focusing it in
        // the same update that enables it can be rejected. Claim focus after
        // the reveal begins.
        playerFocus = .surface
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(225))
            guard panelOpen else {
                finishPanelRevealSignpost()
                return
            }

            // Resetting the scope makes tvOS resolve a visible default.
            #if os(tvOS)
            playerFocus = nil
            await Task.yield()
            guard panelOpen else {
                finishPanelRevealSignpost()
                return
            }
            resetFocus(in: panelFocusScope)
            #endif
            playerFocus = .tab(selectedTab)
            finishPanelRevealSignpost()
        }
    }

    private func closePanel() {
        finishPanelRevealSignpost()
        panelOpen = false
        onPanelToggle?(false)
        pokeControls()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            guard !panelOpen else { return }
            playerFocus = .surface
        }
    }

    private func finishPanelRevealSignpost() {
        guard panelRevealSignpostActive else { return }
        os_signpost(
            .end,
            log: PlaybackPerformance.log,
            name: "Player Panel Reveal",
            signpostID: panelSignpostID
        )
        panelRevealSignpostActive = false
    }

    // MARK: - Transport

    private var showsPanelHint: Bool {
        if case .failed = engine.subtitleLoadState { return false }
        return !isScrubbing
    }

    // MARK: - Sound, previous and next

    private var soundOptions: PlayerSoundOptions {
        PlayerSoundOptions(
            shaping: engine.audioShaping,
            setNightMode: { isOn in
                if let adjustments {
                    adjustments.setNightMode(isOn)
                } else {
                    var shaping = engine.audioShaping
                    shaping.nightMode = isOn
                    engine.setAudioShaping(shaping)
                }
                pokeControls()
            },
            setDialogueBoost: { isOn in
                if let adjustments {
                    adjustments.setDialogueBoost(isOn)
                } else {
                    var shaping = engine.audioShaping
                    shaping.dialogueBoost = isOn
                    engine.setAudioShaping(shaping)
                }
                pokeControls()
            },
            setChannelLimit: { limit in
                if let adjustments {
                    adjustments.setChannelLimit(limit)
                } else {
                    var shaping = engine.audioShaping
                    shaping.channelLimit = limit.engineLimit
                    engine.setAudioShaping(shaping)
                }
                pokeControls()
            }
        )
    }

    private func previousEpisode() {
        automation.noteViewerInput()
        onPreviousEpisode?()
    }

    private func playEpisode(_ row: PlayerEpisodeList.Row) {
        automation.noteViewerInput()
        #if os(tvOS)
        returnFocusToSurface()
        #else
        episodeListOpen = false
        #endif
        onPlayEpisode?(row)
    }

    private var pictureSurfaceSizeForProbe: CGSize {
        #if os(iOS)
        pictureSurfaceSize
        #else
        .zero
        #endif
    }

    private var restingPictureMagnification: Double {
        #if os(iOS)
        pictureScale.magnification(video: engine.videoSize, surface: pictureSurfaceSize)
        #else
        1
        #endif
    }

    #if os(iOS)
    private var pictureScaleButton: PlayerPictureScaleButton? {
        PlayerPictureScaleButton.state(
            choice: pictureScale,
            video: engine.videoSize,
            surface: pictureSurfaceSize,
            isAvailable: onSetPictureScale != nil
        )
    }
    #endif

    private var pictureInPictureButton: PlayerPictureInPictureButton? {
        PlayerPictureInPictureButton.state(
            isPossible: isPictureInPicturePossible,
            isActive: isPictureInPictureActive,
            isAvailable: onTogglePictureInPicture != nil
        )
    }

    private func togglePictureInPicture() {
        #if os(tvOS)
        returnFocusToSurface()
        #endif
        onTogglePictureInPicture?()
    }

    private func nextEpisode() {
        automation.playNext()
    }

    @ViewBuilder
    private var transportControls: some View {
        #if os(tvOS)
        PlayerTVControlRow(
            episodes: episodeButtons,
            episodeList: episodeList,
            soundOptions: soundOptions,
            pictureInPicture: pictureInPictureButton,
            focus: $playerFocus,
            menus: rowMenus,
            onPrevious: previousEpisode,
            onPlayEpisode: playEpisode,
            onTogglePictureInPicture: togglePictureInPicture,
            onNext: nextEpisode,
            onMoveDown: returnFocusToSurface
        )
        .equatable()
        .onMoveCommand { direction in
            if direction == .down, case .control? = playerFocus {
                returnFocusToSurface()
            }
        }
        // Hidden controls must not take focus.
        .disabled(!transportVisible)
        #else
        EmptyView()
        #endif
    }

    #if os(tvOS)
    /// A SwiftUI row button has focus, or a UIKit menu button or its open
    /// menu does.
    private var isOnTransportControl: Bool {
        playerFocus?.isTransportControl == true || rowMenus.isActive
    }

    private var isRowMenuPresented: Bool { rowMenus.isPresented }

    /// Up from the surface. A transport just revealed is not focusable in the
    /// same update, so focus follows a beat later.
    private func focusControlRow() {
        let wasVisible = transportVisible
        pokeControls()
        guard !wasVisible else {
            rowMenus.focus(PlayerTVControlRow.soundID)
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            guard transportVisible, !panelOpen else { return }
            rowMenus.focus(PlayerTVControlRow.soundID)
        }
    }

    private func returnFocusToSurface() {
        playerFocus = .surface
        pokeControls()
    }
    #else
    private var isOnTransportControl: Bool { false }
    private var isRowMenuPresented: Bool { false }
    private func returnFocusToSurface() {}
    #endif

    // MARK: - Panel

    private var panel: some View {
        PlayerControlPanelHost(
            engine: engine,
            selectedTab: $selectedTab,
            focus: $playerFocus,
            info: info,
            subtitleSearch: subtitleSearch,
            adjustments: adjustments,
            together: together,
            onLeaveGroup: onLeaveGroup,
            onSetIgnoreWait: onSetIgnoreWait,
            onDismiss: closePanel
        )
        .equatable()
    }
}

#if os(iOS)
/// The Episodes popover on iPad. A phone shows it as a sheet.
private enum EpisodePopoverMetrics {
    static let width: CGFloat = 380
    static let height: CGFloat = 520
}
#endif

private extension View {
    /// Only iOS can fold, so the tvOS tree is left exactly as it is.
    @ViewBuilder
    func foldInset(_ insets: EdgeInsets?) -> some View {
        #if os(iOS)
        padding(insets ?? EdgeInsets())
        #else
        self
        #endif
    }
}
