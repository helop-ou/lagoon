import Foundation
import Testing
@testable import Lagoon

/// What the controller tells the still-watching count: a transport command
/// from the lock screen or Control Centre is the viewer being there, and a
/// Watch Together group is never asked.
@Suite("Player viewer input")
@MainActor
struct PlayerViewerInputTests {
    private final class Clock {
        var instant = ContinuousClock.now
    }

    private final class Group: GroupTransportRequests {
        func requestPlay() {}
        func requestPause() {}
        func requestSeek(to seconds: Double, resume: Bool) {}
        func requestNextItem() {}
    }

    /// A controller whose automation is asking: three items into a run
    /// nobody touched, ninety minutes on, at the credits.
    private func asking() throws -> PlaybackController {
        let suite = "PlayerViewerInputTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: StillWatchingWatch.defaultsKey)
        let clock = Clock()
        let automation = PlaybackAutomation(defaults: defaults, now: { clock.instant })
        automation.beginItem(segments: [])
        for _ in 0..<2 {
            automation.autoplayNext()
            automation.beginItem(segments: [])
        }
        automation.setNextUpAvailable(true)
        clock.instant += .seconds(91 * 60)
        automation.tick(position: 1_316, duration: 1_320)
        #expect(automation.asksStillWatching)
        return PlaybackController(automation: automation)
    }

    @Test func everyTransportCommandAnswersTheQuestion() throws {
        let commands: [(PlayerTransportActions) -> Void] = [
            { $0.play() },
            { $0.pause() },
            { $0.togglePause() },
            { $0.seek(30, false) },
            { $0.seekBy(10) },
        ]
        for command in commands {
            let controller = try asking()
            command(controller.transportActions)
            #expect(!controller.automation.asksStillWatching)
        }
    }

    @Test func joiningAGroupSwitchesTheQuestionOff() throws {
        let controller = try asking()
        let group = Group()
        controller.groupTransport = group
        #expect(controller.automation.isInGroup)
        controller.automation.tick(position: 1_317, duration: 1_320)
        #expect(!controller.automation.asksStillWatching)

        controller.groupTransport = nil
        #expect(!controller.automation.isInGroup)
        controller.automation.tick(position: 1_318, duration: 1_320)
        #expect(controller.automation.asksStillWatching)
    }
}
