#if os(tvOS)
import SwiftUI
import Testing
import UIKit
@testable import Lagoon

/// Up from the player's surface lands on the Sound button, a UIKit button
/// SwiftUI's focus state cannot reach.
@Suite("Player row focus")
@MainActor
struct PlayerRowFocusTests {
    @Test func theHostingControllerPrefersTheButtonAFocusRequestNames() {
        let controller = MenuGateHostingController(rootView: EmptyView())
        let button = UIButton()
        #expect(!controller.preferredFocusEnvironments.contains { $0 === button })

        PlayerRowMenus.pendingFocus = button
        defer { PlayerRowMenus.pendingFocus = nil }
        #expect(controller.preferredFocusEnvironments.count == 1)
        #expect(controller.preferredFocusEnvironments.first === button)
    }

    /// The whole path on a real focus system: the surface holds focus, and
    /// the request moves it to the menu button, which reports it back.
    @Test func aFocusRequestMovesFocusFromTheSurfaceToTheSoundButton() async throws {
        let menus = PlayerRowMenus()
        let controller = MenuGateHostingController(rootView: VStack {
            Button("Surface") {}
            PlayerRowMenuButton(
                id: PlayerTVControlRow.soundID,
                title: "Sound",
                systemImage: PlayerSoundOptions.systemImage,
                accessibilityIdentifier: "player.sound",
                menuKey: "sound",
                menus: menus,
                makeMenu: { UIMenu(children: [UIAction(title: "Night Mode") { _ in }]) },
                onMoveDown: {}
            )
            .frame(width: 66, height: 66)
        })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        // SwiftUI mounts the UIKit button a beat later, slower under a full
        // run's load.
        var mounted: RowMenuUIButton?
        for _ in 0..<50 {
            mounted = controller.view.firstSubview(of: RowMenuUIButton.self)
            if mounted?.window != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let button = try #require(mounted)
        #expect(!button.isFocused)
        #expect(menus.focusedID == nil)

        #expect(menus.focus(PlayerTVControlRow.soundID))
        #expect(button.isFocused)
        #expect(menus.focusedID == PlayerTVControlRow.soundID)
    }
}

private extension UIView {
    func firstSubview<View: UIView>(of type: View.Type) -> View? {
        for subview in subviews {
            if let match = subview as? View ?? subview.firstSubview(of: type) { return match }
        }
        return nil
    }
}
#endif
