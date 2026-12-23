import Foundation

/// Übersetzt zwischen Lumis Befehlen und den Werten, mit denen Apple Home eine Lampe beschreibt.
/// Reines Rechnen ohne HomeKit, damit es auch im Simulator und in Tests läuft.
///
/// Apple Home kennt für Lampen: An, Helligkeit 0–100, Farbton 0–360 Grad, Sättigung 0–100 Prozent
/// und den Weißton in Mired (1.000.000 / Kelvin). Einen Farbmodus gibt es nicht, deshalb schließt
/// Lumi aus den Werten, ob die Lampe gerade weiß oder bunt leuchtet.
enum HomeKitLight {
    /// Was eine Lampe in Apple Home kann.
    struct Features: Hashable, Sendable {
        var hasBrightness = false
        var hasColor = false
        /// Weißton-Bereich in Mired, fehlt bei Lampen ohne Weißton.
        var mired: ClosedRange<Int>?

        var hasKelvin: Bool { mired != nil }
    }

    /// Alle Werte, die Apple Home zu einer Lampe gerade kennt. Fehlt etwas, ist es `nil`.
    struct Values: Hashable, Sendable {
        var isOn: Bool?
        var brightness: Int?
        /// 0 bis 360 Grad.
        var hue: Double?
        /// 0 bis 100 Prozent.
        var saturation: Double?
        var mired: Int?
        var isReachable = true
    }

    /// Ein einzelner Wert, der an Apple Home geschrieben wird.
    enum Write: Hashable, Sendable {
        case power(Bool)
        case brightness(Int)
        case hue(Double)
        case saturation(Double)
        case mired(Int)
    }

    /// So weit reicht der Weißton einer Lampe, die keinen Bereich meldet: 2000 bis 7143 Kelvin wie bei Apple.
    static let defaultMired = 140...500

    /// Weniger Sättigung zählt noch als weiß, viele Lampen melden im Weißmodus keine glatte Null.
    static let whiteSaturation = 8.0

    // MARK: Birne

    /// Die Birne für Lumi, mit dem Kelvin-Bereich aus dem Mired-Bereich der Lampe.
    static func bulb(id: String, name: String, features: Features) -> Bulb {
        let kelvin = features.mired.map { range in (kelvin(mired: range.upperBound), kelvin(mired: range.lowerBound)) }
        return .homeKitLight(
            id: id, name: name, supportsBrightness: features.hasBrightness, supportsColor: features.hasColor,
            kelvinMin: kelvin?.0, kelvinMax: kelvin?.1
        )
    }

    static func kelvin(mired: Int) -> Int { Int((1_000_000 / Double(max(mired, 1))).rounded()) }
    static func mired(kelvin: Int) -> Int { Int((1_000_000 / Double(max(kelvin, 1))).rounded()) }

    // MARK: Befehle

    /// Was für einen Befehl geschrieben werden muss, in der richtigen Reihenfolge.
    /// Farbe wird erst als Farbton, dann als Sättigung geschrieben: Eine weiße Lampe bleibt so weiß, bis die Farbe stimmt.
    static func writes(for command: BulbCommand, features: Features) -> [Write] {
        switch command {
        case .power(let on): return [.power(on)]
        case .brightness(let value):
            return features.hasBrightness ? [.brightness(min(max(value, 1), 100))] : []
        case .rgb(let value):
            guard features.hasColor else { return [] }
            let shade = ColorMath.hueSaturation(value)
            return [.hue((shade.hue * 360).rounded()), .saturation((shade.saturation * 100).rounded())]
        case .kelvin(let value):
            guard let range = features.mired else { return [] }
            return [.mired(min(max(mired(kelvin: value), range.lowerBound), range.upperBound))]
        case .effect, .segments:
            // Govee-Effekte und Abschnitte gibt es in Apple Home nicht.
            return []
        }
    }

    // MARK: Zustand

    /// Der Zustand aus den Werten von Apple Home.
    /// - Parameter previous: Was Lumi zuletzt wusste. Daran erkennt sie den Modus, wenn die Werte beides zulassen:
    ///   Eine Lampe, die weiß leuchtet, behält im Speicher oft noch die Farbe von vorher.
    /// - Parameter changed: Der Wert, der sich gerade geändert hat. Ein neuer Weißton heißt weiß, ein neuer Farbton bunt.
    static func state(from values: Values, features: Features, previous: BulbState? = nil, changed: Write? = nil) -> BulbState {
        var state = BulbState(isOn: values.isOn, isOnline: values.isReachable, updatedAt: .now)
        if features.hasBrightness { state.brightness = values.brightness.map { min(max($0, 1), 100) } }
        let color = values.hue.flatMap { hue in values.saturation.map { ColorMath.rgb(hue: hue / 360, saturation: $0 / 100) } }
        let white = values.mired.map(kelvin(mired:))
        switch (features.hasColor, features.hasKelvin) {
        case (false, false): break
        case (false, true): state.kelvin = white
        case (true, false): state.rgb = color
        case (true, true):
            if isWhite(values, previous: previous, changed: changed) { state.kelvin = white } else { state.rgb = color }
        }
        // Eine Lampe, die nur bunt oder nur weiß kann, aber nichts meldet, bleibt ohne Farbangabe.
        if state.kelvin == nil, state.rgb == nil, features.hasColor, color != nil, white == nil { state.rgb = color }
        return state
    }

    private static func isWhite(_ values: Values, previous: BulbState?, changed: Write?) -> Bool {
        switch changed {
        case .mired?: return true
        case .hue?, .saturation?: return (values.saturation ?? 100) <= whiteSaturation
        default: break
        }
        guard let saturation = values.saturation else { return values.mired != nil }
        if saturation <= whiteSaturation { return true }
        // Zuletzt weiß, und der Weißton ist noch derselbe: Die Farbe im Speicher ist ein alter Rest.
        if let kelvin = previous?.kelvin, let mired = values.mired, abs(self.kelvin(mired: mired) - kelvin) <= 100 { return true }
        return false
    }
}
