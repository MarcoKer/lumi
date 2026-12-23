import Foundation

/// Welche Birne welche Befehle bekommt, ausgerechnet aus Wunsch und aktuellem Zustand.
struct LightPlan: Sendable {
    struct Step: Sendable {
        var bulb: Bulb
        var commands: [BulbCommand]
    }

    var steps: [Step] = []

    /// Birnen, die danach leuchten. Eine Stimmung gilt nur für Räume, in denen sie auch zu sehen ist.
    var litBulbIDs: Set<String> { Set(steps.filter { !$0.commands.contains(.power(false)) }.map(\.bulb.id)) }

    func applied(to states: [String: BulbState]) -> [String: BulbState] {
        var result: [String: BulbState] = [:]
        for step in steps {
            var state = states[step.bulb.id] ?? BulbState()
            step.commands.forEach { $0.apply(to: &state) }
            state.updatedAt = .now
            result[step.bulb.id] = state
        }
        return result
    }
}

enum LightPlanner {
    /// Jede Stufe etwa ein Drittel weniger Licht: So sieht man „dunkler“ auch bei 100 Prozent sofort, und unten bleibt es fein.
    private static let levels = [1, 2, 4, 7, 12, 20, 30, 45, 65, 100]
    private static let kelvinStep = 700

    /// „Dimmen“ soll man sofort sehen, eine einzelne Stufe reicht dafür nicht.
    static func dimmed(_ value: Int?) -> Int { value.map { max(5, $0 * 35 / 100) } ?? 30 }

    static func stepped(_ value: Int, by count: Int) -> Int {
        (0..<abs(count)).reduce(value) { result, _ in count > 0 ? brighter(result) : dimmer(result) }
    }

    static func brighter(_ value: Int) -> Int { levels.first { $0 > value } ?? 100 }
    static func dimmer(_ value: Int) -> Int { levels.last { $0 < value } ?? 1 }

    /// - Parameter resume: Licht von vor dem Einschlaf-Timer. Ohne das ginge die Lampe am nächsten Tag mit 1 Prozent an.
    static func plan(
        _ action: LightAction, target: LightTarget, config: HomeConfig, states: [String: BulbState], resume: [String: BulbState]
    ) throws -> LightPlan {
        var plan = try plan(action, target: target, config: config, states: states)
        for index in plan.steps.indices {
            let step = plan.steps[index]
            guard let before = resume[step.bulb.id], states[step.bulb.id]?.isOn != true, !step.commands.contains(.power(false)) else { continue }
            let kinds = Set(step.commands.map(\.kind))
            plan.steps[index].commands += LightQueue.restore(before, on: step.bulb, effect: nil).filter { !kinds.contains($0.kind) }
        }
        return plan
    }

    static func plan(
        _ action: LightAction, target: LightTarget, config: HomeConfig, states: [String: BulbState]
    ) throws -> LightPlan {
        var lamps = config.lamps(for: target)
        // Eine Steckdose, die sonst nicht mitschaltet, macht mit, wenn die Stimmung ausdrücklich etwas für sie vorsieht.
        lamps += config.allLamps(in: target).filter { lamp in !lamps.contains(lamp) && config.look(of: lamp, in: action) != nil }
        // Filmabend und Essenszeit nehmen den Raum nebenan im selben offenen Zimmer mit.
        var nextDoor: [Lamp] = []
        if case .preset(let scene) = action, scene.reachesNextDoor, case .room(let roomID) = config.resolve(target),
           let partner = config.partnerRoom(of: roomID) {
            nextDoor = config.lamps(in: partner.id).filter { !config.isPlug($0) && !lamps.contains($0) }
            lamps += nextDoor
        }
        guard !lamps.isEmpty else { throw LightError.nothingFound }

        if action == .on || action == .off {
            let command = BulbCommand.power(action == .on)
            return LightPlan(steps: lamps.flatMap(config.bulbs).map { .init(bulb: $0, commands: [command]) })
        }

        if case .custom(let id) = action {
            guard let scene = config.scenes.first(where: { $0.id == id }) else { throw LightError.nothingFound }
            return plan(scene, bulbs: lamps.flatMap(config.bulbs), states: states)
        }

        // Alles Weitere können nur Lampen. Eine Steckdose macht nur mit, wenn die Stimmung für sie eigens an oder aus sagt.
        var plugSteps: [LightPlan.Step] = []
        if case .preset(let scene) = action {
            for plug in lamps where config.isPlug(plug) {
                guard let tuned = config.tuning(of: plug.id, in: scene) else { continue }
                plugSteps += config.bulbs(of: plug).map { .init(bulb: $0, commands: [.power(tuned.isOn)]) }
            }
        }
        let lights = lamps.filter { !config.isPlug($0) }
        guard !lights.isEmpty else { return LightPlan(steps: plugSteps) }

        // Farbe und Helligkeit betreffen die Lampen, die an sind. Ist im genannten Raum alles aus, gehen sie an.
        // Eine Stimmung ist das ganze Bild: Sie schaltet jede Lampe, auch eine, die gerade aus ist.
        var isScene = false
        if case .preset = action { isScene = true }
        var affected = isScene ? lights : lights.filter { LightSummary(lamps: [$0], states: states).isOn }
        if affected.isEmpty {
            guard config.resolve(target) != .all, !action.isOnlyDimming else { throw LightError.noLampOn }
            affected = lights
        }

        // Pro Lampe einen gemeinsamen Wert, damit mehrere Birnen in einer Lampe gleich aussehen.
        var looks: [UUID: PresetScene.Look] = [:]
        var switchedOff: Set<UUID> = []
        if case .preset(let scene) = action {
            let plain = affected.filter { config.tuning(of: $0.id, in: scene) == nil }
            // Bei „Alle Lampen“ leuchtet Film nur im Wohnbereich und Essen nur im Essbereich, nebenan wird gedimmt,
            // alles Weitere geht aus: Dort ist niemand.
            let stage = config.resolve(target) == .all ? scene.stage(in: config) : nil
            var main: [Lamp] = []
            for lamp in plain {
                if nextDoor.contains(lamp) {
                    looks[lamp.id] = scene.companionLook(for: lamp, in: config) ?? .off
                } else if let stage {
                    if let roomID = lamp.roomID, stage.contains(where: { $0.id == roomID }) {
                        main.append(lamp)
                    } else if let roomID = lamp.roomID, stage.contains(where: { config.partnerRoom(of: $0.id)?.id == roomID }) {
                        looks[lamp.id] = scene.companionLook(for: lamp, in: config) ?? .off
                    } else {
                        looks[lamp.id] = .off
                    }
                } else {
                    main.append(lamp)
                }
            }
            for (lamp, look) in zip(main, scene.looks(for: main, in: config)) { looks[lamp.id] = look }
            for lamp in affected {
                guard let tuned = config.tuning(of: lamp.id, in: scene) else { continue }
                if tuned.isOn { looks[lamp.id] = tuned.look } else { switchedOff.insert(lamp.id) }
            }
            for (lampID, look) in looks where look.isOff { switchedOff.insert(lampID) }
        }
        let steps = affected.flatMap { lamp -> [LightPlan.Step] in
            if switchedOff.contains(lamp.id) { return config.bulbs(of: lamp).map { .init(bulb: $0, commands: [.power(false)]) } }
            let current = LightSummary(lamps: [lamp], states: states)
            return config.bulbs(of: lamp).compactMap { bulb in
                let commands: [BulbCommand]
                switch action {
                case .preset:
                    commands = looks[lamp.id].map { supported($0, by: bulb) } ?? []
                case .effect(let name):
                    commands = (config.effects[bulb.sku] ?? []).filter { $0.name == name }.prefix(1).map { .effect($0) }
                default:
                    commands = command(for: action, bulb: bulb, current: current).map { [$0] } ?? []
                }
                guard !commands.isEmpty else { return nil }
                let isOn = states[bulb.id]?.isOn == true
                return .init(bulb: bulb, commands: isOn ? commands : [.power(true)] + commands)
            }
        }
        return LightPlan(steps: steps + plugSteps)
    }

    private static func plan(_ scene: CustomScene, bulbs: [Bulb], states: [String: BulbState]) -> LightPlan {
        LightPlan(steps: bulbs.compactMap { bulb in
            guard let saved = scene.bulbs[bulb.id] else { return nil }
            guard saved.isOn == true else { return .init(bulb: bulb, commands: [.power(false)]) }
            var commands: [BulbCommand] = states[bulb.id]?.isOn == true ? [] : [.power(true)]
            if let kelvin = saved.kelvin { commands.append(.kelvin(kelvin)) } else if let rgb = saved.rgb { commands.append(.rgb(rgb)) }
            if let brightness = saved.brightness { commands.append(.brightness(brightness)) }
            return .init(bulb: bulb, commands: commands)
        })
    }

    /// Reine Weißbirnen bekommen statt einer Farbe warmes Licht.
    private static func supported(_ look: PresetScene.Look, by bulb: Bulb) -> [BulbCommand] {
        var commands: [BulbCommand] = []
        switch look.tone {
        case .rgb where !bulb.supportsColor:
            if bulb.supportsKelvin { commands.append(.kelvin(bulb.clampKelvin(2700))) }
        case .kelvin(let value):
            if bulb.supportsKelvin { commands.append(.kelvin(bulb.clampKelvin(value))) }
        default: commands.append(look.tone)
        }
        if bulb.supportsBrightness { commands.append(.brightness(look.brightness)) }
        return commands
    }

    private static func command(for action: LightAction, bulb: Bulb, current: LightSummary) -> BulbCommand? {
        func brightness(_ value: Int) -> BulbCommand? {
            bulb.supportsBrightness ? .brightness(min(max(value, 1), 100)) : nil
        }
        func kelvin(_ value: Int) -> BulbCommand? {
            bulb.supportsKelvin ? .kelvin(bulb.clampKelvin(value)) : nil
        }
        func rgb(_ value: Int) -> BulbCommand? { bulb.supportsColor ? .rgb(value) : nil }

        switch action {
        case .on: return .power(true)
        case .off: return .power(false)
        case .brighter: return brightness(brighter(current.brightness ?? 50))
        case .dimmer: return brightness(dimmer(current.brightness ?? 50))
        case .dim: return brightness(dimmed(current.brightness))
        case .step(let count): return brightness(stepped(current.brightness ?? 50, by: count))
        case .warmer: return kelvin((current.kelvin ?? 4000) - kelvinStep)
        case .cooler: return kelvin((current.kelvin ?? 4000) + kelvinStep)
        case .brightness(let value): return brightness(value)
        case .change(let amount): return brightness((current.brightness ?? 50) + amount)
        case .kelvin(let value): return kelvin(value)
        case .color(let color): return rgb(color.rgb)
        case .rgb(let value): return rgb(value)
        case .tint(let color, let amount):
            let white = current.kelvin ?? (current.rgb == nil ? 2700 : nil)
            // Weißes Licht, das zu blau oder zu gelb ist, und reine Weißbirnen: den Weißton verschieben.
            if !bulb.supportsColor || (white != nil && amount < 0) {
                let isWarmer = [.rot, .orange, .gelb, .pink].contains(color) == (amount > 0)
                return kelvin((white ?? 4000) + (isWarmer ? -kelvinStep : kelvinStep))
            }
            let base = white.map { color.isCool ? 0xFFFFFF : ColorMath.displayRGB(kelvin: $0) } ?? current.rgb ?? 0xFFFFFF
            return rgb(ColorMath.tinted(base, toward: color.rgb, percent: amount))
        case .saturation(let amount):
            // Weißes Licht hat keine Sättigung, da meint „kräftiger“ die Helligkeit.
            guard bulb.supportsColor, let value = current.rgb else {
                return brightness(amount > 0 ? brighter(current.brightness ?? 50) : dimmer(current.brightness ?? 50))
            }
            let shade = ColorMath.hueSaturation(value)
            return rgb(ColorMath.rgb(hue: shade.hue, saturation: min(max(shade.saturation + Double(amount) / 100, 0.12), 1)))
        case .preset, .custom, .effect: return nil
        }
    }
}

struct LightController: Sendable {
    let store: HomeStore
    let backend: any LightBackend
    /// Schneller Weg im WLAN. Was darüber nicht bestätigt wird, geht über `backend`.
    var lan: GoveeLAN?
    /// App und Siri teilen sich eine Warteschlange, damit Befehle in der richtigen Reihenfolge ankommen.
    var queue = LightQueue()

    static func current(store: HomeStore = .shared) throws -> LightController {
        if store.loadConfig().isDemo { return LightController(store: store, backend: DemoBackend(store: store), queue: .shared) }
        guard let key = KeychainStore.apiKey() else { throw LightError.notSetUp }
        #if LUMI_APP
        return LightController(store: store, backend: HomeBackend(govee: GoveeClient(apiKey: key)), lan: .shared, queue: .shared)
        #elseif os(iOS)
        return LightController(store: store, backend: GoveeClient(apiKey: key), lan: .shared, queue: .shared)
        #else
        return LightController(store: store, backend: GoveeClient(apiKey: key), queue: .shared)
        #endif
    }

    var transport: LightQueue.Transport {
        LightQueue.Transport(
            local: { [lan, backend] commands, bulb, verify in
                var remaining = commands
                if let lan, !bulb.isHomeKit {
                    let possible = remaining.filter { GoveeLAN.message(for: $0) != nil }
                    if await lan.send(possible, to: bulb, verify: verify) { remaining.removeAll { possible.contains($0) } }
                }
                if !verify, bulb.usesHomeKit, backend.handlesHomeKit {
                    // Apple Home ist auch ein schneller Weg ohne Tageslimit. Beim Ziehen am Regler gehen die Zwischenwerte
                    // gleich raus; was ankommen muss, läuft unten mit Fehlermeldung.
                    for command in remaining where HomeKitLight.handles(command) { try? await backend.send(command, to: bulb) }
                    remaining.removeAll(where: HomeKitLight.handles)
                }
                return remaining
            },
            cloud: { [backend] command, bulb in try await backend.send(command, to: bulb) },
            finished: { [store] bulb, delivered, error in
                store.update(bulb.id) { state in
                    if error == nil {
                        delivered.forEach { $0.apply(to: &state) }
                        state.isOnline = true
                    } else if (error as? LightError)?.isOffline == true {
                        // Damit die Birne nicht mit ihrem alten Stand als „an“ gilt.
                        state.isOnline = false
                    } else {
                        return false
                    }
                    state.updatedAt = .now
                    return true
                }
                // Außerhalb von `update`, das den Speicher so lange sperrt.
                if error == nil, delivered.contains(where: { $0.kind == .brightness }), store.loadStates()[bulb.id]?.isOn == true {
                    store.forgetResume(bulb.id)
                }
            }
        )
    }

    /// Während des Ziehens: nur an lokal erreichbare Lampen und an Apple Home, ohne Bestätigung und ohne Cloud.
    func preview(_ plan: LightPlan) {
        let transport = transport
        for step in plan.steps where (step.bulb.usesHomeKit && backend.handlesHomeKit) || lan?.canReach(step.bulb) == true {
            queue.preview(step.commands, to: step.bulb, via: transport)
        }
    }

    /// Fragt den echten Zustand ab, erst im WLAN, sonst über die Cloud.
    /// Birnen, die nicht antworten, behalten ihren letzten bekannten Stand.
    /// - Parameter localOnly: Nur im WLAN fragen, nichts über die Cloud. Für das laufende Nachziehen, das sonst Govees Tageslimit sprengt.
    @discardableResult
    func refreshStates(of bulbs: [Bulb], localOnly: Bool = false) async throws -> [String: BulbState] {
        let started = Date.now
        var fresh: [String: BulbState] = [:]
        var firstError: Error?
        // Was aus Apple Home kommt, kennt nur die App. Das Widget nimmt den gespeicherten Stand.
        let bulbs = backend.handlesHomeKit ? bulbs : bulbs.filter { !$0.isHomeKit }
        let localCount = bulbs.filter { lan?.canReach($0) == true }.count
        await withTaskGroup(of: (String, BulbState?, (any Error)?).self) { group in
            // Während ein Herz oder ein Befehl läuft, meldet die Birne nur einen Zwischenstand.
            for bulb in bulbs where !queue.isBusy(bulb.id) {
                group.addTask { [lan, backend] in
                    if let state = await lan?.state(of: bulb) { return (bulb.id, state, nil) }
                    if localOnly { return (bulb.id, nil, nil) }
                    do {
                        return (bulb.id, try await backend.state(of: bulb), nil)
                    } catch {
                        return (bulb.id, nil, error)
                    }
                }
            }
            for await (id, state, error) in group {
                if var state {
                    state.updatedAt = started
                    if !queue.isBusy(id) { fresh[id] = state }
                } else if let error {
                    firstError = firstError ?? error
                }
            }
        }
        if !localOnly {
            let duration = Int(Date.now.timeIntervalSince(started) * 1000)
            GoveeLog.note("Zustand von \(fresh.count) von \(bulbs.count) Birnen nach \(duration) ms, \(localCount) lokal gefragt")
        }
        store.merge(states: fresh)
        if fresh.isEmpty, let firstError { throw firstError }
        return store.loadStates()
    }

    /// Reiht den Plan ein, bevor die Funktion zurückkehrt. So zählt die Reihenfolge, in der getippt wurde.
    func submit(_ plan: LightPlan) -> LightDelivery {
        let (results, continuation) = AsyncStream<(String, (any Error)?)>.makeStream()
        let transport = transport
        for step in plan.steps {
            queue.send(step.commands, to: step.bulb, via: transport) { continuation.yield((step.bulb.id, $0)) }
        }
        return LightDelivery(plan: plan, results: results, started: .now)
    }

    /// Schickt den Plan ab und wartet, bis er angekommen ist.
    func execute(_ plan: LightPlan) async throws { try await submit(plan).finish() }

    /// Kompletter Ablauf für Siri und Widget.
    /// - Returns: Satz, den Siri vorliest.
    @discardableResult
    func run(_ action: LightAction, on target: LightTarget) async throws -> String {
        store.settleTimers()
        let config = store.loadConfig()
        var states = store.loadStates()
        if action != .on, action != .off {
            let bulbs = config.lights(for: target)
            states = (try? await refreshStates(of: bulbs)) ?? states
        }
        var plan = try LightPlanner.plan(action, target: target, config: config, states: states, resume: store.loadResume())
        guard !plan.steps.isEmpty else { throw LightError.unsupported }
        if !backend.handlesHomeKit {
            // Im Widget bleibt Apple Home außen vor. Die Govee-Lampen im Raum schalten trotzdem.
            plan.steps.removeAll { $0.bulb.isHomeKit }
            guard !plan.steps.isEmpty else { throw LightError.homeKitNeedsApp }
        }
        store.noteMood(action, for: target, bulbIDs: plan.litBulbIDs, config: config)
        #if LUMI_APP
        // Wer selbst schaltet, hat Vorrang vor Einschlafen und Aufwachen.
        let bulbIDs = Set(plan.steps.map(\.bulb.id))
        let wasFading = await Fades.interrupt(bulbIDs, store: store)
        defer { if wasFading { Task { [self] in await Fades.settle(bulbIDs, with: self) } } }
        #endif
        do {
            try await execute(plan)
        } catch LightError.offline(let names) where names.count < plan.steps.count {
            // Der Rest hat geschaltet. Siri soll nicht bei jedem Satz dieselben Offline-Lampen aufzählen.
        }

        let name = config.name(of: target)
        let verb = config.resolve(target) == .all ? "sind" : "ist"
        let level = LightSummary(lamps: config.lamps(for: target), states: store.loadStates()).brightness
        switch action {
        case .brighter, .dimmer, .dim, .step, .brightness, .change: return "\(name) \(verb) jetzt auf \(level ?? 100) Prozent."
        case .preset, .custom, .effect: return "\(config.title(of: action)) ist an."
        case .rgb: return "\(name) \(config.resolve(target) == .all ? "leuchten" : "leuchtet") jetzt in der neuen Farbe."
        default: return "\(name) \(verb) jetzt \(action.title)."
        }
    }
}

extension LightController {
    /// Antwort auf „Ist das Licht im Wohnzimmer an?“ oder „Was ist noch an?“
    func status(of target: LightTarget) async -> String {
        let config = store.loadConfig()
        let states = (try? await refreshStates(of: config.lights(for: target))) ?? store.loadStates()
        func summary(_ target: LightTarget) -> LightSummary { LightSummary(lamps: config.lamps(for: target), states: states) }

        guard config.resolve(target) == .all else {
            let light = summary(target)
            guard light.isOn else { return "\(config.name(of: target)) ist aus." }
            return "\(config.name(of: target)) ist an" + (light.brightness.map { ", auf \($0) Prozent." } ?? ".")
        }
        let places = config.rooms.map { LightTarget.room($0.id) } + config.lamps(in: nil).map { .lamp($0.id) }
        let lit = places.filter { summary($0).isOn }.map(config.name(of:))
        guard let last = lit.last else { return "Es ist alles aus." }
        return lit.count == 1 ? "An ist nur noch: \(last)." : "An sind noch: \(lit.dropLast().joined(separator: ", ")) und \(last)."
    }
}

/// Ein abgeschickter Plan, dessen Ergebnis noch aussteht.
struct LightDelivery: Sendable {
    fileprivate let plan: LightPlan
    fileprivate let results: AsyncStream<(String, (any Error)?)>
    fileprivate let started: Date

    /// Wartet auf alle Birnen und meldet, welche nicht erreichbar waren.
    func finish() async throws {
        guard !plan.steps.isEmpty else { return }
        var failed: [String: any Error] = [:]
        var count = 0
        for await (id, error) in results {
            if let error { failed[id] = error }
            count += 1
            if count == plan.steps.count { break }
        }
        let duration = Int(Date.now.timeIntervalSince(started) * 1000)
        GoveeLog.note("Befehl an \(plan.steps.count) Birnen fertig nach \(duration) ms, \(failed.count) Fehler")

        guard !failed.isEmpty else { return }
        let names = plan.steps.filter { failed[$0.bulb.id] != nil }.map(\.bulb.name)
        if failed.values.allSatisfy({ ($0 as? LightError)?.isOffline == true }) { throw LightError.offline(names) }
        if failed.count == plan.steps.count, let first = failed.values.first { throw first }
        throw LightError.unreachable(names)
    }
}
