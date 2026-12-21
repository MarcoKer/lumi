import Foundation

/// Einschlaf-Timer: dimmt in Stufen und schaltet am Ende aus.
///
/// Eine App darf auf dem iPhone nicht einfach weiterlaufen. Deshalb bekommt iOS die fertigen Befehle als
/// Hintergrund-Übertragungen mit Startzeit und schickt sie selbst ab, auch bei gesperrtem iPhone.
/// Wird Lumi im App-Umschalter weggewischt, verwirft iOS sie allerdings.
enum SleepScheduler {
    /// Anteil der Laufzeit und verbleibende Helligkeit, die letzte Stufe ist „aus“.
    private static let fade: [(progress: Double, brightness: Double)] = [(0.4, 0.6), (0.65, 0.35), (0.85, 0.15)]

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "lumi.sleep-timer")
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = false
        return URLSession(configuration: configuration)
    }()

    struct Step {
        var delay: TimeInterval
        var bulb: Bulb
        var command: BulbCommand
    }

    static func steps(for bulbs: [Bulb], states: [String: BulbState], duration: TimeInterval) -> [Step] {
        var steps: [Step] = []
        for bulb in bulbs {
            guard let state = states[bulb.id], state.isOn == true else { continue }
            let level = Double(state.brightness ?? 100)
            for stage in fade where bulb.supportsBrightness {
                let brightness = max(1, Int(level * stage.brightness))
                steps.append(Step(delay: duration * stage.progress, bulb: bulb, command: .brightness(brightness)))
            }
            steps.append(Step(delay: duration, bulb: bulb, command: .power(false)))
        }
        return steps
    }

    /// Start und Abbruch laufen nacheinander, sonst plant zweimal Tippen doppelt.
    private static let gate = SerialGate()

    @discardableResult
    static func start(after duration: TimeInterval, target: LightTarget, store: HomeStore = .shared) async throws -> SleepTimer {
        try await gate.run { try await plan(after: duration, target: target, store: store) }
    }

    static func cancel(_ target: LightTarget, store: HomeStore = .shared) async {
        try? await gate.run { await discard(target, store: store) }
    }

    private static func plan(after duration: TimeInterval, target: LightTarget, store: HomeStore) async throws -> SleepTimer {
        let config = store.loadConfig()
        let target = config.resolve(target)
        let bulbs = config.lamps(for: target).flatMap(config.bulbs)
        let steps = steps(for: bulbs, states: store.loadStates(), duration: duration)
        guard !steps.isEmpty else { throw LightError.alreadyOff }

        await discard(target, store: store)
        let start = Date.now
        if !config.isDemo {
            guard let key = KeychainStore.apiKey() else { throw LightError.notSetUp }
            let client = GoveeClient(apiKey: key)
            let folder = URL.cachesDirectory.appending(path: "sleep-timer")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for step in steps {
                try BackgroundUpload.enqueue(
                    step.command, to: step.bulb, client: client, session: session,
                    folder: folder, at: start.addingTimeInterval(step.delay), label: target.id
                )
            }
        }
        let timer = SleepTimer(targetID: target.id, start: start, end: start.addingTimeInterval(duration))
        store.save(store.loadTimers().filter { $0.targetID != target.id } + [timer])
        await LiveTimer.start(timer, name: config.name(of: target))
        return timer
    }

    private static func discard(_ target: LightTarget, store: HomeStore) async {
        for task in await session.allTasks where task.taskDescription == target.id { task.cancel() }
        store.save(store.loadTimers().filter { $0.targetID != target.id })
        await LiveTimer.end(targetID: target.id)
    }
}
