import Foundation
import Testing
@testable import Lagoon

/// Fit and fill in the touch player: when fill is on offer, how the picture
/// follows a pinch and where it settles, and what the toolbar button says.
@Suite("Player picture scale")
struct PlayerPictureScaleTests {
    private let hd = CGSize(width: 1_920, height: 1_080)
    private let scope = CGSize(width: 3_840, height: 1_608)
    private let phone = CGSize(width: 874, height: 402)
    private let phoneUpright = CGSize(width: 402, height: 874)
    private let tablet = CGSize(width: 1_366, height: 1_024)
    private let sameShape = CGSize(width: 1_280, height: 720)

    @Test func fillCutsOffTheShareThatDoesNotFit() {
        // 16:9 on a phone on its side: the bars left and right become picture.
        #expect(abs(PlayerPictureScale.crop(video: hd, surface: phone) - 0.182) < 0.005)
        // The same phone upright would keep a quarter of the picture.
        #expect(abs(PlayerPictureScale.crop(video: hd, surface: phoneUpright) - 0.741) < 0.005)
        #expect(abs(PlayerPictureScale.crop(video: scope, surface: tablet) - 0.441) < 0.005)
        #expect(PlayerPictureScale.crop(video: hd, surface: sameShape) == 0)
    }

    @Test func aPictureNotYetKnownCutsOffNothing() {
        #expect(PlayerPictureScale.crop(video: nil, surface: phone) == 0)
        #expect(PlayerPictureScale.crop(video: .zero, surface: phone) == 0)
        #expect(PlayerPictureScale.crop(video: hd, surface: .zero) == 0)
        #expect(!PlayerPictureScale.canFill(video: nil, surface: phone))
        #expect(PlayerPictureScale.fillMagnification(video: nil, surface: phone) == 1)
    }

    @Test func fillIsOnOfferWhereItChangesThePictureAndKeepsMostOfIt() {
        #expect(PlayerPictureScale.canFill(video: hd, surface: phone))
        #expect(PlayerPictureScale.canFill(video: scope, surface: tablet))
        // The same shape: nothing would move.
        #expect(!PlayerPictureScale.canFill(video: hd, surface: sameShape))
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

    /// The layer always fits, so this number is the whole of fill: scaled by
    /// it, the fitted picture has to cover the surface exactly.
    @Test func theFilledPictureIsTheFittedOneScaledUntilItCovers() {
        let magnification = PlayerPictureScale.fillMagnification(video: hd, surface: phone)
        let fitted = CGSize(width: phone.height * 16 / 9, height: phone.height)
        #expect(abs(fitted.width * magnification - phone.width) < 0.001)
        #expect(fitted.height * magnification > phone.height)
        #expect(PlayerPictureScale.fillMagnification(video: hd, surface: sameShape) == 1)
    }

    @Test func thePictureRestsAtOneOfItsTwoSizes() {
        let filled = PlayerPictureScale.fillMagnification(video: hd, surface: phone)
        #expect(PlayerPictureScale.fit.magnification(video: hd, surface: phone) == 1)
        #expect(PlayerPictureScale.fill.magnification(video: hd, surface: phone) == filled)
        // A remembered fill that is not on offer rests fitted.
        #expect(PlayerPictureScale.fill.magnification(video: hd, surface: phoneUpright) == 1)
    }

    @Test func aPinchHasNothingToMoveWhereFillIsNotOnOffer() {
        #expect(PlayerPicturePinch(start: .fit, video: hd, surface: phoneUpright) == nil)
        #expect(PlayerPicturePinch(start: .fit, video: hd, surface: sameShape) == nil)
        #expect(PlayerPicturePinch(start: .fit, video: nil, surface: phone) == nil)
        #expect(PlayerPicturePinch(start: .fit, video: hd, surface: phone) != nil)
    }

    @Test func thePictureFollowsTheFingersBetweenItsTwoSizes() throws {
        let fromFit = try #require(PlayerPicturePinch(start: .fit, video: hd, surface: phone))
        let filled = fromFit.fillMagnification
        #expect(fromFit.magnification(pinch: 1) == 1)
        #expect(abs(fromFit.magnification(pinch: 1.1) - 1.1) < 0.0001)
        #expect(abs(fromFit.magnification(pinch: filled) - filled) < 0.0001)

        // From fill the same fingers start at the filled size.
        let fromFill = try #require(PlayerPicturePinch(start: .fill, video: hd, surface: phone))
        #expect(abs(fromFill.magnification(pinch: 1) - filled) < 0.0001)
        #expect(abs(fromFill.magnification(pinch: 0.9) - filled * 0.9) < 0.0001)
        #expect(abs(fromFill.magnification(pinch: 1 / filled) - 1) < 0.0001)
    }

    @Test func pastEitherSizeThePictureGivesALittleAndNoMore() throws {
        let pinch = try #require(PlayerPicturePinch(start: .fit, video: hd, surface: phone))
        let filled = pinch.fillMagnification
        // A fifth of what was asked beyond the end.
        #expect(abs(pinch.magnification(pinch: 0.9) - 0.98) < 0.0001)
        #expect(abs(pinch.magnification(pinch: filled + 0.1) - (filled + 0.02)) < 0.0001)
        // And never more than the cap, however far the fingers go.
        #expect(abs(pinch.magnification(pinch: 0.2) - (1 - PlayerPicturePinch.maximumGive)) < 0.0001)
        #expect(abs(pinch.magnification(pinch: 5) - (filled + PlayerPicturePinch.maximumGive)) < 0.0001)
    }

    @Test func aPinchSettlesOnTheOtherSizeOnceItIsAThirdOfTheWay() throws {
        let fromFit = try #require(PlayerPicturePinch(start: .fit, video: hd, surface: phone))
        let span = fromFit.fillMagnification - 1
        #expect(fromFit.settled(pinch: 1 + span * 0.2) == .fit)
        #expect(fromFit.settled(pinch: 1 + span * 0.4) == .fill)
        #expect(fromFit.settled(pinch: 3) == .fill)
        // Pinching in from fit is still fit.
        #expect(fromFit.settled(pinch: 0.5) == .fit)

        let fromFill = try #require(PlayerPicturePinch(start: .fill, video: hd, surface: phone))
        let filled = fromFill.fillMagnification
        #expect(fromFill.settled(pinch: (1 + span * 0.8) / filled) == .fill)
        #expect(fromFill.settled(pinch: (1 + span * 0.6) / filled) == .fit)
        #expect(fromFill.settled(pinch: 0.3) == .fit)
        #expect(fromFill.settled(pinch: 2) == .fill)
    }

    @Test func twoFingersThatBarelyMovedChangeNothing() throws {
        let fromFit = try #require(PlayerPicturePinch(start: .fit, video: hd, surface: phone))
        let fromFill = try #require(PlayerPicturePinch(start: .fill, video: hd, surface: phone))
        #expect(fromFit.settled(pinch: 1.02) == .fit)
        #expect(fromFill.settled(pinch: 0.98) == .fill)
    }

    /// The choice is kept on the device, so a rename would forget it.
    @Test func theStoredChoiceKeepsItsKeyAndValues() {
        #expect(PlayerPictureScale.defaultsKey == "playback.pictureScale")
        #expect(PlayerPictureScale.fit.rawValue == "fit")
        #expect(PlayerPictureScale.fill.rawValue == "fill")
        #expect(PlayerPictureScale(rawValue: "stretch") == nil)
    }

    @Test func theChoiceComesBackAsStoredAndFitWhereNoneIs() throws {
        let suite = "PlayerPictureScaleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(PlayerPictureScale.stored(in: defaults) == .fit)
        PlayerPictureScale.fill.store(in: defaults)
        #expect(defaults.string(forKey: "playback.pictureScale") == "fill")
        #expect(PlayerPictureScale.stored(in: defaults) == .fill)
        PlayerPictureScale.fit.store(in: defaults)
        #expect(PlayerPictureScale.stored(in: defaults) == .fit)
        // A value from a build that knew another size.
        defaults.set("stretch", forKey: "playback.pictureScale")
        #expect(PlayerPictureScale.stored(in: defaults) == .fit)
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
}
