import SwiftUI

/// How the picture sits in the touch player: whole, with bars where the
/// shapes differ, or scaled until it fills with its edges cut off.
nonisolated enum PlayerPictureScale: String, Equatable {
    case fit
    case fill

    static let defaultsKey = "playback.pictureScale"

    /// The choice kept on this device: fit until someone fills, and for a
    /// value this build does not know.
    static func stored(in defaults: UserDefaults = .standard) -> PlayerPictureScale {
        defaults.string(forKey: defaultsKey).flatMap(PlayerPictureScale.init(rawValue:)) ?? .fit
    }

    func store(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    /// Past this, fill would show less than half the picture: a 16:9 title on
    /// a phone held upright keeps a quarter. The choice is remembered, so a
    /// rotation must not land in that.
    static let maximumCrop = 0.5

    /// Below this the two shapes are the same to the eye, and a button that
    /// moves the picture by a point would only look broken.
    static let minimumCrop = 0.01

    /// The share of the picture fill cuts off: 0 where it already fills.
    static func crop(video: CGSize?, surface: CGSize) -> Double {
        guard let video, video.width > 0, video.height > 0,
              surface.width > 0, surface.height > 0 else { return 0 }
        let fit = min(surface.width / video.width, surface.height / video.height)
        let fill = max(surface.width / video.width, surface.height / video.height)
        // One side still fits at the fill scale, so only the other loses any.
        return 1 - fit / fill
    }

    /// Whether fill would change the picture and still leave most of it.
    static func canFill(video: CGSize?, surface: CGSize) -> Bool {
        let crop = crop(video: video, surface: surface)
        return crop >= minimumCrop && crop <= maximumCrop
    }

    /// What the surface shows for this choice.
    func applied(video: CGSize?, surface: CGSize) -> PlayerPictureScale {
        self == .fill && Self.canFill(video: video, surface: surface) ? .fill : .fit
    }

    /// How much larger the filled picture is than the fitted one: 1 where
    /// the shapes match or the picture is not known yet.
    static func fillMagnification(video: CGSize?, surface: CGSize) -> Double {
        1 / (1 - crop(video: video, surface: surface))
    }

    /// The size the picture rests at, as a multiple of the fitted one. The
    /// layer always fits, and fill is that picture scaled up, so a pinch can
    /// move it through every size between the two.
    func magnification(video: CGSize?, surface: CGSize) -> Double {
        applied(video: video, surface: surface) == .fill
            ? Self.fillMagnification(video: video, surface: surface)
            : 1
    }
}

/// One pinch on the picture, from the first movement to the lift. The
/// picture follows the fingers between its two sizes and settles on one of
/// them when they let go.
nonisolated struct PlayerPicturePinch: Equatable {
    /// What the picture showed when the fingers landed.
    let start: PlayerPictureScale
    /// The filled size, as a multiple of the fitted one.
    let fillMagnification: Double

    /// Nil where fill is not on offer: there is nothing to pinch between.
    init?(start: PlayerPictureScale, video: CGSize?, surface: CGSize) {
        guard PlayerPictureScale.canFill(video: video, surface: surface) else { return nil }
        self.start = start
        fillMagnification = PlayerPictureScale.fillMagnification(video: video, surface: surface)
    }

    /// Past either size the picture still gives a little, so the ends feel
    /// like ends and not like a gesture that stopped listening.
    static let give = 0.2
    static let maximumGive = 0.05

    /// How far towards the other size a pinch must carry the picture for it
    /// to settle there. Less than half: a short, sure pinch should be enough.
    static let settleShare = 0.35

    /// The picture's size for where the fingers are now.
    func magnification(pinch: Double) -> Double {
        let asked = startMagnification * pinch
        if asked < 1 {
            return 1 - min(Self.maximumGive, (1 - asked) * Self.give)
        }
        if asked > fillMagnification {
            return fillMagnification + min(Self.maximumGive, (asked - fillMagnification) * Self.give)
        }
        return asked
    }

    /// Where the picture settles when the fingers lift here.
    func settled(pinch: Double) -> PlayerPictureScale {
        let asked = min(max(startMagnification * pinch, 1), fillMagnification)
        let towardsFill = (asked - 1) / (fillMagnification - 1)
        switch start {
        case .fit: return towardsFill >= Self.settleShare ? .fill : .fit
        case .fill: return towardsFill <= 1 - Self.settleShare ? .fit : .fill
        }
    }

    private var startMagnification: Double {
        start == .fill ? fillMagnification : 1
    }
}

/// Keeps a pinch from also being the swipe down that minimizes the player:
/// one finger of a pinch can travel far enough to look like that swipe.
nonisolated struct PlayerPinchGuard: Equatable {
    /// When two fingers were last seen pinching.
    var lastPinch: Date?

    static let window: TimeInterval = 0.6

    mutating func notePinch(at date: Date) { lastPinch = date }

    func suppressesSwipe(at date: Date) -> Bool {
        guard let lastPinch else { return false }
        return date.timeIntervalSince(lastPinch) < Self.window
    }
}

/// The zoom button in the touch player's toolbar. Nil hides it: where fill
/// would change nothing, or cut most of the picture, there is nothing to offer.
nonisolated enum PlayerPictureScaleButton: Equatable {
    case zoomToFill
    case fitToScreen

    static func state(
        choice: PlayerPictureScale,
        video: CGSize?,
        surface: CGSize,
        isAvailable: Bool
    ) -> PlayerPictureScaleButton? {
        guard isAvailable, PlayerPictureScale.canFill(video: video, surface: surface) else { return nil }
        return choice == .fill ? .fitToScreen : .zoomToFill
    }

    /// What a press asks for.
    var target: PlayerPictureScale {
        switch self {
        case .zoomToFill: .fill
        case .fitToScreen: .fit
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .zoomToFill: "Zoom to Fill"
        case .fitToScreen: "Fit to Screen"
        }
    }

    var systemImage: String {
        switch self {
        case .zoomToFill: "arrow.up.left.and.arrow.down.right"
        case .fitToScreen: "arrow.down.right.and.arrow.up.left"
        }
    }
}
