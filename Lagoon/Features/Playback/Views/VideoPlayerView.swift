import LagoonEngine
import SwiftUI
import UIKit

struct VideoPlayerView: View {
    let playerItem: PlayerItem
    var registerPresentationCleanup: ((@escaping () -> Void) -> Void)? = nil
    var onPresentationClose: (() -> Void)? = nil
    var onPictureInPictureStarted: (() -> Void)? = nil
    var onPictureInPictureRestore: ((@escaping (Bool) -> Void) -> Void)? = nil
    @State private var leftForPictureInPicture = false

    @Environment(SessionStore.self) private var session
    /// Always injected, including by the iOS UIKit player host. Outside a
    /// group `attach` does nothing.
    @Environment(SyncPlayStore.self) private var syncPlay
    @Environment(\.dismiss) private var dismiss
    @State private var controller = PlaybackController()
    /// The item `controller` was made for.
    @State private var controllerItemID: PlayerItem.ID?
    @State private var pictureInPicture = SampleBufferPictureInPicture()
    private var subtitlePreferences: SubtitlePreferencesStore { session.subtitlePreferences }
    private var trackPreferences: TrackPreferencesStore { session.trackPreferences }
    /// Writes straight through to UserDefaults, so it outlives the player.
    @State private var audioTrackMemory = AudioTrackMemoryStore()
    @State private var subtitleTrackMemory = SubtitleTrackMemoryStore()
    @State private var panelOpen = false
    #if os(iOS)
    /// Swipe down drags the player and past the threshold minimizes it into
    /// PiP. Swipe up opens the options panel.
    @State private var minimizeDrag: CGFloat = 0
    @State private var pinchGuard = PlayerPinchGuard()
    /// Kept on the device: it suits the screen, not the account. Stored by
    /// hand, not `@AppStorage`, which delivers a change after the animation
    /// that made it, so the picture jumps to its new size.
    @State private var pictureScale = PlayerPictureScale.stored()
    #endif
    @State private var openPanelRequest = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Nil outside a group. Read here so `CustomPlayerView` stays a view
    /// over values and the store has one reader in the player.
    private var togetherState: PlayerTogetherState? {
        guard syncPlay.isJoined else { return nil }
        return PlayerTogetherState(
            groupName: syncPlay.session.groupName ?? String(localized: "Watch Together"),
            participants: syncPlay.session.participants,
            state: syncPlay.session.state,
            ignoresWait: syncPlay.ignoresWait
        )
    }

    private var nextUpEpisode: NextUpEpisode? {
        guard let next = controller.nextUp else { return nil }
        return NextUpEpisode(
            next,
            after: controller.currentMedia,
            imageURL: session.client.imageURL(for: next, kind: .thumb, maxWidth: 480)
        )
    }

    /// Split from `body` so the modifier chain type-checks in reasonable time.
    private var playerStack: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let errorMessage = controller.errorMessage {
                // The error overlay carries its own focus and exit handling
                // so Menu never strands.
                errorOverlay(errorMessage)
                    #if os(iOS)
                    .onFoldSide(.before)
                    #endif
            } else if let engine = controller.engine {
                playerSurface(engine: engine)
            } else {
                LoadingView()
                    #if os(iOS)
                    .onFoldSide(.before)
                    #endif
            }

            if !controller.hudLines.isEmpty, !panelOpen {
                playbackHUD
            }

            // A leaf reads the notices, so this body never subscribes to them.
            SyncPlayNoticeToast(store: syncPlay, reduceMotion: reduceMotion)
            if let engine = controller.engine, !panelOpen {
                SubtitleSyncNoticeToast(engine: engine, sync: controller.subtitleSync, reduceMotion: reduceMotion)
            }

            // Keep CustomPlayerView and its display layer mounted across the
            // episode handoff, so the cover never flashes its presenter.
            if controller.isTransitionOverlayVisible, controller.errorMessage == nil {
                episodeTransition
                    #if os(iOS)
                    .onFoldSide(.before)
                    #endif
            }

            #if DEBUG
            if UserDefaults.standard.bool(forKey: "debug.playerRegression"),
               let bench = controller.hudLines.first(where: { $0.hasPrefix("Bench:") }) {
                frameLossRegressionProbe(bench: bench)
            }
            #endif
        }
        .interactiveDismissDisabled()
        #if os(iOS)
        // No clip: it would cut the black painted beyond the safe area and
        // show the screen underneath.
        .offset(y: minimizeDrag)
        .scaleEffect(1 - min(minimizeDrag / 1600, 0.25), anchor: .center)
        .gesture(minimizeGesture)
        #endif
        .task {
            let controller = controllerForThisAppearance()
            registerPresentationCleanup? { [controller, pictureInPicture] in
                pictureInPicture.reset()
                controller.close()
            }
            pictureInPicture.subtitleStyle = { [subtitlePreferences] in subtitlePreferences.burnedInStyle }
            pictureInPicture.onStarted = { [weak controller] in
                controller?.pictureRouteDidChange()
                guard onPictureInPictureStarted != nil else { return }
                leftForPictureInPicture = true
                #if os(iOS)
                minimizeDrag = 0
                #endif
                onPictureInPictureStarted?()
            }
            pictureInPicture.onStopped = { [weak controller] in
                // In the background this leaves nothing showing the picture.
                controller?.pictureRouteDidChange()
                if leftForPictureInPicture { closePlayer() }
            }
            controller.isPictureInPictureShowing = { [pictureInPicture] in
                pictureInPicture.isActive || pictureInPicture.isTransitioning
            }
            pictureInPicture.onRestore = { completion in
                if let onPictureInPictureRestore {
                    onPictureInPictureRestore { restored in
                        if restored { leftForPictureInPicture = false }
                        completion(restored)
                    }
                } else { completion(true) }
            }
            guard controller.engine == nil else { return }
            audioTrackMemory.configure(accountID: session.activeAccount?.id)
            controller.audioTrackMemory = audioTrackMemory
            subtitleTrackMemory.configure(accountID: session.activeAccount?.id)
            controller.subtitleTrackMemory = subtitleTrackMemory
            controller.trackPreferencesStore = trackPreferences
            // Before start, so the group's hooks are in place before the
            // first engine is built.
            syncPlay.attach(controller)
            await controller.start(
                media: playerItem.media,
                startFromBeginning: playerItem.startFromBeginning,
                client: session.client,
                trackPreferences: trackPreferences.values,
                preferredAudioLanguages: trackPreferences.preferredAudioLanguages,
                preferredSubtitleLanguages: subtitlePreferences.preferredLanguages,
                missingSubtitleMode: subtitlePreferences.values.missingMode,
                syncsSubtitlesToAudio: subtitlePreferences.values.syncsToAudio,
                startPosition: playerItem.startPosition,
                startPaused: playerItem.startPaused,
                queue: playerItem.queue
            )
        }
        .onChange(of: controller.didFinish) { _, finished in
            guard finished else { return }
            // An unanswered `.card` offer closes like `.off`. An accepted
            // one must not: the file can end while the successor is still
            // being prepared, and closing would tear down that handoff.
            if !controller.isAdvancing, !controller.isAutoplayPending {
                closePlayer()
            }
        }
        .onChange(of: controller.engine?.displayMatchRequest) { _, request in
            // Keep the display mode through a handoff, so episode
            // boundaries cost no HDMI mode round trip.
            if request != nil || !controller.isAdvancing {
                applyDisplayMatch(request)
            }
        }
        .onChange(of: controller.errorMessage) { _, message in
            if message != nil {
                applyDisplayMatch(nil)
            }
        }
        .onChange(of: controller.engine?.isPaused) { _, _ in
            pictureInPicture.invalidatePlaybackState()
        }
        .onChange(of: controller.engine?.rate) { _, _ in
            pictureInPicture.invalidatePlaybackState()
            controller.updateNowPlayingTimeline()
        }
        .onChange(of: controller.engine?.duration) { _, _ in
            pictureInPicture.invalidatePlaybackState()
        }
    }

    var body: some View {
        playerStack
        // Background hands the display mode back. Active re-requests it.
        // tvOS only in effect: under the iOS UIKit host scenePhase never
        // changes. What the engine must know about the background the
        // controller hears from the app's notifications, on both.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                controller.suspendBufferFill()
                applyDisplayMatch(nil)
                if !pictureInPicture.isActive,
                   !pictureInPicture.isTransitioning,
                   !controller.isExternalPlaybackRouteActive {
                    controller.engine?.pause()
                }
            case .inactive:
                // Overlays (Control Center, alerts, PiP start) make the scene
                // inactive. Keep playing and keep the display mode: releasing
                // it here costs two HDMI renegotiations for an overlay.
                break
            case .active:
                subtitlePreferences.refreshSystemAppearance()
                controller.resumeBufferFill()
                applyDisplayMatch(controller.engine?.displayMatchRequest)
            @unknown default:
                break
            }
        }
        // Harness hook (debug.benchAutoExit): leave through the clean
        // teardown path so scripted runs never kill the app mid-playback.
        .onChange(of: controller.engine?.benchCompleted) { _, completed in
            if completed == true, UserDefaults.standard.bool(forKey: "debug.benchAutoExit") {
                closePlayer()
            }
        }
        // Soak hook (debug.soakExitAtSeconds): same clean teardown path.
        .onChange(of: controller.soakExitRequested) { _, requested in
            if requested {
                closePlayer()
            }
        }
        .onDisappear {
            guard !leftForPictureInPicture else { return }
            applyDisplayMatch(nil)
            pictureInPicture.reset()
            controller.close()
        }
    }

    #if os(iOS)
    /// Vertical only. Child gestures (timeline drag, buttons, surface taps)
    /// win, so this sees only swipes over free video.
    private var minimizeGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onChanged { value in
                guard !panelOpen, !pinchGuard.suppressesSwipe(at: value.time),
                      abs(value.translation.height) > abs(value.translation.width) else { return }
                minimizeDrag = max(0, value.translation.height)
            }
            .onEnded { value in
                guard !panelOpen else { return }
                guard !pinchGuard.suppressesSwipe(at: value.time) else {
                    withAnimation(.spring(duration: Motion.standard)) { minimizeDrag = 0 }
                    return
                }
                let vertical = value.translation.height
                let predicted = value.predictedEndTranslation.height
                guard abs(vertical) > abs(value.translation.width) else {
                    withAnimation(.spring(duration: Motion.standard)) { minimizeDrag = 0 }
                    return
                }
                if vertical < -60 {
                    openPanelRequest += 1
                } else if vertical > 140 || predicted > 320 {
                    minimize()
                    return
                }
                withAnimation(.spring(duration: Motion.standard)) { minimizeDrag = 0 }
            }
    }

    /// Where PiP is not possible (simulator, unsupported route) the swipe
    /// closes instead.
    private func minimize() {
        if onPictureInPictureStarted != nil, pictureInPicture.isPossible {
            pictureInPicture.toggle()
        } else {
            closePlayer()
        }
    }
    #endif

    private var touchPictureScale: PlayerPictureScale {
        #if os(iOS)
        pictureScale
        #else
        .fit
        #endif
    }

    /// Nil on tvOS, where the picture always fits.
    private var setTouchPictureScale: ((PlayerPictureScale) -> Void)? {
        #if os(iOS)
        {
            pictureScale = $0
            $0.store()
        }
        #else
        nil
        #endif
    }

    private var notePinch: (() -> Void)? {
        #if os(iOS)
        {
            pinchGuard.notePinch(at: .now)
            minimizeDrag = 0
        }
        #else
        nil
        #endif
    }

    /// tvOS presents a cover again when its item changes, as a Top Shelf
    /// pick does while a title plays. This view then disappears, which
    /// closes its controller, and appears again with the same state and the
    /// new item. A closed controller never starts, so a new item gets a new
    /// one. The same item appearing again after a close stays closed.
    private func controllerForThisAppearance() -> PlaybackController {
        if controller.isClosed, controllerItemID != playerItem.id {
            controller = PlaybackController()
        }
        controllerItemID = playerItem.id
        return controller
    }

    private func closePlayer() {
        leftForPictureInPicture = false
        pictureInPicture.reset()
        controller.close()
        if let onPresentationClose { onPresentationClose() } else { dismiss() }
    }

    /// tvOS Match Content: request the video's frame rate and dynamic
    /// range. The system's Match Content settings gate the request.
    private func applyDisplayMatch(_ request: DisplayMatchRequest?) {
        #if os(tvOS)
        DisplayModeMatcher.apply(request)
        #endif
    }

    private var fallbackInfo: PlayerItemInfo {
        controller.playerInfo ?? PlayerItemInfo(
            title: playerItem.media.railTitle,
            subtitle: playerItem.media.railSubtitle,
            overview: playerItem.media.overview,
            facts: [],
            videoSummary: nil,
            posterURL: nil
        )
    }

    private var episodeTransition: some View {
        ProgressView()
            .controlSize(.large)
            .tint(.white)
            .accessibilityLabel("Loading next title")
            .accessibilityIdentifier("player.episodeTransition")
        // Focus stays on the video surface, so the transition never
        // leaves a focusless frame.
        .allowsHitTesting(false)
    }

    private var playbackHUD: some View {
        VStack(alignment: .leading, spacing: Metrics.Space.xs) {
            ForEach(Array(controller.hudLines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
        }
        .font(.caption.monospaced())
        .foregroundStyle(.white.opacity(0.85))
        .padding(Metrics.Space.m)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: Metrics.cardCornerRadius))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Metrics.screenGutter)
        .allowsHitTesting(false)
    }

    private func errorOverlay(_ message: String) -> some View {
        ErrorStateView(systemImage: "play.slash", message: message, actionTitle: "Back", retry: closePlayer)
        #if os(tvOS)
        .onExitCommand {
            closePlayer()
        }
        #endif
    }

#if DEBUG
    /// Carries the bench line for the frame-loss UI regression to read.
    private func frameLossRegressionProbe(bench: String) -> some View {
        RegressionProbe(
            label: "Frame-loss regression",
            identifier: "player.regression.frameLoss",
            value: bench
        )
    }
#endif


    /// Extracted so `body` type-checks in reasonable time.
    @ViewBuilder
    private func playerSurface(engine: SampleBufferPlayerEngine) -> some View {
            CustomPlayerView(
                engine: engine,
                playbackIdentity: controller.playbackIdentity,
                playerSurfaceIdentity: controller.playerSurfaceIdentity,
                handoffMilliseconds: controller.lastHandoffMilliseconds,
                playbackMethod: controller.activePlayMethod,
                deliveryRung: controller.activeDeliveryRung,
                info: fallbackInfo,
                automation: controller.automation,
                transport: controller.transportActions,
                onDismiss: { closePlayer() },
                onPanelToggle: { panelOpen = $0 },
                openPanelRequest: openPanelRequest,
                nextUp: nextUpEpisode,
                isPictureInPicturePossible: pictureInPicture.isPossible,
                isPictureInPictureActive: pictureInPicture.isActive,
                onTogglePictureInPicture: { pictureInPicture.toggle() },
                together: togetherState,
                onLeaveGroup: { Task { await syncPlay.leave() } },
                onSetIgnoreWait: { ignore in Task { await syncPlay.setIgnoreWait(ignore) } },
                isWaitingForGroup: syncPlay.isWaitingForGroup,
                subtitleStyle: subtitlePreferences.renderStyle,
                subtitleSearch: controller.subtitleSearch,
                adjustments: controller.adjustments,
                qualityOffer: controller.qualityOffer,
                episodeButtons: PlayerEpisodeButtons.offered(
                    hasPrevious: controller.neighbours.previousItem != nil,
                    hasNext: controller.nextUp != nil,
                    inGroup: togetherState != nil
                ),
                onPreviousEpisode: { Task { await controller.playPrevious() } },
                // The group changes the item, so no list in Watch Together.
                episodeList: togetherState == nil ? controller.neighbours.episodeList : nil,
                onPlayEpisode: { row in Task { await controller.playEpisode(row) } },
                transcodeNotice: controller.transcodeNotice,
                pictureScale: touchPictureScale,
                onSetPictureScale: setTouchPictureScale,
                onPinch: notePinch
            ) { [weak engine] in
                // Weak, like `PlayerEngineRef`: SwiftUI keeps copies of this
                // closure past an episode handoff, and a strong capture
                // would pin the outgoing engine.
                if let engine {
                    SampleBufferVideoSurface(engine: engine) { [weak engine] displayLayer in
                        let identity = String(ObjectIdentifier(displayLayer).hashValue)
                        Task { @MainActor in
                            controller.recordPlayerSurface(identity: identity)
                        }
                        guard let engine else { return }
                        pictureInPicture.attach(displayLayer: displayLayer, engine: engine)
                    }
                }
            }
    }
}
