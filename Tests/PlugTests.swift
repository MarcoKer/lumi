import Foundation
import Testing
@testable import Lumi

struct PlugTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    let plug = Bulb.plug(id: "ABC", name: "Weihnachtsbaum")

    private func makeHome(joins: Bool? = nil) -> HomeConfig {
        var config = DemoBackend.config()
        config.add(plug: plug, to: config.rooms[0].id)
        if let joins { config.lamps[config.lamps.count - 1].joinsRoom = joins }
        return config
    }

    private var tree: (HomeConfig) -> LightTarget { { .lamp($0.lamps.last!.id) } }

    private func bulbIDs(_ action: LightAction, _ target: LightTarget, _ config: HomeConfig, on: Set<String> = []) throws -> Set<String> {
        let states = Dictionary(uniqueKeysWithValues: on.map { ($0, BulbState(isOn: true)) })
        return Set(try LightPlanner.plan(action, target: target, config: config, states: states).steps.map(\.bulb.id))
    }

    @Test func roomAndEverythingOffLeavePlugAloneByDefault() throws {
        let config = makeHome(), living = room("Wohnzimmer", in: config)
        #expect(try !bulbIDs(.off, living, config).contains(plug.id))
        #expect(try !bulbIDs(.off, .all, config).contains(plug.id))
        #expect(try bulbIDs(.on, tree(config), config) == [plug.id])
        #expect(!LightSummary(lamps: config.lamps(for: living), states: [plug.id: BulbState(isOn: true)]).isOn)
    }

    @Test func joinedPlugSwitchesWithRoomButIsNeverDimmed() throws {
        let config = makeHome(joins: true), living = room("Wohnzimmer", in: config)
        #expect(try bulbIDs(.off, living, config).contains(plug.id))
        #expect(try bulbIDs(.off, .all, config).contains(plug.id))
        for action in [LightAction.brightness(40), .color(.rot), .preset(.film)] {
            #expect(try !bulbIDs(action, living, config, on: [plug.id]).contains(plug.id))
        }
        #expect(try LightPlanner.plan(.brighter, target: tree(config), config: config, states: [:]).steps.isEmpty)
    }

    @Test func heartTimerAndWakeUpSkipPlugs() async throws {
        let config = makeHome(joins: true)
        #expect(!config.lights(for: .all).contains(plug) && config.lamps(for: .all).contains { $0.bulbIDs == [plug.id] })
        store.save(config)
        let controller = LightController(store: store, backend: DemoBackend(store: store))
        try await controller.sendHeart(to: room("Wohnzimmer", in: config), beat: .milliseconds(2))
        #expect(store.loadStates()[plug.id] == nil)
    }

    @Test func goveeListKeepsPlugAndItCanBeRemoved() {
        var config = makeHome()
        config.merge(bulbs: Array(DemoBackend.bulbs.dropLast()))
        #expect(config.plugs == [plug] && config.lamps.contains { $0.name == "Weihnachtsbaum" })
        config.add(plug: plug, to: nil)
        #expect(config.plugs.count == 1, "Zweimal hinzufügen legt nichts doppelt an")
        config.removeHomeKit(config.lamps.first { $0.name == "Weihnachtsbaum" }!)
        #expect(config.plugs.isEmpty && !config.lamps.contains { $0.name == "Weihnachtsbaum" })
    }

    @Test func widgetAndWatchSeeOnlyLamps() {
        let config = makeHome(joins: true).withoutPlugs()
        #expect(config.plugs.isEmpty && config.bulbs == DemoBackend.bulbs)
        #expect(config.lamps == DemoBackend.config().lamps.map { lamp in config.lamps.first { $0.name == lamp.name } ?? lamp })
        #expect(config.lamps.count == DemoBackend.config().lamps.count)
    }

    @Test func roomWithOnlyAPlugStillSwitches() throws {
        var config = makeHome()
        let hall = Room(name: "Flur")
        config.rooms.append(hall)
        config.lamps[config.lamps.count - 1].roomID = hall.id
        #expect(try bulbIDs(.off, .room(hall.id), config) == [plug.id])
    }

    @Test func lampColorWinsOverPlug() {
        let config = makeHome(joins: true)
        let states = [plug.id: BulbState(isOn: true), "demo-4": BulbState(isOn: true, brightness: 50, rgb: 0x0000FF)]
        let summary = LightSummary(lamps: Array(config.lamps.reversed()), states: states)
        #expect(summary.rgb == 0x0000FF && summary.brightness == 50 && summary.lampsOn == 2)
    }
}
