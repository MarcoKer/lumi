import HomeKit

/// Schickt Lampen an Govee und Steckdosen an Apple Home.
struct HomeBackend: LightBackend {
    let govee: GoveeClient

    func bulbs() async throws -> [Bulb] { try await govee.bulbs() }

    func state(of bulb: Bulb) async throws -> BulbState {
        bulb.isPlug ? try await HomeKitPlugs.shared.state(of: bulb) : try await govee.state(of: bulb)
    }

    func effects(of bulb: Bulb) async throws -> [LightEffect] {
        bulb.isPlug ? [] : try await govee.effects(of: bulb)
    }

    func send(_ command: BulbCommand, to bulb: Bulb) async throws {
        guard bulb.isPlug else { return try await govee.send(command, to: bulb) }
        if case .power(let on) = command { try await HomeKitPlugs.shared.set(bulb, on: on) }
    }
}

/// Steckdosen und Schalter aus Apple Home.
@MainActor
final class HomeKitPlugs: NSObject, HMHomeManagerDelegate {
    static let shared = HomeKitPlugs()

    struct Plug: Identifiable, Hashable {
        var bulb: Bulb
        /// Raum in Apple Home, um in Lumi den passenden vorzuschlagen.
        var roomName: String?
        var id: String { bulb.id }
    }

    /// Entsteht erst, wenn eine Steckdose gebraucht wird, weil iOS dann um Erlaubnis fragt.
    private var manager: HMHomeManager?
    private var isLoaded = false
    private var hasNotedRooms = false

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in isLoaded = true }
    }

    /// Alles in Apple Home, was sich wie eine Steckdose schalten lässt.
    func available() async throws -> [Plug] {
        // Lange genug, um die Frage von iOS in Ruhe zu beantworten.
        try await services(wait: 60).map { accessory, service, _ in
            let name = accessory.services.filter(\.isSwitchable).count > 1 ? "\(accessory.name) \(service.name)" : accessory.name
            return Plug(bulb: .plug(id: service.uniqueIdentifier.uuidString, name: name), roomName: accessory.room?.name)
        }
    }

    func state(of bulb: Bulb) async throws -> BulbState {
        let power = try await power(of: bulb)
        do {
            try await power.readValue()
        } catch {
            note(error, bulb)
            return BulbState(isOnline: false, updatedAt: .now)
        }
        return BulbState(isOn: power.value as? Bool, isOnline: true, updatedAt: .now)
    }

    func set(_ bulb: Bulb, on: Bool) async throws {
        let started = Date.now
        do {
            try await power(of: bulb).writeValue(on)
        } catch let error as LightError {
            throw error
        } catch {
            note(error, bulb)
            throw LightError.homeKit("„\(bulb.name)“ hat nicht reagiert. Prüfe in der Home-App, ob die Steckdose erreichbar ist.")
        }
        GoveeLog.note("HomeKit: „\(bulb.name)“ \(on ? "an" : "aus") nach \(Int(Date.now.timeIntervalSince(started) * 1000)) ms")
    }

    private func power(of bulb: Bulb) async throws -> HMCharacteristic {
        let services = try await services(wait: 4)
        // Auf dem zweiten iPhone vergibt Apple andere Kennungen, dort zählt der Name.
        let match = services.first { $0.1.uniqueIdentifier.uuidString == bulb.homeKitID }
            ?? services.first { $0.0.name == bulb.name }
        guard let match else { throw LightError.homeKit("„\(bulb.name)“ gibt es in Apple Home auf diesem iPhone nicht.") }
        return match.2
    }

    private func services(wait: TimeInterval) async throws -> [(HMAccessory, HMService, HMCharacteristic)] {
        let manager = try await loadedManager(wait: wait)
        return manager.homes.flatMap(\.accessories).flatMap { accessory in
            accessory.services.filter(\.isSwitchable).compactMap { service in
                service.characteristics.first { $0.characteristicType == HMCharacteristicTypePowerState }.map { (accessory, service, $0) }
            }
        }
    }

    private func loadedManager(wait: TimeInterval) async throws -> HMHomeManager {
        let manager = manager ?? HMHomeManager()
        if self.manager == nil {
            manager.delegate = self
            self.manager = manager
        }
        let deadline = Date.now.addingTimeInterval(wait)
        while !isLoaded {
            try checkAccess(manager)
            guard Date.now < deadline else { throw LightError.homeKit("Apple Home antwortet gerade nicht. Versuch es gleich noch mal.") }
            try await Task.sleep(for: .milliseconds(50))
        }
        try checkAccess(manager)
        noteRooms(of: manager)
        return manager
    }

    // MARK: Zeitplan für die Zentrale

    /// Wie es um die Home-Zentrale steht, ohne die kein Zeitplan läuft.
    enum HubState: Equatable { case connected, disconnected, missing }

    private static let planKey = "homePlugPlan"
    private static let triggerPrefix = "Lumi: "

    /// Ob bei der Zentrale noch etwas von Lumi liegt, das weg muss, wenn keine Steckdose mehr gewählt ist.
    static var hasStoredPlan: Bool { !(UserDefaults.standard.string(forKey: planKey) ?? "").isEmpty }

    /// Hinterlegt bei Apple Home, wann die Steckdose an- und ausgeht. Das führt die Zentrale aus, Lumi muss dafür nicht laufen.
    /// Ohne Plan werden alle Einträge von Lumi entfernt. Ein unveränderter Plan wird nicht noch einmal geschrieben.
    func apply(_ plan: PlugPlan?) async throws -> HubState {
        let manager = try await loadedManager(wait: 4)
        let home = plan.flatMap { plan in manager.homes.first { home in home.accessories.contains { $0.services.contains { $0.uniqueIdentifier.uuidString == plan.bulb.homeKitID } } } }
            ?? manager.homes.first { home in home.accessories.contains { $0.name == plan?.bulb.name } }
            ?? manager.primaryHome ?? manager.homes.first
        guard let home else { throw LightError.homeKit("Auf diesem iPhone ist kein Zuhause in Apple Home eingerichtet.") }
        let hub: HubState = switch home.homeHubState {
        case .connected: .connected
        case .disconnected: .disconnected
        default: .missing
        }

        let signature = plan?.signature ?? ""
        let existing = home.triggers.filter { $0.name.hasPrefix(Self.triggerPrefix) }
        if UserDefaults.standard.string(forKey: Self.planKey) == signature, existing.count == (plan.map(Self.triggerCount) ?? 0) {
            return hub
        }

        for trigger in existing { try await home.removeTrigger(trigger) }
        for set in home.actionSets where set.name.hasPrefix(Self.triggerPrefix) { try await home.removeActionSet(set) }
        guard let plan else {
            UserDefaults.standard.set(signature, forKey: Self.planKey)
            GoveeLog.note("Home-Zentrale: Zeitplan für die Steckdose entfernt")
            return hub
        }

        let power = try await power(of: plan.bulb)
        let name = plan.bulb.name
        let onSet = try await actionSet(named: "\(Self.triggerPrefix)\(name) an", in: home, power: power, on: true)
        let offSet = try await actionSet(named: "\(Self.triggerPrefix)\(name) aus", in: home, power: power, on: false)
        if let on = plan.on { try await add(daily: on, named: "\(Self.triggerPrefix)\(name) an", set: onSet, to: home) }
        if let off = plan.off { try await add(daily: off, named: "\(Self.triggerPrefix)\(name) aus", set: offSet, to: home) }
        if let date = plan.onceOn { try await add(once: date, named: "\(Self.triggerPrefix)\(name) an", set: onSet, to: home) }
        if let date = plan.onceOff { try await add(once: date, named: "\(Self.triggerPrefix)\(name) aus", set: offSet, to: home) }
        UserDefaults.standard.set(signature, forKey: Self.planKey)
        GoveeLog.note("Home-Zentrale: Zeitplan für „\(name)“ hinterlegt (\(signature)), Zentrale \(hub)")
        return hub
    }

    private static func triggerCount(_ plan: PlugPlan) -> Int {
        [plan.on != nil, plan.off != nil, plan.onceOn != nil, plan.onceOff != nil].filter { $0 }.count
    }

    private func actionSet(named name: String, in home: HMHome, power: HMCharacteristic, on: Bool) async throws -> HMActionSet {
        let set = try await home.addActionSet(named: name)
        try await set.addAction(HMCharacteristicWriteAction(characteristic: power, targetValue: NSNumber(value: on)))
        return set
    }

    /// Jeden Tag zur selben Zeit, an den gewählten Wochentagen. So legt es auch die Home-App an.
    private func add(daily: PlugPlan.Daily, named name: String, set: HMActionSet, to home: HMHome) async throws {
        let event = HMCalendarEvent(fire: DateComponents(hour: daily.hour, minute: daily.minute))
        let recurrences = daily.weekdays.count == 7 || daily.weekdays.isEmpty ? nil : daily.weekdays.sorted().map { DateComponents(weekday: $0) }
        let trigger = HMEventTrigger(name: name, events: [event], end: nil, recurrences: recurrences, predicate: nil)
        try await home.addTrigger(trigger)
        try await trigger.addActionSet(set)
        try await trigger.enable(true)
    }

    private func add(once date: Date, named name: String, set: HMActionSet, to home: HMHome) async throws {
        let trigger = HMTimerTrigger(name: name, fireDate: date, timeZone: .current, recurrence: nil, recurrenceCalendar: nil)
        try await home.addTrigger(trigger)
        try await trigger.addActionSet(set)
        try await trigger.enable(true)
    }

    /// Einmal pro Start: Kennt Apple Home einen Raum auch, nimmt Siri Sätze mit diesem Namen oft selbst an.
    private func noteRooms(of manager: HMHomeManager) {
        guard !hasNotedRooms else { return }
        hasNotedRooms = true
        for home in manager.homes {
            let rooms = home.rooms.map { room in "\(room.name) (\(room.accessories.map(\.name).joined(separator: ", ")))" }
            GoveeLog.note("Apple Home „\(home.name)“: Räume \(rooms.joined(separator: ", ")), ohne Raum: \(home.roomForEntireHome().accessories.map(\.name).joined(separator: ", "))")
        }
    }

    private func checkAccess(_ manager: HMHomeManager) throws {
        let status = manager.authorizationStatus
        if status.contains(.determined), !status.contains(.authorized) {
            throw LightError.homeKit("Lumi darf nicht auf Apple Home zugreifen. Erlaube es in den iPhone-Einstellungen unter Datenschutz & Sicherheit > HomeKit.")
        }
    }

    private func note(_ error: any Error, _ bulb: Bulb) {
        GoveeLog.note("HomeKit: „\(bulb.name)“ antwortet nicht: \(error.localizedDescription) (\((error as NSError).code))")
    }
}

private extension HMService {
    var isSwitchable: Bool { serviceType == HMServiceTypeOutlet || serviceType == HMServiceTypeSwitch }
}
