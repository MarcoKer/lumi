import Foundation
import Testing
@testable import Lumi

/// Verlauf einer Birne, aus den Schritten zusammengesetzt.
private struct Curve {
    var points: [(time: TimeInterval, level: Int)] = []
    var kelvins: [Int] = []
    var last: BulbCommand?

    init(_ steps: [FadeStep]) {
        for step in steps {
            if case .brightness(let value) = step.command { points.append((step.delay, value)) }
            if case .kelvin(let value) = step.command { kelvins.append(value) }
            last = step.command
        }
    }

    /// Größter Sprung, so wie das Auge ihn sieht (0 bis 1).
    var biggestJump: Double {
        zip(points, points.dropFirst()).map { abs(pow(Double($1.level) / 100, 1 / 2.2) - pow(Double($0.level) / 100, 1 / 2.2)) }.max() ?? 0
    }
}

struct FadeTests {
    private let ceiling: Bulb = {
        var bulb = DemoBackend.bulbs[3]
        bulb.kelvinMin = 2200
        return bulb
    }()

    @Test(arguments: [600.0, 1200, 1800, 2400]) func sunriseIsSmooth(duration: Double) throws {
        let steps = Fade.sunrise(for: [ceiling], duration: duration)
        let curve = Curve(steps)
        #expect(steps.first?.command == .brightness(1) && steps.first?.delay == 0, "Kein Aufblitzen mit der alten Helligkeit")
        let power = try #require(steps.first { $0.command == .power(true) })
        let tone = try #require(steps.first { if case .kelvin = $0.command { true } else { false } })
        #expect(power.delay >= 2 && tone.delay >= 4, "iOS schickt dichtere Schritte gleichzeitig, dann könnte sie doch blitzen")
        #expect(curve.points.map(\.level) == curve.points.map(\.level).sorted() && curve.points.last?.level == 10)
        #expect(curve.points.last?.time == duration)
        #expect(curve.biggestJump < 0.05, "Sprung \(curve.biggestJump)")
        // Einmal warmes Gelb, kein Farbverlauf.
        #expect(curve.kelvins == [2700])
        #expect(!steps.contains { if case .rgb = $0.command { true } else { false } })
        // Gleichmäßig: Die Stufen liegen gleich weit auseinander.
        let gaps = zip(curve.points.dropFirst(2), curve.points.dropFirst(3)).map { $1.time - $0.time }
        #expect(gaps.allSatisfy { abs($0 - gaps[0]) < 1 }, "\(gaps)")
    }

    @Test(arguments: [10, 30, 100]) func sunriseStopsAtChosenBrightness(peak: Int) {
        let curve = Curve(Fade.sunrise(for: [ceiling], duration: 1200, peak: peak))
        #expect(curve.points.last?.level == peak && curve.points.last?.time == 1200)
        #expect(curve.points.map(\.level) == curve.points.map(\.level).sorted())
        #expect(curve.biggestJump < 0.05, "Sprung \(curve.biggestJump)")
        #expect(zip(curve.points, curve.points.dropFirst()).allSatisfy { $1.time - $0.time >= 2 })
    }

    /// Vier Birnen in einer Leuchte sind zusammen schon bei 1 Prozent zu hell: erst eine, die anderen nach und nach.
    @Test func bulbsOfOneLampJoinOneAfterAnother() throws {
        let fixture = Array(DemoBackend.bulbs.prefix(4)), floorLamp = [DemoBackend.bulbs[4]]
        let steps = Fade.sunrise(for: [fixture, floorLamp], duration: 1200)
        func first(_ bulb: Bulb) -> FadeStep? { steps.filter { $0.bulb.id == bulb.id }.min { $0.delay < $1.delay } }
        let starts = try fixture.map { try #require(first($0)).delay }
        #expect(zip(starts, [0, 300, 600, 900]).allSatisfy { abs($0 - $1) < 1 }, "\(starts)")
        // Die Stehlampe beginnt mit der ersten Birne, nur einen Augenblick versetzt.
        #expect(try #require(first(floorLamp[0])).delay < 1)
        // Jede Birne endet bei 10 Prozent zur Weckzeit, auch die späte.
        for bulb in fixture + floorLamp {
            let curve = Curve(steps.filter { $0.bulb.id == bulb.id })
            #expect(curve.points.last?.level == 10 && abs((curve.points.last?.time ?? 0) - 1200) < 1, "\(bulb.name)")
            #expect(curve.points.map(\.level) == curve.points.map(\.level).sorted())
        }
        // Zu keiner Zeit leuchten mehr Birnen als geplant: nach der Hälfte fehlt die vierte noch.
        let litHalfway = Set(steps.filter { $0.delay <= 650 }.map(\.bulb.id))
        #expect(litHalfway == Set([fixture[0].id, fixture[1].id, fixture[2].id, floorLamp[0].id]))
    }

    /// Macht eine Stehlampe den Anfang, bleiben die Birnen erst aus und kommen gegen Ende nacheinander dazu.
    @Test func bulbsWaitWhileTheFloorLampLeads() throws {
        var floorLamp = DemoBackend.bulbs[3]
        floorLamp.segments = 15
        let fixture = Array(DemoBackend.bulbs.prefix(3))
        let steps = Fade.sunrise(for: [fixture, [floorLamp]], duration: 1200)
        func start(_ bulb: Bulb) throws -> TimeInterval { try #require(steps.filter { $0.bulb.id == bulb.id }.map(\.delay).min()) }
        #expect(try start(floorLamp) < 1)
        let starts = try fixture.map(start)
        #expect(zip(starts, [720.0, 880, 1040]).allSatisfy { abs($0 - $1) < 1 }, "\(starts)")
        // Alle enden zur Weckzeit bei der Zielhelligkeit.
        for bulb in fixture {
            let curve = Curve(steps.filter { $0.bulb.id == bulb.id })
            #expect(curve.points.last?.level == 10 && abs((curve.points.last?.time ?? 0) - 1200) < 1, "\(bulb.name)")
        }
        // Ohne Stehlampe wartet niemand.
        let plain = Fade.sunrise(for: [fixture], duration: 1200)
        #expect(try #require(plain.filter { $0.bulb.id == fixture[0].id }.map(\.delay).min()) == 0)
    }

    /// Eine Stehlampe mit Abschnitten geht nicht auf einmal an, sondern füllt sich von unten nach oben.
    @Test func segmentedLampFillsFromTheBottom() throws {
        var lamp = DemoBackend.bulbs[3]
        lamp.segments = 7
        let steps = Fade.sunrise(for: [lamp], duration: 1200)
        func colored(_ steps: [FadeStep], _ rgb: Int) -> [[Int]] {
            steps.compactMap { if case .segments(let s, let color) = $0.command, color == rgb { s } else { nil } }
        }
        // Erst an mit 1 Prozent, dann Warmgelb für alles (Farbmodus), dann Fast-Schwarz für alles (zweimal),
        // dann die Zielhelligkeit: so geht die Lampe dunkel los.
        #expect(steps.first?.command == .brightness(1) && steps.first?.delay == 0)
        let wholeColors = steps.filter { if case .rgb = $0.command { true } else { false } }
        #expect(wholeColors.map(\.command) == [.rgb(Fade.warmYellow), .rgb(Fade.nearBlack), .rgb(Fade.nearBlack)])
        let peak = try #require(steps.first { $0.command == .brightness(10) })
        #expect(zip(wholeColors, wholeColors.dropFirst()).allSatisfy { $1.delay - $0.delay >= 4 } && wholeColors.last!.delay < peak.delay)
        #expect(!steps.contains { $0.command == .power(true) }, "An schaltet die alte Farbe voll hell")
        // Dunkel auch je Abschnitt, in Dreiergruppen: sieben auf einmal nimmt die Lampe nicht an.
        #expect(colored(steps, Fade.nearBlack) == [[0, 1, 2], [3, 4, 5], [6], [0, 1, 2], [3, 4, 5], [6]])
        #expect(steps.filter { if case .segments(_, Fade.nearBlack) = $0.command { true } else { false } }.allSatisfy { $0.delay > wholeColors.last!.delay && $0.delay < peak.delay })
        // Kein Weißton für die ganze Lampe, der würde die Abschnitte gleichschalten.
        #expect(!steps.contains { if case .kelvin = $0.command { true } else { false } })
        // Von unten nach oben, je Abschnitt drei Stufen bis zum vollen Gelb, gleichmäßig verteilt, am Ende alle.
        let shades = Fade.shades(long: true)
        let fills = steps.filter { if case .segments(_, let c) = $0.command, c != Fade.nearBlack { true } else { false } }
        #expect(fills.count == 21)
        let order = fills.compactMap { if case .segments(let s, let c) = $0.command { (s[0], c) } else { nil } }
        #expect(order.map(\.0) == (0..<7).flatMap { [$0, $0, $0] })
        #expect(order.map(\.1) == (0..<7).flatMap { _ in shades })
        #expect(fills.last?.delay == 1200)
        let gaps = zip(fills, fills.dropFirst()).map { $1.delay - $0.delay }
        #expect(gaps.allSatisfy { abs($0 - gaps[0]) < 1 && $0 >= 24 }, "\(gaps)")
        // Kurzer Probelauf: zwei Stufen je Abschnitt, am Ende trotzdem alles an.
        let trial = Fade.sunrise(for: [lamp], duration: 120)
        let trialFills = trial.filter { if case .segments(_, let c) = $0.command, c != Fade.nearBlack { true } else { false } }
        #expect(trialFills.count == 14 && trialFills.last?.delay == 120)
        #expect(zip(trialFills, trialFills.dropFirst()).allSatisfy { $1.delay - $0.delay >= 2 })
        #expect(trial.filter { $0.bulb.id == lamp.id }.count <= 31, "\(trial.count) Befehle")
        #expect(Fade.allSegmentsOn(lamp).count == 1)
        // Die eingetragene Zahl der Abschnitte schlägt die Angabe von Govee.
        var config = DemoBackend.config()
        config.bulbs[3].segments = 15
        let owner = try #require(config.lamps.firstIndex { $0.bulbIDs.contains(config.bulbs[3].id) })
        config.lamps[owner].segments = 7
        #expect(config.lightGroups(for: .all).flatMap { $0 }.first { $0.id == config.bulbs[3].id }?.segments == 7)
    }

    @Test(arguments: [900.0, 1800, 3600]) func sunsetIsSmooth(duration: Double) {
        for level in [100, 60, 25] {
            let state = BulbState(isOn: true, brightness: level, kelvin: 4000)
            let steps = Fade.sunset(for: [ceiling], states: [ceiling.id: state], duration: duration)
            let curve = Curve(steps)
            #expect(curve.points.map(\.level) == curve.points.map(\.level).sorted(by: >) && curve.points.last?.level == 1)
            #expect(curve.points.first!.level >= level - 4, "Beginnt beim jetzigen Licht")
            #expect(curve.biggestJump < 0.05, "Sprung \(curve.biggestJump) von \(level) %")
            #expect(steps.last == FadeStep(delay: duration, bulb: ceiling, command: .power(false)))
            #expect(curve.kelvins.last == 2200 && curve.kelvins == curve.kelvins.sorted(by: >))
        }
    }

    @Test func shortTimerAndDarkOrOfflineBulbs() {
        let bulbs = Array(DemoBackend.bulbs.prefix(4))
        let states = [
            "demo-1": BulbState(isOn: true, brightness: 80, rgb: 0xFF0000), "demo-2": BulbState(isOn: false, brightness: 80),
            "demo-3": BulbState(isOn: true, brightness: 80, isOnline: false), "demo-4": BulbState(isOn: true, brightness: 1, kelvin: 2700),
        ]
        let steps = Fade.sunset(for: bulbs, states: states, duration: 60)
        #expect(Set(steps.map(\.bulb.id)) == ["demo-1", "demo-4"])
        #expect(steps.filter { $0.bulb.id == "demo-4" }.map(\.command) == [.power(false)])
        // Farbiges Licht behält seine Farbe.
        #expect(!steps.contains { if case .kelvin = $0.command { true } else { false } })
    }

    @Test func goveeLimitsAndTaskCountHold() {
        for count in [1, 4, 7] {
            let bulbs = Array(DemoBackend.bulbs.prefix(count))
            let steps = Fade.sunrise(for: bulbs, duration: 1200)
            #expect(steps.count <= 600)
            let times = Fade.spread(steps).map(\.delay).sorted()
            #expect(times.enumerated().allSatisfy { index, time in times[index...].prefix { $0 < time + 1 }.count <= 10 })
            // Auch wenn iOS alles innerhalb einer Zehntelsekunde bündelt.
            let raw = steps.map(\.delay).sorted()
            #expect(raw.enumerated().allSatisfy { index, time in raw[index...].prefix { $0 < time + 0.1 }.count <= 4 })
        }
    }

    // MARK: Danach

    private let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    @Test func lampShinesNormallyAfterSleepTimer() async throws {
        let config = DemoBackend.config(), kitchen = room("Küche", in: config)
        store.save(config)
        store.merge(states: ["demo-7": BulbState(isOn: true, brightness: 70, kelvin: 3000, isOnline: true, updatedAt: .now)])
        try await SleepScheduler.start(after: 0.2, target: kitchen, store: store)
        try await Task.sleep(for: .milliseconds(300))
        store.settleTimers()
        #expect(store.loadStates()["demo-7"]?.isOn == false && store.loadStates()["demo-7"]?.brightness == 1)

        let controller = LightController(store: store, backend: DemoBackend(store: store))
        _ = try await controller.run(.on, on: kitchen)
        let state = store.loadStates()["demo-7"]
        #expect(state?.isOn == true && state?.brightness == 70 && state?.kelvin == 3000)
        #expect(store.loadResume()["demo-7"] == nil, "Gilt nur für das erste Einschalten")
        // „Rot“ aus dem Dunkeln übernimmt die alte Helligkeit, aber die neue Farbe.
        store.saveResume(["demo-7": BulbState(isOn: true, brightness: 55, kelvin: 3000)])
        let plan = try LightPlanner.plan(.color(.rot), target: kitchen, config: config, states: [:], resume: store.loadResume())
        #expect(plan.steps.first?.commands == [.power(true), .rgb(0xFF0000), .brightness(55)])
    }

    @Test func widgetShowsRoomDarkOnceTimerEnds() async throws {
        let config = DemoBackend.config()
        store.save(config)
        store.merge(states: ["demo-7": BulbState(isOn: true, brightness: 70, isOnline: true, updatedAt: .now)])
        let timer = try await SleepScheduler.start(after: 600, target: room("Küche", in: config), store: store)
        #expect(store.states(at: .now)["demo-7"]?.isOn == true)
        #expect(store.states(at: timer.end.addingTimeInterval(1))["demo-7"]?.isOn == false)
        await SleepScheduler.cancel(room("Küche", in: config), store: store)
    }
}

/// Mit echten Hintergrund-Aufträgen von iOS, die weit in der Zukunft liegen.
@Suite(.serialized)
struct InterruptTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func setUp() -> HomeConfig {
        var config = DemoBackend.config()
        config.isDemo = false
        store.save(config)
        store.merge(states: Dictionary(uniqueKeysWithValues: ["demo-5", "demo-6"].map {
            ($0, BulbState(isOn: true, brightness: 60, kelvin: 3000, isOnline: true, updatedAt: .now))
        }))
        return config
    }

    /// iOS meldet einen gerade abgebrochenen Auftrag noch einen Moment lang als laufend.
    private func settled() async { try? await Task.sleep(for: .milliseconds(200)) }

    private func planned(_ bulbID: String) async -> Int {
        await settled()
        return await SleepScheduler.openTasks().filter { $0.fadeBulbID == bulbID }.count
    }

    @Test func switchingOffYourselfStopsTheFadeForThatLamp() async throws {
        let config = setUp(), bedroom = room("Schlafzimmer", in: config)
        try await SleepScheduler.start(after: 7200, target: bedroom, store: store, apiKey: "test")
        #expect(await planned("demo-5") > 20)
        #expect(await planned("demo-6") > 20)

        #expect(await SleepScheduler.interrupt(["demo-5"]))
        store.update("demo-5") { $0.isOn = false; $0.updatedAt = .now; return true }
        await SleepScheduler.refit(["demo-5"], store: store, apiKey: "test")
        #expect(await planned("demo-5") == 0, "Sonst holte der nächste Schritt die Lampe zurück")
        #expect(await planned("demo-6") > 20)
        #expect(store.loadTimers().count == 1)

        _ = await SleepScheduler.interrupt(["demo-6"])
        store.update("demo-6") { $0.isOn = false; $0.updatedAt = .now; return true }
        await SleepScheduler.refit(["demo-6"], store: store, apiKey: "test")
        #expect(await planned("demo-6") == 0)
        #expect(store.loadTimers().isEmpty, "Alles aus beendet den Timer")
    }

    @Test func brighterDuringTimerContinuesFromThere() async throws {
        let config = setUp(), bedroom = room("Schlafzimmer", in: config)
        let timer = try await SleepScheduler.start(after: 7200, target: bedroom, store: store, apiKey: "test")
        // Mitten im Verlauf sind die Lampen schon dunkler, eine wird wieder heller gemacht.
        _ = await SleepScheduler.interrupt(["demo-5"])
        store.update("demo-5") { $0.brightness = 80; $0.updatedAt = .now; return true }
        store.forgetResume("demo-5")
        store.update("demo-6") { $0.brightness = 12; $0.updatedAt = .now; return true }
        await SleepScheduler.refit(["demo-5"], store: store, apiKey: "test")
        #expect(store.loadTimers() == [timer], "Das Ende bleibt gleich")
        #expect(await planned("demo-5") > planned("demo-6"))
        #expect(store.loadResume()["demo-5"]?.brightness == 80, "Selbst eingestellt")
        #expect(store.loadResume()["demo-6"]?.brightness == 60, "Der Stand von vor dem Timer")
        await SleepScheduler.cancel(bedroom, store: store)
        #expect(await planned("demo-5") + planned("demo-6") == 0)
    }

    /// Im Hintergrund Geplantes darf iOS verzögern, deshalb wird es beim Öffnen der App erneuert.
    @Test func plansFromBackgroundAreRenewedInForeground() async throws {
        var config = setUp()
        config.heartTargetID = room("Schlafzimmer", in: config).id
        store.save(config)
        store.save(WakeUpAlarm(isOn: true, followsClock: true, clock: ClockLink(times: ["05:00"], days: ["Täglich"])))
        func ids() async -> Set<Int> {
            await settled()
            return Set(await WakeUpScheduler.openTasks().map(\.taskIdentifier))
        }
        await WakeUpScheduler.reschedule(store: store, apiKey: "test", isForeground: false)
        let background = await ids()
        #expect(!background.isEmpty && !store.loadBackgroundPlans().isEmpty)
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        let foreground = await ids()
        #expect(foreground.count == background.count && foreground.isDisjoint(with: background))
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        #expect(await ids() == foreground, "Danach bleibt der Plan stehen")
        store.save(WakeUpAlarm())
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
    }

    @Test func switchingDuringSunriseEndsOnlyThatLamp() async throws {
        var config = setUp()
        config.heartTargetID = room("Schlafzimmer", in: config).id
        store.save(config)
        let hour = Calendar.current.component(.hour, from: .now.addingTimeInterval(6 * 3600))
        let alarm = WakeUpAlarm(isOn: true, hour: hour, weekdays: Set(1...7))
        store.save(alarm)
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        let start = try #require(WakeUpScheduler.upcomingStarts(for: alarm).first), during = start.addingTimeInterval(300)
        func count(_ id: String) async -> Int {
            await settled()
            return await WakeUpScheduler.openTasks().filter { $0.fadeBulbID == id }.count
        }
        let before = await count("demo-5")

        #expect(WakeUpScheduler.bulbIDs(risingAt: during, store: store) == ["demo-5", "demo-6"])
        #expect(WakeUpScheduler.bulbIDs(risingAt: start.addingTimeInterval(-60), store: store).isEmpty)
        #expect(await !WakeUpScheduler.interrupt(["demo-5"], now: start.addingTimeInterval(-60)), "Vorher bleibt der Wecker bestehen")
        #expect(await WakeUpScheduler.interrupt(["demo-5"], now: during))
        let steps = WakeUpScheduler.steps(for: alarm, in: config)
        #expect(await count("demo-5") == before - steps.filter { $0.bulb.id == "demo-5" }.count, "Nur der laufende Tag endet")
        #expect(await count("demo-6") == before)
        // Die App zu öffnen plant den beendeten Teil nicht neu.
        await WakeUpScheduler.reschedule(store: store, apiKey: "test", now: during)
        #expect(await count("demo-5") < count("demo-6"))
        store.save(WakeUpAlarm())
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
    }
}
