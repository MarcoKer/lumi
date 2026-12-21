import Foundation
import Testing
@testable import Lumi

/// Nachgestellte Lampen, die wie die Cloud verzögert reagieren und alles mitschreiben.
private actor FakeHome: LightBackend {
    private(set) var states: [String: BulbState]
    private(set) var log: [String: [BulbCommand]] = [:]
    private var delay: Duration
    private var offline: Set<String>

    init(states: [String: BulbState], delay: Duration = .milliseconds(5), offline: Set<String> = []) {
        self.states = states
        self.delay = delay
        self.offline = offline
    }

    func bulbs() async throws -> [Bulb] { [] }
    func effects(of bulb: Bulb) async throws -> [LightEffect] { [] }

    func state(of bulb: Bulb) async throws -> BulbState {
        try await Task.sleep(for: delay)
        return states[bulb.id] ?? BulbState()
    }

    func send(_ command: BulbCommand, to bulb: Bulb) async throws {
        // Unterschiedlich lange, damit gleichzeitige Befehle sich überholen würden.
        try await Task.sleep(for: delay * Double.random(in: 0.5...2))
        if offline.contains(bulb.id) { throw LightError.offline([]) }
        command.apply(to: &states[bulb.id, default: BulbState()])
        log[bulb.id, default: []].append(command)
    }
}

struct QueueTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    let config = DemoBackend.config()
    let white = BulbState(isOn: true, brightness: 60, kelvin: 3000)
    static let pink = 0xFF2E6E

    private var living: LightTarget { room("Wohnzimmer", in: config) }
    private var livingIDs: [String] { ["demo-1", "demo-2", "demo-3", "demo-4"] }

    private func setUp(delay: Duration = .milliseconds(5), offline: Set<String> = []) -> (FakeHome, LightController) {
        store.save(config)
        let states = Dictionary(uniqueKeysWithValues: config.bulbs.map { ($0.id, white) })
        store.merge(states: states)
        let home = FakeHome(states: states, delay: delay, offline: offline)
        return (home, LightController(store: store, backend: home))
    }

    private func plan(_ action: LightAction) throws -> LightPlan {
        try LightPlanner.plan(action, target: living, config: config, states: store.loadStates())
    }

    @Test func heartPulsesThreeTimesAndRestoresLight() async throws {
        let (home, controller) = setUp()
        try await controller.sendHeart(to: living, beat: .milliseconds(10))
        let sent = await home.log["demo-1"] ?? []
        #expect(sent.first == .power(true) && sent.contains(.rgb(Self.pink)))
        #expect(sent.filter { $0 == .brightness(12) }.count == 3)
        #expect(sent.suffix(2) == [.kelvin(3000), .brightness(60)])
        #expect(store.loadStates()["demo-1"]?.kelvin == 3000)
    }

    @Test func heartTurnsDarkRoomOffAgain() async throws {
        let (home, controller) = setUp()
        try await controller.execute(plan(.off))
        try await controller.sendHeart(to: living, beat: .milliseconds(5))
        for id in livingIDs {
            let state = await home.states[id]
            #expect(state?.isOn == false && state?.kelvin == 3000 && state?.brightness == 60)
        }
    }

    /// Früher merkte sich das zweite Herz das Rosa des ersten als „altes Licht“.
    @Test func severalHeartsStillRestoreOriginalLight() async throws {
        let (home, controller) = setUp()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<3 {
                group.addTask {
                    try await Task.sleep(for: .milliseconds(40 * index))
                    try await controller.sendHeart(to: living, beat: .milliseconds(15))
                }
            }
            try await group.waitForAll()
        }
        for id in livingIDs {
            let state = await home.states[id]
            #expect(state?.kelvin == 3000 && state?.rgb == nil && state?.brightness == 60 && state?.isOn == true)
        }
    }

    /// Genau die Situation aus dem Alltag: mehrmals Herz, dann das Wohnzimmer aus und an und aus.
    @Test(arguments: 0..<5) func switchingDuringHeartsWins(round: Int) async throws {
        let (home, controller) = setUp()
        let hearts = (0..<3).map { index in
            Task {
                try await Task.sleep(for: .milliseconds(12 * index))
                try await controller.sendHeart(to: living, beat: .milliseconds(15))
            }
        }
        try await Task.sleep(for: .milliseconds(40 + 7 * round))
        for action in [LightAction.off, .on, .off] {
            try await controller.submit(plan(action)).finish()
        }
        for heart in hearts { try await heart.value }
        try await Task.sleep(for: .milliseconds(150))
        for id in livingIDs {
            let state = await home.states[id]
            let last = await home.log[id]?.last
            #expect(last == .power(false), "Nach dem Ausschalten darf nichts mehr kommen")
            #expect(state?.isOn == false && state?.kelvin == 3000 && state?.brightness == 60)
            #expect(store.loadStates()[id]?.isOn == false)
        }
    }

    @Test func commandBeforeHeartStartsCancelsIt() async throws {
        let (home, controller) = setUp(delay: .milliseconds(60))
        let heart = Task { try await controller.sendHeart(to: living, beat: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(20))
        try await controller.execute(plan(.off))
        try await heart.value
        #expect(await home.log["demo-1"] == [.power(false)])
    }

    @Test func fastTappingEndsWithLastTap() async throws {
        let (home, controller) = setUp(delay: .milliseconds(30))
        var deliveries: [LightDelivery] = []
        for index in 0..<9 { deliveries.append(controller.submit(try plan(index % 2 == 0 ? .off : .on))) }
        for delivery in deliveries { try await delivery.finish() }
        for id in livingIDs {
            #expect(await home.states[id]?.isOn == false)
            #expect(await (home.log[id]?.count ?? 0) <= 2, "Überholte Befehle sparen wir uns")
        }
        #expect(store.loadStates()["demo-1"]?.isOn == false)
    }

    @Test func pendingCommandsAreCombined() {
        #expect(LightQueue.merge([.power(true), .rgb(1), .brightness(20)], [.kelvin(3000)])
            == [.power(true), .kelvin(3000), .brightness(20)])
        #expect(LightQueue.merge([.power(true), .brightness(20)], [.power(false)]) == [.brightness(20), .power(false)])
        #expect(LightQueue.merge([.kelvin(2700), .brightness(60)], [.power(true)])
            == [.power(true), .kelvin(2700), .brightness(60)])
    }

    @Test func offlineHeartNamesLampsAndDoesNotHang() async throws {
        let (_, controller) = setUp(offline: ["demo-5", "demo-6"])
        await #expect(throws: LightError.offline(["Nachttisch links", "Nachttisch rechts"])) {
            try await controller.sendHeart(to: room("Schlafzimmer", in: config), beat: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(!controller.queue.isBusy("demo-5"))
    }

    /// Eine Abfrage, die vor dem Tippen losging, darf das Ergebnis nicht zurückdrehen.
    @Test func olderQueryDoesNotOverwriteNewerCommand() async throws {
        let (_, controller) = setUp(delay: .milliseconds(50))
        async let refreshed = controller.refreshStates(of: config.bulbs)
        try await Task.sleep(for: .milliseconds(10))
        try await controller.execute(plan(.off))
        _ = try await refreshed
        #expect(store.loadStates()["demo-1"]?.isOn == false)
    }
}

/// Eine nachgestellte Govee-Lampe im Netz, die auf Wunsch Pakete verliert oder verstummt.
private final class FakeLamp: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fake-lamp")
    private let descriptor: Int32
    private let source: DispatchSourceRead
    private let replyPort: UInt16
    private var state = BulbState(isOn: false, brightness: 40, kelvin: 3000)
    private var isSilent = false
    private var dropEvery = 0
    private var replyDelay = 0.0
    private var received = 0

    init(ports: GoveeLAN.Ports) {
        replyPort = ports.reply
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        var address = Self.address(port: ports.control)
        // Der Port der vorigen Lampe wird erst kurz nach ihrem Test frei.
        var bound: Int32 = -1
        for _ in 0..<100 where bound != 0 {
            bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            if bound != 0 { usleep(10_000) }
        }
        precondition(bound == 0, "Port \(ports.control) belegt")
        self.descriptor = descriptor
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in self?.read() }
        source.resume()
    }

    deinit { source.cancel() }

    var current: BulbState { queue.sync { state } }
    func behave(silent: Bool = false, dropEvery: Int = 0, replyDelay: TimeInterval = 0) {
        queue.sync { isSilent = silent; self.dropEvery = dropEvery; self.replyDelay = replyDelay }
    }

    private static func address(port: UInt16) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        inet_pton(AF_INET, "127.0.0.1", &address.sin_addr)
        return address
    }

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 2048)
        while case let count = recv(descriptor, &buffer, buffer.count, 0), count > 0 {
            received += 1
            if isSilent || (dropEvery > 0 && received % dropEvery != 0) { continue }
            guard let object = try? JSONSerialization.jsonObject(with: Data(buffer[0..<count])) as? [String: Any],
                  let message = object["msg"] as? [String: Any], let data = message["data"] as? [String: Any] else { continue }
            switch message["cmd"] as? String {
            case "turn": state.isOn = data["value"] as? Int == 1
            case "brightness": state.brightness = data["value"] as? Int
            case "colorwc": state.kelvin = data["colorTemInKelvin"] as? Int
            default:
                let status: [String: Any] = [
                    "onOff": state.isOn == true ? 1 : 0, "brightness": state.brightness ?? 0,
                    "color": ["r": 0, "g": 0, "b": 0], "colorTemInKelvin": state.kelvin ?? 0,
                ]
                let reply = try! JSONSerialization.data(withJSONObject: ["msg": ["cmd": "devStatus", "data": status]])
                queue.asyncAfter(deadline: .now() + replyDelay) { [self] in
                    var target = Self.address(port: replyPort)
                    reply.withUnsafeBytes { bytes in
                        withUnsafePointer(to: &target) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                _ = sendto(descriptor, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }
            }
        }
    }
}

@Suite(.serialized)
struct LocalNetworkTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    let bulb = DemoBackend.bulbs[0]
    let ports = GoveeLAN.Ports(scan: 14001, reply: 14002, control: 14003)

    private func makeLAN(isHome: Bool = true) -> GoveeLAN {
        store.saveLANAddresses([bulb.id: "127.0.0.1"])
        return GoveeLAN(store: store, ports: ports, isInNetwork: { _ in isHome })
    }

    private func measure<Value>(_ work: () async -> Value) async -> (Value, Duration) {
        let clock = ContinuousClock()
        let start = clock.now
        let value = await work()
        return (value, clock.now - start)
    }

    @Test func commandArrivesQuickly() async {
        let lamp = FakeLamp(ports: ports), lan = makeLAN()
        let (arrived, duration) = await measure { await lan.send([.power(true), .brightness(80)], to: bulb, verify: true) }
        #expect(arrived && duration < .milliseconds(250))
        #expect(lamp.current.isOn == true && lamp.current.brightness == 80)
        #expect(await lan.state(of: bulb)?.brightness == 80)
    }

    /// Früher ging die Lampe nach einem einzigen verlorenen Paket bis zur nächsten Suche über die Cloud.
    @Test func lostPacketsAreRepeated() async {
        let lamp = FakeLamp(ports: ports), lan = makeLAN()
        lamp.behave(dropEvery: 3)
        #expect(await lan.send([.power(true)], to: bulb, verify: true))
        #expect(lan.canReach(bulb))
    }

    /// Die Deckenlampe antwortet beim Farbwechsel manchmal erst nach der ersten Nachfrage.
    @Test func slowAnswerStillCounts() async {
        let lamp = FakeLamp(ports: ports), lan = makeLAN()
        lamp.behave(replyDelay: 0.4)
        let (arrived, duration) = await measure { await lan.send([.kelvin(2700), .brightness(40)], to: bulb, verify: true) }
        #expect(arrived && duration < .milliseconds(800))
        #expect(lan.canReach(bulb))
        #expect(await lan.state(of: bulb)?.brightness == 40)
    }

    @Test func silentLampFallsBackOnceAndRecovers() async throws {
        let lamp = FakeLamp(ports: ports), lan = makeLAN()
        lan.setForeground(true)
        lamp.behave(silent: true)
        let (first, slow) = await measure { await lan.send([.power(true)], to: bulb, verify: true) }
        #expect(!first && slow < .milliseconds(1200))
        let (second, quick) = await measure { await lan.send([.power(true)], to: bulb, verify: true) }
        #expect(!second && quick < .milliseconds(50), "Danach ohne Warten in die Cloud")
        lamp.behave()
        try await Task.sleep(for: .milliseconds(2300))
        #expect(lan.canReach(bulb), "Sobald die Lampe wieder antwortet, geht es lokal weiter")
    }

    /// Schnell hintereinander, wie bei „an und wärmer“: Keine Antwort darf an einem noch schließenden Port landen.
    @Test func rapidCommandsNeverLoseReplies() async {
        let lamp = FakeLamp(ports: ports), lan = makeLAN()
        var slow = 0
        for index in 0..<60 {
            let (arrived, duration) = await measure { await lan.send([.brightness(index + 1)], to: bulb, verify: true) }
            if !arrived || duration > .milliseconds(200) { slow += 1 }
        }
        // Und mit frischer Verbindung, während die vorige gerade schließt.
        for index in 0..<30 {
            let fresh = makeLAN()
            let (arrived, duration) = await measure { await fresh.send([.brightness(index + 1)], to: bulb, verify: true) }
            if !arrived || duration > .milliseconds(200) { slow += 1 }
        }
        #expect(slow == 0, "\(slow) von 90 Befehlen mussten auf eine zweite Nachfrage warten")
        #expect(lamp.current.brightness == 30)
    }

    @Test func searchNeitherBlocksCommandsNorForgetsLamps() async {
        // Mehrmals, weil Antworten nur manchmal verloren gingen.
        for _ in 0..<6 {
            let lamp = FakeLamp(ports: ports), lan = makeLAN()
            async let search = lan.discover(rounds: 1)
            let (arrived, duration) = await measure { await lan.send([.power(true)], to: bulb, verify: true) }
            #expect(arrived && duration < .milliseconds(200), "\(duration)")
            #expect(lamp.current.isOn == true)
            _ = await search
            #expect(lan.canReach(bulb), "Die Suche fand nichts, die Lampe bleibt trotzdem bekannt")
        }
        #expect(store.loadLANAddresses()[bulb.id] == "127.0.0.1")
    }

    /// App und Widget brauchen denselben Port. Ein eingefrorenes Widget darf der App keine Antworten wegnehmen.
    @Test func portIsFreeAgainRightAfterUse() async {
        let lamp = FakeLamp(ports: ports), widget = makeLAN(), app = makeLAN()
        for level in [20, 40, 60] {
            #expect(await widget.send([.brightness(level)], to: bulb, verify: true))
            _ = await widget.send([.brightness(level + 1)], to: bulb, verify: false)
            let (arrived, duration) = await measure { await app.send([.brightness(level + 5)], to: bulb, verify: true) }
            #expect(arrived && duration < .milliseconds(250))
        }
        #expect(lamp.current.brightness == 65)
        #expect(widget.canReach(bulb) && app.canReach(bulb))
    }

    @Test func awayFromHomeSkipsLocalWay() async {
        let lan = makeLAN(isHome: false)
        let (arrived, duration) = await measure { await lan.send([.power(true)], to: bulb, verify: true) }
        #expect(!arrived && duration < .milliseconds(50))
        #expect(!lan.canReach(bulb) && !lan.canReach(DemoBackend.bulbs[1]))
    }

    @Test func dragPreviewIsFollowedByFinalValue() async throws {
        let lamp = FakeLamp(ports: ports), lan = makeLAN()
        store.save(DemoBackend.config())
        let controller = LightController(store: store, backend: DemoBackend(store: store), lan: lan)
        for level in stride(from: 10, through: 70, by: 5) {
            controller.preview(LightPlan(steps: [.init(bulb: bulb, commands: [.brightness(level)])]))
        }
        try await controller.execute(LightPlan(steps: [.init(bulb: bulb, commands: [.brightness(73)])]))
        try await Task.sleep(for: .milliseconds(100))
        #expect(lamp.current.brightness == 73)
        #expect(store.loadStates()[bulb.id]?.brightness == 73)
    }
}

@Suite(.serialized)
struct WakeUpPlanningTests {
    let store = HomeStore(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))

    private func setUp() -> WakeUpAlarm {
        var config = DemoBackend.config()
        config.isDemo = false
        config.heartTargetID = LightTarget.all.id
        store.save(config)
        let hour = Calendar.current.component(.hour, from: .now.addingTimeInterval(6 * 3600))
        let alarm = WakeUpAlarm(isOn: true, hour: hour, weekdays: Set(1...7))
        store.save(alarm)
        return alarm
    }

    private func labels() async -> [String: Int] {
        Dictionary(grouping: await WakeUpScheduler.openTasks()) { $0.taskDescription ?? "" }.mapValues(\.count)
    }

    private func cleanUp() async {
        store.save(WakeUpAlarm())
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
    }

    /// Stürzte vorher ab: Jede Zwischenstellung vom Zeitrad plante neu, während die vorige noch lief.
    @Test func manyChangesAtOnceDoNotCrashOrDuplicate() async {
        var alarm = setUp()
        await withTaskGroup(of: Void.self) { group in
            for minute in 0..<12 {
                alarm.minute = minute
                store.save(alarm)
                group.addTask { [store] in await WakeUpScheduler.reschedule(store: store, apiKey: "test") }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        let planned = await labels()
        let config = store.loadConfig()
        let expected = WakeUpScheduler.steps(for: config.bulbs, duration: 1200).count
        #expect((3...4).contains(planned.count))
        #expect(planned.values.allSatisfy { $0 == expected })
        await cleanUp()
        #expect(await labels().isEmpty)
    }

    /// Abgebrochene Aufträge dürfen nicht als geplant gelten, sonst fehlt der Wecker.
    @Test func switchingOffAndOnAgainKeepsAlarm() async {
        let alarm = setUp()
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        let before = await labels()
        for isOn in [false, true, false, true] {
            var changed = alarm
            changed.isOn = isOn
            store.save(changed)
            await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        }
        #expect(await labels() == before && !before.isEmpty)
        await cleanUp()
    }

    /// Morgens die App zu öffnen, darf den laufenden Sonnenaufgang nicht abbrechen.
    @Test func runningSunriseSurvivesOpeningTheApp() async throws {
        let alarm = setUp()
        await WakeUpScheduler.reschedule(store: store, apiKey: "test")
        let before = await labels()
        let start = try #require(WakeUpScheduler.upcomingStarts(for: alarm).first)
        let steps = WakeUpScheduler.steps(for: store.loadConfig().bulbs, duration: 1200)
        let running = WakeUpScheduler.label(start: start, steps: steps, apiKey: "test")
        #expect(before[running] == steps.count)
        await WakeUpScheduler.reschedule(store: store, apiKey: "test", now: start.addingTimeInterval(300))
        #expect(await labels()[running] == steps.count)
        await cleanUp()
    }

    @Test func simultaneousStepsStayBelowGoveeLimit() {
        let steps = WakeUpScheduler.steps(for: DemoBackend.bulbs, duration: 1200)
        let times = WakeUpScheduler.spread(steps).map(\.delay).sorted()
        for (index, time) in times.enumerated() {
            #expect(times[index...].prefix { $0 < time + 1 }.count <= 10)
        }
    }
}
