import Foundation

enum BulbCommand: Hashable, Sendable {
    case power(Bool)
    case brightness(Int)
    case rgb(Int)
    case kelvin(Int)
    case effect(LightEffect)
    /// Farbe einzelner Abschnitte, 0 ist schwarz. Govee nimmt höchstens 7 Abschnitte auf einmal.
    /// Die Helligkeit je Abschnitt hat die H6076 ignoriert, die Farbe nimmt sie.
    case segments([Int], rgb: Int)

    func apply(to state: inout BulbState) {
        switch self {
        case .power(let on): state.isOn = on
        case .brightness(let value): state.brightness = value
        case .rgb(let value): state.rgb = value; state.kelvin = nil; state.effect = nil
        case .kelvin(let value): state.kelvin = value; state.rgb = nil; state.effect = nil
        case .effect(let effect): state.effect = effect.name; state.kelvin = nil; state.rgb = nil
        case .segments: break
        }
    }
}

protocol LightBackend: Sendable {
    func bulbs() async throws -> [Bulb]
    func state(of bulb: Bulb) async throws -> BulbState
    func effects(of bulb: Bulb) async throws -> [LightEffect]
    func send(_ command: BulbCommand, to bulb: Bulb) async throws
    /// Ob Steckdosen und Lampen aus Apple Home hier ankommen. Nur in der App, Apple lässt HomeKit im Widget nicht zu.
    var handlesHomeKit: Bool { get }
}

extension LightBackend {
    var handlesHomeKit: Bool { false }
}

enum LightError: LocalizedError, Equatable {
    case notSetUp, invalidKey, rateLimited, noConnection, nothingFound
    case noLampOn
    case unsupported
    case alreadyOff
    /// Govee erreicht diese Lampen nicht, meist sind sie nicht im WLAN.
    case offline([String])
    case unreachable([String])
    case server(String)
    /// Meldung rund um Apple Home, schon fertig formuliert.
    case homeKit(String)
    /// Das Widget kann Apple Home nicht erreichen, nur die App.
    case homeKitNeedsApp

    /// Lampen aus Apple Home kommen nur an, solange Lumi läuft. Einschlaf-Timer und Aufwachlicht lassen sie aus.
    static let homeKitNoFade = LightError.homeKit("Lampen aus Apple Home machen bei Einschlaf-Timer und Aufwachlicht nicht mit, dafür müsste Lumi im Hintergrund laufen.")

    var isOffline: Bool {
        if case .offline = self { return true }
        return false
    }

    private static func list(_ names: [String]) -> String {
        let quoted = names.map { "„\($0)“" }
        guard quoted.count > 1 else { return quoted.first ?? "Die Lampe" }
        return quoted.dropLast().joined(separator: ", ") + " und " + quoted[quoted.count - 1]
    }

    var errorDescription: String? {
        switch self {
        case .notSetUp: "Lumi ist noch nicht eingerichtet. Öffne die App und verbinde deine Lampen."
        case .invalidKey: "Govee lehnt den API-Key ab. Prüfe ihn in den Einstellungen."
        case .rateLimited: "Govee bremst gerade, es waren zu viele Befehle. Versuch es gleich noch mal."
        case .noConnection: "Keine Verbindung zu Govee. Prüfe dein Internet."
        case .nothingFound: "Dort ist keine Lampe eingerichtet."
        case .noLampOn: "Gerade ist keine Lampe an. Nenn einen Raum dazu, zum Beispiel „Wohnzimmer“."
        case .alreadyOff: "Dort ist schon alles aus."
        case .unsupported: "Das können diese Lampen nicht."
        case .offline(let names):
            (names.count > 1 ? "\(Self.list(names)) sind offline." : "\(Self.list(names)) ist offline.")
                + " Prüfe in der Govee-App, ob das WLAN-Zeichen leuchtet. Bluetooth allein reicht für Lumi nicht."
        case .unreachable(let names):
            names.count > 1 ? "\(Self.list(names)) haben nicht reagiert." : "\(Self.list(names)) hat nicht reagiert."
        case .server(let message): "Govee meldet einen Fehler: \(message)"
        case .homeKit(let message): message
        case .homeKitNeedsApp: "Lampen aus Apple Home schaltet Lumi nur in der App oder per Siri, im Widget lässt Apple das nicht zu."
        }
    }
}

/// Zum Ausprobieren ohne API-Key. Der Zustand liegt nur im lokalen Speicher.
struct DemoBackend: LightBackend {
    let store: HomeStore

    static let bulbs: [Bulb] = [
        Bulb(id: "demo-1", sku: "DEMO", name: "Deckenlampe 1"),
        Bulb(id: "demo-2", sku: "DEMO", name: "Deckenlampe 2"),
        Bulb(id: "demo-3", sku: "DEMO", name: "Deckenlampe 3"),
        Bulb(id: "demo-4", sku: "DEMO", name: "Stehlampe"),
        Bulb(id: "demo-5", sku: "DEMO", name: "Nachttisch links"),
        Bulb(id: "demo-6", sku: "DEMO", name: "Nachttisch rechts"),
        Bulb(id: "demo-7", sku: "DEMO", name: "Küchenlampe"),
    ]

    static func config() -> HomeConfig {
        let living = Room(name: "Wohnzimmer", symbol: "sofa.fill")
        let bedroom = Room(name: "Schlafzimmer", symbol: "bed.double.fill")
        let kitchen = Room(name: "Küche", symbol: "fork.knife")
        return HomeConfig(
            bulbs: bulbs,
            lamps: [
                Lamp(name: "Deckenlampe", bulbIDs: ["demo-1", "demo-2", "demo-3"], roomID: living.id),
                Lamp(name: "Stehlampe", bulbIDs: ["demo-4"], roomID: living.id),
                Lamp(name: "Nachttisch links", bulbIDs: ["demo-5"], roomID: bedroom.id),
                Lamp(name: "Nachttisch rechts", bulbIDs: ["demo-6"], roomID: bedroom.id),
                Lamp(name: "Küchenlampe", bulbIDs: ["demo-7"], roomID: kitchen.id),
            ],
            rooms: [living, bedroom, kitchen],
            isDemo: true
        )
    }

    var handlesHomeKit: Bool { true }

    func bulbs() async throws -> [Bulb] { Self.bulbs }

    func state(of bulb: Bulb) async throws -> BulbState {
        store.loadStates()[bulb.id]
            ?? (bulb.isPlug ? BulbState(isOn: false, isOnline: true) : BulbState(isOn: false, brightness: 60, kelvin: 2700, isOnline: true))
    }

    func effects(of bulb: Bulb) async throws -> [LightEffect] {
        ["Sunrise", "Aurora", "Ocean", "Candlelight", "Rainbow", "Fireworks"].enumerated().map {
            LightEffect(name: $1, paramID: $0, id: $0)
        }
    }

    func send(_ command: BulbCommand, to bulb: Bulb) async throws {}
}
