import Foundation
import Testing
@testable import Lumi

/// Lumis Stimmungen als Szenen in Apple Home.
struct HomeScenesTests {
    let color = HomeKitLight.Features(hasBrightness: true, hasColor: true, mired: 153...370)

    /// Wohnzimmer mit Deckenlampe (3 Govee-Birnen, eine davon verknüpft) und einer Lampe nur aus Apple Home,
    /// Küche nur mit Govee.
    private func home() -> HomeConfig {
        var config = DemoBackend.config()
        config.isDemo = false
        let living = config.rooms[0]
        config.link(goveeID: "demo-1", to: HomeKitLight.bulb(id: "hk-1", name: "Decke 1", features: color))
        config.add(light: HomeKitLight.bulb(id: "hk-2", name: "Kugel", features: color), to: living.id)
        return config
    }

    @Test func roomsWithAppleHomeLampsGetScenes() throws {
        let config = home()
        let scenes = HomeScenes.wanted(config: config)
        #expect(scenes.map(\.name) == ["Wohnzimmer Alltag", "Wohnzimmer Gemütlich", "Wohnzimmer Filmabend", "Wohnzimmer Romantisch", "Wohnzimmer Nachtlicht",
                                       "Alltag", "Gemütlich", "Filmabend", "Essenszeit", "Romantisch", "Nachtlicht"],
                "Nur das Wohnzimmer hat Lampen aus Apple Home; jede Stimmung einmal ohne Raum fürs ganze Zuhause")
        let dinnerEverywhere = try #require(scenes.first { $0.name == "Essenszeit" })
        #expect(dinnerEverywhere.steps.first { $0.bulb.id == "demo-1" }?.commands == [.power(false)],
                "Ohne Essbereich deckt „Essenszeit“ im Wohnzimmer den Tisch, die Decke bleibt aus")
        let film = try #require(scenes.first { $0.name == "Wohnzimmer Filmabend" })
        #expect(Set(film.steps.map(\.bulb.id)) == ["demo-1", "homekit:hk-2"], "Nur Birnen, die Apple Home kennt")
        let ceiling = try #require(film.steps.first { $0.bulb.id == "demo-1" })
        #expect(ceiling.commands == [.power(false)], "Die Deckenlampe bleibt beim Film aus")
        #expect(film.steps.allSatisfy { $0.commands.allSatisfy(HomeKitLight.handles) })
    }

    @Test func tuningsAndCustomScenesAreIncluded() throws {
        var config = home()
        let ceiling = try #require(config.lamps.first { $0.name == "Deckenlampe" })
        let before = try #require(HomeScenes.wanted(config: config).first { $0.name == "Wohnzimmer Filmabend" })
        config.tune(ceiling.id, in: .film, to: LampLook(brightness: 10, kelvin: 3000))
        let after = try #require(HomeScenes.wanted(config: config).first { $0.name == "Wohnzimmer Filmabend" })
        #expect(after.steps.first { $0.bulb.id == "demo-1" }?.commands == [.power(true), .kelvin(3000), .brightness(10)] && after.signature != before.signature)

        config.scenes = [
            CustomScene(name: " Festessen ", bulbs: ["homekit:hk-2": BulbState(isOn: true, brightness: 40, rgb: 0xFF8800), "demo-1": BulbState(isOn: false)]),
            CustomScene(name: "Nur Küche", bulbs: ["demo-7": BulbState(isOn: true, brightness: 50)]),
        ]
        let scenes = HomeScenes.wanted(config: config)
        let dinner = try #require(scenes.first { $0.name == "Festessen" })
        #expect(dinner.steps.count == 2 && dinner.steps.first { $0.bulb.id == "homekit:hk-2" }?.commands == [.power(true), .rgb(0xFF8800), .brightness(40)])
        #expect(!scenes.contains { $0.name == "Nur Küche" }, "Eine eigene Szene ohne Lampe aus Apple Home entfällt")
    }

    @Test func nothingWithoutAppleHomeOrWithoutRooms() {
        var config = DemoBackend.config()
        #expect(HomeScenes.wanted(config: config).isEmpty)
        config.add(plug: .plug(id: "P", name: "Kaffee"), to: config.rooms[0].id)
        #expect(HomeScenes.wanted(config: config).isEmpty, "Steckdosen ergeben keine Lichtszene")
        config.add(light: HomeKitLight.bulb(id: "hk", name: "Flur", features: color), to: nil)
        #expect(HomeScenes.wanted(config: config).isEmpty, "Ohne Raum kein Siri-Satz")
        #expect(HomeScenes.wanted(config: home(), presets: [.film]).map(\.name) == ["Wohnzimmer Filmabend", "Filmabend"])
    }
}

/// Der aufgeklappte Raum im Räume-Widget.
struct WidgetFocusTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    @Test func focusOpensAndClosesByItself() throws {
        let config = DemoBackend.config()
        let living = LightTarget.room(config.rooms[0].id)
        #expect(store.loadWidgetFocus() == nil)
        let now = Date.now
        store.saveWidgetFocus(WidgetFocus(targetID: living.id, from: now))
        #expect(store.loadWidgetFocus(at: now)?.targetID == living.id)
        #expect(store.loadWidgetFocus(at: now.addingTimeInterval(WidgetFocus.duration - 1)) != nil)
        #expect(store.loadWidgetFocus(at: now.addingTimeInterval(WidgetFocus.duration + 1)) == nil, "Nach der Zeit klappt der Raum zu")
        store.saveWidgetFocus(nil)
        #expect(store.loadWidgetFocus(at: now) == nil)
    }

    @Test func customScenesBelongToTheirRooms() {
        var config = DemoBackend.config()
        let living = LightTarget.room(config.rooms[0].id), kitchen = LightTarget.room(config.rooms[2].id)
        let dinner = CustomScene(name: "Essenszeit", bulbs: ["demo-7": BulbState(isOn: true)])
        let film = CustomScene(name: "Film", bulbs: ["demo-1": BulbState(isOn: false), "demo-4": BulbState(isOn: true)])
        config.scenes = [dinner, film]
        #expect(config.customScenes(for: kitchen) == [dinner] && config.customScenes(for: living) == [film])
        #expect(config.customScenes(for: .all) == [dinner, film] && config.customScenes(for: .lamp(config.lamps[0].id)) == [film])
    }
}

/// Filmabend und Essenszeit im offenen Wohn- und Essbereich.
struct OpenRoomTests {
    let on = BulbState(isOn: true, brightness: 50, kelvin: 3000)

    /// Esszimmer und Wohnzimmer im selben Zimmer, Schlafzimmer getrennt.
    private func home() -> (HomeConfig, dining: UUID, living: UUID, bedroom: UUID) {
        var config = DemoBackend.config()
        config.isDemo = false
        let living = config.rooms[0].id, bedroom = config.rooms[1].id
        var dining = Room(name: "Esszimmer", symbol: "fork.knife")
        dining.sharesSpaceWith = living
        config.rooms.append(dining)
        config.bulbs.append(Bulb(id: "ess-1", sku: "H14C1", name: "Esslampe"))
        config.merge(bulbs: config.bulbs)
        config.lamps[config.lamps.count - 1].roomID = dining.id
        return (config, dining.id, living, bedroom)
    }

    private func commands(_ action: LightAction, _ target: LightTarget, _ config: HomeConfig) throws -> [String: [BulbCommand]] {
        let plan = try LightPlanner.plan(action, target: target, config: config, states: ["demo-1": on, "demo-4": on, "ess-1": on, "demo-5": on])
        return Dictionary(uniqueKeysWithValues: plan.steps.map { ($0.bulb.id, $0.commands) })
    }

    @Test func partnerRoomsFindEachOther() {
        let (config, dining, living, bedroom) = home()
        #expect(config.partnerRoom(of: dining)?.id == living && config.partnerRoom(of: living)?.id == dining && config.partnerRoom(of: bedroom) == nil)
        #expect(config.isLivingRoom(config.room(living)!) && config.isDiningRoom(config.room(dining)!) && !config.isDiningRoom(config.room(bedroom)!))
    }

    @Test func dinnerLightsTheTableAndDimsTheLivingRoom() throws {
        let (config, dining, _, _) = home()
        let plan = try commands(.preset(.dinner), .room(dining), config)
        #expect(plan["ess-1"] == [.kelvin(2700), .brightness(70)], "Warmes Weiß für den Tisch")
        #expect(plan["demo-1"] == [.power(false)] && plan["demo-2"] == [.power(false)], "Die Decke nebenan bleibt dunkel")
        #expect(plan["demo-4"] == [.kelvin(2700), .brightness(15)], "Die Stehlampe nebenan glimmt warm")
        #expect(plan["demo-5"] == nil, "Das Schlafzimmer bleibt unberührt")
    }

    @Test func filmTurnsOffTheDiningAreaAndTheRestOfTheHome() throws {
        let (config, dining, living, _) = home()
        let room = try commands(.preset(.film), .room(living), config)
        #expect(room["ess-1"] == [.power(false)] && room["demo-1"] == [.power(false)])
        #expect(room["demo-4"] == [.rgb(0xFF7A1A), .brightness(20)])

        let all = try commands(.preset(.film), .all, config)
        #expect(all["demo-4"] == [.rgb(0xFF7A1A), .brightness(20)] && all["demo-1"] == [.power(false)])
        #expect(all["ess-1"] == [.power(false)] && all["demo-5"] == [.power(false)] && all["demo-7"] == [.power(false)], "Niemand ist dort")
        let bedroom = try commands(.preset(.film), .room(config.rooms[1].id), config)
        #expect(bedroom["demo-5"] == [.rgb(0xFF7A1A), .brightness(20)], "Im Schlafzimmer darf trotzdem ein Film laufen")
        _ = dining
    }

    @Test func dinnerEverywhereLeavesTheBedroomDark() throws {
        let (config, _, _, _) = home()
        let all = try commands(.preset(.dinner), .all, config)
        #expect(all["ess-1"] == [.kelvin(2700), .brightness(70)] && all["demo-7"] == [.power(true), .kelvin(2700), .brightness(70)], "Esszimmer und Küche")
        #expect(all["demo-1"] == [.power(false)] && all["demo-4"] == [.kelvin(2700), .brightness(15)] && all["demo-5"] == [.power(false)])
    }

    @Test func moodShowsOnlyWhereItShines() throws {
        let (config, _, living, _) = home()
        let plan = try LightPlanner.plan(.preset(.film), target: .all, config: config, states: [:])
        let lit = plan.litBulbIDs
        #expect(lit == ["demo-4"], "Nur die Stehlampe im Wohnzimmer leuchtet")
        let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        store.noteMood(.preset(.film), for: .all, bulbIDs: lit, config: config)
        #expect(store.loadMoods().keys.sorted() == [living].sorted())
        #expect(SceneMood(.preset(.dinner), config: config) == .custom(symbol: "fork.knife"))
    }

    @Test func dinnerWithoutDiningRoomHappensInTheLivingRoom() {
        var config = DemoBackend.config()
        config.rooms.removeAll { $0.name == "Küche" }
        let features = HomeKitLight.Features(hasBrightness: true, hasColor: true, mired: 153...370)
        config.link(goveeID: "demo-4", to: HomeKitLight.bulb(id: "hk", name: "Stehlampe", features: features))
        config.link(goveeID: "demo-5", to: HomeKitLight.bulb(id: "hk2", name: "Nachttisch", features: features))
        let names = HomeScenes.wanted(config: config).map(\.name)
        #expect(names.contains("Wohnzimmer Essenszeit") && !names.contains("Schlafzimmer Essenszeit"))
        #expect(PresetScene.dinner.stage(in: config)?.map(\.name) == ["Wohnzimmer"])
    }

    @Test func dinnerIsUnderstood() {
        let (config, _, _, _) = home()
        let parser = CommandParser(config: config)
        #expect(parser.parse("Essenszeit")?.action == .preset(.dinner))
        #expect(parser.parse("mach Licht zum Abendessen im Esszimmer")?.action == .preset(.dinner))
        #expect(HomeScenes.wanted(config: config, presets: [.dinner]).isEmpty, "Ohne Apple Home keine Szene")
        var withHome = config
        withHome.link(goveeID: "ess-1", to: HomeKitLight.bulb(id: "hk", name: "Esslampe", features: .init(hasBrightness: true, mired: 153...370)))
        withHome.link(goveeID: "demo-4", to: HomeKitLight.bulb(id: "hk2", name: "Stehlampe", features: .init(hasBrightness: true, hasColor: true)))
        let names = HomeScenes.wanted(config: withHome).map(\.name)
        #expect(names.contains("Esszimmer Essenszeit") && !names.contains("Wohnzimmer Essenszeit") && names.contains("Wohnzimmer Filmabend"))
    }
}

/// Automationen bei der Home-Zentrale: was sie schalten sollen.
struct HomeAutomationsTests {
    let color = HomeKitLight.Features(hasBrightness: true, hasColor: true, mired: 153...370)

    private func home() -> HomeConfig {
        var config = DemoBackend.config()
        config.isDemo = false
        let hall = Room(name: "Flur", symbol: "door.left.hand.closed")
        config.rooms.append(hall)
        config.link(goveeID: "demo-4", to: HomeKitLight.bulb(id: "hk-floor", name: "Stehlampe", features: color))
        config.add(light: HomeKitLight.bulb(id: "hk-hall", name: "Flurlicht", features: .init(hasBrightness: true, mired: 153...370)), to: hall.id)
        config.add(plug: .plug(id: "p", name: "Kaffee"), to: nil)
        return config
    }

    @Test func automationsKnowTheirRoomsAndLamps() throws {
        let config = home()
        #expect(HomeAutomations.livingRoom(config: config)?.name == "Wohnzimmer")
        let tv = try #require(HomeAutomations.tvSteps(config: config))
        #expect(tv.map(\.bulb.id) == ["demo-4", "homekit:hk-hall"] && tv[0].commands.contains(.power(true)) && tv[1].commands == [.power(false)], "Filmabend im Wohnzimmer, der Flur geht aus")
        #expect(HomeAutomations.hallRoom(config: config)?.name == "Flur")
        let hall = try #require(HomeAutomations.hallSteps(config: config))
        #expect(hall.map(\.bulb.id) == ["homekit:hk-hall"] && hall[0].commands == [.power(true), .kelvin(2703), .brightness(60)], "Warmweiß im Bereich der Lampe")
        let leave = HomeAutomations.leaveSteps(config: config)
        #expect(Set(leave.map(\.bulb.id)) == ["demo-4", "homekit:hk-hall"], "Nur Apple Home, Steckdosen ohne „mit dem Raum schalten“ bleiben")
        #expect(leave.allSatisfy { $0.commands == [.power(false)] })

        var settings = HomeAutomations.Settings()
        #expect(HomeAutomations.names.allSatisfy { HomeAutomations.signature(of: $0, settings: settings, config: config) == nil }, "Aus heißt: nichts hinterlegen")
        settings.leaveOff = true
        settings.arriveHall = true
        settings.tvFilm = true
        #expect(HomeAutomations.signature(of: HomeAutomations.tvName, settings: settings, config: config) == nil, "Ohne Fernseher keine Automation")
        settings.tv = HomeKitLink(service: "tv", name: "Fernseher")
        #expect(HomeAutomations.signature(of: HomeAutomations.tvName, settings: settings, config: config)?.hasPrefix("tv|Fernseher|demo-4=") == true)
        #expect(HomeAutomations.signature(of: HomeAutomations.leaveName, settings: settings, config: config) != nil)
        #expect(HomeAutomations.signature(of: HomeAutomations.arriveName, settings: settings, config: config) != nil)

        var plain = DemoBackend.config()
        plain.add(light: HomeKitLight.bulb(id: "x", name: "Lampe", features: color), to: plain.rooms[1].id)
        #expect(HomeAutomations.tvSteps(config: plain) == nil && HomeAutomations.hallSteps(config: plain) == nil, "Kein Wohnbereich mit Apple Home, kein Flur")
        #expect(HomeAutomations.signature(of: HomeAutomations.arriveName, settings: settings, config: plain) == nil)
    }

    /// Wohn- und Esszimmer sind oft ein Raum: Beim Film gehen das Licht über dem Tisch und der Flur aus, Schlafzimmer und
    /// Büro bleiben unberührt.
    @Test func tvFilmTurnsOffDiningRoomAndHallOnly() throws {
        var config = home()
        let dining = Room(name: "Esszimmer", symbol: "fork.knife")
        let office = Room(name: "Büro", symbol: "desktopcomputer")
        config.rooms.append(contentsOf: [dining, office])
        config.add(light: HomeKitLight.bulb(id: "hk-table", name: "Esstisch", features: color), to: dining.id)
        config.add(light: HomeKitLight.bulb(id: "hk-table-2", name: "Esstisch 2", features: color), to: dining.id)
        config.add(light: HomeKitLight.bulb(id: "hk-desk", name: "Schreibtisch", features: color), to: office.id)
        let steps = try #require(HomeAutomations.tvSteps(config: config))
        #expect(Set(steps.map(\.bulb.id)) == ["demo-4", "homekit:hk-hall", "homekit:hk-table", "homekit:hk-table-2"], "Büro bleibt, wie es ist")
        #expect(steps.filter { $0.bulb.id != "demo-4" }.allSatisfy { $0.commands == [.power(false)] }, "Essbereich und Flur aus, mehr nicht")
        var settings = HomeAutomations.Settings()
        settings.tvFilm = true
        settings.tv = HomeKitLink(service: "tv", name: "Fernseher")
        let before = HomeAutomations.signature(of: HomeAutomations.tvName, settings: settings, config: home())
        #expect(HomeAutomations.signature(of: HomeAutomations.tvName, settings: settings, config: config) != before, "Ein neuer Essbereich schreibt die Automation neu")
    }

    /// Fernseher aus: Nachts glimmen nur Deckenlampe und Flur, tagsüber geht alles im Wohn- und Essbereich und im Flur aus.
    @Test func tvOffGlowsCeilingAndHallAtNightAndDarkensByDay() throws {
        var config = home()
        let dining = Room(name: "Esszimmer", symbol: "fork.knife")
        config.rooms.append(dining)
        config.add(light: HomeKitLight.bulb(id: "hk-table", name: "Esstisch", features: color), to: dining.id)
        let living = try #require(HomeAutomations.livingRoom(config: config))
        config.add(light: HomeKitLight.bulb(id: "hk-ceiling", name: "Deckenlampe", features: .init(hasBrightness: true, mired: 153...370)), to: living.id)

        let night = try #require(HomeAutomations.tvOffNightSteps(config: config))
        let byBulb = Dictionary(uniqueKeysWithValues: night.map { ($0.bulb.id, $0.commands) })
        #expect(Set(byBulb.keys) == ["demo-4", "homekit:hk-ceiling", "homekit:hk-hall", "homekit:hk-table"])
        #expect(byBulb["homekit:hk-ceiling"] == [.power(true), .kelvin(2703), .brightness(15)], "Decke glimmt warm")
        #expect(byBulb["homekit:hk-hall"] == [.power(true), .kelvin(2703), .brightness(15)], "Flur glimmt warm")
        #expect(byBulb["demo-4"] == [.power(false)] && byBulb["homekit:hk-table"] == [.power(false)], "Stehlampe und Tisch aus")

        let evening = try #require(HomeAutomations.tvOffEveningSteps(config: config))
        let eveningByBulb = Dictionary(uniqueKeysWithValues: evening.map { ($0.bulb.id, $0.commands) })
        #expect(Set(eveningByBulb.keys) == Set(byBulb.keys))
        let ceiling = try #require(eveningByBulb["homekit:hk-ceiling"])
        #expect(ceiling.contains(.power(true)) && ceiling.contains { if case .brightness(let value) = $0 { value > 15 } else { false } }, "Decke normal hell, wie im Alltag")
        #expect(eveningByBulb.filter { $0.key != "homekit:hk-ceiling" }.values.allSatisfy { $0 == [.power(false)] }, "Abends nur die Decke, Flur und Tisch aus")

        let day = try #require(HomeAutomations.tvOffDaySteps(config: config))
        #expect(Set(day.map(\.bulb.id)) == Set(byBulb.keys) && day.allSatisfy { $0.commands == [.power(false)] }, "Am Tag alles aus")

        var settings = HomeAutomations.Settings(tv: HomeKitLink(service: "tv", name: "Fernseher"), tvOff: true)
        #expect(HomeAutomations.signature(of: HomeAutomations.tvOffNightName, settings: settings, config: config)?.hasPrefix("tv|Fernseher|") == true)
        #expect(HomeAutomations.signature(of: HomeAutomations.tvName, settings: settings, config: config) == nil, "Filmabend bleibt aus")
        settings.tvOff = false
        #expect(HomeAutomations.signature(of: HomeAutomations.tvOffDayName, settings: settings, config: config) == nil)
        #expect(HomeAutomations.window(of: HomeAutomations.tvOffEveningName)?.label == "Sonnenuntergang bis 22:00")
        #expect(HomeAutomations.window(of: HomeAutomations.tvOffNightName)?.label == "22:00 bis 06:00")
        #expect(HomeAutomations.window(of: HomeAutomations.tvOffDayName)?.label == "06:00 bis Sonnenuntergang")
        #expect(HomeAutomations.window(of: HomeAutomations.tvName) == nil)
        #expect(HomeAutomations.signature(of: HomeAutomations.tvOffEveningName, settings: settings, config: config) == nil, "Aus heißt aus")
    }

    /// Einstellungen von gestern kennen neue Schalter nicht; die alten Werte bleiben trotzdem erhalten.
    @Test func olderSettingsKeepTheirValues() throws {
        let old = Data(#"{"tvFilm":true,"tv":{"service":"tv","name":"LG"},"leaveOff":true,"arriveHall":false}"#.utf8)
        let settings = try JSONDecoder().decode(HomeAutomations.Settings.self, from: old)
        #expect(settings.tvFilm && settings.leaveOff && !settings.arriveHall && !settings.tvOff && settings.tv?.name == "LG")
    }

    @Test func settingsSurviveARestart() throws {
        let defaults = try #require(UserDefaults(suiteName: "lumi-tests-\(UUID().uuidString)"))
        var settings = HomeAutomations.Settings(tvFilm: true, tv: HomeKitLink(service: "tv", name: "LG"), leaveOff: true)
        settings.save(to: defaults)
        #expect(HomeAutomations.Settings.load(from: defaults) == settings && settings.isAnyOn)
        #expect(!HomeAutomations.Settings().isAnyOn)
    }
}
