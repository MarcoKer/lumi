import SwiftUI

/// Aussehen einer leuchtenden Fläche, gleich in App und Widget.
struct LightStyle {
    let gradient: LinearGradient
    let glow: Color
    /// Gut lesbare Schrift auf der jeweiligen Lichtfarbe.
    let foreground: Color

    init(rgb: Int) {
        // Reine LED-Farben wirken auf dem Display grell, deshalb etwas aufgehellt.
        let soft = ColorMath.mix(rgb, 0xFFFFFF, 0.16)
        glow = Color(rgb: soft)
        gradient = LinearGradient(
            colors: [Color(rgb: ColorMath.mix(soft, 0xFFFFFF, 0.14)), Color(rgb: ColorMath.mix(soft, 0x000000, 0.08))],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        foreground = ColorMath.brightness(soft) > 0.5 ? Color(rgb: 0x1C1410) : .white
    }
}
