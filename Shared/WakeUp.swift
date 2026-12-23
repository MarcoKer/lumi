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
    /// Heller als das wird es nicht, in Prozent. Fehlt in alten Einstellungen.
    var brightness: Int?
    /// Zeit und Tage kommen vom iPhone-Wecker statt aus Lumi.
    var followsClock: Bool?
    var clock: ClockLink?
    /// Steckdose, die vor dem Wecken angeht, etwa für die Kaffeemaschine.
    var plug: PlugSchedule?

    var usesClock: Bool { followsClock == true }

    /// Zur Weckzeit erreichte Helligkeit. Schon 10 Prozent reichen zum Wachwerden, mehr blendet.
    var peak: Int { brightness ?? 10 }

    /// Weckzeit als Minuten seit Mitternacht und die Tage, an denen geweckt wird. Leer: ein einmaliger Wecker.
    var wakeMinutes: Int? {
        usesClock ? clock?.times.first : hour * 60 + minute
    }

    var wakeWeekdays: Set<Int> { usesClock ? clock?.weekdays ?? [] : weekdays }
}

/// Eine Steckdose aus Apple Home, die kurz vor dem Wecken angeht. Den Zeitplan führt die Home-Zentrale aus.
struct PlugSchedule: Codable, Hashable, Sendable {
    var bulbID: String
    var minutesBefore = 15
    /// Nach so vielen Minuten wieder aus. 0 lässt sie an.
    var minutesOn = 30
}

/// Was bei der Home-Zentrale hinterlegt wird: Uhrzeiten mit Wochentagen, oder einmalige Termine bei einem einmaligen Wecker.
struct PlugPlan: Hashable, Sendable {
    struct Daily: Hashable, Sendable {
        /// Minuten seit Mitternacht.
        var minutes: Int
        /// Wie bei `Calendar`, leer heißt täglich.
        var weekdays: Set<Int>

        var hour: Int { minutes / 60 }
        var minute: Int { minutes % 60 }
    }

    var bulb: Bulb
    var on: Daily?
    var off: Daily?
    var onceOn: Date?
    var onceOff: Date?

    /// Kurze Kennung, um unveränderte Pläne nicht noch einmal zu hinterlegen.
    var signature: String {
        "\(bulb.id)|\(on.map { "\($0.minutes)@\($0.weekdays.sorted())" } ?? "-")|\(off.map { "\($0.minutes)@\($0.weekdays.sorted())" } ?? "-")"
            + "|\(onceOn?.timeIntervalSince1970 ?? 0)|\(onceOff?.timeIntervalSince1970 ?? 0)"
    }

    /// Wann die Steckdose das nächste Mal angeht.
    func nextOn(from now: Date = .now, calendar: Calendar = .current) -> Date? {
        if let onceOn { return onceOn > now ? onceOn : nil }
        guard let on else { return nil }
        let today = calendar.startOfDay(for: now)
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  on.weekdays.isEmpty || on.weekdays.contains(calendar.component(.weekday, from: day)),
                  let date = calendar.date(bySettingHour: on.hour, minute: on.minute, second: 0, of: day), date > now else { continue }
            return date
        }
        return nil
    }

    /// Verschiebt eine Uhrzeit um Minuten, auch über Mitternacht hinweg: Dann rücken die Wochentage mit.
    static func shifted(_ minutes: Int, by delta: Int, on weekdays: Set<Int>) -> Daily {
        var total = minutes + delta
        var days = weekdays
        while total < 0 {
            total += 24 * 60
            days = Set(days.map { $0 == 1 ? 7 : $0 - 1 })
        }
        while total >= 24 * 60 {
            total -= 24 * 60
            days = Set(days.map { $0 == 7 ? 1 : $0 + 1 })
        }
        return Daily(minutes: total, weekdays: days)
    }

    /// `nil`, wenn keine Steckdose gewählt ist oder das Aufwachlicht aus ist: Dann wird bei der Zentrale alles entfernt.
    static func make(for alarm: WakeUpAlarm, config: HomeConfig, now: Date = .now, calendar: Calendar = .current) -> PlugPlan? {
        guard alarm.isOn, let schedule = alarm.plug,
              let bulb = config.bulbs.first(where: { $0.id == schedule.bulbID }), bulb.isPlug,
              let wake = alarm.wakeMinutes else { return nil }
        var plan = PlugPlan(bulb: bulb)
        let weekdays = alarm.wakeWeekdays
        if weekdays.isEmpty, alarm.usesClock {
            // Ein einmaliger Wecker: feste Termine statt Wochentage.
            guard let next = alarm.clock?.upcoming(from: now, days: 1, calendar: calendar).first else { return nil }
            let on = next.addingTimeInterval(-Double(schedule.minutesBefore) * 60)
            guard on > now else { return nil }
            plan.onceOn = on
            if schedule.minutesOn > 0 { plan.onceOff = on.addingTimeInterval(Double(schedule.minutesOn) * 60) }
            return plan
        }
        guard !weekdays.isEmpty else { return nil }
        let on = shifted(wake, by: -schedule.minutesBefore, on: weekdays)
        plan.on = on
        if schedule.minutesOn > 0 { plan.off = shifted(on.minutes, by: schedule.minutesOn, on: on.weekdays) }
        return plan
    }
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
        return URLSession(configuration: configuration, delegate: BackgroundUploadLog.shared, delegateQueue: nil)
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
        // Lampen aus Apple Home erreicht iOS ohne Lumi nicht, die bleiben beim Aufwachlicht außen vor.
        guard !config.backgroundLights(for: target).isEmpty else { throw LightError.homeKitNoFade }
        guard let key = KeychainStore.apiKey() else { throw LightError.notSetUp }
        try await gate.run {
            for task in await openTasks() where task.fadeLabel.hasPrefix(trialPrefix) { task.cancel() }
            let start = Date.now.addingTimeInterval(10)
            trialEndStore.withLock { $0 = start.addingTimeInterval(130) }
            let steps = Fade.sunrise(for: config.lightGroups(for: target), duration: 120, peak: store.loadWakeUp().peak)
            try schedule(steps, from: start,
                         label: "\(trialPrefix)\(Int(start.timeIntervalSince1970))-\(UUID().uuidString)", apiKey: key)
        }
    }

    /// Bricht einen laufenden Probelauf ab. Die Lampen bleiben, wie sie gerade sind.
    static func cancelTrial() async {
        try? await gate.run {
            for task in await openTasks() where task.fadeLabel.hasPrefix(trialPrefix) { task.cancel() }
            trialEndStore.withLock { $0 = .distantPast }
            GoveeLog.note("Probelauf abgebrochen")
        }
    }

    private static let trialEndStore = OSAllocatedUnfairLock(initialState: Date.distantPast)

    /// Ende des laufenden Probelaufs, sonst nil. Er beginnt 120 Sekunden davor.
    static var trialEnd: Date? {
        let end = trialEndStore.withLock { $0 }
        return end > .now ? end : nil
    }

    /// Läuft gerade ein Probelauf?
    static var isTrialRunning: Bool { trialEnd != nil }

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

    private static func target(of alarm: WakeUpAlarm, in config: HomeConfig) -> LightTarget {
        alarm.targetID.flatMap(LightTarget.init(id:)) ?? config.heartTarget
    }

    private static func bulbs(for alarm: WakeUpAlarm, in config: HomeConfig) -> [Bulb] {
        config.backgroundLights(for: target(of: alarm, in: config))
    }

    /// Der geplante Sonnenaufgang, Leuchte für Leuchte.
    static func steps(for alarm: WakeUpAlarm, in config: HomeConfig) -> [FadeStep] {
        Fade.sunrise(for: config.lightGroups(for: target(of: alarm, in: config)), duration: Double(alarm.minutes) * 60, peak: alarm.peak)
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
        let steps = steps(for: alarm, in: config)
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
        GoveeLog.note("Verlauf \(label): \(steps.count) Befehle an iOS übergeben, ab \(start.formatted(date: .abbreviated, time: .standard))")
    }
}
