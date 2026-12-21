import Foundation

/// Eine einzelne Govee-Glühbirne, so wie sie die Cloud meldet.
struct Bulb: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var sku: String
    var name: String
    var supportsBrightness = true
    var supportsColor = true
    var kelvinMin: Int? = 2700
    var kelvinMax: Int? = 6500

    var supportsKelvin: Bool { kelvinMin != nil && kelvinMax != nil }

    func clampKelvin(_ value: Int) -> Int {
        min(max(value, kelvinMin ?? 2700), kelvinMax ?? 6500)
    }
}

/// Eine Lampe im Zimmer. Sie kann aus mehreren Birnen bestehen, die immer gemeinsam geschaltet werden.
struct Lamp: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var bulbIDs: [String]
    var roomID: UUID?
}

struct Room: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var symbol = "sofa.fill"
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
    /// Lichteffekte je Govee-Modell.
    var effects: [String: [LightEffect]] = [:]
    /// Wohin „Herz senden“ geht, ID eines `LightTarget`.
    var heartTargetID: String?
    var anniversary: Date?
    var pet = Pet.cat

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

    func bulbs(of lamp: Lamp) -> [Bulb] {
        lamp.bulbIDs.compactMap { id in bulbs.first { $0.id == id } }
    }

    func resolve(_ target: LightTarget) -> LightTarget {
        guard target == .automatic else { return target }
        if let room = room(siriRoomID) { return .room(room.id) }
        return .all
    }

    func lamps(for target: LightTarget) -> [Lamp] {
        switch resolve(target) {
        case .automatic, .all: lamps
        case .room(let id): lamps(in: id)
        case .lamp(let id): lamps.filter { $0.id == id }
        }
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
    mutating func merge(bulbs fresh: [Bulb]) {
        bulbs = fresh
        let known = Set(fresh.map(\.id))
        for index in lamps.indices { lamps[index].bulbIDs.removeAll { !known.contains($0) } }
        lamps.removeAll { $0.bulbIDs.isEmpty }
        let assigned = Set(lamps.flatMap(\.bulbIDs))
        for bulb in fresh where !assigned.contains(bulb.id) {
            lamps.append(Lamp(name: bulb.name, bulbIDs: [bulb.id]))
        }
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
        effects = try values.decodeIfPresent([String: [LightEffect]].self, forKey: .effects) ?? [:]
        heartTargetID = try values.decodeIfPresent(String.self, forKey: .heartTargetID)
        anniversary = try values.decodeIfPresent(Date.self, forKey: .anniversary)
        pet = try values.decodeIfPresent(Pet.self, forKey: .pet) ?? .cat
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
        kelvin = litStates.first?.kelvin
        rgb = kelvin == nil ? litStates.first?.rgb : nil
        effect = litStates.first?.effect
        if let first = litStates.first { displayRGB = first.displayRGB }
        offlineBulbs = lamps.flatMap(\.bulbIDs).filter { states[$0]?.isOnline == false }.count
    }
}
