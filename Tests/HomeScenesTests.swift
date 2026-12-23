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
        #expect(scenes.map(\.name) == ["Wohnzimmer Alltag", "Wohnzimmer Gemütlich", "Wohnzimmer Filmabend", "Wohnzimmer Romantisch", "Wohnzimmer Nachtlicht"],
                "Nur das Wohnzimmer hat Lampen aus Apple Home")
        let film = try #require(scenes.first { $0.name == "Wohnzimmer Filmabend" })
        #expect(Set(film.steps.map(\.bulb.id)) == ["demo-1", "homekit:hk-2"], "Nur Birnen, die Apple Home kennt")
        let ceiling = try #require(film.steps.first { $0.bulb.id == "demo-1" })
        #expect(ceiling.commands == [.power(true), .kelvin(2700), .brightness(8)], "Die Deckenlampe bleibt beim Film dunkel und warm")
        #expect(film.steps.allSatisfy { $0.commands.allSatisfy(HomeKitLight.handles) })
    }

    @Test func tuningsAndCustomScenesAreIncluded() throws {
        var config = home()
        let ceiling = try #require(config.lamps.first { $0.name == "Deckenlampe" })
        let before = try #require(HomeScenes.wanted(config: config).first { $0.name == "Wohnzimmer Filmabend" })
        config.tune(ceiling.id, in: .film, to: .off)
        let after = try #require(HomeScenes.wanted(config: config).first { $0.name == "Wohnzimmer Filmabend" })
        #expect(after.steps.first { $0.bulb.id == "demo-1" }?.commands == [.power(false)] && after.signature != before.signature)

        config.scenes = [
            CustomScene(name: " Essenszeit ", bulbs: ["homekit:hk-2": BulbState(isOn: true, brightness: 40, rgb: 0xFF8800), "demo-1": BulbState(isOn: false)]),
            CustomScene(name: "Nur Küche", bulbs: ["demo-7": BulbState(isOn: true, brightness: 50)]),
        ]
        let scenes = HomeScenes.wanted(config: config)
        let dinner = try #require(scenes.first { $0.name == "Essenszeit" })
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
        #expect(HomeScenes.wanted(config: home(), presets: [.film]).map(\.name) == ["Wohnzimmer Filmabend"])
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
