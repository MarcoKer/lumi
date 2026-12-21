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
        return manager.homes.flatMap(\.accessories).flatMap { accessory in
            accessory.services.filter(\.isSwitchable).compactMap { service in
                service.characteristics.first { $0.characteristicType == HMCharacteristicTypePowerState }.map { (accessory, service, $0) }
            }
        }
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
