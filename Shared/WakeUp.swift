import CryptoKit
import Foundation

struct WakeUpAlarm: Codable, Hashable, Sendable {
    var isOn = false
    var hour = 7
    var minute = 0
    /// Wochentage wie bei `Calendar`: 1 ist Sonntag.
    var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    var targetID: String?
    /// So lange vor der Weckzeit beginnt es hell zu werden.
    var minutes = 20
}

/// Sonnenaufgang: von tiefem Orange über Warmweiß zu hellem Weiß.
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

    struct Step: Equatable {
        var delay: TimeInterval
        var bulb: Bulb
        var command: BulbCommand
    }

    private static let stages: [Double] = [0, 0.15, 0.3, 0.45, 0.6, 0.8, 1]

    static func steps(for bulbs: [Bulb], duration: TimeInterval) -> [Step] {
        var steps: [Step] = []
        for bulb in bulbs {
            steps.append(Step(delay: 0, bulb: bulb, command: .power(true)))
            for progress in stages {
                // Kurz nach dem Einschalten, damit die Birne schon an ist.
                let delay = max(3, duration * progress)
                if let tone = tone(at: progress, for: bulb) { steps.append(Step(delay: delay, bulb: bulb, command: tone)) }
                if bulb.supportsBrightness {
                    let level = max(1, Int((100 * pow(progress, 1.8)).rounded()))
                    steps.append(Step(delay: delay, bulb: bulb, command: .brightness(level)))
                }
            }
        }
        return steps
    }

    /// Farbe nur an den Wechseln, damit nicht unnötig viele Befehle anfallen.
    private static func tone(at progress: Double, for bulb: Bulb) -> BulbCommand? {
        switch progress {
        case 0:
            if bulb.supportsColor { return .rgb(0xFF5A14) }
            return bulb.supportsKelvin ? .kelvin(bulb.clampKelvin(2700)) : nil
        case 0.3: return bulb.supportsKelvin ? .kelvin(bulb.clampKelvin(2700)) : nil
        case 0.6: return bulb.supportsKelvin ? .kelvin(bulb.clampKelvin(4000)) : nil
        default: return nil
        }
    }

    /// Beginn der nächsten Sonnenaufgänge, nur in der Zukunft.
    static func upcomingStarts(for alarm: WakeUpAlarm, from now: Date = .now, days: Int = 3, calendar: Calendar = .current) -> [Date] {
        guard alarm.isOn, !alarm.weekdays.isEmpty else { return [] }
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
    static func reschedule(store: HomeStore = .shared, apiKey: String? = nil, now: Date = .now) async {
        try? await gate.run { await update(store: store, apiKey: apiKey ?? KeychainStore.apiKey(), now: now) }
    }

    /// Probelauf: in 10 Sekunden ein Sonnenaufgang über 2 Minuten.
    static func trial(target: LightTarget, store: HomeStore = .shared) async throws {
        let config = store.loadConfig()
        let bulbs = config.lamps(for: target).flatMap(config.bulbs)
        guard !bulbs.isEmpty else { throw LightError.nothingFound }
        guard let key = KeychainStore.apiKey() else { throw LightError.notSetUp }
        try await gate.run {
            for task in await openTasks() where task.taskDescription?.hasPrefix(trialPrefix) == true { task.cancel() }
            let start = Date.now.addingTimeInterval(10)
            let label = trialPrefix + UUID().uuidString
            try schedule(steps(for: bulbs, duration: 120), from: start, label: label, apiKey: key)
        }
    }

    // MARK: Planen

    /// Änderungen am Plan laufen nacheinander. Gleichzeitig nahmen sie sich gegenseitig die Dateien weg, und Lumi stürzte ab.
    private static let gate = SerialGate()
    private static let trialPrefix = "trial-"

    private static var folder: URL { URL.cachesDirectory.appending(path: "wakeup") }

    /// Abgebrochene Aufträge stehen bei iOS noch kurz in der Liste, sie zählen nicht mehr.
    static func openTasks() async -> [URLSessionTask] {
        await session.allTasks.filter { $0.state == .running || $0.state == .suspended }
    }

    private static func update(store: HomeStore, apiKey: String?, now: Date) async {
        let alarm = store.loadWakeUp()
        let config = store.loadConfig()
        let target = alarm.targetID.flatMap(LightTarget.init(id:)) ?? config.heartTarget
        let duration = Double(alarm.minutes) * 60
        let steps = steps(for: config.lamps(for: target).flatMap(config.bulbs), duration: duration)

        // Auch der Sonnenaufgang, der gerade läuft, gehört zum Plan.
        var wanted: [String: Date] = [:]
        if let apiKey, !config.isDemo {
            for start in upcomingStarts(for: alarm, from: now.addingTimeInterval(-duration), days: 4) {
                wanted[label(start: start, steps: steps, apiKey: apiKey)] = start
            }
        }

        let planned = Dictionary(grouping: await openTasks()) { $0.taskDescription ?? "" }
        var kept: Set<String> = []
        for (label, tasks) in planned {
            let isComplete = wanted[label].map { $0 <= now || tasks.count == steps.count } ?? false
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
        }
    }

    /// Eindeutig für Startzeit, Lampen, Ablauf und Zugang. Ändert sich davon etwas, wird neu geplant.
    static func label(start: Date, steps: [Step], apiKey: String) -> String {
        let content = steps.map { "\($0.delay) \($0.bulb.id) \($0.command)" }.joined(separator: "\n") + apiKey
        let hash = SHA256.hash(data: Data(content.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "wake-\(Int(start.timeIntervalSince1970))-\(hash)"
    }

    private static func schedule(_ steps: [Step], from start: Date, label: String, apiKey: String) throws {
        let client = GoveeClient(apiKey: apiKey)
        let folder = folder.appending(path: label)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (step, delay) in spread(steps) {
            try BackgroundUpload.enqueue(
                step.command, to: step.bulb, client: client, session: session,
                folder: folder, at: start.addingTimeInterval(delay), label: label
            )
        }
    }

    /// Govee nimmt höchstens 12 Befehle pro Sekunde an. Gleichzeitige Schritte gehen deshalb kurz versetzt raus.
    static func spread(_ steps: [Step], gap: TimeInterval = 0.15) -> [(step: Step, delay: TimeInterval)] {
        var used: [TimeInterval: Int] = [:]
        return steps.map { step in
            let index = used[step.delay, default: 0]
            used[step.delay] = index + 1
            return (step, step.delay + Double(index) * gap)
        }
    }
}
