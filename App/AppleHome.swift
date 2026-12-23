import HomeKit

/// Schickt Govee-Birnen an Govee und alles aus Apple Home an HomeKit. Eine Birne, die beides ist, bekommt Schalten,
/// Helligkeit, Farbe und Weißton über Apple Home (schnell, ohne Tageslimit) und alles andere über Govee; antwortet
/// Apple Home nicht, springt Govee ein.
struct HomeBackend: LightBackend {
    let govee: GoveeClient

    var handlesHomeKit: Bool { true }

    func bulbs() async throws -> [Bulb] { try await govee.bulbs() }

    func state(of bulb: Bulb) async throws -> BulbState {
        guard bulb.usesHomeKit else { return try await govee.state(of: bulb) }
        let state = try await AppleHome.shared.state(of: bulb)
        guard state.isOnline == false, !bulb.isHomeKit else { return state }
        return try await govee.state(of: bulb)
    }

    func effects(of bulb: Bulb) async throws -> [LightEffect] {
        bulb.isHomeKit ? [] : try await govee.effects(of: bulb)
    }

    func send(_ command: BulbCommand, to bulb: Bulb) async throws {
        guard bulb.usesHomeKit, bulb.isHomeKit || HomeKitLight.handles(command) else { return try await govee.send(command, to: bulb) }
        do {
            try await AppleHome.shared.send(command, to: bulb)
        } catch where !bulb.isHomeKit {
            GoveeLog.note("HomeKit: „\(bulb.name)“ nicht erreicht, Govee übernimmt: \(error.localizedDescription)")
            try await govee.send(command, to: bulb)
        }
    }
}

extension Notification.Name {
    /// Apple Home hat eine Änderung gemeldet, der Speicher ist schon auf dem neuen Stand. `userInfo["bulbID"]` sagt, welche Birne.
    static let lumiHomeKitChanged = Notification.Name("lumiHomeKitChanged")
    /// Ein Gerät heißt in Apple Home jetzt anders: `userInfo["bulbID"]` und `userInfo["name"]`.
    static let lumiHomeKitRenamed = Notification.Name("lumiHomeKitRenamed")
}

/// Steckdosen und Lampen aus Apple Home: Lesen, Schalten und Mithören, wenn jemand anderes schaltet.
@MainActor
final class AppleHome: NSObject, HMHomeManagerDelegate, HMAccessoryDelegate {
    static let shared = AppleHome()

    /// Eine Steckdose oder Lampe aus Apple Home, so wie sie Lumi übernehmen kann.
    struct Device: Identifiable, Hashable {
        var bulb: Bulb
        /// Raum in Apple Home, um in Lumi den passenden vorzuschlagen.
        var roomName: String?
        /// Modell laut Hersteller, etwa „H14C1“. Hilft, den Zwilling in der Govee-Liste zu erkennen.
        var model: String?
        var id: String { bulb.id }
    }

    /// Ein Dienst in Apple Home mit allem, was Lumi daran braucht.
    private struct Found {
        var accessory: HMAccessory
        var service: HMService
        var name: String
        var features: HomeKitLight.Features
        var isLight: Bool

        func characteristic(_ type: String) -> HMCharacteristic? {
            service.characteristics.first { $0.characteristicType == type }
        }

        /// Alles, was Lumi liest und hört.
        var relevant: [HMCharacteristic] {
            service.characteristics.filter { Self.types.contains($0.characteristicType) }
        }

        static let types: Set<String> = [
            HMCharacteristicTypePowerState, HMCharacteristicTypeBrightness, HMCharacteristicTypeHue,
            HMCharacteristicTypeSaturation, HMCharacteristicTypeColorTemperature,
        ]

        /// Die Werte, die Apple Home gerade im Speicher hat.
        var values: HomeKitLight.Values {
            func number(_ type: String) -> NSNumber? { characteristic(type)?.value as? NSNumber }
            return HomeKitLight.Values(
                isOn: number(HMCharacteristicTypePowerState)?.boolValue,
                brightness: number(HMCharacteristicTypeBrightness)?.intValue,
                hue: number(HMCharacteristicTypeHue)?.doubleValue,
                saturation: number(HMCharacteristicTypeSaturation)?.doubleValue,
                mired: number(HMCharacteristicTypeColorTemperature)?.intValue,
                isReachable: accessory.isReachable
            )
        }
    }

    /// Entsteht erst, wenn etwas aus Apple Home gebraucht wird, weil iOS dann um Erlaubnis fragt.
    private var manager: HMHomeManager?
    private var isLoaded = false
    private var hasNotedRooms = false
    /// Birnen, deren Änderungen Lumi hört, nach Kennung des Dienstes in Apple Home.
    private var watched: [UUID: Bulb] = [:]
    /// Was Lumi für diese Dienste zuletzt kannte. Meldet Apple Home einen Wert, ergibt sich daraus der ganze Zustand.
    private var cached: [UUID: (values: HomeKitLight.Values, features: HomeKitLight.Features)] = [:]
    private let store: HomeStore = .shared

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in isLoaded = true }
    }

    // MARK: Übernehmen

    /// Alles in Apple Home, was sich schalten lässt: Steckdosen und Schalter oder Lampen.
    func devices(lights: Bool) async throws -> [Device] {
        // Lange genug, um die Frage von iOS in Ruhe zu beantworten.
        try await services(wait: 60).filter { $0.isLight == lights }.map { found in
            Device(bulb: Self.bulb(for: found), roomName: found.accessory.room?.name, model: found.accessory.model)
        }
    }

    private static func bulb(for found: Found) -> Bulb {
        let id = found.service.uniqueIdentifier.uuidString
        guard found.isLight else { return .plug(id: id, name: found.name) }
        return HomeKitLight.bulb(id: id, name: found.name, features: found.features, model: found.accessory.model)
    }

    /// Lässt die Lampe kurz blinken, damit man sie im Raum findet: kurz umschalten und wieder zurück. Apples eigenes
    /// „Identifizieren“ ist Drittanbieter-Apps bei Matter-Lampen nicht erlaubt (Fehler 80) oder tut sichtbar nichts.
    func identify(_ bulb: Bulb) async throws {
        let found = try await find(bulb, wait: 4)
        guard let power = found.characteristic(HMCharacteristicTypePowerState) else {
            throw LightError.homeKit("„\(bulb.name)“ lässt sich in Apple Home nicht schalten.")
        }
        do {
            try await power.readValue()
            let wasOn = (power.value as? NSNumber)?.boolValue ?? false
            try await power.writeValue(NSNumber(value: !wasOn))
            try await Task.sleep(for: .seconds(1.5))
            try await power.writeValue(NSNumber(value: wasOn))
        } catch {
            note(error, bulb)
            throw LightError.homeKit("„\(bulb.name)“ hat nicht reagiert. Prüfe in der Home-App, ob die Lampe erreichbar ist.")
        }
    }

    /// Für den Testkanal: die rohen Werte, wie Apple Home sie gerade liefert.
    func rawValues(of bulb: Bulb) async throws -> HomeKitLight.Values {
        let found = try await find(bulb, wait: 4)
        for characteristic in found.relevant { try await characteristic.readValue() }
        return found.values
    }

    // MARK: Lesen und Schalten

    func state(of bulb: Bulb) async throws -> BulbState {
        let found = try await find(bulb, wait: 4)
        watch(found, as: bulb)
        if let link = bulb.homeKitLink, found.name != link.name, found.service.uniqueIdentifier.uuidString == link.service {
            NotificationCenter.default.post(name: .lumiHomeKitRenamed, object: nil, userInfo: ["bulbID": bulb.id, "name": found.name])
        }
        guard found.accessory.isReachable else { return BulbState(isOnline: false, updatedAt: .now) }
        do {
            for characteristic in found.relevant { try await characteristic.readValue() }
        } catch {
            note(error, bulb)
            return BulbState(isOnline: false, updatedAt: .now)
        }
        let values = found.values
        cached[found.service.uniqueIdentifier] = (values, found.features)
        return HomeKitLight.state(from: values, features: found.features)
    }

    func send(_ command: BulbCommand, to bulb: Bulb) async throws {
        let found = try await find(bulb, wait: 4)
        watch(found, as: bulb)
        let writes = HomeKitLight.writes(for: command, features: found.features)
        // Effekte und Abschnitte gibt es in Apple Home nicht, das ist dann einfach erledigt.
        guard !writes.isEmpty else { return }
        let started = Date.now
        do {
            for write in writes {
                guard let characteristic = found.characteristic(Self.characteristicType(of: write)) else { continue }
                try await characteristic.writeValue(Self.value(of: write))
            }
        } catch let error as LightError {
            throw error
        } catch {
            note(error, bulb)
            let kind = bulb.isPlug ? "die Steckdose" : "die Lampe"
            throw LightError.homeKit("„\(bulb.name)“ hat nicht reagiert. Prüfe in der Home-App, ob \(kind) erreichbar ist.")
        }
        var entry = cached[found.service.uniqueIdentifier] ?? (found.values, found.features)
        writes.forEach { Self.apply($0, to: &entry.values) }
        cached[found.service.uniqueIdentifier] = entry
        GoveeLog.note("HomeKit: „\(bulb.name)“ \(Self.describe(command)) nach \(Int(Date.now.timeIntervalSince(started) * 1000)) ms")
    }

    private static func characteristicType(of write: HomeKitLight.Write) -> String {
        switch write {
        case .power: HMCharacteristicTypePowerState
        case .brightness: HMCharacteristicTypeBrightness
        case .hue: HMCharacteristicTypeHue
        case .saturation: HMCharacteristicTypeSaturation
        case .mired: HMCharacteristicTypeColorTemperature
        }
    }

    private static func value(of write: HomeKitLight.Write) -> NSNumber {
        switch write {
        case .power(let on): NSNumber(value: on)
        case .brightness(let value), .mired(let value): NSNumber(value: value)
        case .hue(let value), .saturation(let value): NSNumber(value: Float(value))
        }
    }

    private static func apply(_ write: HomeKitLight.Write, to values: inout HomeKitLight.Values) {
        switch write {
        case .power(let on): values.isOn = on
        case .brightness(let value): values.brightness = value
        case .hue(let value): values.hue = value
        case .saturation(let value): values.saturation = value
        case .mired(let value): values.mired = value
        }
    }

    private static func describe(_ command: BulbCommand) -> String {
        switch command {
        case .power(let on): on ? "an" : "aus"
        case .brightness(let value): "Helligkeit \(value)"
        case .rgb(let value): "Farbe \(String(format: "%06X", value))"
        case .kelvin(let value): "\(value) K"
        case .effect(let effect): "Effekt \(effect.name)"
        case .segments: "Abschnitte"
        }
    }

    // MARK: Mithören

    /// Hört auf Änderungen an diesen Birnen, damit Lumi mitbekommt, was Home-App, Siri oder ein Schalter ändern.
    /// Apple Home meldet sie nur, solange Lumi offen ist.
    func watch(_ bulbs: [Bulb]) async {
        guard !bulbs.isEmpty, let all = try? await services(wait: 4) else { return }
        for bulb in bulbs {
            if let found = Self.match(bulb, in: all) { watch(found, as: bulb) }
        }
    }

    private func watch(_ found: Found, as bulb: Bulb) {
        let id = found.service.uniqueIdentifier
        guard watched[id] != bulb else { return }
        watched[id] = bulb
        found.accessory.delegate = self
        if cached[id] == nil { cached[id] = (found.values, found.features) }
        let relevant = found.relevant
        Task { @MainActor in
            for characteristic in relevant {
                do {
                    try await characteristic.enableNotification(true)
                } catch {
                    GoveeLog.note("HomeKit: „\(bulb.name)“ meldet keine Änderungen: \(error.localizedDescription)")
                    return
                }
            }
        }
    }

    nonisolated func accessory(_ accessory: HMAccessory, service: HMService, didUpdateValueFor characteristic: HMCharacteristic) {
        let id = service.uniqueIdentifier, type = characteristic.characteristicType
        let number = (characteristic.value as? NSNumber)?.doubleValue
        Task { @MainActor in noteChange(service: id, type: type, number: number) }
    }

    nonisolated func accessoryDidUpdateReachability(_ accessory: HMAccessory) {
        let ids = accessory.services.map(\.uniqueIdentifier), isReachable = accessory.isReachable
        Task { @MainActor in
            for id in ids { noteReachability(service: id, isReachable: isReachable) }
        }
    }

    private func noteChange(service id: UUID, type: String, number: Double?) {
        guard let bulb = watched[id], var entry = cached[id] else { return }
        let changed: HomeKitLight.Write
        let known: Bool, isNew: Bool
        switch type {
        case HMCharacteristicTypePowerState:
            let on = number == 1
            (changed, known, isNew) = (.power(on), entry.values.isOn != nil, entry.values.isOn != on)
        case HMCharacteristicTypeBrightness:
            let value = Int(number ?? 0)
            (changed, known, isNew) = (.brightness(value), entry.values.brightness != nil, entry.values.brightness != value)
        case HMCharacteristicTypeHue:
            let value = number ?? 0
            (changed, known, isNew) = (.hue(value), entry.values.hue != nil, entry.values.hue != value)
        case HMCharacteristicTypeSaturation:
            let value = number ?? 0
            (changed, known, isNew) = (.saturation(value), entry.values.saturation != nil, entry.values.saturation != value)
        case HMCharacteristicTypeColorTemperature:
            let value = Int(number ?? 0)
            (changed, known, isNew) = (.mired(value), entry.values.mired != nil, entry.values.mired != value)
        default: return
        }
        // Nach dem Anmelden schickt Apple Home erst einmal alle Werte, in beliebiger Reihenfolge. Was Lumi schon kennt,
        // ist keine Änderung; was sie noch nicht kannte, ist nur eine Ergänzung und sagt nichts über den Farbmodus.
        guard isNew else { return }
        Self.apply(changed, to: &entry.values)
        entry.values.isReachable = true
        cached[id] = entry
        let state = HomeKitLight.state(from: entry.values, features: entry.features, changed: known ? changed : nil)
        store.update(bulb.id) { stored in
            stored = state
            return true
        }
        GoveeLog.note("HomeKit meldet: „\(bulb.name)“ \(Self.describe(changed))\(known ? "" : " (erster Wert)")")
        NotificationCenter.default.post(name: .lumiHomeKitChanged, object: nil, userInfo: ["bulbID": bulb.id])
    }

    private func noteReachability(service id: UUID, isReachable: Bool) {
        guard let bulb = watched[id] else { return }
        cached[id]?.values.isReachable = isReachable
        store.update(bulb.id) { stored in
            guard stored.isOnline != isReachable else { return false }
            stored.isOnline = isReachable
            stored.updatedAt = .now
            return true
        }
        NotificationCenter.default.post(name: .lumiHomeKitChanged, object: nil, userInfo: ["bulbID": bulb.id])
    }

    private static func describe(_ write: HomeKitLight.Write) -> String {
        switch write {
        case .power(let on): on ? "an" : "aus"
        case .brightness(let value): "Helligkeit \(value)"
        case .hue(let value): "Farbton \(Int(value))°"
        case .saturation(let value): "Sättigung \(Int(value)) %"
        case .mired(let value): "\(HomeKitLight.kelvin(mired: value)) K"
        }
    }

    // MARK: Suchen

    private func find(_ bulb: Bulb, wait: TimeInterval) async throws -> Found {
        let all = try await services(wait: wait)
        guard let found = Self.match(bulb, in: all) else {
            throw LightError.homeKit("„\(bulb.name)“ gibt es in Apple Home auf diesem iPhone nicht.")
        }
        return found
    }

    /// Auf dem zweiten iPhone vergibt Apple andere Kennungen, dort zählt der Name in Apple Home.
    private static func match(_ bulb: Bulb, in all: [Found]) -> Found? {
        guard let link = bulb.homeKitLink else { return nil }
        let isLight = !bulb.isPlug
        return all.first { $0.service.uniqueIdentifier.uuidString == link.service }
            ?? all.first { $0.name == link.name && $0.isLight == isLight }
            ?? all.first { $0.accessory.name == link.name && $0.isLight == isLight }
    }

    private func services(wait: TimeInterval) async throws -> [Found] {
        let manager = try await loadedManager(wait: wait)
        return manager.homes.flatMap(\.accessories).flatMap { accessory in
            let usable = accessory.services.filter { $0.isSwitchable || $0.isLight }
            return usable.compactMap { service -> Found? in
                guard service.characteristics.contains(where: { $0.characteristicType == HMCharacteristicTypePowerState }) else { return nil }
                let isLight = service.isLight
                // Mehrere Dienste derselben Art in einem Gerät heißen nach Gerät und Dienst.
                let siblings = usable.filter { $0.isLight == isLight }.count
                let name = siblings > 1 ? "\(accessory.name) \(service.name)" : accessory.name
                return Found(accessory: accessory, service: service, name: name, features: isLight ? Self.features(of: service) : .init(), isLight: isLight)
            }
        }
    }

    private static func features(of service: HMService) -> HomeKitLight.Features {
        var features = HomeKitLight.Features()
        var hasHue = false, hasSaturation = false
        for characteristic in service.characteristics {
            switch characteristic.characteristicType {
            case HMCharacteristicTypeBrightness: features.hasBrightness = true
            case HMCharacteristicTypeHue: hasHue = true
            case HMCharacteristicTypeSaturation: hasSaturation = true
            case HMCharacteristicTypeColorTemperature:
                features.mired = HomeKitLight.miredRange(
                    min: characteristic.metadata?.minimumValue?.intValue, max: characteristic.metadata?.maximumValue?.intValue
                )
            default: break
            }
        }
        features.hasColor = hasHue && hasSaturation
        return features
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

    // MARK: Szenen

    private static let scenesKey = "homeScenes"

    /// Welche Szenen Lumi in Apple Home angelegt hat, Name und Kennung des Inhalts.
    private static var storedScenes: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: scenesKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: scenesKey) }
    }

    /// Ob von Lumi noch Szenen in Apple Home liegen, die weg müssen, wenn der Export aus ist.
    static var hasStoredScenes: Bool { !storedScenes.isEmpty }

    /// Vergisst, was schon geschrieben wurde: Der nächste Abgleich schreibt jede Szene und Automation neu, an Ort und
    /// Stelle, die Namen bleiben. Für den Testkanal, wenn Home-Lampen neu verknüpft wurden.
    static func forgetWritten() {
        storedScenes = [:]
        storedAutomations = [:]
    }

    /// Bei vielen Schreibvorgängen hintereinander lehnt HomeKit zwischendurch welche ab („Request not handled“); nach einer
    /// kurzen Pause klappt es meist. Dreimal versuchen, dann mit Namen aufgeben.
    private func retrying<T>(_ what: String, _ body: () async throws -> T) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await body()
            } catch {
                guard attempt < 3 else { throw LightError.homeKit("\(what): \(error.localizedDescription)") }
                GoveeLog.note("Apple Home: \(what): \(error.localizedDescription), Versuch \(attempt + 1)")
                try? await Task.sleep(for: .seconds(2 * attempt))
                attempt += 1
            }
        }
    }

    /// Bringt die Szenen in Apple Home auf den Stand von Lumis Stimmungen. Eine Szene gleichen Namens, auch eine von Hand
    /// angelegte, übernimmt Lumi und füllt sie neu. Was nicht mehr gewollt ist und von Lumi stammt, verschwindet.
    /// Unveränderte Szenen werden nicht noch einmal geschrieben.
    /// - Returns: Die Namen der Szenen, die jetzt in Apple Home stehen.
    @discardableResult
    func apply(scenes: [HomeScenes.Scene]) async throws -> [String] {
        let manager = try await loadedManager(wait: 4)
        guard let home = manager.primaryHome ?? manager.homes.first else {
            throw LightError.homeKit("Auf diesem iPhone ist kein Zuhause in Apple Home eingerichtet.")
        }
        var stored = Self.storedScenes
        let wanted = Set(scenes.map(\.name))
        GoveeLog.note("Apple Home: Szenen abgleichen, gewollt \(wanted.count), bekannt \(stored.count), in Home \(home.actionSets.count)")
        var removed = 0
        for name in stored.keys where !wanted.contains(name) {
            if let set = home.actionSets.first(where: { $0.name == name }) { try await home.removeActionSet(set) }
            stored[name] = nil
            Self.storedScenes = stored
            removed += 1
        }
        if removed > 0 { GoveeLog.note("Apple Home: \(removed) Szenen entfernt") }
        let all = try await services(wait: 4)
        var changed = 0
        for scene in scenes {
            let existing = home.actionSets.first { $0.name == scene.name }
            if stored[scene.name] == scene.signature, existing != nil { continue }
            try await retrying("Szene „\(scene.name)“") {
                // Beim zweiten Versuch ist die Szene vielleicht schon halb da: dann wird sie geleert und neu gefüllt.
                let set: HMActionSet
                if let existing = home.actionSets.first(where: { $0.name == scene.name }) {
                    set = existing
                    for action in existing.actions { try await existing.removeAction(action) }
                } else {
                    set = try await home.addActionSet(named: scene.name)
                }
                for step in scene.steps {
                    guard let found = Self.match(step.bulb, in: all) else { continue }
                    for command in step.commands {
                        for write in HomeKitLight.writes(for: command, features: found.features) {
                            guard let characteristic = found.characteristic(Self.characteristicType(of: write)) else { continue }
                            try await set.addAction(HMCharacteristicWriteAction(characteristic: characteristic, targetValue: Self.value(of: write)))
                        }
                    }
                }
            }
            stored[scene.name] = scene.signature
            Self.storedScenes = stored
            changed += 1
        }
        if changed > 0 { GoveeLog.note("Apple Home: \(changed) Szenen geschrieben, jetzt \(stored.count): \(stored.keys.sorted().joined(separator: ", "))") }
        return stored.keys.sorted()
    }

    /// Alle Szenen in Apple Home mit der Zahl ihrer Aktionen, für den Testkanal: ob sie von Lumi stammen und ob Lumi sie
    /// unter diesem Namen wiederfindet.
    func sceneSummary() async throws -> [String] {
        let manager = try await loadedManager(wait: 4)
        guard let home = manager.primaryHome ?? manager.homes.first else { return [] }
        let stored = Self.storedScenes
        var lines = home.actionSets.map { set in
            "„\(set.name)“ \(set.actions.count) Aktionen, \(set.actionSetType == HMActionSetTypeUserDefined ? "eigene" : set.actionSetType)\(stored[set.name] != nil ? ", von Lumi" : "")"
        }
        let names = Set(home.actionSets.map(\.name))
        for name in stored.keys.sorted() where !names.contains(name) {
            lines.append("Lumi kennt „\(name)“, Apple Home hat sie nicht mehr")
        }
        return lines
    }

    // MARK: Automationen

    private static let automationsKey = "homeAutomations"

    private static var storedAutomations: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: automationsKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: automationsKey) }
    }

    /// Ob von Lumi noch Automationen in Apple Home liegen, die weg müssen, wenn alles aus ist.
    static var hasStoredAutomations: Bool { !storedAutomations.isEmpty }

    /// Fernseher in Apple Home, für „Fernseher an, Filmabend“.
    func televisions() async throws -> [Device] {
        let manager = try await loadedManager(wait: 60)
        return manager.homes.flatMap(\.accessories).flatMap { accessory in
            accessory.services.filter(\.isTelevision).map { service in
                Device(bulb: .plug(id: service.uniqueIdentifier.uuidString, name: accessory.name), roomName: accessory.room?.name, model: accessory.model)
            }
        }
    }

    /// Bringt Lumis Automationen bei der Home-Zentrale auf den Stand der Einstellungen. Unverändertes bleibt stehen,
    /// Abgeschaltetes verschwindet.
    /// - Returns: Die Namen der Automationen, die jetzt in Apple Home stehen.
    @discardableResult
    func apply(automations settings: HomeAutomations.Settings, config: HomeConfig) async throws -> [String] {
        let manager = try await loadedManager(wait: 4)
        guard let home = manager.primaryHome ?? manager.homes.first else {
            throw LightError.homeKit("Auf diesem iPhone ist kein Zuhause in Apple Home eingerichtet.")
        }
        var stored = Self.storedAutomations
        // Frühere Namen und liegengebliebene Proben einmal wegräumen.
        for trigger in home.triggers where trigger.name.hasPrefix(HomeAutomations.legacyPrefix) { try? await home.removeTrigger(trigger) }
        for set in home.actionSets where set.name.hasPrefix(HomeAutomations.legacyPrefix) { try? await home.removeActionSet(set) }
        for key in stored.keys where !HomeAutomations.names.contains(key) { stored[key] = nil }
        var all: [Found]?
        for name in HomeAutomations.names {
            let signature = HomeAutomations.signature(of: name, settings: settings, config: config)
            let existing = home.triggers.first { $0.name == name }
            if signature == stored[name], existing != nil || signature == nil { continue }
            guard let signature else {
                // Abgeschaltet: weg damit.
                if let existing { try await home.removeTrigger(existing) }
                if let set = home.actionSets.first(where: { $0.name == name }) { try await home.removeActionSet(set) }
                stored[name] = nil
                Self.storedAutomations = stored
                continue
            }
            if all == nil { all = try await services(wait: 4) }
            guard let all else { continue }
            // Zwischen Sonnenuntergang und Sonnenaufgang.
            let between = HMEventTrigger.predicate(
                forEvaluatingTriggerOccurringBetweenSignificantEvent: HMSignificantTimeEvent(significantEvent: .sunset, offset: nil),
                secondSignificantEvent: HMSignificantTimeEvent(significantEvent: .sunrise, offset: nil)
            )
            let steps: [HomeScenes.Step]
            let events: [HMEvent]
            let predicate: NSPredicate?
            switch name {
            case HomeAutomations.tvName:
                guard let tv = settings.tv, let tvSteps = HomeAutomations.tvSteps(config: config) else { continue }
                steps = tvSteps
                events = [HMCharacteristicEvent(characteristic: try power(of: tv, in: manager), triggerValue: NSNumber(value: 1))]
                predicate = between
            case HomeAutomations.tvOffEveningName, HomeAutomations.tvOffNightName, HomeAutomations.tvOffDayName:
                // Abends Deckenlicht, nachts Nachtlicht, sonst alles aus.
                let off = switch name {
                case HomeAutomations.tvOffEveningName: HomeAutomations.tvOffEveningSteps(config: config)
                case HomeAutomations.tvOffNightName: HomeAutomations.tvOffNightSteps(config: config)
                default: HomeAutomations.tvOffDaySteps(config: config)
                }
                guard let tv = settings.tv, let off, let window = HomeAutomations.window(of: name) else { continue }
                steps = off
                events = [HMCharacteristicEvent(characteristic: try power(of: tv, in: manager), triggerValue: NSNumber(value: 0))]
                predicate = Self.predicate(for: window)
                GoveeLog.note("Apple Home: „\(name)“ gilt \(window.label) → \(predicate?.predicateFormat.replacingOccurrences(of: "\n", with: " ") ?? "-")")
            case HomeAutomations.leaveName:
                steps = HomeAutomations.leaveSteps(config: config)
                events = [HMPresenceEvent(presenceEventType: .lastExit, presenceUserType: .homeUsers)]
                predicate = nil
            case HomeAutomations.arriveName:
                guard let hall = HomeAutomations.hallSteps(config: config) else { continue }
                steps = hall
                events = [HMPresenceEvent(presenceEventType: .firstEntry, presenceUserType: .homeUsers)]
                predicate = between
            default:
                continue
            }
            try await retrying("Automation „\(name)“") {
                let set = try await actionSet(named: name, steps: steps, in: home, services: all)
                if let trigger = home.triggers.first(where: { $0.name == name }) as? HMEventTrigger {
                    // An Ort und Stelle ändern: Löschen und Neuanlegen unter demselben Namen lässt die Zentrale mit einem
                    // alten Stand zurück, danach feuert nichts mehr.
                    try await trigger.updateEvents(events)
                    try await trigger.updatePredicate(predicate)
                    for other in trigger.actionSets where other.uniqueIdentifier != set.uniqueIdentifier { try await trigger.removeActionSet(other) }
                    if !trigger.actionSets.contains(where: { $0.uniqueIdentifier == set.uniqueIdentifier }) { try await trigger.addActionSet(set) }
                    try await trigger.enable(true)
                } else {
                    try await add(trigger: HMEventTrigger(name: name, events: events, end: nil, recurrences: nil, predicate: predicate), set: set, to: home)
                }
            }
            stored[name] = signature
            Self.storedAutomations = stored
            GoveeLog.note("Apple Home: Automation „\(name)“ hinterlegt")
        }
        return stored.keys.sorted()
    }

    private func actionSet(named name: String, steps: [HomeScenes.Step], in home: HMHome, services all: [Found]) async throws -> HMActionSet {
        // Ein Rest vom vorigen Versuch gleichen Namens wird geleert und neu gefüllt.
        let set: HMActionSet
        if let existing = home.actionSets.first(where: { $0.name == name }) {
            set = existing
            for action in existing.actions { try await existing.removeAction(action) }
        } else {
            set = try await home.addActionSet(named: name)
        }
        for step in steps {
            guard let found = Self.match(step.bulb, in: all) else { continue }
            for command in step.commands {
                for write in HomeKitLight.writes(for: command, features: found.features) {
                    guard let characteristic = found.characteristic(Self.characteristicType(of: write)) else { continue }
                    try await set.addAction(HMCharacteristicWriteAction(characteristic: characteristic, targetValue: Self.value(of: write)))
                }
            }
        }
        return set
    }

    /// Eine Probe-Automation ohne Fernseher: Geht diese Lampe in Apple Home an, setzt die Zentrale sie auf 50 Prozent. So
    /// zeigt sich, ob Lumis Automationen bei der Zentrale überhaupt auslösen. `removeProbe()` räumt sie wieder weg.
    nonisolated static let probeName = HomeAutomations.prefix + "Probe"

    /// Mit `tv` hängt die Probe am Einschalten des Fernsehers statt am Einschalten der Lampe, mit `window` bekommt sie
    /// dieselbe Zeitbedingung wie eine „Fernseher aus“-Stufe.
    func addProbe(for bulb: Bulb, tv: HomeKitLink? = nil, window: HomeAutomations.Window? = nil, brightness level: Int = 50, name: String = probeName) async throws {
        let manager = try await loadedManager(wait: 4)
        guard let home = manager.primaryHome ?? manager.homes.first else {
            throw LightError.homeKit("Auf diesem iPhone ist kein Zuhause in Apple Home eingerichtet.")
        }
        let found = try await find(bulb, wait: 4)
        guard let power = found.characteristic(HMCharacteristicTypePowerState), let brightness = found.characteristic(HMCharacteristicTypeBrightness) else {
            throw LightError.homeKit("„\(bulb.name)“ hat in Apple Home keinen Schalter mit Helligkeit.")
        }
        try await removeProbe(named: name)
        let set = try await home.addActionSet(named: name)
        try await set.addAction(HMCharacteristicWriteAction(characteristic: power, targetValue: NSNumber(value: true)))
        try await set.addAction(HMCharacteristicWriteAction(characteristic: brightness, targetValue: NSNumber(value: level)))
        let event = if let tv {
            HMCharacteristicEvent(characteristic: try self.power(of: tv, in: manager), triggerValue: NSNumber(value: 1))
        } else {
            HMCharacteristicEvent(characteristic: power, triggerValue: NSNumber(value: true))
        }
        // Anfang gleich Ende heißt hier: nur „nach dem Anfang“, die einfachste Bedingung.
        let predicate = window.map { $0.start == $0.end ? Self.after($0.start) : Self.predicate(for: $0) }
        try await add(trigger: HMEventTrigger(name: name, events: [event], end: nil, recurrences: nil, predicate: predicate), set: set, to: home)
        GoveeLog.note("Apple Home: Probe „\(name)“ hängt an \(tv?.name ?? bulb.name), Bedingung \(predicate?.predicateFormat.replacingOccurrences(of: "\n", with: " ") ?? "keine")")
    }

    /// Ohne Namen gehen alle Proben weg.
    func removeProbe(named name: String? = nil) async throws {
        let manager = try await loadedManager(wait: 4)
        for home in manager.homes {
            for trigger in home.triggers where name.map({ trigger.name == $0 }) ?? trigger.name.hasPrefix(Self.probeName) { try await home.removeTrigger(trigger) }
            for set in home.actionSets where name.map({ set.name == $0 }) ?? set.name.hasPrefix(Self.probeName) { try await home.removeActionSet(set) }
        }
    }

    /// Fernseher in Apple Home mit Erreichbarkeit und „Aktiv“-Wert, dazu Lumis Automationen mit letztem Auslösen. Für den
    /// Testkanal, wenn eine Automation nicht anspringt.
    func televisionReport() async throws -> [String] {
        let manager = try await loadedManager(wait: 10)
        var lines: [String] = []
        for accessory in manager.homes.flatMap(\.accessories) {
            for service in accessory.services where service.isTelevision {
                var value = "-"
                if let active = service.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeActive }) {
                    do {
                        try await active.readValue()
                        value = active.value.map { "\($0)" } ?? "nil"
                    } catch {
                        value = "Lesen: \(error.localizedDescription)"
                    }
                }
                lines.append("Fernseher „\(accessory.name)“ erreichbar \(accessory.isReachable), Aktiv \(value), Dienst \(service.uniqueIdentifier.uuidString)")
            }
        }
        let clock = DateFormatter(); clock.dateFormat = "dd.MM. HH:mm:ss"
        for home in manager.homes {
            let hub = switch home.homeHubState {
            case .connected: "verbunden"
            case .disconnected: "getrennt"
            default: "keine"
            }
            lines.append("Zuhause „\(home.name)“: Zentrale \(hub), \(home.triggers.count) Automationen, \(home.actionSets.count) Szenen")
            for trigger in home.triggers {
                let condition = (trigger as? HMEventTrigger)?.predicate?.predicateFormat.replacingOccurrences(of: "\n", with: " ") ?? "-"
                let kind = trigger is HMEventTrigger ? "Ereignis" : trigger is HMTimerTrigger ? "Zeit" : "?"
                let sets = trigger.actionSets.map(\.name).joined(separator: ", ")
                lines.append("Automation „\(trigger.name)“ (\(kind)) an \(trigger.isEnabled), zuletzt \(trigger.lastFireDate.map(clock.string) ?? "nie"), Szenen [\(sets)], Bedingung \(condition)")
            }
        }
        return lines
    }

    /// Die Bedingung zu einem Zeitfenster. Zwei Uhrzeiten gehen auch über Mitternacht, zwei Sonnenstände ebenso; gemischt
    /// („Sonnenuntergang bis 22 Uhr“) wird daraus „nach dem einen und vor dem anderen“, das gilt nur innerhalb eines Tages.
    private static func predicate(for window: HomeAutomations.Window) -> NSPredicate {
        switch (window.start, window.end) {
        case (.time(let h1, let m1), .time(let h2, let m2)):
            return self.window(from: DateComponents(hour: h1, minute: m1), to: DateComponents(hour: h2, minute: m2))
        case (.sunset, .sunrise), (.sunrise, .sunset):
            return HMEventTrigger.predicate(forEvaluatingTriggerOccurringBetweenSignificantEvent: significant(window.start), secondSignificantEvent: significant(window.end))
        default:
            return NSCompoundPredicate(andPredicateWithSubpredicates: [after(window.start), before(window.end)])
        }
    }

    private static func significant(_ bound: HomeAutomations.Bound) -> HMSignificantTimeEvent {
        HMSignificantTimeEvent(significantEvent: bound == .sunrise ? .sunrise : .sunset, offset: nil)
    }

    private static func after(_ bound: HomeAutomations.Bound) -> NSPredicate {
        if case .time(let hour, let minute) = bound { return HMEventTrigger.predicateForEvaluatingTrigger(occurringAfter: DateComponents(hour: hour, minute: minute)) }
        return classPredicate("predicateForEvaluatingTriggerOccurringAfterSignificantEvent:", significant(bound))
            ?? HMEventTrigger.predicateForEvaluatingTrigger(occurringAfter: (bound == .sunrise ? HMSignificantEvent.sunrise : HMSignificantEvent.sunset).rawValue, applyingOffset: nil)
    }

    private static func before(_ bound: HomeAutomations.Bound) -> NSPredicate {
        if case .time(let hour, let minute) = bound { return HMEventTrigger.predicateForEvaluatingTrigger(occurringBefore: DateComponents(hour: hour, minute: minute)) }
        return classPredicate("predicateForEvaluatingTriggerOccurringBeforeSignificantEvent:", significant(bound))
            ?? HMEventTrigger.predicateForEvaluatingTrigger(occurringBefore: (bound == .sunrise ? HMSignificantEvent.sunrise : HMSignificantEvent.sunset).rawValue, applyingOffset: nil)
    }

    /// Eine Bedingung über die Objective-C-Laufzeit, für HomeKit-Methoden ohne verlässlichen Swift-Namen.
    private static func classPredicate(_ selectorName: String, _ first: AnyObject, _ second: AnyObject? = nil) -> NSPredicate? {
        let selector = NSSelectorFromString(selectorName)
        guard HMEventTrigger.responds(to: selector) else { return nil }
        let result = second.map { (HMEventTrigger.self as AnyObject).perform(selector, with: first, with: $0) }
            ?? (HMEventTrigger.self as AnyObject).perform(selector, with: first)
        return result?.takeUnretainedValue() as? NSPredicate
    }

    /// Zeitfenster für einen Auslöser, auch über Mitternacht hinweg, wie es die Home-App selbst anlegt. Die HomeKit-Methode
    /// dafür hat keinen verlässlichen Swift-Namen, deshalb über die Objective-C-Laufzeit; zur Not bleibt ein Fenster
    /// innerhalb eines Tages aus „nach“ und „vor“.
    private static func window(from start: DateComponents, to end: DateComponents) -> NSPredicate {
        if let predicate = classPredicate("predicateForEvaluatingTriggerOccurringBetweenDateWithComponents:secondDateWithComponents:", start as NSDateComponents, end as NSDateComponents) {
            return predicate
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [
            HMEventTrigger.predicateForEvaluatingTrigger(occurringAfter: start),
            HMEventTrigger.predicateForEvaluatingTrigger(occurringBefore: end),
        ])
    }

    /// Der Schalter des Fernsehers in Apple Home: „Aktiv“, bei älteren Geräten der Strom.
    private func power(of tv: HomeKitLink, in manager: HMHomeManager) throws -> HMCharacteristic {
        let television = manager.homes.flatMap(\.accessories).flatMap(\.services).first { $0.uniqueIdentifier.uuidString == tv.service }
            ?? manager.homes.flatMap(\.accessories).first { $0.name == tv.name }?.services.first(where: \.isTelevision)
        guard let active = television?.characteristics.first(where: { $0.characteristicType == HMCharacteristicTypeActive || $0.characteristicType == HMCharacteristicTypePowerState }) else {
            throw LightError.homeKit("„\(tv.name)“ gibt es in Apple Home auf diesem iPhone nicht oder er lässt sich dort nicht schalten.")
        }
        return active
    }

    private func add(trigger: HMEventTrigger, set: HMActionSet, to home: HMHome) async throws {
        // Ein Rest vom vorigen Versuch gleichen Namens geht vorher weg.
        if let old = home.triggers.first(where: { $0.name == trigger.name }) { try await home.removeTrigger(old) }
        try await home.addTrigger(trigger)
        try await trigger.addActionSet(set)
        try await trigger.enable(true)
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

        guard let power = try await find(plan.bulb, wait: 4).characteristic(HMCharacteristicTypePowerState) else {
            throw LightError.homeKit("„\(plan.bulb.name)“ lässt sich in Apple Home nicht schalten.")
        }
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
    var isLight: Bool { serviceType == HMServiceTypeLightbulb }
    /// Fernseher nach HomeKit: der Fernseh-Dienst, mit „Aktiv“ zum Ein- und Ausschalten.
    var isTelevision: Bool {
        serviceType == "000000D8-0000-1000-8000-0026BB765291" && characteristics.contains { $0.characteristicType == HMCharacteristicTypeActive }
    }
}
