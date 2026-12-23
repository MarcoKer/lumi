import Foundation
import Testing
@testable import Lumi

/// Lampen aus Apple Home: Abbildung der Befehle, Lesen des Zustands und ihr Platz in der Einrichtung.
struct HomeKitLightTests {
    /// Eine Govee H14C1 per Matter: Helligkeit, Farbe, Weißton 2700 bis 6500 K (Mired 153 bis 370).
    let color = HomeKitLight.Features(hasBrightness: true, hasColor: true, mired: 153...370)
    let white = HomeKitLight.Features(hasBrightness: true, hasColor: false, mired: 153...370)
    let plain = HomeKitLight.Features(hasBrightness: true)

    private func light(_ features: HomeKitLight.Features? = nil, name: String = "Esszimmer 1") -> Bulb {
        HomeKitLight.bulb(id: "ABC", name: name, features: features ?? color)
    }

    @Test func bulbTakesItsAbilitiesFromAppleHome() {
        let bulb = light()
        #expect(bulb.id == "homekit:ABC" && bulb.isHomeKit && bulb.isHomeKitLight && !bulb.isPlug)
        #expect(bulb.supportsBrightness && bulb.supportsColor && bulb.supportsKelvin)
        #expect(bulb.kelvinMin == 2703 && bulb.kelvinMax == 6536)
        #expect(bulb.clampKelvin(2000) == 2703 && bulb.clampKelvin(9000) == 6536)
        let dimmer = light(plain)
        #expect(dimmer.supportsBrightness && !dimmer.supportsColor && !dimmer.supportsKelvin)
        #expect(HomeKitLight.bulb(id: "X", name: "Schalter", features: .init()).supportsBrightness == false)

        let plug = Bulb.plug(id: "P", name: "Kaffee")
        #expect(plug.isHomeKit && plug.isPlug && !plug.isHomeKitLight, "Steckdosen bleiben Steckdosen")
        #expect(plug.homeKitID == "P" && light().homeKitID == "ABC")
    }

    @Test func commandsBecomeHomeKitWrites() {
        #expect(HomeKitLight.writes(for: .power(true), features: color) == [.power(true)])
        #expect(HomeKitLight.writes(for: .brightness(40), features: color) == [.brightness(40)])
        #expect(HomeKitLight.writes(for: .brightness(0), features: color) == [.brightness(1)], "Null wäre aus")
        #expect(HomeKitLight.writes(for: .brightness(140), features: color) == [.brightness(100)])
        #expect(HomeKitLight.writes(for: .rgb(0xFF0000), features: color) == [.hue(0), .saturation(100)], "Erst der Farbton, dann die Sättigung")
        #expect(HomeKitLight.writes(for: .rgb(0x00FF00), features: color) == [.hue(120), .saturation(100)])
        #expect(HomeKitLight.writes(for: .rgb(0x8080FF), features: color) == [.hue(240), .saturation(50)])
        #expect(HomeKitLight.writes(for: .kelvin(2700), features: color) == [.mired(370)])
        #expect(HomeKitLight.writes(for: .kelvin(4000), features: color) == [.mired(250)])
        #expect(HomeKitLight.writes(for: .kelvin(2000), features: color) == [.mired(370)], "Bleibt im Bereich der Lampe")
        #expect(HomeKitLight.writes(for: .kelvin(9000), features: color) == [.mired(153)])
        #expect(HomeKitLight.writes(for: .rgb(0xFF0000), features: white).isEmpty, "Weißbirnen bekommen keine Farbe")
        #expect(HomeKitLight.writes(for: .kelvin(3000), features: plain).isEmpty)
        #expect(HomeKitLight.writes(for: .brightness(50), features: .init()).isEmpty, "Ein Schalter kennt nur an und aus")
        let effect = LightEffect(name: "Sunrise", paramID: 1, id: 2)
        #expect(HomeKitLight.writes(for: .effect(effect), features: color).isEmpty)
        #expect(HomeKitLight.writes(for: .segments([0, 1], rgb: 0xFF0000), features: color).isEmpty)
    }

    @Test func miredAndKelvinRoundTrip() {
        #expect(HomeKitLight.kelvin(mired: 370) == 2703 && HomeKitLight.mired(kelvin: 2703) == 370)
        #expect(HomeKitLight.kelvin(mired: 0) == 1_000_000, "Keine Division durch null")
    }

    @Test func stateTellsWhiteFromColor() {
        var values = HomeKitLight.Values(isOn: true, brightness: 60, hue: 0, saturation: 0, mired: 370)
        var state = HomeKitLight.state(from: values, features: color)
        #expect(state.isOn == true && state.brightness == 60 && state.kelvin == 2703 && state.rgb == nil && state.isOnline == true)

        values.hue = 240
        values.saturation = 100
        state = HomeKitLight.state(from: values, features: color)
        #expect(state.rgb == 0x0000FF && state.kelvin == nil, "Volle Sättigung heißt bunt")

        values.saturation = 5
        #expect(HomeKitLight.state(from: values, features: color).kelvin == 2703, "Fast keine Sättigung heißt weiß")

        // Zuletzt weiß mit demselben Weißton: Die Farbe im Speicher ist nur ein alter Rest.
        values.saturation = 100
        let wasWhite = BulbState(isOn: true, kelvin: 2700)
        #expect(HomeKitLight.state(from: values, features: color, previous: wasWhite).kelvin == 2703)
        let wasOtherWhite = BulbState(isOn: true, kelvin: 4000)
        #expect(HomeKitLight.state(from: values, features: color, previous: wasOtherWhite).rgb == 0x0000FF)

        // Was sich gerade geändert hat, entscheidet.
        #expect(HomeKitLight.state(from: values, features: color, changed: .mired(300)).kelvin == 2703)
        #expect(HomeKitLight.state(from: values, features: color, previous: wasWhite, changed: .hue(240)).rgb == 0x0000FF)
        values.saturation = 0
        #expect(HomeKitLight.state(from: values, features: color, changed: .saturation(0)).kelvin == 2703)
    }

    @Test func stateRespectsWhatTheLampCanDo() {
        let values = HomeKitLight.Values(isOn: false, brightness: 0, hue: 120, saturation: 100, mired: 250)
        let whiteOnly = HomeKitLight.state(from: values, features: white)
        #expect(whiteOnly.kelvin == 4000 && whiteOnly.rgb == nil && whiteOnly.brightness == 1)
        let colorOnly = HomeKitLight.state(from: values, features: .init(hasBrightness: true, hasColor: true))
        #expect(colorOnly.rgb == 0x00FF00 && colorOnly.kelvin == nil)
        let plug = HomeKitLight.state(from: values, features: .init())
        #expect(plug.isOn == false && plug.brightness == nil && plug.rgb == nil && plug.kelvin == nil)
        var unreachable = values
        unreachable.isReachable = false
        #expect(HomeKitLight.state(from: unreachable, features: color).isOnline == false)
    }

    // MARK: In der Einrichtung

    private func home() -> (HomeConfig, Bulb) {
        var config = DemoBackend.config()
        config.isDemo = false
        let bulb = light()
        config.add(light: bulb, to: config.rooms[0].id)
        return (config, bulb)
    }

    @Test func homeLightIsALampLikeAnyOther() throws {
        let (config, bulb) = home()
        let living = room("Wohnzimmer", in: config)
        #expect(config.lights.contains(bulb) && config.homeKitLights == [bulb] && config.plugs.isEmpty && config.goveeBulbs == DemoBackend.bulbs)
        let lamp = try #require(config.lamps.first { $0.bulbIDs == [bulb.id] })
        #expect(lamp.joinsRoom == nil && lamp.roomID == config.rooms[0].id && config.isHomeKit(lamp) && !config.isPlug(lamp))
        #expect(config.lamps(for: living).contains(lamp), "Schaltet mit dem Raum")
        #expect(config.lights(for: living).contains(bulb) && config.needsApp(for: living) && !config.needsApp(for: room("Küche", in: config)))

        let on = try LightPlanner.plan(.on, target: living, config: config, states: [:])
        #expect(on.steps.contains { $0.bulb == bulb && $0.commands == [.power(true)] })
        let states = [bulb.id: BulbState(isOn: true, brightness: 50, kelvin: 3000)]
        let red = try LightPlanner.plan(.color(.rot), target: living, config: config, states: states)
        #expect(red.steps.first { $0.bulb == bulb }?.commands == [.rgb(0xFF0000)])
        let warmer = try LightPlanner.plan(.warmer, target: .lamp(lamp.id), config: config, states: states)
        #expect(warmer.steps.first?.commands == [.kelvin(2703)], "Bleibt im Bereich der Lampe")
        let scene = try LightPlanner.plan(.preset(.film), target: living, config: config, states: [:])
        #expect(scene.steps.contains { $0.bulb == bulb && $0.commands.count == 3 })
    }

    @Test func fadesSkipAppleHome() {
        let (config, bulb) = home()
        let living = room("Wohnzimmer", in: config)
        #expect(!config.backgroundLights(for: living).contains(bulb) && config.backgroundLights(for: living).count == 4)
        #expect(!config.lightGroups(for: living).flatMap { $0 }.contains(bulb))
        var onlyHome = config
        onlyHome.lamps.removeAll { $0.roomID == config.rooms[0].id && !$0.bulbIDs.contains(bulb.id) }
        #expect(onlyHome.backgroundLights(for: living).isEmpty && !onlyHome.lights(for: living).isEmpty)
        #expect(Fade.sunrise(for: onlyHome.lightGroups(for: living), duration: 60).isEmpty)
    }

    @Test func goveeListKeepsHomeLightAndRemovalWorks() {
        let (start, bulb) = home()
        var config = start
        config.merge(bulbs: Array(DemoBackend.bulbs.dropLast()))
        #expect(config.homeKitLights == [bulb] && config.lamps.contains { $0.bulbIDs == [bulb.id] })
        config.add(light: bulb, to: nil)
        #expect(config.homeKitLights.count == 1, "Zweimal hinzufügen legt nichts doppelt an")
        config.removeHomeKit(config.lamps.first { $0.bulbIDs == [bulb.id] }!)
        #expect(config.homeKitLights.isEmpty && !config.lamps.contains { $0.bulbIDs.contains(bulb.id) })
    }

    @Test func widgetKeepsHomeLightsButWatchDropsThem() {
        let (start, bulb) = home()
        var config = start
        config.add(plug: .plug(id: "P", name: "Kaffee"), to: nil)
        let widget = config.withoutPlugs()
        #expect(widget.plugs.isEmpty && widget.homeKitLights == [bulb])
        let watch = config.withoutHomeKit()
        #expect(watch.homeKitBulbs.isEmpty && watch.bulbs == DemoBackend.bulbs && watch.lamps.count == DemoBackend.config().lamps.count)
    }

    @Test func twinsAreFoundAndHidden() throws {
        var config = DemoBackend.config()
        config.isDemo = false
        config.bulbs.append(Bulb(id: "govee-1", sku: "H14C1", name: "Esszimmer 1"))
        config.bulbs.append(Bulb(id: "govee-2", sku: "H14C0", name: "Flur"))
        config.merge(bulbs: config.bulbs)
        #expect(config.twin(named: "esszimmer 1 ")?.id == "govee-1", "Gleicher Name, Groß- und Kleinschreibung egal")
        #expect(config.twin(named: "Flurlicht", model: "H14C0")?.id == "govee-2", "Einziges Gerät dieses Modells")
        #expect(config.twin(named: "Stehlampe", model: "H14C1")?.id == "demo-4", "Der Name zählt mehr als das Modell")
        #expect(config.twin(named: "Nirgends", model: "DEMO") == nil, "Mehrere Birnen desselben Modells: nicht eindeutig")
        #expect(config.twin(named: "Nirgends") == nil)

        let twin = try #require(config.twin(named: "Esszimmer 1"))
        let before = config.lamps.count
        config.hide(bulbIDs: [twin.id])
        #expect(config.hiddenBulbs == [twin] && !config.bulbs.contains(twin) && config.lamps.count == before - 1)
        config.merge(bulbs: DemoBackend.bulbs + [twin])
        #expect(!config.bulbs.contains(twin), "Die Govee-Liste holt sie nicht zurück")
        config.hide(bulbIDs: [twin.id, "homekit:X"])
        #expect(config.hiddenBulbs == [twin], "Nicht doppelt, und nichts aus Apple Home")

        config.unhide(twin)
        #expect(config.hiddenBulbs.isEmpty && config.bulbs.contains(twin) && config.lamps.contains { $0.bulbIDs == [twin.id] })

        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(HomeConfig.self, from: data) == config)
        let old = try JSONDecoder().decode(HomeConfig.self, from: Data(#"{"bulbs":[],"lamps":[],"rooms":[]}"#.utf8))
        #expect(old.hiddenBulbs.isEmpty)
    }

    @Test func widgetBackendLeavesAppleHomeToTheApp() async throws {
        let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let (start, bulb) = home()
        var config = start
        config.isDemo = true
        store.save(config)
        let living = room("Wohnzimmer", in: config)
        // Die Beispiel-Lampen stehen für die App: Sie erreicht Apple Home.
        let app = LightController(store: store, backend: DemoBackend(store: store))
        try await app.run(.on, on: living)
        #expect(store.loadStates()[bulb.id]?.isOn == true)

        struct WidgetBackend: LightBackend {
            func bulbs() async throws -> [Bulb] { [] }
            func state(of bulb: Bulb) async throws -> BulbState { BulbState(isOn: true) }
            func effects(of bulb: Bulb) async throws -> [LightEffect] { [] }
            func send(_ command: BulbCommand, to bulb: Bulb) async throws {
                if bulb.isHomeKit { throw LightError.server("Apple Home gibt es hier nicht") }
            }
        }
        let widget = LightController(store: store, backend: WidgetBackend())
        try await widget.run(.off, on: living)
        #expect(store.loadStates()["demo-1"]?.isOn == false && store.loadStates()[bulb.id]?.isOn == true, "Nur Govee schaltet, Apple Home bleibt")
        let states = try await widget.refreshStates(of: [bulb, DemoBackend.bulbs[0]])
        #expect(states[bulb.id]?.isOn == true && states["demo-1"]?.isOn == true, "Apple Home wird gar nicht erst gefragt")

        var onlyHome = config
        onlyHome.lamps.removeAll { $0.roomID == config.rooms[0].id && !$0.bulbIDs.contains(bulb.id) }
        store.save(onlyHome)
        await #expect(throws: LightError.homeKitNeedsApp) { try await widget.run(.on, on: living) }
    }
}
