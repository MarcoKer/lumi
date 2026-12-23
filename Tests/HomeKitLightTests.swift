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
        #expect(HomeKitLight.bulb(id: "X", name: "Esszimmer", features: color, model: "H14C1").model == "H14C1" && bulb.model == nil)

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

    @Test func bogusMiredRangesFallBackToApplesDefault() {
        #expect(HomeKitLight.miredRange(min: 153, max: 370) == 153...370)
        #expect(HomeKitLight.miredRange(min: 1, max: 65535) == HomeKitLight.defaultMired, "Govees H6076 meldet den ganzen Zahlenraum")
        #expect(HomeKitLight.miredRange(min: nil, max: nil) == HomeKitLight.defaultMired)
        #expect(HomeKitLight.miredRange(min: 400, max: 200) == HomeKitLight.defaultMired)
        let features = HomeKitLight.Features(hasBrightness: true, hasColor: true, mired: HomeKitLight.miredRange(min: 1, max: 65535))
        #expect(HomeKitLight.validMired(50, features: features) == nil, "50 Mired bleibt der Platzhalter für bunt")
    }

    @Test func miredAndKelvinRoundTrip() {
        #expect(HomeKitLight.kelvin(mired: 370) == 2703 && HomeKitLight.mired(kelvin: 2703) == 370)
        #expect(HomeKitLight.kelvin(mired: 0) == 1_000_000, "Keine Division durch null")
    }

    @Test func stateTellsWhiteFromColor() {
        var values = HomeKitLight.Values(isOn: true, brightness: 60, hue: 0, saturation: 0, mired: 370)
        var state = HomeKitLight.state(from: values, features: color)
        #expect(state.isOn == true && state.brightness == 60 && state.kelvin == 2703 && state.rgb == nil && state.isOnline == true)

        // Die H14C1 lässt Farbton und Sättigung stehen, wenn sie weiß leuchtet: Der gültige Weißton zählt.
        values.hue = 240
        values.saturation = 100
        #expect(HomeKitLight.state(from: values, features: color).kelvin == 2703)
        #expect(HomeKitLight.state(from: values, features: color, changed: .brightness(60)).kelvin == 2703)
        #expect(HomeKitLight.state(from: values, features: color, changed: .mired(370)).kelvin == 2703)

        // Im Farbmodus meldet sie einen Weißton außerhalb ihres Bereichs, dann gilt die Farbe.
        values.mired = 50
        state = HomeKitLight.state(from: values, features: color)
        #expect(state.rgb == 0x0000FF && state.kelvin == nil)
        #expect(HomeKitLight.state(from: values, features: color, changed: .mired(50)).rgb == 0x0000FF)
        #expect(HomeKitLight.validMired(50, features: color) == nil && HomeKitLight.validMired(370, features: color) == 370)
        #expect(HomeKitLight.validMired(450, features: .init(hasColor: true)) == 450, "Ohne Bereich gilt Apples Vorgabe")

        // Ein frisch geänderter Farbton heißt bunt, auch wenn der alte Weißton noch dasteht.
        values.mired = 370
        #expect(HomeKitLight.state(from: values, features: color, changed: .hue(240)).rgb == 0x0000FF)
        #expect(HomeKitLight.state(from: values, features: color, changed: .saturation(100)).rgb == 0x0000FF)
        values.saturation = 5
        #expect(HomeKitLight.state(from: values, features: color, changed: .saturation(5)).kelvin == 2703, "Fast keine Sättigung heißt weiß")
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
        func home(_ name: String, model: String? = nil, id: String = "a") -> Bulb { HomeKitLight.bulb(id: id, name: name, features: color, model: model) }
        #expect(config.twins(of: home("esszimmer 1 ")).map(\.id) == ["govee-1"], "Gleicher Name, Groß- und Kleinschreibung egal")
        #expect(config.twins(of: home("Flurlicht", model: "H14C0")).map(\.id) == ["govee-2"], "Einziges Gerät dieses Modells")
        #expect(config.twins(of: home("Stehlampe", model: "H14C1")).map(\.id) == ["demo-4"], "Der Name zählt mehr als das Modell")
        #expect(config.twins(of: home("Nirgends", model: "DEMO")).count == 7, "Alle Birnen desselben Modells zur Auswahl")
        #expect(config.twins(of: home("Nirgends")).isEmpty)

        let twin = try #require(config.twins(of: home("Esszimmer 1")).first)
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

    /// Dieselbe Birne bei Govee und in Apple Home: Die Govee-Birne bleibt die Birne und bekommt Apple Home dazu.
    @Test func linkingKeepsGoveeAndAddsAppleHome() throws {
        var config = HomeConfig()
        let living = Room(name: "Wohnzimmer")
        config.rooms = [living]
        config.bulbs = ["Esslampe", "Esszimmerlampe 2"].enumerated().map { Bulb(id: "govee-\($0)", sku: "H14C1", name: $1, segments: nil) }
        config.bulbs.append(Bulb(id: "floor", sku: "H6076", name: "Floor Lampe Fenster", segments: 15))
        config.merge(bulbs: config.bulbs)
        for index in config.lamps.indices { config.lamps[index].roomID = living.id }
        let light = HomeKitLight.bulb(id: "hk-2", name: "Esszimmerlampe 2", features: color, model: "H14C1")
        #expect(config.twins(of: light).map(\.id) == ["govee-1"])

        config.link(goveeID: "govee-1", to: light)
        let linked = try #require(config.bulbs.first { $0.id == "govee-1" })
        #expect(linked.homeKit == HomeKitLink(service: "hk-2", name: "Esszimmerlampe 2") && linked.usesHomeKit && !linked.isHomeKit)
        #expect(linked.homeKitLink?.service == "hk-2" && linked.sku == "H14C1", "Govee-Kennung und Modell bleiben")
        #expect(config.linked(to: light) == linked && config.linkedBulbs == [linked] && config.appleHomeBulbs == [linked])
        #expect(config.goveeOnlyBulbs.map(\.id) == ["govee-0", "floor"] && config.goveeBulbs.count == 3 && config.homeKitBulbs.isEmpty)
        #expect(config.twins(of: light).isEmpty, "Verknüpfte stehen nicht mehr zur Wahl")
        #expect(config.lamps.count == 3, "Keine neue Leuchte")

        // Govee weiß nichts davon, die Verknüpfung überlebt die Geräteliste.
        config.merge(bulbs: config.bulbs.map { var bulb = $0; bulb.homeKit = nil; return bulb })
        #expect(config.bulbs.first { $0.id == "govee-1" }?.homeKit?.service == "hk-2")

        // Aufwachlicht, Widget und Uhr laufen weiter über Govee, Apple Home liefert Zustand und Steuerung.
        let room = LightTarget.room(living.id)
        #expect(config.backgroundLights(for: room).map(\.id) == ["govee-0", "govee-1", "floor"])
        #expect(!config.needsApp(for: room) && config.withoutHomeKit() == config)
        #expect(config.lightGroups(for: room).flatMap { $0 }.contains { $0.id == "govee-1" })

        // War die Lampe aus Apple Home schon für sich da, verschwindet sie beim Verknüpfen.
        let other = HomeKitLight.bulb(id: "hk-0", name: "Esslampe", features: color, model: "H14C1")
        config.add(light: other, to: nil)
        #expect(config.homeKitLights.count == 1)
        config.link(goveeID: "govee-0", to: other)
        #expect(config.homeKitLights.isEmpty && config.bulbs.first { $0.id == "govee-0" }?.homeKit?.service == "hk-0" && config.lamps.count == 3)

        // Dieselbe Lampe aus Apple Home kann nur zu einer Govee-Birne gehören.
        config.link(goveeID: "floor", to: other)
        #expect(config.bulbs.first { $0.id == "govee-0" }?.homeKit == nil && config.bulbs.first { $0.id == "floor" }?.homeKit?.service == "hk-0")
        config.unlink(goveeID: "floor")
        #expect(config.linkedBulbs.map(\.id) == ["govee-1"])
        config.link(goveeID: "hk-x", to: other)
        #expect(config.linkedBulbs.map(\.id) == ["govee-1"], "Nur Govee-Birnen lassen sich verknüpfen")

        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(HomeConfig.self, from: data) == config)
    }

    @Test func appleHomeHandlesOnlyWhatItKnows() {
        #expect(HomeKitLight.handles(.power(true)) && HomeKitLight.handles(.brightness(3)) && HomeKitLight.handles(.rgb(1)) && HomeKitLight.handles(.kelvin(2700)))
        #expect(!HomeKitLight.handles(.segments([0], rgb: 1)) && !HomeKitLight.handles(.effect(LightEffect(name: "x", paramID: 1, id: 1))))
        let plug = Bulb.plug(id: "P", name: "Kaffee")
        #expect(plug.homeKitLink == HomeKitLink(service: "P", name: "Kaffee") && plug.usesHomeKit, "Alte Steckdosen ohne Verknüpfungsfeld")
        #expect(Bulb(id: "g", sku: "H6008", name: "Kugel").homeKitLink == nil)
    }

    /// Marco hat die Birnen in der Home-App von „Govee Smart Bulb“ in „Esszimmerlampe 2“ umbenannt.
    @Test func renamingInAppleHomeFollowsIntoLumi() {
        var config = HomeConfig()
        let first = HomeKitLight.bulb(id: "a", name: "Govee Smart Bulb", features: color)
        let second = HomeKitLight.bulb(id: "b", name: "Govee Smart Bulb", features: color)
        config.add(light: first, to: nil)
        config.add(light: second, to: nil)
        config.rename(lampID: config.lamps[0].id, to: "Über dem Tisch")
        config.renameHomeKit(bulbID: first.id, to: "Esszimmerlampe")
        config.renameHomeKit(bulbID: second.id, to: " Esszimmerlampe 2 ")
        #expect(config.bulbs.map(\.name) == ["Esszimmerlampe", "Esszimmerlampe 2"])
        #expect(config.lamps.map(\.name) == ["Über dem Tisch", "Esszimmerlampe 2"], "Selbst benannt bleibt, durchgezählt zieht mit")
        config.renameHomeKit(bulbID: "demo-1", to: "Egal")
        config.renameHomeKit(bulbID: second.id, to: "   ")
        #expect(config.bulbs.map(\.name) == ["Esszimmerlampe", "Esszimmerlampe 2"], "Nur Apple Home, keine leeren Namen")

        // Bei einer verknüpften Govee-Birne wandert nur der Name in Apple Home mit.
        config.bulbs.append(Bulb(id: "govee", sku: "H14C1", name: "Esslampe"))
        config.merge(bulbs: config.bulbs)
        config.link(goveeID: "govee", to: HomeKitLight.bulb(id: "hk", name: "Govee Smart Bulb", features: color))
        config.renameHomeKit(bulbID: "govee", to: "Esszimmerlampe 3")
        let linked = config.bulbs.first { $0.id == "govee" }
        #expect(linked?.name == "Esslampe" && linked?.homeKit?.name == "Esszimmerlampe 3" && config.lamps.last?.name == "Esslampe")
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
