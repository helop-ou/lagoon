import SwiftUI

/// Where two fingers hold the picture right now.
@Observable
final class PlayerPictureZoom {
    /// The picture's size as a multiple of the fitted one, nil at rest.
    var live: Double?
}

/// The picture at the size it rests at, or the size a pinch holds it at.
///
/// A pinch moves `live` at the display's rate. It is read here and nowhere
/// above, so a pinch redraws this view and not the player around it.
struct PlayerPictureZoomSurface<Surface: View>: View {
    let zoom: PlayerPictureZoom
    /// The size the picture has with no fingers on it.
    let resting: Double
    @ViewBuilder let surface: () -> Surface

    var body: some View {
        surface()
            .scaleEffect(zoom.live ?? resting)
            // A filled picture is larger than its surface, and beside a fold
            // the surface is only one side of the screen.
            .clipped()
    }
}
