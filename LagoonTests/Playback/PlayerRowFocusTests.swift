#if os(tvOS)
import SwiftUI
import Testing
import UIKit
@testable import Lagoon

/// Up from the player's surface lands on the Sound button, a UIKit button
/// SwiftUI's focus state cannot reach, and the Episodes menu opens on the
/// playing episode.
///
/// Each test that makes a window key takes `KeyWindowTurn`: the scene has
/// one focus.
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
        try await KeyWindowTurn.take { try await focusRequestMovesFocus() }
    }

    private func focusRequestMovesFocus() async throws {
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

    /// The system puts focus where it likes when a menu opens: on a single
    /// selection's checked row, and otherwise on the first.
    @Test func theEpisodesMenuOpensOnThePlayingEpisode() async throws {
        try await KeyWindowTurn.take { try await episodesMenuOpensOnThePlayingEpisode() }
    }

    private func episodesMenuOpensOnThePlayingEpisode() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let episodes = try (1...14).map { index in
            try JellyfinClient.decoder.decode(MediaItem.self, from: Data(#"""
            {"Id":"e\#(index)","Name":"Episode \#(index)","Type":"Episode","SeriesId":"s","SeriesName":"The Rookie",\#
            "SeasonId":"s4","ParentIndexNumber":4,"IndexNumber":\#(index)}
            """#.utf8))
        }
        let list = try #require(PlayerEpisodeList.season(episodes, current: episodes[10]))
        let button = UIButton(configuration: .glass())
        button.showsMenuAsPrimaryAction = true
        button.menu = PlayerRowMenuContent.episodeMenu(list) { _ in }
        button.frame = CGRect(x: 1_400, y: 800, width: 300, height: 90)
        controller.view.addSubview(button)
        try? await Polling.untilMainActor(timeout: .seconds(10), pollInterval: .milliseconds(50)) {
            controller.setNeedsFocusUpdate()
            controller.updateFocusIfNeeded()
            return button.isFocused
        }
        #expect(button.isFocused)

        button.performPrimaryAction()
        defer { button.contextMenuInteraction?.dismissMenu() }
        try? await Polling.untilMainActor(timeout: .seconds(10), pollInterval: .milliseconds(100)) {
            !Self.focusedMenuRow(in: scene).isEmpty
        }
        // The menu settles before its focus is the one to read.
        try await Task.sleep(for: .seconds(1))
        #expect(Self.focusedMenuRow(in: scene) == ["S4 E11 · Episode 11"])

        // The menu closes over a few frames. The turn ends only once focus
        // has left it, or the next test's window starts under a closing menu.
        button.contextMenuInteraction?.dismissMenu()
        try? await Polling.untilMainActor(timeout: .seconds(5), pollInterval: .milliseconds(50)) {
            Self.focusedMenuRow(in: scene).isEmpty
        }
    }

    /// The titles inside the focused menu row, empty while focus is elsewhere.
    private static func focusedMenuRow(in scene: UIWindowScene) -> [String] {
        guard let view = scene.focusSystem?.focusedItem as? UIView, !(view is UIButton) else { return [] }
        var titles: [String] = []
        func collect(_ view: UIView) {
            if let label = view as? UILabel, let text = label.text { titles.append(text) }
            view.subviews.forEach(collect)
        }
        collect(view)
        return titles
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
