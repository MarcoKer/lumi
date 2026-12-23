import Foundation
import Testing
@testable import Lumi

private func makeConfig() -> HomeConfig {
    var config = DemoBackend.config()
    config.isDemo = false
    return config
}

func room(_ name: String, in config: HomeConfig) -> LightTarget {
    .room(config.rooms.first { $0.name == name }!.id)
}

struct ParserTests {
    let config = makeConfig()

    @Test(arguments: [
        ("mach das Wohnzimmer an", "Wohnzimmer", LightAction.on),
        ("Schalte die Küche bitte aus", "Küche", .off),
        ("Mach Wohnzimmer etwas wärmer", "Wohnzimmer", .warmer),
        ("Schlafzimmer auf 30 Prozent", "Schlafzimmer", .brightness(30)),
        ("Schlafzimmer 45%", "Schlafzimmer", .brightness(45)),
        ("mach rotes Licht im Wohnzimmer", "Wohnzimmer", .color(.rot)),
        ("Küche warmweiß", "Küche", .warmWhite),
    ])
    func rooms(sentence: String, name: String, action: LightAction) {
        #expect(CommandParser(config: config).parse(sentence) == .init(target: room(name, in: config), action: action))
    }

    @Test(arguments: [
        ("mach heller", LightAction.brighter), ("mach wärmer", .warmer), ("mach rot", .color(.rot)),
        ("dunkler bitte", .dimmer), ("grün", .color(.gruen)), ("null sinn heller", .brighter),
    ])
    func withoutRoom(sentence: String, action: LightAction) {
        #expect(CommandParser(config: config).parse(sentence) == .init(target: .automatic, action: action))
    }

    @Test func everythingOff() {
        #expect(CommandParser(config: config).parse("mach alles aus") == .init(target: .all, action: .off))
    }

    @Test(arguments: [
        ("Wohnzimmer in 20 Minuten aus", 20), ("in einer halben Stunde aus", 30), ("in einer Stunde alles aus", 60),
        ("mach das Licht in 2 Stunden aus", 120),
    ])
    func delays(sentence: String, minutes: Int) {
        let result = CommandParser(config: config).parse(sentence)
        #expect(result?.action == .off && result?.delayMinutes == minutes)
    }

    @Test func scenes() {
        var config = config
        config.scenes = [CustomScene(name: "Spieleabend", bulbs: [:])]
        let parser = CommandParser(config: config)
        #expect(parser.parse("mach Filmabend im Wohnzimmer") == .init(target: room("Wohnzimmer", in: config), action: .preset(.film)))
        #expect(parser.parse("mach es romantisch")?.action == .preset(.romance))
        #expect(parser.parse("Spieleabend bitte")?.action == .custom(config.scenes[0].id))
        #expect(parser.parse("Gute Nacht") == .init(target: .all, action: .off))
    }

    @Test func singleLampAndNonsense() {
        let lamp = config.lamps.first { $0.name == "Nachttisch links" }!
        #expect(CommandParser(config: config).parse("Nachttisch links an") == .init(target: .lamp(lamp.id), action: .on))
        #expect(CommandParser(config: config).parse("wie wird das Wetter") == nil)
    }

    @Test func roomNameIsNotReadAsColor() {
        var config = config
        config.rooms.append(Room(name: "Rotes Zimmer"))
        #expect(CommandParser(config: config).parse("Rotes Zimmer aus")?.action == .off)
    }

    @Test func actionIDsRoundTrip() {
        for action in LightAction.spoken + [.rgb(0x123456), .coldWhite, .change(5), .change(-20)] { #expect(LightAction(id: action.id) == action) }
        for target in [LightTarget.automatic, .all, .room(UUID()), .lamp(UUID())] {
            #expect(LightTarget(id: target.id) == target)
        }
    }
}

struct PlannerTests {
    let config = makeConfig()
    let on = BulbState(isOn: true, brightness: 50, kelvin: 3000)

    @Test func switchesEveryBulbInRoom() throws {
        let plan = try LightPlanner.plan(.on, target: room("Wohnzimmer", in: config), config: config, states: [:])
        #expect(Set(plan.steps.map(\.bulb.id)) == ["demo-1", "demo-2", "demo-3", "demo-4"])
    }

    @Test func bulbsInOneLampGetSameValue() throws {
        let states = [
            "demo-1": BulbState(isOn: true, brightness: 40), "demo-2": BulbState(isOn: true, brightness: 60),
            "demo-3": BulbState(isOn: false, brightness: 10),
        ]
        let plan = try LightPlanner.plan(.brighter, target: room("Wohnzimmer", in: config), config: config, states: states)
        #expect(plan.steps.map(\.commands) == [[.brightness(65)], [.brightness(65)], [.power(true), .brightness(65)]])
    }

    /// „Um 5 Prozent höher“ zählt Prozentpunkte, bleibt zwischen 1 und 100 und macht beim Dimmen nichts an.
    @Test func changeMovesBrightnessByPoints() throws {
        func result(_ amount: Int, from level: Int?) throws -> [[BulbCommand]] {
            let states = level.map { ["demo-7": BulbState(isOn: true, brightness: $0, kelvin: 2700)] } ?? [:]
            return try LightPlanner.plan(.change(amount), target: room("Küche", in: config), config: config, states: states).steps.map(\.commands)
        }
        #expect(try result(5, from: 40) == [[.brightness(45)]] && result(-5, from: 40) == [[.brightness(35)]])
        #expect(try result(30, from: 90) == [[.brightness(100)]] && result(-30, from: 10) == [[.brightness(1)]])
        #expect(throws: LightError.noLampOn) { try result(-5, from: nil) }
        #expect(try result(5, from: nil) == [[.power(true), .brightness(55)]])
    }

    @Test func renamedLampKeepsNameAfterReload() throws {
        var config = config
        let lamp = try #require(config.lamps.first)
        config.rename(lampID: lamp.id, to: "  Leselampe ")
        config.rename(lampID: lamp.id, to: "   ")
        config.merge(bulbs: config.bulbs)
        #expect(config.lamp(lamp.id)?.name == "Leselampe")
        #expect(CommandParser(config: config).parse("Leselampe aus") == .init(target: .lamp(lamp.id), action: .off))
    }

    @Test func colorOnlyTouchesLampsThatAreOn() throws {
        let plan = try LightPlanner.plan(.color(.rot), target: .all, config: config, states: ["demo-4": on])
        #expect(plan.steps.map(\.bulb.id) == ["demo-4"])
    }

    @Test func darkRoomTurnsOnWhenNamed() throws {
        let plan = try LightPlanner.plan(.color(.rot), target: room("Küche", in: config), config: config, states: [:])
        #expect(plan.steps.map(\.commands) == [[.power(true), .rgb(0xFF0000)]])
    }

    @Test func noRoomAndEverythingOffAsksForRoom() {
        #expect(throws: LightError.noLampOn) {
            try LightPlanner.plan(.brighter, target: .automatic, config: config, states: [:])
        }
    }

    @Test func warmerRespectsBulbRange() throws {
        let plan = try LightPlanner.plan(.warmer, target: .all, config: config, states: ["demo-4": on])
        #expect(plan.steps.first?.commands == [.kelvin(2700)])
    }

    @Test func siriRoomIsUsedWhenNoRoomIsNamed() throws {
        var config = config
        config.siriRoomID = config.rooms.first { $0.name == "Küche" }!.id
        let plan = try LightPlanner.plan(.on, target: .automatic, config: config, states: [:])
        #expect(plan.steps.map(\.bulb.id) == ["demo-7"])
    }

    @Test func presetAlternatesBetweenLampsAndTurnsThemOn() throws {
        let plan = try LightPlanner.plan(.preset(.film), target: room("Wohnzimmer", in: config), config: config, states: [:])
        let commands = Dictionary(uniqueKeysWithValues: plan.steps.map { ($0.bulb.id, $0.commands) })
        #expect(commands["demo-1"] == [.power(false)], "Die Deckenlampe bleibt beim Film aus")
        #expect(commands["demo-1"] == commands["demo-3"])
        #expect(commands["demo-4"] == [.power(true), .rgb(0xFF7A1A), .brightness(20)], "Warmes Bernstein statt Blau")
        let bedroom = try LightPlanner.plan(.preset(.sunset), target: room("Schlafzimmer", in: config), config: config, states: [:])
        #expect(Set(bedroom.steps.map(\.commands)).count == bedroom.steps.count, "Ohne Deckenlampe reihum verschieden")
    }

    /// Zweimal dieselbe Deckenlampe, einmal im Wohnzimmer und einmal ohne Raum als „Office“.
    @Test func presetsFitTheRoom() throws {
        var config = HomeConfig()
        let living = Room(name: "Wohnzimmer")
        config.rooms = [living]
        config.bulbs = ["Ceiling Light", "Office"].map { Bulb(id: $0, sku: "H60A1", name: $0, kelvinMin: 2200) }
        config.lamps = [Lamp(name: "Ceiling Light", bulbIDs: ["Ceiling Light"], roomID: living.id), Lamp(name: "Office", bulbIDs: ["Office"])]
        func light(_ scene: PresetScene, _ target: LightTarget) throws -> [BulbCommand] {
            try #require(LightPlanner.plan(.preset(scene), target: target, config: config, states: [:]).steps.first).commands.dropFirst().map { $0 }
        }
        let office = LightTarget.lamp(config.lamps[1].id)
        #expect(try light(.daily, .room(living.id)) == [.kelvin(2700), .brightness(70)])
        #expect(try light(.daily, office) == [.kelvin(4000), .brightness(80)])
        #expect(try LightPlanner.plan(.preset(.film), target: .room(living.id), config: config, states: [:]).steps.first?.commands == [.power(false)], "Beim Film bleibt die Decke aus")
        #expect(try light(.cozy, .room(living.id)) == [.kelvin(2300), .brightness(35)])
        #expect(try light(.read, .room(living.id)) == [.kelvin(2900), .brightness(100)])
        #expect(try light(.focus, office) == [.kelvin(4300), .brightness(100)])
        #expect(try light(.night, office) == [.rgb(0xFF5A14), .brightness(2)])

        // Ein Raum „Büro“ zählt mehr als der Name der Lampe.
        config.rooms.append(Room(name: "Büro"))
        config.lamps[0].roomID = config.rooms[1].id
        #expect(try light(.daily, .room(config.rooms[1].id)) == [.kelvin(4000), .brightness(80)])
        config.lamps[1].roomID = living.id
        #expect(try light(.daily, .room(living.id)) == [.kelvin(2700), .brightness(70)])

        let parser = CommandParser(config: config)
        #expect(parser.parse("mach im Büro normales Licht") == .init(target: .room(config.rooms[1].id), action: .preset(.daily)))
        #expect(parser.parse("Licht im Wohnzimmer zum Lesen")?.action == .preset(.read))
        #expect(parser.parse("Licht zum Arbeiten")?.action == .preset(.focus))
        #expect(parser.parse("mach weißes Licht")?.action == .white)
    }

    @Test func customSceneRestoresExactly() throws {
        var config = config
        let scene = CustomScene(name: "Test", bulbs: [
            "demo-1": BulbState(isOn: true, brightness: 33, rgb: 0x00FF00), "demo-4": BulbState(isOn: false),
        ])
        config.scenes = [scene]
        let plan = try LightPlanner.plan(.custom(scene.id), target: .all, config: config, states: ["demo-4": on])
        #expect(plan.steps.map(\.commands) == [[.power(true), .rgb(0x00FF00), .brightness(33)], [.power(false)]])
    }

    /// Beim Filmabend bleibt die Deckenlampe aus, die Stehlampe leuchtet wie eingestellt, auch wenn sie gerade aus war.
    @Test func tunedPresetSwitchesEachLampItsOwnWay() throws {
        var config = config
        let living = room("Wohnzimmer", in: config)
        let ceiling = config.lamps[0], floor = config.lamps[1]
        config.tune(ceiling.id, in: .film, to: .off)
        config.tune(floor.id, in: .film, to: LampLook(brightness: 30, rgb: 0x0000FF))
        // Nur die Deckenlampe ist an. Ohne eigene Einstellungen bliebe die Stehlampe aus.
        let states = ["demo-1": on, "demo-2": on, "demo-3": on]
        let plan = try LightPlanner.plan(.preset(.film), target: living, config: config, states: states)
        let commands = Dictionary(uniqueKeysWithValues: plan.steps.map { ($0.bulb.id, $0.commands) })
        #expect(commands["demo-1"] == [.power(false)] && commands["demo-3"] == [.power(false)])
        #expect(commands["demo-4"] == [.power(true), .rgb(0x0000FF), .brightness(30)])
        #expect(plan.steps.count == 4)

        // Nach dem Filmabend ist die Deckenlampe aus. „Alltag“ macht sie wieder an, ohne eigene Einstellung.
        let after = ["demo-4": on]
        let daily = try LightPlanner.plan(.preset(.daily), target: living, config: config, states: after)
        #expect(daily.steps.first?.commands == [.power(true), .kelvin(2700), .brightness(70)])
        #expect(daily.steps.count == 4)

        // Eine Lampe ohne eigene Einstellung bekommt das vorgesehene Licht und geht dafür an.
        config.tune(floor.id, in: .film, to: nil)
        let mixed = try LightPlanner.plan(.preset(.film), target: living, config: config, states: states)
        #expect(mixed.steps.last?.commands == [.power(true), .rgb(0xFF7A1A), .brightness(20)])
        #expect(config.isTuned(.film, for: living) && !config.isTuned(.cozy, for: living))
        #expect(!config.isTuned(.film, for: room("Küche", in: config)))
    }

    @Test func tunedPlugJoinsThePreset() throws {
        var config = config
        let living = room("Wohnzimmer", in: config)
        config.add(plug: .plug(id: "p1", name: "Kommode"), to: config.rooms[0].id)
        let plug = try #require(config.lamps.last)
        let plugID = try #require(plug.bulbIDs.first)
        let states = ["demo-4": on, plugID: on]
        #expect(try !LightPlanner.plan(.preset(.film), target: living, config: config, states: states).steps.contains { $0.bulb.id == plugID })
        config.tune(plug.id, in: .film, to: .off)
        let plan = try LightPlanner.plan(.preset(.film), target: living, config: config, states: states)
        #expect(plan.steps.last?.bulb.id == plugID && plan.steps.last?.commands == [.power(false)])
        #expect(plan.steps.count == 5)
    }

    @Test func customSceneIsEditedPerLamp() throws {
        var config = config
        let ceiling = config.lamps[0], floor = config.lamps[1]
        var scene = CustomScene(name: "Essenszeit", bulbs: [:])
        for id in ["demo-1", "demo-2", "demo-3", "demo-4"] { scene.bulbs[id] = BulbState(isOn: false) }
        config.scenes = [scene]
        let mood = LightAction.custom(scene.id)
        #expect(config.look(of: ceiling, in: mood) == .off && config.look(of: config.lamps[2], in: mood) == nil)

        config.set(LampLook(brightness: 60, kelvin: 2700), for: ceiling, in: mood)
        #expect(config.look(of: ceiling, in: mood) == LampLook(brightness: 60, kelvin: 2700))
        config.set(nil, for: floor, in: mood)
        #expect(config.look(of: floor, in: mood) == nil && config.scenes[0].bulbs["demo-4"] == nil)

        let plan = try LightPlanner.plan(mood, target: .all, config: config, states: ["demo-4": on])
        #expect(plan.steps.map(\.bulb.id) == ["demo-1", "demo-2", "demo-3"], "Die Stehlampe bleibt in Ruhe")
        #expect(plan.steps.allSatisfy { $0.commands == [.power(true), .kelvin(2700), .brightness(60)] })
    }

    @Test func tuningsSurviveReloadAndVanishWithTheLamp() throws {
        var config = config
        let floor = config.lamps[1]
        config.tune(floor.id, in: .film, to: LampLook(brightness: 20, kelvin: 2200))
        config.tune(floor.id, in: .film, to: LampLook(brightness: 25, kelvin: 2200))
        #expect(config.tunings.count == 1 && config.tuning(of: floor.id, in: .film)?.brightness == 25)
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(HomeConfig.self, from: data).tunings == config.tunings)
        config.merge(bulbs: DemoBackend.bulbs.filter { $0.id != "demo-4" })
        #expect(config.tunings.isEmpty)
    }

    @Test func lampLookKeepsEitherColorOrWhite() {
        #expect(LampLook(brightness: 30, rgb: 0x0000FF).kelvin == nil)
        #expect(LampLook(PresetScene.Look(tone: .kelvin(2300), brightness: 35)) == LampLook(brightness: 35, kelvin: 2300))
        #expect(LampLook(current: BulbState(isOn: true, brightness: 40, rgb: 0xFF0000)) == LampLook(brightness: 40, rgb: 0xFF0000))
        #expect(LampLook(current: BulbState(isOn: false, brightness: 40)) == nil)
        #expect(LampLook.off.bulbState == BulbState(isOn: false))
        #expect(NamedColor.nearest(to: 0x8E3DFF) == .lila && NamedColor.nearest(to: 0xFF8A3C) == .orange)
    }

    @Test func effectOnlyReachesBulbsThatKnowIt() throws {
        var config = config
        config.effects = ["DEMO": [LightEffect(name: "Aurora", paramID: 1, id: 2)]]
        config.bulbs[6].sku = "ANDERE"
        let plan = try LightPlanner.plan(
            .effect("Aurora"), target: room("Schlafzimmer", in: config), config: config, states: ["demo-5": on])
        #expect(plan.steps.map(\.commands) == [[.effect(LightEffect(name: "Aurora", paramID: 1, id: 2))]])
        #expect(try LightPlanner.plan(.effect("Aurora"), target: room("Küche", in: config), config: config, states: [:]).steps.isEmpty)
    }

    @Test func ladderHasNoDeadEnds() {
        #expect(LightPlanner.brighter(100) == 100)
        #expect(LightPlanner.dimmer(1) == 1)
        #expect(LightPlanner.dimmer(100) == 65, "Ein Schritt von ganz hell muss sichtbar sein")
        #expect(LightPlanner.stepped(100, by: -3) == 30 && LightPlanner.stepped(12, by: 2) == 30)
    }
}

/// Kompletter Weg von Siri und Widget: Zustand holen, rechnen, senden, speichern, antworten.
struct ControllerTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func makeController() -> LightController {
        store.save(DemoBackend.config())
        return LightController(store: store, backend: DemoBackend(store: store))
    }

    @Test func brighterWithoutRoomChangesOnlyLitLamps() async throws {
        let controller = makeController()
        let config = store.loadConfig()
        #expect(try await controller.run(.on, on: room("Wohnzimmer", in: config)) == "Wohnzimmer ist jetzt an.")
        #expect(try await controller.run(.brighter, on: .automatic) == "Alle Lampen sind jetzt auf 65 Prozent.")
        let states = store.loadStates()
        #expect(states["demo-1"]?.brightness == 65 && states["demo-4"]?.brightness == 65)
        #expect(states["demo-7"]?.isOn != true)
    }

    @Test func colorAndWarmthInRoom() async throws {
        let controller = makeController()
        let bedroom = room("Schlafzimmer", in: store.loadConfig())
        #expect(try await controller.run(.color(.rot), on: bedroom) == "Schlafzimmer ist jetzt rot.")
        #expect(store.loadStates()["demo-5"]?.rgb == 0xFF0000)
        _ = try await controller.run(.warmer, on: bedroom)
        #expect(store.loadStates()["demo-5"]?.kelvin == 3300)
        #expect(store.loadStates()["demo-5"]?.rgb == nil)
    }

    @Test func failedBulbKeepsItsOldState() async throws {
        struct Flaky: LightBackend {
            func bulbs() async throws -> [Bulb] { [] }
            func state(of bulb: Bulb) async throws -> BulbState { BulbState(isOn: false) }
            func effects(of bulb: Bulb) async throws -> [LightEffect] { [] }
            func send(_ command: BulbCommand, to bulb: Bulb) async throws {
                if bulb.id == "demo-1" { throw LightError.server("offline") }
            }
        }
        store.save(DemoBackend.config())
        let controller = LightController(store: store, backend: Flaky())
        await #expect(throws: LightError.unreachable(["Deckenlampe 1"])) {
            try await controller.run(.on, on: room("Wohnzimmer", in: store.loadConfig()))
        }
        #expect(store.loadStates()["demo-1"] == nil)
        #expect(store.loadStates()["demo-2"]?.isOn == true)
    }
}

struct ExtrasTests {
    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        return formatter.date(from: text)!
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    @Test func seasonalDecor() {
        var config = makeConfig()
        let advent = SceneDecor.current(date("2026-12-20 21:00"), config: config, calendar: calendar)
        #expect(advent.snow && advent.tree && !advent.santaHats && !advent.isDaytime && !advent.pumpkin)
        #expect(SceneDecor.current(date("2026-12-24 12:00"), config: config, calendar: calendar).santaHats)
        #expect(SceneDecor.current(date("2026-10-31 12:00"), config: config, calendar: calendar).pumpkin)
        #expect(SceneDecor.current(date("2026-07-10 20:00"), config: config, calendar: calendar).isDaytime)
        config.anniversary = date("2021-05-08 00:00")
        #expect(SceneDecor.current(date("2027-05-08 09:00"), config: config, calendar: calendar).hearts)
        #expect(SceneDecor.greeting(date("2027-05-08 09:00"), config: config, calendar: calendar) == "Alles Liebe zum Jahrestag")
        #expect(SceneDecor.greeting(date("2026-12-31 22:00"), config: config, calendar: calendar) == "Guten Rutsch")
    }

    @Test func wakeUpPlansOnlyChosenDays() {
        var alarm = WakeUpAlarm(isOn: true, hour: 7, minute: 0, weekdays: [2], minutes: 20)
        // Sonntag, 20.12.2026 → nächster Montag 21.12., Start 6:40
        let starts = WakeUpScheduler.upcomingStarts(for: alarm, from: date("2026-12-20 21:00"), days: 2, calendar: calendar)
        #expect(starts == [date("2026-12-21 06:40"), date("2026-12-28 06:40")])
        alarm.isOn = false
        #expect(WakeUpScheduler.upcomingStarts(for: alarm, from: .now, calendar: calendar).isEmpty)
    }

    @Test func heartGoesToBedroomByDefault() {
        let config = makeConfig()
        #expect(config.heartTarget == room("Schlafzimmer", in: config))
    }
}

struct OfflineTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    struct OfflineBackend: LightBackend {
        let offline: Set<String>
        func bulbs() async throws -> [Bulb] { [] }
        func state(of bulb: Bulb) async throws -> BulbState { BulbState() }
        func effects(of bulb: Bulb) async throws -> [LightEffect] { [] }
        func send(_ command: BulbCommand, to bulb: Bulb) async throws {
            if offline.contains(bulb.id) { throw LightError.offline([]) }
        }
    }

    @Test func offlineBulbsAreNamedAndMarked() async throws {
        store.save(DemoBackend.config())
        let controller = LightController(store: store, backend: OfflineBackend(offline: ["demo-5", "demo-6"]))
        let bedroom = room("Schlafzimmer", in: store.loadConfig())
        await #expect(throws: LightError.offline(["Nachttisch links", "Nachttisch rechts"])) {
            try await controller.run(.on, on: bedroom)
        }
        #expect(store.loadStates()["demo-5"]?.isOnline == false)
        let message = LightError.offline(["Nachttisch links", "Nachttisch rechts"]).localizedDescription
        #expect(message.hasPrefix("„Nachttisch links“ und „Nachttisch rechts“ sind offline."))
    }

    /// Sonst liest Siri bei jedem „Licht aus“ dieselben Offline-Lampen vor.
    @Test func answerIgnoresSingleOfflineBulbs() async throws {
        store.save(DemoBackend.config())
        let controller = LightController(store: store, backend: OfflineBackend(offline: ["demo-7"]))
        #expect(try await controller.run(.off, on: .all) == "Alle Lampen sind jetzt aus.")
        #expect(store.loadStates()["demo-1"]?.isOn == false && store.loadStates()["demo-7"]?.isOnline == false)
        await #expect(throws: LightError.offline(["Küchenlampe"])) {
            try await controller.run(.on, on: room("Küche", in: store.loadConfig()))
        }
    }

    @Test func staleOnStateOfOfflineBulbDoesNotCount() {
        let config = DemoBackend.config()
        let lamp = config.lamps.first { $0.name == "Küchenlampe" }!
        let summary = LightSummary(lamps: [lamp], states: ["demo-7": BulbState(isOn: true, brightness: 80, isOnline: false)])
        #expect(!summary.isOn && summary.offlineBulbs == 1)
    }
}

struct LANTests {
    private func decode(_ command: BulbCommand) throws -> [String: Any] {
        let data = try #require(GoveeLAN.message(for: command))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(object["msg"] as? [String: Any])
    }

    @Test func messagesFollowGoveeLANFormat() throws {
        let turn = try decode(.power(true))
        #expect(turn["cmd"] as? String == "turn" && (turn["data"] as? [String: Int])?["value"] == 1)
        let brightness = try decode(.brightness(42))
        #expect(brightness["cmd"] as? String == "brightness" && (brightness["data"] as? [String: Int])?["value"] == 42)
        let color = try decode(.rgb(0xFF8000))
        let colorData = try #require(color["data"] as? [String: Any])
        #expect(color["cmd"] as? String == "colorwc")
        #expect(colorData["color"] as? [String: Int] == ["r": 255, "g": 128, "b": 0])
        #expect(colorData["colorTemInKelvin"] as? Int == 0)
        let white = try #require(try decode(.kelvin(3000))["data"] as? [String: Any])
        #expect(white["colorTemInKelvin"] as? Int == 3000)
        #expect(GoveeLAN.message(for: .effect(LightEffect(name: "A", paramID: 1, id: 2))) == nil)
    }
}

struct ConfigTests {
    @Test func groupingMovesBulbsAndFreesOthers() {
        var config = HomeConfig()
        config.merge(bulbs: DemoBackend.bulbs)
        #expect(config.lamps.count == 7)

        var lamp = config.lamps[0]
        lamp.bulbIDs = ["demo-1", "demo-2", "demo-3"]
        config.save(lamp: lamp)
        #expect(config.lamps.count == 5)

        lamp.bulbIDs = ["demo-1"]
        config.save(lamp: lamp)
        #expect(config.lamps.count == 7)
    }

    @Test func readsConfigFromOlderVersion() throws {
        let old = #"{"bulbs":[],"lamps":[],"rooms":[{"id":"04CFC996-094E-465E-84CA-FC8134BF4A02","name":"Bad","symbol":"shower.fill"}],"isDemo":true}"#
        let config = try JSONDecoder().decode(HomeConfig.self, from: Data(old.utf8))
        #expect(config.rooms.first?.name == "Bad" && config.scenes.isEmpty)
    }

    @Test func deletingRoomKeepsLamps() {
        var config = makeConfig()
        config.delete(roomID: config.rooms[0].id)
        #expect(config.lamps.count == 5)
        #expect(config.lamps(in: nil).count == 2)
    }
}

struct MoodTests {
    @Test func roomsRememberTheirMood() throws {
        let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        var config = DemoBackend.config()
        let living = config.rooms[0].id, bedroom = config.rooms[1].id
        store.noteMood(.preset(.film), for: .room(living), bulbIDs: ["demo-1", "demo-2", "demo-3", "demo-4"], config: config)
        store.noteMood(.preset(.night), for: .room(bedroom), bulbIDs: ["demo-5", "demo-6"], config: config)
        #expect(store.loadMoods() == [living: .preset(.film), bedroom: .preset(.night)])

        // Eine einzelne Lampe ändert das Bild nicht.
        store.noteMood(.off, for: .lamp(config.lamps[0].id), bulbIDs: ["demo-1", "demo-2", "demo-3"], config: config)
        #expect(store.loadMoods()[living] == .preset(.film))
        // Ein anderer Wunsch an den Raum beendet die Stimmung dort.
        store.noteMood(.brighter, for: .room(living), bulbIDs: ["demo-4"], config: config)
        #expect(store.loadMoods() == [bedroom: .preset(.night)])
        // „Alles aus“ beendet sie überall, wo Lampen betroffen sind.
        store.noteMood(.off, for: .all, bulbIDs: ["demo-5"], config: config)
        #expect(store.loadMoods().isEmpty)

        // Eine eigene Stimmung vom Startbildschirm gilt nur für Räume, deren Lampen sie schaltet.
        let scene = CustomScene(name: "Essenszeit", symbol: "fork.knife", bulbs: ["demo-4": BulbState(isOn: true)])
        config.scenes = [scene]
        store.noteMood(.custom(scene.id), for: .all, bulbIDs: ["demo-4"], config: config)
        #expect(store.loadMoods() == [living: .custom(scene.id)])
        #expect(SceneMood(.custom(scene.id), config: config) == .custom(symbol: "fork.knife"))
        #expect(SceneMood(.preset(.daily), config: config) == nil && SceneMood(.preset(.film), config: config) == .film)
        #expect(SceneMood.film.symbol == nil && SceneMood.cozy.symbol != nil)
        store.reset()
        #expect(store.loadMoods().isEmpty)
    }
}

struct SharedHomeTests {
    @Test func newerEntriesFromTheOtherPhoneCount() throws {
        var config = DemoBackend.config()
        config.scenes = [CustomScene(name: "Essenszeit", symbol: "fork.knife", bulbs: ["demo-4": BulbState(isOn: true)])]
        let written = Date(timeIntervalSince1970: 1_000)
        let shared = SharedHome(config: config, updatedAt: written, deviceID: "hers")
        let data = try JSONEncoder().encode(shared)
        let decoded = try JSONDecoder().decode(SharedHome.self, from: data)
        #expect(decoded == shared && decoded.config.scenes.first?.name == "Essenszeit")
        #expect(!String(decoding: data, as: UTF8.self).contains("apiKey"), "Der Govee-Zugang bleibt im Schlüsselbund")

        #expect(shared.isNews(for: "mine", since: written - 1))
        #expect(!shared.isNews(for: "mine", since: written), "Schon übernommen")
        #expect(!shared.isNews(for: "hers", since: .distantPast), "Das eigene Geschriebene ist keine Neuigkeit")
    }
}

struct PlugPlanTests {
    private func home() -> HomeConfig {
        var config = DemoBackend.config()
        config.add(plug: .plug(id: "p1", name: "Kaffee"), to: nil)
        return config
    }

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    @Test func plugFollowsTheFixedWakeTime() throws {
        let config = home()
        var alarm = WakeUpAlarm(isOn: true, hour: 6, minute: 40, weekdays: [2, 3, 4, 5, 6])
        alarm.plug = PlugSchedule(bulbID: config.plugs[0].id, minutesBefore: 15, minutesOn: 30)
        let plan = try #require(PlugPlan.make(for: alarm, config: config))
        #expect(plan.on == .init(minutes: 6 * 60 + 25, weekdays: [2, 3, 4, 5, 6]))
        #expect(plan.off == .init(minutes: 6 * 60 + 55, weekdays: [2, 3, 4, 5, 6]) && plan.onceOn == nil)
        alarm.plug?.minutesOn = 0
        #expect(PlugPlan.make(for: alarm, config: config)?.off == nil)
        alarm.isOn = false
        #expect(PlugPlan.make(for: alarm, config: config) == nil)
        alarm.isOn = true
        alarm.plug?.bulbID = "demo-1"
        #expect(PlugPlan.make(for: alarm, config: config) == nil, "Nur Steckdosen, keine Lampen")
    }

    @Test func midnightShiftsTheWeekdays() {
        #expect(PlugPlan.shifted(10, by: -15, on: [2]) == .init(minutes: 23 * 60 + 55, weekdays: [1]))
        #expect(PlugPlan.shifted(10, by: -15, on: [1]) == .init(minutes: 23 * 60 + 55, weekdays: [7]))
        #expect(PlugPlan.shifted(23 * 60 + 50, by: 30, on: [7]) == .init(minutes: 20, weekdays: [1]))
        #expect(PlugPlan.shifted(7 * 60, by: -20, on: [2, 3]) == .init(minutes: 6 * 60 + 40, weekdays: [2, 3]))
    }

    @Test func clockAlarmsAndOneTimeAlarms() throws {
        let config = home(), calendar = berlin
        var alarm = WakeUpAlarm(isOn: true)
        alarm.followsClock = true
        alarm.plug = PlugSchedule(bulbID: config.plugs[0].id, minutesBefore: 20, minutesOn: 0)
        // Ein Dienstagabend.
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 20)))
        alarm.clock = ClockLink(times: ["07:30"], days: ["Werktags"], receivedAt: now)
        let plan = try #require(PlugPlan.make(for: alarm, config: config, now: now, calendar: calendar))
        #expect(plan.on == .init(minutes: 7 * 60 + 10, weekdays: [2, 3, 4, 5, 6]) && plan.off == nil)
        #expect(plan.nextOn(from: now, calendar: calendar) == calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 7, minute: 10)))

        // Ein einmaliger Wecker bekommt einen festen Termin.
        alarm.clock = ClockLink(times: ["06:00"], days: [], receivedAt: now)
        let once = try #require(PlugPlan.make(for: alarm, config: config, now: now, calendar: calendar))
        #expect(once.on == nil && once.onceOn == calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 5, minute: 40)))
        #expect(once.nextOn(from: now, calendar: calendar) == once.onceOn && once.signature != plan.signature)

        alarm.clock = nil
        #expect(PlugPlan.make(for: alarm, config: config, now: now, calendar: calendar) == nil, "Ohne Wecker kein Plan")
    }

    @Test func olderAlarmFilesHaveNoPlug() throws {
        let old = #"{"isOn":true,"hour":7,"minute":0,"weekdays":[2],"minutes":20}"#
        let alarm = try JSONDecoder().decode(WakeUpAlarm.self, from: Data(old.utf8))
        #expect(alarm.plug == nil && alarm.wakeMinutes == 420 && alarm.wakeWeekdays == [2])
    }
}

struct ColorTests {
    @Test(arguments: [0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0x00FFFF, 0xFF00FF, 0xFF8000, 0xFFFFFF])
    func wheelRoundTrip(rgb: Int) {
        let color = ColorMath.hueSaturation(rgb)
        #expect(ColorMath.rgb(hue: color.hue, saturation: color.saturation) == rgb)
    }
}

struct SharedStorageTests {
    @Test func appGroupIsAvailable() {
        let group = HomeStore.appGroup
        #expect(group != nil)
        #expect(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group ?? "") != nil)
    }

    @Test func keychainRoundTrip() {
        let previous = KeychainStore.apiKey()
        defer { KeychainStore.set(apiKey: previous) }
        #expect(KeychainStore.set(apiKey: "unit-test"))
        #expect(KeychainStore.apiKey() == "unit-test")
    }

    @Test func watchPayloadRoundTrip() throws {
        let payload = WatchPayload(config: makeConfig(), apiKey: "unit-test", states: ["demo-1": BulbState(isOn: true, brightness: 30)])
        let copy = try #require(WatchPayload(context: payload.context))
        #expect(copy.config == payload.config && copy.apiKey == "unit-test" && copy.states == payload.states)
        #expect(WatchPayload(context: ["etwas": "anderes"]) == nil)
    }

    @Test func setupFileRoundTrip() throws {
        let setup = SetupFile(apiKey: "unit-test", config: makeConfig())
        let copy = try JSONDecoder().decode(SetupFile.self, from: JSONEncoder().encode(setup))
        #expect(copy.apiKey == setup.apiKey && copy.config == setup.config)
    }
}

// MARK: - Govee-API gegen nachgestellte Antworten

final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest, [String: Any]) -> (Int, String))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: 4096), count > 0 { body.append(contentsOf: buffer[..<count]) }
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let (status, text) = Self.handler!(request, json)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct GoveeClientTests {
    let client: GoveeClient
    let bulb = Bulb(id: "AA:BB", sku: "H6008", name: "Test")

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        client = GoveeClient(apiKey: "test-key", session: URLSession(configuration: configuration), retryDelay: .zero)
    }

    @Test func listsOnlyLights() async throws {
        StubProtocol.handler = { request, _ in
            #expect(request.url?.absoluteString == "https://openapi.api.govee.com/router/api/v1/user/devices")
            #expect(request.value(forHTTPHeaderField: "Govee-API-Key") == "test-key")
            return (200, """
            {"code":200,"message":"success","data":[
              {"sku":"H6008","device":"AA:BB","deviceName":"Decke 1","type":"devices.types.light","capabilities":[
                {"type":"devices.capabilities.on_off","instance":"powerSwitch","parameters":{"dataType":"ENUM","options":[]}},
                {"type":"devices.capabilities.range","instance":"brightness","parameters":{"dataType":"INTEGER","range":{"min":1,"max":100,"precision":1}}},
                {"type":"devices.capabilities.color_setting","instance":"colorRgb","parameters":{"dataType":"INTEGER","range":{"min":0,"max":16777215,"precision":1}}},
                {"type":"devices.capabilities.color_setting","instance":"colorTemperatureK","parameters":{"dataType":"INTEGER","range":{"min":2700,"max":6500,"precision":1}}}]},
              {"sku":"H5080","device":"CC","deviceName":"Steckdose","type":"devices.types.socket","capabilities":[{"type":"x","instance":"powerSwitch"}]},
              {"sku":"SameModeGroup","device":"1","deviceName":"Gruppe","type":"devices.types.light","capabilities":[{"type":"x","instance":"powerSwitch"}]},
              {"unbekannt":true}]}
            """)
        }
        let bulbs = try await client.bulbs()
        #expect(bulbs == [Bulb(id: "AA:BB", sku: "H6008", name: "Decke 1", kelvinMin: 2700, kelvinMax: 6500)])
    }

    @Test func readsState() async throws {
        StubProtocol.handler = { _, _ in
            (200, """
            {"requestId":"1","msg":"success","code":200,"payload":{"sku":"H6008","device":"AA:BB","capabilities":[
              {"type":"devices.capabilities.online","instance":"online","state":{"value":true}},
              {"type":"devices.capabilities.on_off","instance":"powerSwitch","state":{"value":1}},
              {"type":"devices.capabilities.range","instance":"brightness","state":{"value":42}},
              {"type":"devices.capabilities.color_setting","instance":"colorRgb","state":{"value":255}},
              {"type":"devices.capabilities.color_setting","instance":"colorTemperatureK","state":{"value":0}},
              {"type":"devices.capabilities.dynamic_scene","instance":"lightScene","state":{"value":""}}]}}
            """)
        }
        let state = try await client.state(of: bulb)
        #expect(state.isOn == true && state.brightness == 42 && state.rgb == 255 && state.kelvin == nil && state.isOnline == true)
    }

    @Test func sendsControlPayload() async throws {
        StubProtocol.handler = { request, body in
            #expect(request.url?.path() == "/router/api/v1/device/control")
            let payload = body["payload"] as? [String: Any]
            let capability = payload?["capability"] as? [String: Any]
            #expect(payload?["sku"] as? String == "H6008")
            #expect(payload?["device"] as? String == "AA:BB")
            #expect(capability?["type"] as? String == "devices.capabilities.color_setting")
            #expect(capability?["instance"] as? String == "colorRgb")
            #expect(capability?["value"] as? Int == 0xFF0000)
            return (200, #"{"requestId":"1","msg":"success","code":200}"#)
        }
        try await client.send(.rgb(0xFF0000), to: bulb)
    }

    @Test func readsAndSendsEffects() async throws {
        StubProtocol.handler = { request, body in
            if request.url?.path() == "/router/api/v1/device/scenes" {
                return (200, """
                {"requestId":"1","msg":"success","code":200,"payload":{"sku":"H6008","device":"AA:BB","capabilities":[
                  {"type":"devices.capabilities.dynamic_scene","instance":"lightScene","parameters":{"dataType":"ENUM","options":[
                    {"name":"Sunrise","value":{"paramId":4280,"id":3853}}]}}]}}
                """)
            }
            let capability = (body["payload"] as? [String: Any])?["capability"] as? [String: Any]
            #expect(capability?["type"] as? String == "devices.capabilities.dynamic_scene")
            #expect(capability?["value"] as? [String: Int] == ["paramId": 4280, "id": 3853])
            return (200, #"{"code":200}"#)
        }
        let effects = try await client.effects(of: bulb)
        #expect(effects == [LightEffect(name: "Sunrise", paramID: 4280, id: 3853)])
        try await client.send(.effect(effects[0]), to: bulb)
    }

    @Test func retriesOnceWhenRateLimited() async throws {
        nonisolated(unsafe) var calls = 0
        StubProtocol.handler = { _, _ in
            calls += 1
            return calls == 1 ? (429, "{}") : (200, #"{"code":200}"#)
        }
        try await client.send(.power(true), to: bulb)
        #expect(calls == 2)
    }

    @Test func mapsErrors() async {
        StubProtocol.handler = { _, _ in (401, "") }
        await #expect(throws: LightError.invalidKey) { try await client.bulbs() }
        StubProtocol.handler = { _, _ in (200, #"{"code":400,"msg":"devices not exist"}"#) }
        await #expect(throws: LightError.server("devices not exist")) { try await client.send(.power(true), to: bulb) }
    }
}
