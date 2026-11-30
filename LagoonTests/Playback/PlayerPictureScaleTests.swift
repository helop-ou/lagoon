import AVFoundation
import Foundation
import LagoonEngine
import SwiftUI
import Testing
import UIKit
@testable import Lagoon

/// Fit and fill in the touch player: when fill is on offer, what a pinch
/// asks for, and what the toolbar button says.
@Suite("Player picture scale")
struct PlayerPictureScaleTests {
    private let hd = CGSize(width: 1_920, height: 1_080)
    private let scope = CGSize(width: 3_840, height: 1_608)
    private let phone = CGSize(width: 874, height: 402)
    private let phoneUpright = CGSize(width: 402, height: 874)
    private let tablet = CGSize(width: 1_366, height: 1_024)

    @Test func fillCutsOffTheShareThatDoesNotFit() {
        // 16:9 on a phone on its side: the bars left and right become picture.
        #expect(abs(PlayerPictureScale.crop(video: hd, surface: phone) - 0.182) < 0.005)
        // The same phone upright would keep a quarter of the picture.
        #expect(abs(PlayerPictureScale.crop(video: hd, surface: phoneUpright) - 0.741) < 0.005)
        #expect(abs(PlayerPictureScale.crop(video: scope, surface: tablet) - 0.441) < 0.005)
        #expect(PlayerPictureScale.crop(video: hd, surface: CGSize(width: 1_280, height: 720)) == 0)
    }

    @Test func aPictureNotYetKnownCutsOffNothing() {
        #expect(PlayerPictureScale.crop(video: nil, surface: phone) == 0)
        #expect(PlayerPictureScale.crop(video: .zero, surface: phone) == 0)
        #expect(PlayerPictureScale.crop(video: hd, surface: .zero) == 0)
        #expect(!PlayerPictureScale.canFill(video: nil, surface: phone))
    }

    @Test func fillIsOnOfferWhereItChangesThePictureAndKeepsMostOfIt() {
        #expect(PlayerPictureScale.canFill(video: hd, surface: phone))
        #expect(PlayerPictureScale.canFill(video: scope, surface: tablet))
        // The same shape: nothing would move.
        #expect(!PlayerPictureScale.canFill(video: hd, surface: CGSize(width: 1_280, height: 720)))
        // Half a percent apart is the same shape to the eye.
        #expect(!PlayerPictureScale.canFill(video: hd, surface: CGSize(width: 1_286, height: 720)))
        #expect(!PlayerPictureScale.canFill(video: hd, surface: phoneUpright))
    }

    @Test func aRememberedFillWaitsWhereItWouldCutMostOfThePicture() {
        #expect(PlayerPictureScale.fill.applied(video: hd, surface: phone) == .fill)
        #expect(PlayerPictureScale.fill.applied(video: hd, surface: phoneUpright) == .fit)
        #expect(PlayerPictureScale.fill.applied(video: nil, surface: phone) == .fit)
        #expect(PlayerPictureScale.fit.applied(video: hd, surface: phone) == .fit)
    }

    @Test func aPinchOutFillsAndAPinchInFits() {
        #expect(PlayerPictureScale.fit.after(pinchMagnification: 1.4) == .fill)
        #expect(PlayerPictureScale.fill.after(pinchMagnification: 0.6) == .fit)
        #expect(PlayerPictureScale.fill.after(pinchMagnification: 1.4) == .fill)
        #expect(PlayerPictureScale.fit.after(pinchMagnification: 0.6) == .fit)
    }

    @Test func twoFingersThatBarelyMovedChangeNothing() {
        #expect(PlayerPictureScale.fit.after(pinchMagnification: 1.05) == .fit)
        #expect(PlayerPictureScale.fill.after(pinchMagnification: 0.95) == .fill)
        #expect(PlayerPictureScale.fit.after(pinchMagnification: PlayerPictureScale.pinchOutThreshold) == .fill)
        #expect(PlayerPictureScale.fill.after(pinchMagnification: PlayerPictureScale.pinchInThreshold) == .fit)
    }

    @Test func eachScaleIsTheLayerGravityAppleNamesForIt() {
        #expect(PlayerPictureScale.fit.videoGravity == .resizeAspect)
        #expect(PlayerPictureScale.fill.videoGravity == .resizeAspectFill)
    }

    /// The choice is kept on the device, so a rename would forget it.
    @Test func theStoredChoiceKeepsItsKeyAndValues() {
        #expect(PlayerPictureScale.defaultsKey == "playback.pictureScale")
        #expect(PlayerPictureScale.fit.rawValue == "fit")
        #expect(PlayerPictureScale.fill.rawValue == "fill")
        #expect(PlayerPictureScale(rawValue: "stretch") == nil)
    }

    @Test func theButtonOffersTheOtherScaleAndHidesWhereFillIsNot() {
        let fitted = PlayerPictureScaleButton.state(choice: .fit, video: hd, surface: phone, isAvailable: true)
        #expect(fitted == .zoomToFill)
        #expect(fitted?.target == .fill)
        let filled = PlayerPictureScaleButton.state(choice: .fill, video: hd, surface: phone, isAvailable: true)
        #expect(filled == .fitToScreen)
        #expect(filled?.target == .fit)
        #expect(PlayerPictureScaleButton.state(choice: .fill, video: hd, surface: phoneUpright, isAvailable: true) == nil)
        #expect(PlayerPictureScaleButton.state(choice: .fit, video: hd, surface: phone, isAvailable: false) == nil)
        #expect(PlayerPictureScaleButton.zoomToFill.systemImage != PlayerPictureScaleButton.fitToScreen.systemImage)
        // What VoiceOver reads, so it has to say what a press does.
        #expect(PlayerPictureScaleButton.zoomToFill.title == "Zoom to Fill")
        #expect(PlayerPictureScaleButton.fitToScreen.title == "Fit to Screen")
    }

    @Test func aPinchKeepsTheSwipeDownQuietForAMoment() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var pinch = PlayerPinchGuard()
        #expect(!pinch.suppressesSwipe(at: start))
        pinch.notePinch(at: start)
        #expect(pinch.suppressesSwipe(at: start))
        #expect(pinch.suppressesSwipe(at: start.addingTimeInterval(PlayerPinchGuard.window - 0.1)))
        #expect(!pinch.suppressesSwipe(at: start.addingTimeInterval(PlayerPinchGuard.window)))
    }

    /// The player hands the scale down through the environment, so the
    /// surface it hosts has to read it there, at first and on a change.
    @MainActor @Test func aHostedSurfaceFollowsTheScaleThePlayerSets() async throws {
        let engine = SampleBufferPlayerEngine()
        defer { engine.shutdown() }
        let choice = PictureScaleChoice(.fill)
        let seen = SeenDisplayLayer()
        let controller = UIHostingController(rootView: HostedSurface(engine: engine, choice: choice, seen: seen))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        controller.view.layoutIfNeeded()

        try await Polling.untilMainActor(timeout: .seconds(2), pollInterval: .milliseconds(10)) {
            seen.layer?.videoGravity == .resizeAspectFill
        }
        #expect(seen.layer?.videoGravity == .resizeAspectFill)

        choice.scale = .fit
        try await Polling.untilMainActor(timeout: .seconds(2), pollInterval: .milliseconds(10)) {
            seen.layer?.videoGravity == .resizeAspect
        }
        #expect(seen.layer?.videoGravity == .resizeAspect)
    }

    @MainActor @Test func theSurfaceTakesTheGravityOfTheScale() {
        let view = SampleBufferVideoView()
        #expect(view.displayLayer.videoGravity == .resizeAspect)
        view.apply(.fill, animated: false)
        #expect(view.displayLayer.videoGravity == .resizeAspectFill)
        view.apply(.fit, animated: false)
        #expect(view.displayLayer.videoGravity == .resizeAspect)
    }
}

@MainActor @Observable
private final class PictureScaleChoice {
    var scale: PlayerPictureScale
    init(_ scale: PlayerPictureScale) { self.scale = scale }
}

@MainActor
private final class SeenDisplayLayer {
    var layer: AVSampleBufferDisplayLayer?
}

private struct HostedSurface: View {
    let engine: SampleBufferPlayerEngine
    let choice: PictureScaleChoice
    let seen: SeenDisplayLayer

    var body: some View {
        SampleBufferVideoSurface(engine: engine) { [seen] layer in seen.layer = layer }
            .environment(\.playerPictureScale, choice.scale)
    }
}
