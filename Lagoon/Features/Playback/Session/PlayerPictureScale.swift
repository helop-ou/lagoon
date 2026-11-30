import AVFoundation
import SwiftUI

/// How the picture sits in the touch player: whole, with bars where the
/// shapes differ, or scaled until it fills with its edges cut off.
nonisolated enum PlayerPictureScale: String, Equatable {
    case fit
    case fill

    static let defaultsKey = "playback.pictureScale"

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

    var toggled: PlayerPictureScale { self == .fit ? .fill : .fit }

    /// A pinch that ends wider than it began fills, a narrower one fits.
    /// Two fingers that barely moved change nothing.
    func after(pinchMagnification magnification: Double) -> PlayerPictureScale {
        if magnification >= Self.pinchOutThreshold { return .fill }
        if magnification <= Self.pinchInThreshold { return .fit }
        return self
    }

    static let pinchOutThreshold = 1.1
    static let pinchInThreshold = 0.9

    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        }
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
