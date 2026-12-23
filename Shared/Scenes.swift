import Foundation

/// Fertige Lichtstimmungen, die beliebtesten zuerst. Mehrere Lampen im Raum bekommen reihum verschiedene Farben.
enum PresetScene: String, CaseIterable, Codable, Hashable, Sendable {
    case daily, cozy, film, dinner, read, focus, romance, sunset, night

    struct Look: Hashable, Sendable {
        var tone: BulbCommand
        var brightness: Int
        /// Die Lampe bleibt bei dieser Stimmung aus, etwa die Deckenlampe beim Film.
        var isOff = false

        static let off = Look(tone: .power(false), brightness: 0, isOff: true)
    }

    var title: String {
        switch self {
        case .daily: "Alltag"
        case .film: "Filmabend"
        case .dinner: "Essenszeit"
        case .cozy: "Gemütlich"
        case .read: "Lesen"
        case .romance: "Romantisch"
        case .focus: "Konzentriert"
        case .sunset: "Sonnenuntergang"
        case .night: "Nachtlicht"
        }
    }

    var symbol: String {
        switch self {
        case .daily: "house.fill"
        case .film: "popcorn.fill"
        case .dinner: "fork.knife"
        case .cozy: "cup.and.saucer.fill"
        case .read: "book.fill"
        case .romance: "heart.fill"
        case .focus: "laptopcomputer"
        case .sunset: "sun.horizon.fill"
        case .night: "moon.stars.fill"
        }
    }

    /// Lesen, Konzentriert und Gemütlich richten sich nach den Werten von Philips Hue (2900, 4300 und 2240 Kelvin).
    /// Filmabend: gedimmtes Bernstein und Rotorange außerhalb des Blickfelds, kein Blau; dunkel adaptierte Augen vertragen
    /// warmes Licht am besten, und Rot stört die Nachtsicht am wenigsten. Essenszeit: warmes Weiß von 2700 K, kräftig genug
    /// für den Tisch, Essen sieht darunter am besten aus.
    private var looks: [Look] {
        switch self {
        case .daily: [.init(tone: .kelvin(2700), brightness: 70)]
        case .film: [.init(tone: .rgb(0xFF7A1A), brightness: 20), .init(tone: .rgb(0xFF3B14), brightness: 12)]
        case .dinner: [.init(tone: .kelvin(2700), brightness: 70)]
        // Sehr warmes, gedimmtes Weiß. Birnen, die nur bis 2700 K reichen, nehmen ihren wärmsten Ton.
        case .cozy: [.init(tone: .kelvin(2300), brightness: 35), .init(tone: .rgb(0xFF8A3C), brightness: 30)]
        case .romance: [.init(tone: .rgb(0xFF2E6E), brightness: 30), .init(tone: .rgb(0xFF6A3D), brightness: 22)]
        case .read: [.init(tone: .kelvin(2900), brightness: 100)]
        case .focus: [.init(tone: .kelvin(4300), brightness: 100)]
        case .sunset:
            [.init(tone: .rgb(0xFF7A1A), brightness: 55), .init(tone: .rgb(0xFF3D77), brightness: 45),
             .init(tone: .rgb(0x8E3DFF), brightness: 40)]
        case .night: [.init(tone: .rgb(0xFF5A14), brightness: 4)]
        }
    }

    /// Eine Deckenlampe ist viel heller als eine Birne und leuchtet von oben in den Bildschirm und in die Augen.
    private var ceilingLook: Look? {
        switch self {
        case .cozy: looks[0]
        // Beim Film bleibt die Decke dunkel, das Licht kommt nur von den Lampen am Rand.
        case .film: .off
        case .night: .init(tone: .rgb(0xFF5A14), brightness: 2)
        default: nil
        }
    }

    /// Stimmungen, die einen Raum nebenan im selben offenen Zimmer mitnehmen.
    var reachesNextDoor: Bool { self == .film || self == .dinner }

    /// Was eine Lampe nebenan im selben offenen Zimmer macht: Beim Film geht der Essbereich aus, beim Essen bleibt die
    /// Decke im Wohnbereich dunkel und die übrigen Lampen dort glimmen warm.
    func companionLook(for lamp: Lamp, in config: HomeConfig) -> Look? {
        switch self {
        case .film: .off
        case .dinner: config.isCeilingLight(lamp) ? .off : .init(tone: .kelvin(2700), brightness: 15)
        default: nil
        }
    }

    /// Räume, in denen diese Stimmung bei „Alle Lampen“ überhaupt leuchtet: Film nur im Wohnbereich, Essen nur im
    /// Essbereich (ohne Essbereich im Wohnbereich, dort steht dann der Tisch). Alles andere geht aus, denn niemand ist
    /// dort. `nil`: überall.
    func stage(in config: HomeConfig) -> [Room]? {
        var rooms: [Room]
        switch self {
        case .film: rooms = config.rooms.filter(config.isLivingRoom)
        case .dinner:
            rooms = config.rooms.filter(config.isDiningRoom)
            if rooms.isEmpty { rooms = config.rooms.filter(config.isLivingRoom) }
        default: return nil
        }
        return rooms.isEmpty ? nil : rooms
    }

    /// Das passende Licht für jede Lampe, in derselben Reihenfolge.
    func looks(for lamps: [Lamp], in config: HomeConfig) -> [Look] {
        var next = 0
        return lamps.map { lamp in
            // Am Schreibtisch macht warmes Licht müde, neutrales passt besser.
            if self == .daily, config.isWorkspace(lamp) { return .init(tone: .kelvin(4000), brightness: 80) }
            if let ceilingLook, config.isCeilingLight(lamp) { return ceilingLook }
            defer { next += 1 }
            return looks[next % looks.count]
        }
    }

    /// Farben für die Kachel.
    var previewRGBs: [Int] {
        switch self {
        case .daily: [ColorMath.displayRGB(kelvin: 2700), ColorMath.displayRGB(kelvin: 4000)]
        case .read: [ColorMath.displayRGB(kelvin: 4000), ColorMath.displayRGB(kelvin: 2900)]
        default: looks.map { ColorMath.displayRGB(of: $0.tone) }
        }
    }

    var synonyms: [String] {
        switch self {
        case .daily: ["normal", "Standard"]
        case .film: ["Film", "Kino"]
        case .dinner: ["Essen", "Abendessen", "Dinner"]
        case .read: ["Leselicht"]
        case .romance: ["Romantik"]
        case .focus: ["Konzentration", "Arbeiten"]
        default: []
        }
    }
}

extension HomeConfig {
    /// Büro oder Arbeitszimmer. Ohne Raum zählt der Name der Lampe.
    func isWorkspace(_ lamp: Lamp) -> Bool {
        let room = room(lamp.roomID)
        if room?.symbol == "desktopcomputer" { return true }
        let name = (room?.name ?? lamp.name).lowercased()
        return ["büro", "office", "arbeitszimmer", "schreibtisch"].contains { name.contains($0) }
    }

    /// Govees Deckenlampen heißen H60A…, bei Birnen in einer Deckenlampe hilft nur der Name.
    func isCeilingLight(_ lamp: Lamp) -> Bool {
        let name = lamp.name.lowercased()
        return name.contains("decke") || name.contains("ceiling") || bulbs(of: lamp).contains { $0.sku.hasPrefix("H60A") }
    }
}

extension PresetScene: Identifiable {
    var id: String { rawValue }
}

/// Eigenes Licht einer Lampe in einer fertigen Stimmung, etwa „Deckenlampe aus beim Filmabend“.
/// Ohne Farbe leuchtet sie weiß in `kelvin`.
struct LampLook: Codable, Hashable, Sendable {
    var isOn = true
    var brightness = 50
    var rgb: Int?
    var kelvin: Int? = 2700

    static let off = LampLook(isOn: false)

    init(isOn: Bool = true, brightness: Int = 50, rgb: Int? = nil, kelvin: Int? = 2700) {
        self.isOn = isOn
        self.brightness = brightness
        self.rgb = rgb
        self.kelvin = rgb == nil ? kelvin ?? 2700 : nil
    }

    init(_ look: PresetScene.Look) {
        switch look.tone {
        case _ where look.isOff: self.init(isOn: false)
        case .rgb(let value): self.init(brightness: look.brightness, rgb: value)
        case .kelvin(let value): self.init(brightness: look.brightness, kelvin: value)
        default: self.init(brightness: look.brightness)
        }
    }

    /// Was die Lampe gerade macht, als eigene Einstellung. Eine ausgeschaltete Lampe ergibt `nil`.
    init?(current state: BulbState?) {
        guard let state, state.isOn == true else { return nil }
        self.init(brightness: state.brightness ?? 50, rgb: state.kelvin == nil ? state.rgb : nil, kelvin: state.kelvin)
    }

    var tone: BulbCommand { rgb.map { .rgb($0) } ?? .kelvin(kelvin ?? 2700) }
    var look: PresetScene.Look { .init(tone: tone, brightness: brightness) }
    var displayRGB: Int { ColorMath.displayRGB(of: tone) }

    /// So steht es in einer eigenen Szene.
    var bulbState: BulbState {
        isOn ? BulbState(isOn: true, brightness: brightness, rgb: rgb, kelvin: kelvin) : BulbState(isOn: false)
    }
}

/// Eigene Einstellung einer Lampe in einer Stimmung.
struct SceneTuning: Codable, Hashable, Sendable {
    var scene: PresetScene
    var lampID: UUID
    var look: LampLook
}

extension HomeConfig {
    func tuning(of lampID: UUID, in scene: PresetScene) -> LampLook? {
        tunings.first { $0.scene == scene && $0.lampID == lampID }?.look
    }

    /// `nil` nimmt die eigene Einstellung zurück, die Lampe macht dann wieder, was die Stimmung vorsieht.
    mutating func tune(_ lampID: UUID, in scene: PresetScene, to look: LampLook?) {
        tunings.removeAll { $0.scene == scene && $0.lampID == lampID }
        if let look { tunings.append(SceneTuning(scene: scene, lampID: lampID, look: look)) }
    }

    /// Ob eine Lampe im Ziel bei dieser Stimmung etwas Eigenes macht.
    func isTuned(_ scene: PresetScene, for target: LightTarget) -> Bool {
        allLamps(in: target).contains { tuning(of: $0.id, in: scene) != nil }
    }

    /// Was eine Lampe in einer Stimmung macht: ihre eigene Einstellung in einer fertigen, ihr Licht in einer eigenen Szene.
    /// `nil`: die fertige Stimmung entscheidet selbst, die eigene Szene lässt die Lampe in Ruhe.
    func look(of lamp: Lamp, in mood: LightAction) -> LampLook? {
        switch mood {
        case .preset(let scene): return tuning(of: lamp.id, in: scene)
        case .custom(let id):
            guard let scene = scenes.first(where: { $0.id == id }), let first = lamp.bulbIDs.first, let saved = scene.bulbs[first] else {
                return nil
            }
            return saved.isOn == true ? LampLook(current: saved) : .off
        default: return nil
        }
    }

    /// Alle Birnen einer Lampe bekommen in einer eigenen Szene dasselbe Licht.
    mutating func set(_ look: LampLook?, for lamp: Lamp, in mood: LightAction) {
        switch mood {
        case .preset(let scene): tune(lamp.id, in: scene, to: look)
        case .custom(let id):
            guard let index = scenes.firstIndex(where: { $0.id == id }) else { return }
            for bulbID in lamp.bulbIDs { scenes[index].bulbs[bulbID] = look?.bulbState }
        default: break
        }
    }
}

extension LightAction: Identifiable {}

/// Eigene Szene: merkt sich für jede Birne genau das Licht beim Speichern.
struct CustomScene: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var symbol = "sparkles"
    var bulbs: [String: BulbState]

    var previewRGBs: [Int] {
        let colors = bulbs.sorted { $0.key < $1.key }.map(\.value).filter { $0.isOn == true }.map(\.displayRGB)
        var unique: [Int] = []
        for color in colors where !unique.contains(color) { unique.append(color) }
        return unique.isEmpty ? [0x2A2850] : Array(unique.prefix(3))
    }
}

/// Bewegter Lichteffekt, den Govee für ein Modell anbietet.
struct LightEffect: Codable, Hashable, Sendable {
    var name: String
    var paramID: Int
    var id: Int
}

extension ColorMath {
    static func displayRGB(of command: BulbCommand) -> Int {
        switch command {
        case .rgb(let value): value
        case .kelvin(let value): displayRGB(kelvin: value)
        default: 0xFFFFFF
        }
    }
}

extension BulbState {
    /// Bewegte Effekte haben keine feste Farbe, sie erscheinen in der App violett.
    static let effectRGB = 0xA07BFF

    var displayRGB: Int {
        if effect != nil { return Self.effectRGB }
        if let kelvin { return ColorMath.displayRGB(kelvin: kelvin) }
        return rgb ?? ColorMath.displayRGB(kelvin: 2700)
    }
}
