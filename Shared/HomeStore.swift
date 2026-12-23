import Foundation
import Security

/// Gemeinsamer Speicher von App, Widget und Siri (App Group).
struct HomeStore: Sendable {
    let directory: URL

    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "LumiAppGroup") as? String

    static let shared: HomeStore = {
        let files = FileManager.default
        let container = appGroup.flatMap { files.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        return HomeStore(directory: container ?? URL.applicationSupportDirectory)
    }()

    private static let lock = NSLock()
    private var configURL: URL { directory.appending(path: "config.json") }
    private var statesURL: URL { directory.appending(path: "states.json") }

    private var timersURL: URL { directory.appending(path: "timers.json") }

    private var wakeUpURL: URL { directory.appending(path: "wakeup.json") }
    private var lanURL: URL { directory.appending(path: "lan.json") }

    /// Lokale WLAN-Adressen der Lampen, Schlüssel ist die Govee-Geräte-ID.
    func loadLANAddresses() -> [String: String] { read(lanURL) ?? [:] }
    func saveLANAddresses(_ addresses: [String: String]) { write(addresses, to: lanURL) }

    /// Pro iPhone, damit nicht beide Telefone dieselbe Weckzeit doppelt schicken.
    func loadWakeUp() -> WakeUpAlarm { read(wakeUpURL) ?? WakeUpAlarm() }
    func save(_ alarm: WakeUpAlarm) { write(alarm, to: wakeUpURL) }

    // MARK: Im Hintergrund geplant

    private var backgroundPlansURL: URL { directory.appending(path: "background-plans.json") }

    /// Verläufe, die entstanden sind, während Lumi nicht offen war.
    func loadBackgroundPlans() -> Set<String> { read(backgroundPlansURL) ?? [] }

    func noteBackgroundPlan(_ label: String, isUnreliable: Bool) {
        Self.lock.withLock {
            var plans = loadBackgroundPlans()
            let isChanged = isUnreliable ? plans.insert(label).inserted : plans.remove(label) != nil
            // Alte Namen sammeln sich sonst an.
            if isChanged { write(Set(plans.sorted().suffix(20)), to: backgroundPlansURL) }
        }
    }

    // MARK: Aufgeklappter Raum im Widget

    private var widgetFocusURL: URL { directory.appending(path: "widget-focus.json") }

    /// Welcher Raum im Räume-Widget gerade seine Stimmungen zeigt, und bis wann. Danach klappt es von selbst zu.
    func loadWidgetFocus(at date: Date = .now) -> WidgetFocus? {
        guard let focus: WidgetFocus = read(widgetFocusURL), focus.until > date else { return nil }
        return focus
    }

    func saveWidgetFocus(_ focus: WidgetFocus?) {
        if let focus { write(focus, to: widgetFocusURL) } else { try? FileManager.default.removeItem(at: widgetFocusURL) }
    }

    // MARK: Stimmung je Raum

    private var moodsURL: URL { directory.appending(path: "moods.json") }

    /// Zuletzt eingeschaltete Stimmung je Raum, für die Zeichnungen. Schlüssel ist die Raum-ID.
    func loadMoods() -> [UUID: LightAction] {
        let raw: [String: String] = read(moodsURL) ?? [:]
        var moods: [UUID: LightAction] = [:]
        for (key, value) in raw {
            if let id = UUID(uuidString: key), let action = LightAction(id: value) { moods[id] = action }
        }
        return moods
    }

    /// Merkt sich eine Stimmung für die Räume, deren Lampen sie schaltet. Jeder andere Wunsch an einen Raum oder an alles
    /// beendet sie dort. Eine einzelne Lampe ändert das Bild nicht: Beim Film darf die Deckenlampe ausgehen.
    func noteMood(_ action: LightAction, for target: LightTarget, bulbIDs: Set<String>, config: HomeConfig) {
        if case .lamp = config.resolve(target) { return }
        let rooms = config.rooms.filter { room in
            config.lamps(in: room.id).contains { !bulbIDs.isDisjoint(with: $0.bulbIDs) }
        }
        guard !rooms.isEmpty else { return }
        var isScene = false
        switch action {
        case .preset, .custom: isScene = true
        default: break
        }
        Self.lock.withLock {
            var raw: [String: String] = read(moodsURL) ?? [:]
            for room in rooms { raw[room.id.uuidString] = isScene ? action.id : nil }
            write(raw, to: moodsURL)
        }
    }

    // MARK: Nach dem Einschlafen

    private var resumeURL: URL { directory.appending(path: "resume.json") }

    /// Licht von vor dem Einschlaf-Timer, für das nächste Einschalten.
    func loadResume() -> [String: BulbState] { read(resumeURL) ?? [:] }

    func saveResume(_ states: [String: BulbState]) {
        Self.lock.withLock { write(loadResume().merging(states) { _, new in new }, to: resumeURL) }
    }

    func clearResume() { Self.lock.withLock { write([String: BulbState](), to: resumeURL) } }

    /// Sobald jemand die Birne selbst eingestellt hat, gilt wieder deren eigener Stand.
    func forgetResume(_ bulbID: String) {
        Self.lock.withLock {
            var resume = loadResume()
            guard resume.removeValue(forKey: bulbID) != nil else { return }
            write(resume, to: resumeURL)
        }
    }

    /// Zustände zu einer Zeit: Abgelaufene Timer haben ihre Birnen ausgeschaltet, auch wenn Lumi dabei nicht lief.
    func states(at date: Date = .now) -> [String: BulbState] {
        var states = loadStates()
        let config = loadConfig()
        for timer in (read(timersURL) ?? [SleepTimer]()) where timer.end <= date {
            guard let target = LightTarget(id: timer.targetID) else { continue }
            for bulb in config.backgroundLights(for: target) where (states[bulb.id]?.updatedAt ?? .distantPast) < timer.end && states[bulb.id]?.isOn == true {
                states[bulb.id]?.isOn = false
                if bulb.supportsBrightness { states[bulb.id]?.brightness = 1 }
                states[bulb.id]?.updatedAt = timer.end
            }
        }
        return states
    }

    /// Schreibt abgelaufene Timer in die Zustände und räumt sie weg.
    func settleTimers() {
        let all: [SleepTimer] = read(timersURL) ?? []
        guard all.contains(where: { $0.end <= .now }) else { return }
        merge(states: states())
        save(all.filter { $0.end > .now })
    }

    func loadTimers() -> [SleepTimer] { (read(timersURL) ?? []).filter { $0.end > .now } }
    func save(_ timers: [SleepTimer]) { write(timers, to: timersURL) }

    func loadConfig() -> HomeConfig {
        let config: HomeConfig = read(configURL) ?? HomeConfig()
        return Self.isWidget ? config.withoutPlugs() : config
    }

    private static let isWidget = Bundle.main.bundlePath.hasSuffix(".appex")

    func save(_ config: HomeConfig) { write(config, to: configURL) }
    func loadStates() -> [String: BulbState] { read(statesURL) ?? [:] }

    /// Übernimmt abgefragte Zustände, damit App und Widget sich nicht gegenseitig überschreiben.
    /// Was seit der Abfrage geschaltet wurde, ist neuer und bleibt.
    func merge(states: [String: BulbState]) {
        guard !states.isEmpty else { return }
        Self.lock.withLock {
            write(loadStates().merging(states) { $1.updatedAt >= $0.updatedAt ? $1 : $0 }, to: statesURL)
        }
    }

    /// Ändert den Zustand einer Birne.
    /// - Parameter change: Liefert `false`, wenn doch nichts zu speichern ist.
    func update(_ bulbID: String, _ change: (inout BulbState) -> Bool) {
        Self.lock.withLock {
            var states = loadStates()
            var state = states[bulbID] ?? BulbState()
            guard change(&state) else { return }
            states[bulbID] = state
            write(states, to: statesURL)
        }
    }

    func reset() {
        try? FileManager.default.removeItem(at: configURL)
        try? FileManager.default.removeItem(at: statesURL)
        try? FileManager.default.removeItem(at: timersURL)
        try? FileManager.default.removeItem(at: wakeUpURL)
        try? FileManager.default.removeItem(at: resumeURL)
        try? FileManager.default.removeItem(at: moodsURL)
    }

    private func read<Value: Decodable>(_ url: URL) -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func write(_ value: some Encodable, to url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(value) else { return }
        // Muss auch bei gesperrtem iPhone lesbar sein, sonst scheitern Siri und Widget.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Ein Raum, der im Räume-Widget gerade seine Stimmungen zeigt. Ein Tipp auf den Stern öffnet ihn, eine Stimmung oder
/// die Zeit schließt ihn wieder.
struct WidgetFocus: Codable, Hashable, Sendable {
    /// ID eines `LightTarget`.
    var targetID: String
    var until: Date

    /// So lange bleibt der Raum offen, wenn niemand etwas antippt.
    static let duration: TimeInterval = 45

    init(targetID: String, from now: Date = .now) {
        self.targetID = targetID
        until = now.addingTimeInterval(Self.duration)
    }
}

/// Der Govee-API-Key liegt im Schlüsselbund, nicht in den Einstellungsdateien.
enum KeychainStore {
    private static var query: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "govee-api-key",
            kSecAttrAccount as String: "default",
        ]
        if let group = HomeStore.appGroup { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    static func apiKey() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    @discardableResult
    static func set(apiKey: String?) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard let apiKey else { return true }
        var item = query
        item[kSecValueData as String] = Data(apiKey.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
