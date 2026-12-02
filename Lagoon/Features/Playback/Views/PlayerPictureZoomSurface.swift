import SwiftUI

@Observable
final class PlayerPictureZoom {
    /// The picture's size as a multiple of the fitted one, nil at rest.
    var live: Double?
}

/// A pinch moves `live` at the display's rate. It is read here and nowhere
/// above, so a pinch redraws this view and not the player around it.
struct PlayerPictureZoomSurface<Surface: View>: View {
    let zoom: PlayerPictureZoom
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
