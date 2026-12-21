import CryptoKit
import Foundation
import os

struct WakeUpAlarm: Codable, Hashable, Sendable {
    var isOn = false
    var hour = 7
    var minute = 0
    /// Wochentage wie bei `Calendar`: 1 ist Sonntag.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var targetID: String?
    /// So lange vor der Weckzeit beginnt es hell zu werden.
    var minutes = 20
    /// Zeit und Tage kommen vom iPhone-Wecker statt aus Lumi.
    var followsClock: Bool?
    var clock: ClockLink?

    var usesClock: Bool { followsClock == true }
}

/// Sonnenaufgang nach Plan, der Verlauf selbst steht in `Fade`.
/// Wie beim Einschlaf-Timer schickt iOS die vorbereiteten Befehle selbst ab.
enum WakeUpScheduler {
    static let identifier = "lumi.wakeup"

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: identifier)
        configuration.isDiscretionary = false
        // Danach weckt iOS Lumi kurz auf, damit die nächsten Tage nachgeplant werden.
        configuration.sessionSendsLaunchEvents = true
        return URLSession(configuration: configuration)
    }()

    /// Beginn der nächsten Sonnenaufgänge, nur in der Zukunft.
    static func upcomingStarts(for alarm: WakeUpAlarm, from now: Date = .now, days: Int = 3, calendar: Calendar = .current) -> [Date] {
        guard alarm.isOn else { return [] }
        let lead = Double(alarm.minutes) * 60
        if alarm.usesClock {
            let wakes = alarm.clock?.upcoming(from: now.addingTimeInterval(lead), days: days, calendar: calendar) ?? []
            return wakes.map { $0.addingTimeInterval(-lead) }
        }
        guard !alarm.weekdays.isEmpty else { return [] }
        var starts: [Date] = []
        let today = calendar.startOfDay(for: now)
        for offset in 0...8 where starts.count < days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  alarm.weekdays.contains(calendar.component(.weekday, from: day)),
                  let wake = calendar.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: day) else { continue }
            let start = wake.addingTimeInterval(-Double(alarm.minutes) * 60)
            if start > now { starts.append(start) }
        }
        return starts
    }

    /// Bringt die bei iOS hinterlegten Befehle auf den Stand der Einstellungen.
    /// Was schon passt, bleibt unangetastet, auch ein Sonnenaufgang, der gerade läuft.
    /// - Parameter isForeground: Was im Hintergrund geplant wird, darf iOS beliebig verzögern. Lumi plant es deshalb
    ///   beim nächsten Öffnen neu.
    static func reschedule(store: HomeStore = .shared, apiKey: String? = nil, now: Date = .now, isForeground: Bool = true) async {
        try? await gate.run {
            await update(store: store, apiKey: apiKey ?? KeychainStore.apiKey(), now: now, isForeground: isForeground)
        }
    }

    /// Probelauf: in 10 Sekunden ein Sonnenaufgang über 2 Minuten.
    static func trial(target: LightTarget, store: HomeStore = .shared) async throws {
        let config = store.loadConfig()
        let bulbs = config.lights(for: target)
        guard !bulbs.isEmpty else { throw LightError.nothingFound }
        guard let key = KeychainStore.apiKey() else { throw LightError.notSetUp }
        try await gate.run {
            for task in await openTasks() where task.fadeLabel.hasPrefix(trialPrefix) { task.cancel() }
            let start = Date.now.addingTimeInterval(10)
            trialEnd.withLock { $0 = start.addingTimeInterval(130) }
            try schedule(Fade.sunrise(for: bulbs, duration: 120), from: start,
                         label: "\(trialPrefix)\(Int(start.timeIntervalSince1970))-\(UUID().uuidString)", apiKey: key)
        }
    }

    private static let trialEnd = OSAllocatedUnfairLock(initialState: Date.distantPast)

    /// Läuft gerade ein Probelauf?
    static var isTrialRunning: Bool { trialEnd.withLock { $0 > .now } }

    /// Beendet einen laufenden Sonnenaufgang für einzelne Birnen, weil jemand sie selbst geschaltet hat.
    /// - Returns: Ob gerade einer lief.
    static func interrupt(_ bulbIDs: Set<String>, now: Date = .now) async -> Bool {
        let running = await openTasks().filter { task in
            guard let id = task.fadeBulbID, bulbIDs.contains(id) else { return false }
            // Der Beginn steht im Namen: „wake-1797925800-…“
            let parts = task.fadeLabel.split(separator: "-")
            guard parts.count > 1, let start = TimeInterval(parts[1]) else { return false }
            return Date(timeIntervalSince1970: start) <= now
        }
        running.forEach { $0.cancel() }
        return !running.isEmpty
    }

    /// Birnen, die laut Plan zu einer Zeit gerade heller werden.
    static func bulbIDs(risingAt date: Date, store: HomeStore = .shared) -> Set<String> {
        let alarm = store.loadWakeUp()
        let duration = Double(alarm.minutes) * 60
        guard let start = upcomingStarts(for: alarm, from: date.addingTimeInterval(-duration), days: 1).first, start <= date else { return [] }
        return Set(bulbs(for: alarm, in: store.loadConfig()).map(\.id))
    }

    private static func bulbs(for alarm: WakeUpAlarm, in config: HomeConfig) -> [Bulb] {
        config.lights(for: alarm.targetID.flatMap(LightTarget.init(id:)) ?? config.heartTarget)
    }

    // MARK: Planen

    /// Änderungen am Plan laufen nacheinander. Gleichzeitig nahmen sie sich gegenseitig die Dateien weg, und Lumi stürzte ab.
    private static let gate = SerialGate()
    private static let trialPrefix = "trial-"

    private static var folder: URL { URL.cachesDirectory.appending(path: "wakeup") }

    static func openTasks() async -> [URLSessionTask] { await BackgroundUpload.open(in: session) }

    private static func update(store: HomeStore, apiKey: String?, now: Date, isForeground: Bool) async {
        let alarm = store.loadWakeUp()
        let config = store.loadConfig()
        let duration = Double(alarm.minutes) * 60
        let steps = Fade.sunrise(for: bulbs(for: alarm, in: config), duration: duration)
        // Ein weicher Verlauf sind einige hundert Aufträge. Bei vielen Birnen weniger Tage im Voraus.
        let days = min(max(900 / max(steps.count, 1), 1), 3)

        // Auch der Sonnenaufgang, der gerade läuft, gehört zum Plan.
        var wanted: [String: Date] = [:]
        if let apiKey, !config.isDemo {
            for start in upcomingStarts(for: alarm, from: now.addingTimeInterval(-duration), days: days + 1) {
                wanted[label(start: start, steps: steps, apiKey: apiKey)] = start
            }
        }

        let planned = Dictionary(grouping: await openTasks(), by: \.fadeLabel)
        var kept: Set<String> = []
        let unreliable = isForeground ? store.loadBackgroundPlans() : []
        for (label, tasks) in planned {
            let isComplete = wanted[label].map { $0 <= now || (tasks.count == steps.count && !unreliable.contains(label)) } ?? false
            if isComplete || (label.hasPrefix(trialPrefix) && alarm.isOn) {
                kept.insert(label)
            } else {
                tasks.forEach { $0.cancel() }
            }
        }
        let files = FileManager.default
        for entry in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where !kept.contains(entry.lastPathComponent) {
            try? files.removeItem(at: entry)
        }

        guard let apiKey else { return }
        for (label, start) in wanted where start > now && !kept.contains(label) {
            try? schedule(steps, from: start, label: label, apiKey: apiKey)
            store.noteBackgroundPlan(label, isUnreliable: !isForeground)
        }
    }

    /// Eindeutig für Startzeit, Lampen, Ablauf und Zugang. Ändert sich davon etwas, wird neu geplant.
    static func label(start: Date, steps: [FadeStep], apiKey: String) -> String {
        let content = steps.map { "\($0.delay) \($0.bulb.id) \($0.command)" }.joined(separator: "\n") + apiKey
        let hash = SHA256.hash(data: Data(content.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "wake-\(Int(start.timeIntervalSince1970))-\(hash)"
    }

    private static func schedule(_ steps: [FadeStep], from start: Date, label: String, apiKey: String) throws {
        try BackgroundUpload.enqueue(
            steps, client: GoveeClient(apiKey: apiKey), session: session,
            folder: folder.appending(path: label), from: start, label: label
        )
    }
}
