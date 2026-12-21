import Foundation

/// Fertige Lichtstimmungen. Mehrere Lampen im Raum bekommen reihum verschiedene Farben.
enum PresetScene: String, CaseIterable, Codable, Hashable, Sendable {
    case film, cozy, romance, focus, sunset, night

    struct Look: Hashable, Sendable {
        var tone: BulbCommand
        var brightness: Int
    }

    var title: String {
        switch self {
        case .film: "Filmabend"
        case .cozy: "Gemütlich"
        case .romance: "Romantisch"
        case .focus: "Konzentriert"
        case .sunset: "Sonnenuntergang"
        case .night: "Nachtlicht"
        }
    }

    var symbol: String {
        switch self {
        case .film: "popcorn.fill"
        case .cozy: "cup.and.saucer.fill"
        case .romance: "heart.fill"
        case .focus: "book.fill"
        case .sunset: "sun.horizon.fill"
        case .night: "moon.stars.fill"
        }
    }

    var looks: [Look] {
        switch self {
        case .film: [.init(tone: .rgb(0x5B2BFF), brightness: 25), .init(tone: .kelvin(2700), brightness: 12)]
        // Sehr warmes, gedimmtes Weiß. Birnen, die nur bis 2700 K reichen, nehmen ihren wärmsten Ton.
        case .cozy: [.init(tone: .kelvin(2300), brightness: 35), .init(tone: .rgb(0xFF8A3C), brightness: 30)]
        case .romance: [.init(tone: .rgb(0xFF2E6E), brightness: 30), .init(tone: .rgb(0xFF6A3D), brightness: 22)]
        case .focus: [.init(tone: .kelvin(5000), brightness: 100)]
        case .sunset:
            [.init(tone: .rgb(0xFF7A1A), brightness: 55), .init(tone: .rgb(0xFF3D77), brightness: 45),
             .init(tone: .rgb(0x8E3DFF), brightness: 40)]
        case .night: [.init(tone: .rgb(0xFF5A14), brightness: 4)]
        }
    }

    /// Farben für die Kachel.
    var previewRGBs: [Int] { looks.map { ColorMath.displayRGB(of: $0.tone) } }

    var synonyms: [String] {
        switch self {
        case .film: ["Film", "Kino"]
        case .romance: ["Romantik"]
        case .focus: ["Konzentration", "Lesen"]
        default: []
        }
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
