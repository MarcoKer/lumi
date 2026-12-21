import Foundation

/// Fertige Lichtstimmungen, die beliebtesten zuerst. Mehrere Lampen im Raum bekommen reihum verschiedene Farben.
enum PresetScene: String, CaseIterable, Codable, Hashable, Sendable {
    case daily, cozy, film, read, focus, romance, sunset, night

    struct Look: Hashable, Sendable {
        var tone: BulbCommand
        var brightness: Int
    }

    var title: String {
        switch self {
        case .daily: "Alltag"
        case .film: "Filmabend"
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
        case .cozy: "cup.and.saucer.fill"
        case .read: "book.fill"
        case .romance: "heart.fill"
        case .focus: "laptopcomputer"
        case .sunset: "sun.horizon.fill"
        case .night: "moon.stars.fill"
        }
    }

    /// Lesen, Konzentriert und Gemütlich richten sich nach den Werten von Philips Hue (2900, 4300 und 2240 Kelvin).
    private var looks: [Look] {
        switch self {
        case .daily: [.init(tone: .kelvin(2700), brightness: 70)]
        case .film: [.init(tone: .rgb(0x5B2BFF), brightness: 25), .init(tone: .kelvin(2700), brightness: 12)]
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
        // Kaum Licht und nicht bunt, sonst verfälscht es das Bild.
        case .film: .init(tone: .kelvin(2200), brightness: 8)
        case .night: .init(tone: .rgb(0xFF5A14), brightness: 2)
        default: nil
        }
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
