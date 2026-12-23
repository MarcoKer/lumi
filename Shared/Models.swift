import Foundation

/// Eine einzelne Govee-Glühbirne, so wie sie die Cloud meldet, oder eine Steckdose aus Apple Home.
struct Bulb: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var sku: String
    var name: String
    var supportsBrightness = true
    var supportsColor = true
    var kelvinMin: Int? = 2700
    var kelvinMax: Int? = 6500
    /// Zahl der einzeln schaltbaren Abschnitte, etwa bei Stehlampen von unten nach oben. Fehlt bei einfachen Birnen.
    var segments: Int?
    /// Modell laut Apple Home, etwa „H14C1“. Bei Govee-Birnen steht das in `sku`.
    var model: String?
    /// Dieselbe Govee-Birne hängt auch in Apple Home: Dann schaltet Lumi sie dort und hört dort mit, Govee bleibt für
    /// Aufwachlicht, Abschnitte, Effekte und das Widget.
    var homeKit: HomeKitLink?

    var supportsKelvin: Bool { kelvinMin != nil && kelvinMax != nil }
    /// Abschnitte, die sich nacheinander einschalten lassen.
    var fillsBySegments: Bool { (segments ?? 0) >= 5 }

    private static let homeKitPrefix = "homekit:"
    private static let plugSKU = "HomeKit"
    static let homeKitLightSKU = "Apple Home"

    /// Aus Apple Home statt von Govee: eine Steckdose oder eine Lampe, etwa per Matter.
    var isHomeKit: Bool { id.hasPrefix(Self.homeKitPrefix) }

    /// Steckdosen kennen nur an und aus.
    var isPlug: Bool { isHomeKit && sku == Self.plugSKU }

    /// Eine Lampe aus Apple Home, die wie eine Govee-Birne leuchtet, dimmt und Farben annimmt.
    var isHomeKitLight: Bool { isHomeKit && !isPlug }

    static func plug(id: String, name: String) -> Bulb {
        Bulb(id: homeKitPrefix + id, sku: plugSKU, name: name, supportsBrightness: false, supportsColor: false, kelvinMin: nil, kelvinMax: nil)
    }

    static func homeKitLight(
        id: String, name: String, supportsBrightness: Bool, supportsColor: Bool, kelvinMin: Int?, kelvinMax: Int?, model: String? = nil
    ) -> Bulb {
        Bulb(id: homeKitPrefix + id, sku: homeKitLightSKU, name: name, supportsBrightness: supportsBrightness,
             supportsColor: supportsColor, kelvinMin: kelvinMin, kelvinMax: kelvinMax, model: model)
    }

    /// Kennung in Apple Home.
    var homeKitID: String { String(id.dropFirst(Self.homeKitPrefix.count)) }

    /// Wo die Birne in Apple Home zu finden ist: bei Geräten nur aus Apple Home aus der Kennung, bei Govee-Birnen aus der
    /// Verknüpfung. `nil` heißt: nur Govee.
    var homeKitLink: HomeKitLink? { isHomeKit ? homeKit ?? HomeKitLink(service: homeKitID, name: name) : homeKit }

    /// Ob Apple Home die Birne schalten und melden kann.
    var usesHomeKit: Bool { homeKitLink != nil }

    func clampKelvin(_ value: Int) -> Int {
        min(max(value, kelvinMin ?? 2700), kelvinMax ?? 6500)
    }
}

/// Der Platz einer Birne in Apple Home. Die Kennung gilt nur auf einem iPhone, das zweite findet die Birne am Namen.
struct HomeKitLink: Codable, Hashable, Sendable {
    /// Kennung des Dienstes in Apple Home.
    var service: String
    /// Name in Apple Home, so wie die Home-App ihn zeigt.
    var name: String
}

/// Eine Lampe im Zimmer. Sie kann aus mehreren Birnen bestehen, die immer gemeinsam geschaltet werden.
struct Lamp: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var bulbIDs: [String]
    var roomID: UUID?
    /// `false`, wenn „Raum aus“ und „Alles aus“ dieses Gerät in Ruhe lassen. Standard bei Steckdosen.
    var joinsRoom: Bool?
    /// Echte Zahl der Abschnitte, wenn Govee mehr meldet, als die Lampe hat (die H6076 meldet 15, hat 7).
    var segments: Int?
}

struct Room: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var symbol = "sofa.fill"
    /// Ein zweiter Lumi-Raum im selben offenen Zimmer, etwa Essbereich und Wohnbereich. Stimmungen wie Filmabend und
    /// Essenszeit nehmen dann Rücksicht auf die Lampen nebenan.
    var sharesSpaceWith: UUID?

    /// „im Wohnzimmer“, „in der Küche“, „auf dem Balkon“
    var spokenPlace: String {
        let word = name.lowercased(with: Locale(identifier: "de_DE"))
        func ends(_ endings: String...) -> Bool { endings.contains { word.hasSuffix($0) } }
        if ends("terrasse", "galerie", "veranda", "empore") { return "auf der \(name)" }
        if ends("balkon", "dachboden", "speicher") { return "auf dem \(name)" }
        let isFeminine = ends("küche", "diele", "garage", "werkstatt", "toilette", "kammer", "ecke", "stube", "halle", "lounge",
                              "bibliothek", "sauna", "wohnung", "nische", "waschküche", "bar")
        return "\(isFeminine ? "in der" : "im") \(name)"
    }
}

struct BulbState: Codable, Hashable, Sendable {
    var isOn: Bool?
    var brightness: Int?
    var rgb: Int?
    /// Gesetzt, wenn die Birne gerade weiß leuchtet. Im Farbmodus `nil`.
    var kelvin: Int?
    /// Name des laufenden Govee-Effekts.
    var effect: String?
    var isOnline: Bool?
    var updatedAt = Date.distantPast
}

enum LightTarget: Hashable, Sendable {
    /// Kein Raum genannt: der eingestellte Siri-Raum, sonst alle Lampen.
    case automatic
    case all
    case room(UUID)
    case lamp(UUID)

    var id: String {
        switch self {
        case .automatic: "auto"
        case .all: "all"
        case .room(let id): "room:\(id.uuidString)"
        case .lamp(let id): "lamp:\(id.uuidString)"
        }
    }

    init?(id: String) {
        switch id {
        case "auto": self = .automatic
        case "all": self = .all
        default:
            let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let uuid = UUID(uuidString: parts[1]) else { return nil }
            switch parts[0] {
            case "room": self = .room(uuid)
            case "lamp": self = .lamp(uuid)
            default: return nil
            }
        }
    }
}

struct HomeConfig: Codable, Hashable, Sendable {
    var bulbs: [Bulb] = []
    var lamps: [Lamp] = []
    var rooms: [Room] = []
    var siriRoomID: UUID?
    var isDemo = false
    var scenes: [CustomScene] = []
    /// Was einzelne Lampen bei einer fertigen Stimmung anders machen, etwa die Deckenlampe aus beim Filmabend.
    var tunings: [SceneTuning] = []
    /// Lichteffekte je Govee-Modell.
    var effects: [String: [LightEffect]] = [:]
    /// Wohin „Herz senden“ geht, ID eines `LightTarget`.
    var heartTargetID: String?
    var anniversary: Date?
    var pet = Pet.cat
    /// Govee-Birnen, die Lumi nicht mehr zeigt, weil dieselbe Birne über Apple Home läuft.
    var hiddenBulbs: [Bulb] = []

    enum Pet: String, Codable, CaseIterable, Sendable {
        case cat, dog, none

        var title: String {
            switch self {
            case .cat: "Katze"
            case .dog: "Hund"
            case .none: "Keins"
            }
        }
    }

    /// Standard fürs Herz: das Schlafzimmer, sonst alle Lampen.
    var heartTarget: LightTarget {
        if let id = heartTargetID, let target = LightTarget(id: id), !lamps(for: target).isEmpty { return target }
        if let bedroom = rooms.first(where: { $0.symbol == "bed.double.fill" }) { return .room(bedroom.id) }
        return .all
    }

    func room(_ id: UUID?) -> Room? { rooms.first { $0.id == id } }
    func lamp(_ id: UUID?) -> Lamp? { lamps.first { $0.id == id } }
    func lamps(in roomID: UUID?) -> [Lamp] { lamps.filter { $0.roomID == roomID } }

    /// Der Raum, der mit diesem im selben offenen Zimmer liegt, egal wer von beiden es eingetragen hat.
    func partnerRoom(of roomID: UUID) -> Room? {
        if let id = room(roomID)?.sharesSpaceWith, id != roomID, let partner = room(id) { return partner }
        return rooms.first { $0.sharesSpaceWith == roomID && $0.id != roomID }
    }

    /// Wohnbereich: dort läuft der Fernseher.
    func isLivingRoom(_ room: Room) -> Bool {
        let name = room.name.lowercased(with: Locale(identifier: "de_DE"))
        return room.symbol == "sofa.fill" || name.contains("wohn") || name.contains("living")
    }

    /// Essbereich oder Küche: dort wird gegessen.
    func isDiningRoom(_ room: Room) -> Bool {
        let name = room.name.lowercased(with: Locale(identifier: "de_DE"))
        return room.symbol == "fork.knife" || name.contains("ess") || name.contains("küche") || name.contains("dining")
    }

    func bulbs(of lamp: Lamp) -> [Bulb] {
        lamp.bulbIDs.compactMap { id in bulbs.first { $0.id == id } }
    }

    func resolve(_ target: LightTarget) -> LightTarget {
        guard target == .automatic else { return target }
        if let room = room(siriRoomID) { return .room(room.id) }
        return .all
    }

    /// Lampen ohne Steckdosen, von Govee und aus Apple Home.
    var lights: [Bulb] { bulbs.filter { !$0.isPlug } }
    var plugs: [Bulb] { bulbs.filter(\.isPlug) }
    /// Birnen aus dem Govee-Konto: die einzigen, die Govees Cloud und das WLAN erreichen. Verknüpfte sind dabei.
    var goveeBulbs: [Bulb] { bulbs.filter { !$0.isHomeKit } }
    /// Govee-Birnen, die Apple Home nicht kennt.
    var goveeOnlyBulbs: [Bulb] { bulbs.filter { !$0.usesHomeKit } }
    /// Alles, was nur in Apple Home hängt: Steckdosen und Lampen ohne Govee.
    var homeKitBulbs: [Bulb] { bulbs.filter(\.isHomeKit) }
    var homeKitLights: [Bulb] { bulbs.filter(\.isHomeKitLight) }
    /// Govee-Birnen, die auch in Apple Home hängen.
    var linkedBulbs: [Bulb] { bulbs.filter { $0.homeKit != nil && !$0.isHomeKit } }
    /// Alles, was Apple Home schalten und melden kann, mit oder ohne Govee.
    var appleHomeBulbs: [Bulb] { bulbs.filter(\.usesHomeKit) }

    func isPlug(_ lamp: Lamp) -> Bool { lamp.bulbIDs.contains { id in plugs.contains { $0.id == id } } }

    /// Eine Leuchte, die nur aus Apple Home besteht.
    func isHomeKit(_ lamp: Lamp) -> Bool {
        !lamp.bulbIDs.isEmpty && lamp.bulbIDs.allSatisfy { id in homeKitBulbs.contains { $0.id == id } }
    }

    /// Ob im Ziel etwas aus Apple Home hängt. Das Widget kann es dann nicht selbst schalten und reicht an die App weiter.
    func needsApp(for target: LightTarget) -> Bool {
        lamps(for: target).flatMap(bulbs).contains(where: \.isHomeKit)
    }

    /// Was gemeinsam schaltet. Steckdosen sind nur dabei, wenn das so eingestellt ist.
    func lamps(for target: LightTarget) -> [Lamp] {
        switch resolve(target) {
        case .automatic, .all: return lamps.filter { $0.joinsRoom != false }
        case .room(let id):
            let all = lamps(in: id), joined = all.filter { $0.joinsRoom != false }
            return joined.isEmpty ? all : joined
        case .lamp(let id): return lamps.filter { $0.id == id }
        }
    }

    /// Alle Lampen im Ziel, auch Steckdosen, die sonst nicht mitschalten.
    func allLamps(in target: LightTarget) -> [Lamp] {
        switch resolve(target) {
        case .automatic, .all: lamps
        case .room(let id): lamps(in: id)
        case .lamp(let id): lamps.filter { $0.id == id }
        }
    }

    /// Birnen im Ziel, ohne Steckdosen: für alles, was leuchten, dimmen oder pulsieren soll.
    func lights(for target: LightTarget) -> [Bulb] {
        lamps(for: target).flatMap(bulbs).filter { !$0.isPlug }
    }

    /// Birnen, die iOS ohne Lumi schalten kann, über die Govee-Cloud: für Einschlaf-Timer und Aufwachlicht.
    /// Lampen aus Apple Home fehlen, die erreicht Lumi nur, solange sie selbst läuft.
    func backgroundLights(for target: LightTarget) -> [Bulb] {
        lights(for: target).filter { !$0.isHomeKit }
    }

    /// Die Birnen je Leuchte fürs Aufwachlicht, Steckdosen und Apple Home ausgenommen. Leuchten ohne Birne fehlen.
    /// Hat jemand die echte Zahl der Abschnitte eingetragen, gilt sie statt der Angabe von Govee.
    func lightGroups(for target: LightTarget) -> [[Bulb]] {
        lamps(for: target).map { lamp in
            bulbs(of: lamp).filter { !$0.isPlug && !$0.isHomeKit }.map { bulb in
                var bulb = bulb
                if let count = lamp.segments, bulb.segments != nil { bulb.segments = count }
                return bulb
            }
        }.filter { !$0.isEmpty }
    }

    /// Eigene Stimmungen, die eine Lampe im Ziel betreffen.
    func customScenes(for target: LightTarget) -> [CustomScene] {
        let ids = Set(allLamps(in: target).flatMap(\.bulbIDs))
        return scenes.filter { !ids.isDisjoint(with: $0.bulbs.keys) }
    }

    /// Effekte, die mindestens eine Birne im Ziel beherrscht.
    func effectNames(for target: LightTarget) -> [String] {
        var names: [String] = []
        for sku in Set(lamps(for: target).flatMap(bulbs).map(\.sku)).sorted() {
            for effect in effects[sku] ?? [] where !names.contains(effect.name) { names.append(effect.name) }
        }
        return names
    }

    func title(of action: LightAction) -> String {
        if case .custom(let id) = action { return scenes.first { $0.id == id }?.name ?? "Szene" }
        return action.title
    }

    func name(of target: LightTarget) -> String {
        switch resolve(target) {
        case .automatic, .all: "Alle Lampen"
        case .room(let id): room(id)?.name ?? "Raum"
        case .lamp(let id): lamp(id)?.name ?? "Lampe"
        }
    }

    /// Übernimmt die aktuelle Birnenliste. Neue Birnen werden eine eigene Lampe, verschwundene fliegen raus.
    /// Was aus Apple Home kommt, steht nicht bei Govee und bleibt erhalten. Ausgeblendete Birnen bleiben draußen.
    mutating func merge(bulbs fresh: [Bulb]) {
        // Govee weiß nichts von Apple Home, die Verknüpfung bleibt von der bekannten Birne.
        let fresh = fresh.filter { bulb in !hiddenBulbs.contains { $0.id == bulb.id } }.map { bulb in
            var bulb = bulb
            if bulb.homeKit == nil, let known = bulbs.first(where: { $0.id == bulb.id }) { bulb.homeKit = known.homeKit }
            return bulb
        } + homeKitBulbs.filter { known in !fresh.contains { $0.id == known.id } }
        bulbs = fresh
        let known = Set(fresh.map(\.id))
        for index in lamps.indices { lamps[index].bulbIDs.removeAll { !known.contains($0) } }
        lamps.removeAll { $0.bulbIDs.isEmpty }
        let assigned = Set(lamps.flatMap(\.bulbIDs))
        for bulb in fresh where !assigned.contains(bulb.id) {
            lamps.append(Lamp(name: bulb.name, bulbIDs: [bulb.id]))
        }
        let kept = Set(lamps.map(\.id))
        tunings.removeAll { !kept.contains($0.lampID) }
    }

    /// Speichert eine Lampe. Ihre Birnen werden aus anderen Lampen gelöst, freigewordene werden wieder eigene Lampen.
    mutating func save(lamp: Lamp) {
        if let index = lamps.firstIndex(where: { $0.id == lamp.id }) {
            lamps[index] = lamp
        } else {
            lamps.append(lamp)
        }
        let taken = Set(lamp.bulbIDs)
        for index in lamps.indices where lamps[index].id != lamp.id {
            lamps[index].bulbIDs.removeAll { taken.contains($0) }
        }
        merge(bulbs: bulbs)
    }

    /// Leere Namen ändern nichts.
    mutating func rename(lampID: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = lamps.firstIndex(where: { $0.id == lampID }) else { return }
        lamps[index].name = name
    }

    mutating func add(plug: Bulb, to roomID: UUID?) {
        guard !bulbs.contains(where: { $0.id == plug.id }) else { return }
        bulbs.append(plug)
        lamps.append(Lamp(name: plug.name, bulbIDs: [plug.id], roomID: roomID, joinsRoom: false))
    }

    /// Eine Lampe aus Apple Home wird eine eigene Leuchte und schaltet wie jede Lampe mit dem Raum.
    /// Heißen mehrere gleich („Govee Smart Bulb“), zählt Lumi die Leuchten durch, damit man sie auseinanderhält.
    mutating func add(light: Bulb, to roomID: UUID?) {
        guard !bulbs.contains(where: { $0.id == light.id }) else { return }
        bulbs.append(light)
        var name = light.name, count = 2
        while lamps.contains(where: { $0.name == name }) {
            name = "\(light.name) \(count)"
            count += 1
        }
        lamps.append(Lamp(name: name, bulbIDs: [light.id], roomID: roomID))
    }

    /// Apple Home hat ein Gerät umbenannt. Die Birne heißt dann auch hier so, denn am Namen findet das zweite iPhone sie.
    /// Eine Leuchte, die noch so hieß wie die Birne, zieht mit; eine selbst benannte bleibt.
    /// Bei einer verknüpften Govee-Birne ändert sich nur der Name der Verknüpfung.
    mutating func renameHomeKit(bulbID: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let index = bulbs.firstIndex(where: { $0.id == bulbID && $0.usesHomeKit }) else { return }
        guard bulbs[index].isHomeKit else {
            bulbs[index].homeKit?.name = name
            return
        }
        guard bulbs[index].name != name else { return }
        let old = bulbs[index].name
        bulbs[index].name = name
        bulbs[index].homeKit?.name = name
        for lampIndex in lamps.indices where lamps[lampIndex].bulbIDs == [bulbID] {
            let lampName = lamps[lampIndex].name
            guard lampName == old || (lampName.hasPrefix(old + " ") && Int(lampName.dropFirst(old.count + 1)) != nil) else { continue }
            var fresh = name, count = 2
            while lamps.contains(where: { $0.name == fresh && $0.id != lamps[lampIndex].id }) {
                fresh = "\(name) \(count)"
                count += 1
            }
            lamps[lampIndex].name = fresh
        }
    }

    /// Nimmt eine Steckdose oder Lampe aus Apple Home wieder aus Lumi heraus. In Apple Home bleibt sie.
    mutating func removeHomeKit(_ lamp: Lamp) {
        bulbs.removeAll { $0.isHomeKit && lamp.bulbIDs.contains($0.id) }
        merge(bulbs: bulbs)
    }

    /// Govee-Birnen, die dieselbe Lampe sein könnten wie diese aus Apple Home: bei gleichem Namen genau die eine,
    /// sonst alle noch nicht verknüpften desselben Modells (die vier Esszimmer-Birnen heißen in Apple Home alle
    /// „Govee Smart Bulb“, bei Govee „Esslampe“ und so weiter). Die erste ist der beste Vorschlag.
    func twins(of light: Bulb) -> [Bulb] {
        guard linked(to: light) == nil else { return [] }
        let name = light.name.trimmingCharacters(in: .whitespaces)
        let free = goveeOnlyBulbs
        if let match = free.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return [match] }
        guard let model = light.model?.trimmingCharacters(in: .whitespaces), !model.isEmpty else { return [] }
        return free.filter { $0.sku.caseInsensitiveCompare(model) == .orderedSame }
    }

    /// Die Govee-Birne, die schon mit dieser Lampe aus Apple Home verknüpft ist.
    func linked(to light: Bulb) -> Bulb? {
        guard let service = light.homeKitLink?.service else { return nil }
        return linkedBulbs.first { $0.homeKit?.service == service }
    }

    /// Verknüpft eine Govee-Birne mit derselben Lampe in Apple Home. Die Govee-Birne bleibt die Birne in Lumi,
    /// bekommt aber Apple Homes Kennung und Namen dazu. Eine Verknüpfung mit derselben Lampe anderswo wird gelöst.
    mutating func link(goveeID: String, to light: Bulb) {
        guard let link = light.homeKitLink, let index = bulbs.firstIndex(where: { $0.id == goveeID && !$0.isHomeKit }) else { return }
        for other in bulbs.indices where bulbs[other].homeKit?.service == link.service { bulbs[other].homeKit = nil }
        bulbs[index].homeKit = link
        // War die Lampe aus Apple Home schon für sich in Lumi, ist sie jetzt doppelt.
        if let standalone = bulbs.first(where: { $0.isHomeKit && $0.homeKitID == link.service }),
           let lamp = lamps.first(where: { $0.bulbIDs == [standalone.id] }) {
            removeHomeKit(lamp)
        }
    }

    mutating func unlink(goveeID: String) {
        guard let index = bulbs.firstIndex(where: { $0.id == goveeID }) else { return }
        bulbs[index].homeKit = nil
    }

    /// Blendet Govee-Birnen aus, etwa den Zwilling einer Lampe aus Apple Home. Ihre Leuchte verschwindet mit.
    mutating func hide(bulbIDs: some Sequence<String>) {
        for id in bulbIDs {
            guard let bulb = bulbs.first(where: { $0.id == id && !$0.isHomeKit }), !hiddenBulbs.contains(bulb) else { continue }
            hiddenBulbs.append(bulb)
        }
        merge(bulbs: bulbs)
    }

    /// Holt eine ausgeblendete Birne als eigene Leuchte zurück.
    mutating func unhide(_ bulb: Bulb) {
        hiddenBulbs.removeAll { $0.id == bulb.id }
        merge(bulbs: bulbs + [bulb])
    }

    /// Fürs Widget: Apple lässt HomeKit dort nicht zu. Lampen aus Apple Home bleiben zum Anzeigen, geschaltet werden
    /// sie über die App, siehe `needsApp(for:)`.
    func withoutPlugs() -> HomeConfig {
        guard !plugs.isEmpty else { return self }
        var copy = self
        copy.bulbs = lights
        copy.merge(bulbs: copy.bulbs)
        return copy
    }

    /// Für die Uhr, die nur Govee erreicht.
    func withoutHomeKit() -> HomeConfig {
        guard !homeKitBulbs.isEmpty else { return self }
        var copy = self
        copy.bulbs = goveeBulbs
        copy.merge(bulbs: copy.bulbs)
        return copy
    }

    mutating func delete(roomID: UUID) {
        rooms.removeAll { $0.id == roomID }
        for index in lamps.indices where lamps[index].roomID == roomID { lamps[index].roomID = nil }
        if siriRoomID == roomID { siriRoomID = nil }
    }
}

extension HomeConfig {
    /// Felder, die in einer älteren Datei fehlen, bekommen ihren Standardwert.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        bulbs = try values.decode([Bulb].self, forKey: .bulbs)
        lamps = try values.decode([Lamp].self, forKey: .lamps)
        rooms = try values.decode([Room].self, forKey: .rooms)
        siriRoomID = try values.decodeIfPresent(UUID.self, forKey: .siriRoomID)
        isDemo = try values.decodeIfPresent(Bool.self, forKey: .isDemo) ?? false
        scenes = try values.decodeIfPresent([CustomScene].self, forKey: .scenes) ?? []
        tunings = try values.decodeIfPresent([SceneTuning].self, forKey: .tunings) ?? []
        effects = try values.decodeIfPresent([String: [LightEffect]].self, forKey: .effects) ?? [:]
        heartTargetID = try values.decodeIfPresent(String.self, forKey: .heartTargetID)
        anniversary = try values.decodeIfPresent(Date.self, forKey: .anniversary)
        pet = try values.decodeIfPresent(Pet.self, forKey: .pet) ?? .cat
        hiddenBulbs = try values.decodeIfPresent([Bulb].self, forKey: .hiddenBulbs) ?? []
    }
}

/// Zusammengefasster Zustand einer oder mehrerer Lampen für die Anzeige.
struct LightSummary: Hashable, Sendable {
    var lampCount = 0
    var lampsOn = 0
    var brightness: Int?
    var kelvin: Int?
    var rgb: Int?
    var effect: String?
    var offlineBulbs = 0

    var isOn: Bool { lampsOn > 0 }

    /// Farbe, in der das Licht gerade leuchtet.
    private(set) var displayRGB = ColorMath.displayRGB(kelvin: 2700)

    init(lamps: [Lamp], states: [String: BulbState]) {
        lampCount = lamps.count
        // Offline-Birnen meldet Govee mit ihrem letzten Stand, der zählt nicht.
        func shines(_ state: BulbState?) -> Bool { state?.isOn == true && state?.isOnline != false }
        let lit = lamps.filter { lamp in lamp.bulbIDs.contains { shines(states[$0]) } }
        lampsOn = lit.count
        let litStates = lit.flatMap(\.bulbIDs).compactMap { states[$0] }.filter { shines($0) }
        let levels = litStates.compactMap(\.brightness)
        if !levels.isEmpty { brightness = levels.reduce(0, +) / levels.count }
        // Steckdosen haben keine Helligkeit und bestimmen die Farbe nur, wenn sonst nichts leuchtet.
        let first = litStates.first { $0.brightness != nil } ?? litStates.first
        kelvin = first?.kelvin
        rgb = kelvin == nil ? first?.rgb : nil
        effect = first?.effect
        if let first { displayRGB = first.displayRGB }
        offlineBulbs = lamps.flatMap(\.bulbIDs).filter { states[$0]?.isOnline == false }.count
    }
}
