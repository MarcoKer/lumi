import ActivityKit
import AppIntents
import Foundation

struct SleepActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var start: Date
        var end: Date
    }

    var targetID: String
    var name: String
}

/// Countdown des Einschlaf-Timers auf dem Sperrbildschirm und in der Dynamic Island.
enum LiveTimer {
    static func start(_ timer: SleepTimer, name: String) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        await end(targetID: timer.targetID)
        let state = SleepActivityAttributes.ContentState(start: timer.start, end: timer.end)
        _ = try? Activity.request(
            attributes: SleepActivityAttributes(targetID: timer.targetID, name: name),
            content: .init(state: state, staleDate: timer.end)
        )
    }

    static func end(targetID: String) async {
        for activity in Activity<SleepActivityAttributes>.activities where activity.attributes.targetID == targetID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

extension Notification.Name {
    static let lumiTimersChanged = Notification.Name("lumiTimersChanged")
    static let lumiWakeUpChanged = Notification.Name("lumiWakeUpChanged")
}

/// „Stoppen“ auf dem Sperrbildschirm. Läuft in der App, damit die geplanten Befehle verworfen werden.
struct StopTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Einschlaf-Timer stoppen"
    static let isDiscoverable = false

    @Parameter(title: "Raum") var targetID: String

    init() {}
    init(targetID: String) { self.targetID = targetID }

    func perform() async throws -> some IntentResult {
        guard let target = LightTarget(id: targetID) else { return .result() }
        await SleepScheduler.cancel(target)
        await MainActor.run { NotificationCenter.default.post(name: .lumiTimersChanged, object: nil) }
        return .result()
    }
}
