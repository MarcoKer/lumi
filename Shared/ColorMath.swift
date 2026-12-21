import SwiftUI

enum ColorMath {
    static func pack(_ red: Int, _ green: Int, _ blue: Int) -> Int {
        (red & 0xFF) << 16 | (green & 0xFF) << 8 | (blue & 0xFF)
    }

    private static let whites = [(2000, 0xFFB066), (2700, 0xFFC78A), (4200, 0xFFF1E3), (6500, 0xD6E8FF)]

    /// Farbe eines Weißtons auf dem Display, von warm (orange) bis kalt (bläulich).
    static func displayRGB(kelvin: Int) -> Int {
        guard let upper = whites.firstIndex(where: { $0.0 >= kelvin }) else { return whites[whites.count - 1].1 }
        guard upper > 0 else { return whites[0].1 }
        let low = whites[upper - 1], high = whites[upper]
        return mix(low.1, high.1, Double(kelvin - low.0) / Double(high.0 - low.0))
    }

    static func components(_ rgb: Int) -> (red: Double, green: Double, blue: Double) {
        (Double(rgb >> 16 & 0xFF) / 255, Double(rgb >> 8 & 0xFF) / 255, Double(rgb & 0xFF) / 255)
    }

    static func mix(_ first: Int, _ second: Int, _ amount: Double) -> Int {
        let a = components(first), b = components(second)
        func blend(_ x: Double, _ y: Double) -> Int { Int(((x + (y - x) * amount) * 255).rounded()) }
        return pack(blend(a.red, b.red), blend(a.green, b.green), blend(a.blue, b.blue))
    }

    /// Schiebt eine Farbe in Richtung einer anderen, mit negativem Anteil von ihr weg.
    /// Bleibt dabei leuchtend, die Helligkeit regelt die Lampe getrennt.
    static func tinted(_ base: Int, toward tint: Int, percent: Int) -> Int {
        let goal = percent < 0 ? tint ^ 0xFFFFFF : tint
        let c = components(mix(base, goal, Double(min(abs(percent), 100)) / 100))
        let high = max(c.red, c.green, c.blue)
        guard high > 0 else { return base }
        return pack(Int((c.red / high * 255).rounded()), Int((c.green / high * 255).rounded()), Int((c.blue / high * 255).rounded()))
    }

    /// Wahrgenommene Helligkeit von 0 bis 1.
    static func brightness(_ rgb: Int) -> Double {
        let c = components(rgb)
        return 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue
    }

    /// Farbton und Sättigung (0 bis 1) für das Farbrad, immer mit voller Leuchtkraft.
    static func rgb(hue: Double, saturation: Double) -> Int {
        func channel(_ offset: Double) -> Int {
            let k = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
            return Int(((1 - saturation * max(0, min(k, 4 - k, 1))) * 255).rounded())
        }
        return pack(channel(5), channel(3), channel(1))
    }

    static func hueSaturation(_ rgb: Int) -> (hue: Double, saturation: Double) {
        let c = components(rgb)
        let high = max(c.red, c.green, c.blue), delta = high - min(c.red, c.green, c.blue)
        guard high > 0, delta > 0 else { return (0, 0) }
        var hue: Double
        if high == c.red { hue = (c.green - c.blue) / delta }
        else if high == c.green { hue = (c.blue - c.red) / delta + 2 }
        else { hue = (c.red - c.green) / delta + 4 }
        hue /= 6
        return (hue < 0 ? hue + 1 : hue, delta / high)
    }
}

extension Color {
    init(rgb: Int) {
        let c = ColorMath.components(rgb)
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue)
    }
}
