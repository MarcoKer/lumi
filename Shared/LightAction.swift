import Foundation

enum NamedColor: String, CaseIterable, Hashable, Sendable {
    case rot, orange, gelb, gruen, tuerkis, blau, lila, pink

    var title: String {
        switch self {
        case .gruen: "grün"
        case .tuerkis: "türkis"
        default: rawValue
        }
    }

    var rgb: Int {
        switch self {
        case .rot: 0xFF0000
        case .orange: 0xFF6A00
        case .gelb: 0xFFC800
        case .gruen: 0x00FF00
        case .tuerkis: 0x00E5D0
        case .blau: 0x0000FF
        case .lila: 0x8B00FF
        case .pink: 0xFF1E8C
        }
    }
}

enum LightAction: Hashable, Sendable {
    case on, off, brighter, dimmer, warmer, cooler
    /// „Dimmen“: deutlich dunkler, nicht nur eine Stufe.
    case dim
    /// Mehrere Stufen auf einmal, „viel heller“ oder „viel dunkler“.
    case step(Int)
    case brightness(Int)
    case kelvin(Int)
    case color(NamedColor)
    case rgb(Int)
    case preset(PresetScene)
    case custom(UUID)
    case effect(String)

    static let warmWhite = LightAction.kelvin(2700)
    static let white = LightAction.kelvin(4000)
    static let coldWhite = LightAction.kelvin(6500)

    /// Alles, was man per Siri direkt sagen kann.
    static let spoken: [LightAction] =
        [.on, .off, .dim, .brighter, .dimmer, .warmer, .cooler]
        + NamedColor.allCases.map(LightAction.color)
        + [.brightness(100), .brightness(50), .brightness(10), .warmWhite, .white]
        + PresetScene.allCases.map(LightAction.preset)

    var id: String {
        switch self {
        case .on: "on"
        case .off: "off"
        case .brighter: "brighter"
        case .dimmer: "dimmer"
        case .warmer: "warmer"
        case .cooler: "cooler"
        case .dim: "dim"
        case .step(let count): "step:\(count)"
        case .brightness(let value): "bri:\(value)"
        case .kelvin(let value): "ct:\(value)"
        case .color(let color): "color:\(color.rawValue)"
        case .rgb(let value): "rgb:\(value)"
        case .preset(let scene): "scene:\(scene.rawValue)"
        case .custom(let id): "custom:\(id.uuidString)"
        case .effect(let name): "effect:\(name)"
        }
    }

    init?(id: String) {
        switch id {
        case "on": self = .on
        case "off": self = .off
        case "brighter": self = .brighter
        case "dimmer": self = .dimmer
        case "warmer": self = .warmer
        case "cooler": self = .cooler
        case "dim": self = .dim
        default:
            let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "step":
                guard let count = Int(parts[1]) else { return nil }
                self = .step(count)
            case "bri":
                guard let value = Int(parts[1]) else { return nil }
                self = .brightness(value)
            case "ct":
                guard let value = Int(parts[1]) else { return nil }
                self = .kelvin(value)
            case "rgb":
                guard let value = Int(parts[1]) else { return nil }
                self = .rgb(value)
            case "color":
                guard let color = NamedColor(rawValue: parts[1]) else { return nil }
                self = .color(color)
            case "scene":
                guard let scene = PresetScene(rawValue: parts[1]) else { return nil }
                self = .preset(scene)
            case "custom":
                guard let uuid = UUID(uuidString: parts[1]) else { return nil }
                self = .custom(uuid)
            case "effect": self = .effect(parts[1])
            default: return nil
            }
        }
    }

    var title: String {
        switch self {
        case .on: "an"
        case .off: "aus"
        case .brighter: "heller"
        case .dimmer: "dunkler"
        case .warmer: "wärmer"
        case .cooler: "kälter"
        case .dim: "gedimmt"
        case .step(let count): count > 0 ? "viel heller" : "viel dunkler"
        case .brightness(let value): "\(value) Prozent"
        case .warmWhite: "warmweiß"
        case .white: "weiß"
        case .coldWhite: "kaltweiß"
        case .kelvin(let value): "\(value) Kelvin"
        case .color(let color): color.title
        case .rgb: "eigene Farbe"
        case .preset(let scene): scene.title
        case .custom: "Szene"
        case .effect(let name): name
        }
    }

    var spokenSynonyms: [String] {
        switch self {
        case .on: ["ein", "anmachen", "einschalten", "anschalten"]
        case .off: ["ausmachen", "ausschalten", "abschalten"]
        case .dim: ["dimmen", "runterdimmen", "dunkel"]
        case .brighter: ["etwas heller", "ein bisschen heller", "heller machen"]
        case .dimmer: ["etwas dunkler", "ein bisschen dunkler", "dunkler machen"]
        case .warmer: ["etwas wärmer", "wärmer machen"]
        case .cooler: ["kühler", "etwas kälter"]
        case .brightness(100): ["ganz hell", "hell", "volle Helligkeit", "auf 100 Prozent"]
        case .brightness(50): ["halb hell", "auf 50 Prozent", "auf die Hälfte"]
        case .brightness(10): ["ganz dunkel", "auf 10 Prozent"]
        case .brightness(let value): ["auf \(value) Prozent"]
        case .warmWhite: ["warm", "warmes Licht"]
        case .white: ["normal", "weißes Licht"]
        case .color(.lila): ["violett"]
        case .color(.pink): ["rosa"]
        case .preset(let scene): scene.synonyms
        default: []
        }
    }
}

extension LightAction {
    /// Farbe für Farbfelder in App und Widget.
    var previewRGB: Int {
        switch self {
        case .color(let color): color.rgb
        case .rgb(let value): value
        case .kelvin(let value): ColorMath.displayRGB(kelvin: value)
        default: 0xFFFFFF
        }
    }
}
