import AVFAudio
import AVFoundation
import UIKit
import Foundation
import Testing
@testable import LagoonEngine
@testable import Lagoon

@Suite("Player system integration", .serialized)
struct PlayerSystemIntegrationTests {
    @Test func privateRouteLossPausesButHDMIDisplayChangeDoesNot() {
        #expect(PlaybackAudioSession.shouldPauseAfterRouteLoss(
            reason: .oldDeviceUnavailable,
            previousOutputs: [.headphones]
        ))
        #expect(PlaybackAudioSession.shouldPauseAfterRouteLoss(
            reason: .oldDeviceUnavailable,
            previousOutputs: [.bluetoothA2DP]
        ))
        #expect(!PlaybackAudioSession.shouldPauseAfterRouteLoss(
            reason: .oldDeviceUnavailable,
            previousOutputs: [.HDMI]
        ))
        #expect(!PlaybackAudioSession.shouldPauseAfterRouteLoss(
            reason: .newDeviceAvailable,
            previousOutputs: [.headphones]
        ))
    }

    /// Picture in picture stopping while the app is away leaves nothing to
    /// show video, so it is suspended as backgrounding would.
    @Test func videoIsSuspendedOnlyWhenNothingShowsIt() {
        #expect(PlaybackController.videoIsUnseen(inBackground: true, pictureInPicture: false))
        #expect(!PlaybackController.videoIsUnseen(inBackground: true, pictureInPicture: true))
        // On screen, picture in picture stopping changes nothing.
        #expect(!PlaybackController.videoIsUnseen(inBackground: false, pictureInPicture: false))
    }

    /// The system takes an Apple TV's decode session in the background as it
    /// does a phone's, so the controller hears the app leave on both. Before
    /// an engine exists too: the one made while away must be told.
    @Test @MainActor func theControllerHearsTheAppLeaveAndReturn() {
        let controller = PlaybackController()
        #expect(!controller.isInBackground)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        #expect(controller.isInBackground)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(!controller.isInBackground)
    }

    /// Before anything plays: the first attempt's reports need it too.
    @Test @MainActor func theControllerTellsItsReportsWhereTheSoundGoes() throws {
        let controller = PlaybackController()
        let output = try #require(controller.incidents.audioOutput())
        #expect(DiagnosticSchema.accepts(.choiceList(DiagnosticSchema.audioOutputChoices), .string(output.kinds)))
        #expect(output.channels >= 0)
    }

}
