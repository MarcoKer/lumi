import Foundation

/// Einschlaf-Timer: wird langsam dunkler und schaltet am Ende aus. Der Verlauf selbst steht in `Fade`.
///
/// Eine App darf auf dem iPhone nicht einfach weiterlaufen. Deshalb bekommt iOS die fertigen Befehle als
/// Hintergrund-Übertragungen mit Startzeit und schickt sie selbst ab, auch bei gesperrtem iPhone.
/// Wird Lumi im App-Umschalter weggewischt, verwirft iOS sie allerdings.
enum SleepScheduler {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "lumi.sleep-timer")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = false
        return URLSession(configuration: configuration, delegate: BackgroundUploadLog.shared, delegateQueue: nil)
    }()

    /// Start und Abbruch laufen nacheinander, sonst plant zweimal Tippen doppelt.
    private static let gate = SerialGate()

    @discardableResult
    static func start(
        after duration: TimeInterval, target: LightTarget, store: HomeStore = .shared, apiKey: String? = nil, isForeground: Bool = true
    ) async throws -> SleepTimer {
        try await gate.run {
            store.settleTimers()
            let config = store.loadConfig(), target = config.resolve(target)
            let start = Date.now
            let timer = SleepTimer(targetID: target.id, start: start, end: start.addingTimeInterval(duration))
            // Lampen aus Apple Home erreicht iOS ohne Lumi nicht. Besteht der Raum nur daraus, gibt es keinen Verlauf.
            if config.backgroundLights(for: target).isEmpty, !config.lights(for: target).isEmpty { throw LightError.homeKitNoFade }
            await discard(target, store: store)
            store.clearResume()
            guard try await schedule(timer, store: store, apiKey: apiKey, isForeground: isForeground) else { throw LightError.alreadyOff }
            store.save(store.loadTimers() + [timer])
            await LiveTimer.start(timer, name: config.name(of: target))
            return timer
        }
    }

    static func cancel(_ target: LightTarget, store: HomeStore = .shared) async {
        try? await gate.run { await discard(target, store: store) }
    }

    /// Hält einen laufenden Verlauf für einzelne Birnen an, weil jemand sie selbst geschaltet hat.
    /// - Returns: Ob gerade einer lief. Danach gehört `refit` dazu.
    static func interrupt(_ bulbIDs: Set<String>) async -> Bool {
        let running = await openTasks().filter { $0.fadeBulbID.map(bulbIDs.contains) == true }
        running.forEach { $0.cancel() }
        return !running.isEmpty
    }

    /// Rechnet den Rest des Verlaufs vom jetzigen Licht aus neu. Ist alles aus, endet der Timer.
    static func refit(_ bulbIDs: Set<String>, store: HomeStore = .shared, apiKey: String? = nil, isForeground: Bool = true) async {
        try? await gate.run {
            let config = store.loadConfig()
            for timer in store.loadTimers() where timer.end.timeIntervalSinceNow > 5 {
                guard let target = LightTarget(id: timer.targetID),
                      config.backgroundLights(for: target).contains(where: { bulbIDs.contains($0.id) }) else { continue }
                await cancelTasks(of: target)
                if try await !schedule(timer, store: store, apiKey: apiKey, isForeground: isForeground) { await discard(target, store: store) }
            }
            await MainActor.run { NotificationCenter.default.post(name: .lumiTimersChanged, object: nil) }
        }
    }

    /// Beim Öffnen der App: Per Siri gestartete Timer neu planen, damit iOS sie nicht verzögert.
    static func replanFromForeground(store: HomeStore = .shared) async {
        let plans = store.loadBackgroundPlans(), config = store.loadConfig()
        let targets = store.loadTimers().filter { plans.contains($0.targetID) }.compactMap { LightTarget(id: $0.targetID) }
        guard !targets.isEmpty else { return }
        await refit(Set(targets.flatMap(config.backgroundLights(for:)).map(\.id)), store: store)
    }

    /// Übergibt den Verlauf bis zum Ende des Timers an iOS.
    /// - Returns: `false`, wenn dort nichts an ist.
    private static func schedule(_ timer: SleepTimer, store: HomeStore, apiKey: String?, isForeground: Bool) async throws -> Bool {
        guard let target = LightTarget(id: timer.targetID) else { return false }
        let config = store.loadConfig(), states = store.loadStates(), start = Date.now
        let bulbs = config.backgroundLights(for: target)
        let steps = Fade.sunset(for: bulbs, states: states, duration: timer.end.timeIntervalSince(start))
        guard !steps.isEmpty else { return false }
        // Danach hat die Lampe nur noch 1 Prozent im Kopf. Beim nächsten Einschalten soll sie wieder normal leuchten.
        // Beim Neuberechnen zählt der erste Stand weiter, außer jemand hat die Birne inzwischen selbst eingestellt.
        let remembered = store.loadResume()
        store.saveResume(states.filter { entry in remembered[entry.key] == nil && steps.contains { $0.bulb.id == entry.key } })
        guard !config.isDemo else { return true }
        guard let key = apiKey ?? KeychainStore.apiKey() else { throw LightError.notSetUp }
        try BackgroundUpload.enqueue(
            steps, client: GoveeClient(apiKey: key), session: session,
            folder: URL.cachesDirectory.appending(path: "sleep-timer"), from: start, label: target.id
        )
        store.noteBackgroundPlan(target.id, isUnreliable: !isForeground)
        return true
    }

    static func openTasks() async -> [URLSessionTask] { await BackgroundUpload.open(in: session) }

    private static func cancelTasks(of target: LightTarget) async {
        for task in await openTasks() where task.fadeLabel == target.id { task.cancel() }
    }

    private static func discard(_ target: LightTarget, store: HomeStore) async {
        await cancelTasks(of: target)
        store.save(store.loadTimers().filter { $0.targetID != target.id })
        await LiveTimer.end(targetID: target.id)
    }
}
