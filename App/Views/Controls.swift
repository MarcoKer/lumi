import SwiftUI

/// Breiter Helligkeitsregler, waagerecht oder als Säule.
/// Sendet erst beim Loslassen, sonst bremst Govee nach wenigen Befehlen.
struct BrightnessSlider: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    var axis: Axis = .horizontal
    var track: Color = .primary.opacity(0.1)
    var fill: AnyShapeStyle = AnyShapeStyle(.white)
    @State private var dragged: Double?

    private var current: Double {
        let summary = model.summary(of: target)
        return summary.isOn ? Double(summary.brightness ?? 100) / 100 : 0
    }

    var body: some View {
        let value = dragged ?? current
        GeometryReader { proxy in
            let length = axis == .horizontal ? proxy.size.width : proxy.size.height
            let radius = axis == .horizontal ? proxy.size.height / 2 : 34.0
            ZStack(alignment: axis == .horizontal ? .leading : .bottom) {
                Rectangle().fill(track)
                Rectangle().fill(fill)
                    .frame(
                        width: axis == .horizontal ? length * value : nil,
                        height: axis == .vertical ? length * value : nil
                    )
            }
            .clipShape(.rect(cornerRadius: radius))
            .contentShape(.rect)
            .gesture(drag(length: length))
        }
        .animation(dragged == nil ? .snappy : nil, value: value)
        .sensoryFeedback(.selection, trigger: Int(value * 10)) { _, _ in dragged != nil }
        .accessibilityElement()
        .accessibilityLabel("Helligkeit")
        .accessibilityValue("\(Int(value * 100)) Prozent")
        .accessibilityAdjustableAction { direction in
            commit(current + (direction == .increment ? 0.1 : -0.1))
        }
    }

    private func drag(length: CGFloat) -> some Gesture {
        // Waagerecht mit etwas Anlauf, damit man auf der Karte weiter scrollen kann.
        DragGesture(minimumDistance: axis == .horizontal ? 12 : 2)
            .onChanged { gesture in
                let moved = axis == .horizontal ? gesture.translation.width : -gesture.translation.height
                let value = min(max(current + moved / length, 0.01), 1)
                dragged = value
                model.preview(.brightness(Int((value * 100).rounded())), on: target)
            }
            .onEnded { _ in
                if let dragged { commit(dragged) }
                dragged = nil
            }
    }

    private func commit(_ value: Double) {
        model.perform(.brightness(Int((min(max(value, 0.01), 1) * 100).rounded())), on: target)
    }
}

/// Weißton von warm bis kalt.
struct KelvinSlider: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    @State private var dragged: Double?

    var body: some View {
        let range = range
        let current = model.summary(of: target).kelvin.map(Double.init)
        let value = dragged ?? current
        GeometryReader { proxy in
            let inset = proxy.size.height / 2
            let width = proxy.size.width - 2 * inset
            let stops = stride(from: 0.0, through: 1, by: 0.25).map { step in
                Color(rgb: ColorMath.displayRGB(kelvin: Int(range.lowerBound + step * (range.upperBound - range.lowerBound))))
            }
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing))
                    .strokeBorder(.primary.opacity(0.08))
                if let value {
                    let position = (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound)
                        / (range.upperBound - range.lowerBound)
                    Thumb(rgb: ColorMath.displayRGB(kelvin: Int(value)))
                        .offset(x: inset + width * position - Thumb.size / 2)
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let position = min(max((gesture.location.x - inset) / width, 0), 1)
                        let value = range.lowerBound + position * (range.upperBound - range.lowerBound)
                        dragged = value
                        model.preview(.kelvin(Int(value)), on: target)
                    }
                    .onEnded { _ in
                        if let dragged { model.perform(.kelvin(Int(dragged)), on: target) }
                        dragged = nil
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Weißton")
        .accessibilityValue(value.map { "\(Int($0)) Kelvin" } ?? "Farbe aktiv")
        .accessibilityAdjustableAction { model.perform($0 == .increment ? .cooler : .warmer, on: target) }
    }

    private var range: ClosedRange<Double> {
        let bulbs = model.config.lamps(for: target).flatMap(model.config.bulbs)
        let low = bulbs.compactMap(\.kelvinMin).min() ?? 2700
        let high = bulbs.compactMap(\.kelvinMax).max() ?? 6500
        return Double(low)...Double(max(high, low + 1))
    }
}

/// Farbrad: Winkel ist der Farbton, Abstand zur Mitte die Sättigung.
struct ColorWheel: View {
    @Environment(AppModel.self) private var model
    let target: LightTarget
    @State private var dragged: Int?

    private static let hues = stride(from: 0.0, through: 1, by: 1.0 / 12).map {
        Color(rgb: ColorMath.rgb(hue: $0, saturation: 1))
    }

    var body: some View {
        let shown = dragged ?? model.summary(of: target).rgb
        GeometryReader { proxy in
            let radius = min(proxy.size.width, proxy.size.height) / 2
            ZStack {
                Circle().fill(AngularGradient(colors: Self.hues, center: .center))
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                if let shown {
                    let color = ColorMath.hueSaturation(shown)
                    let distance = color.saturation * (radius - Thumb.size / 2)
                    Thumb(rgb: shown)
                        .offset(x: cos(color.hue * 2 * .pi) * distance, y: sin(color.hue * 2 * .pi) * distance)
                }
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(.circle)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let x = gesture.location.x - radius, y = gesture.location.y - radius
                        let angle = atan2(y, x) / (2 * .pi)
                        let color = ColorMath.rgb(
                            hue: angle < 0 ? angle + 1 : angle,
                            saturation: min(hypot(x, y) / (radius - Thumb.size / 2), 1)
                        )
                        dragged = color
                        model.preview(.rgb(color), on: target)
                    }
                    .onEnded { _ in
                        if let dragged { model.perform(.rgb(dragged), on: target) }
                        dragged = nil
                    }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Farbrad")
        .accessibilityHint("Feste Farben findest du darunter als Tasten")
    }
}

private struct Thumb: View {
    static let size = 34.0
    let rgb: Int

    var body: some View {
        Circle()
            .fill(Color(rgb: rgb))
            .strokeBorder(.white, lineWidth: 3)
            .frame(width: Self.size, height: Self.size)
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
    }
}

struct PowerButton: View {
    @Environment(AppModel.self) private var model
    let name: String
    let target: LightTarget
    /// Farbe im ausgeschalteten Zustand, weiß auf den Nachtbildern.
    var offColor: Color = .white

    var body: some View {
        let summary = model.summary(of: target)
        let style = LightStyle(rgb: summary.displayRGB)
        Button { model.perform(summary.isOn ? .off : .on, on: target) } label: {
            Image(systemName: "power")
                .font(.body.weight(.bold))
                .frame(width: 44, height: 44)
                .foregroundStyle(summary.isOn ? style.foreground : offColor)
                .background(summary.isOn ? AnyShapeStyle(.white.opacity(0.35)) : AnyShapeStyle(offColor.opacity(0.14)), in: .circle)
        }
        .buttonStyle(.squish)
        .sensoryFeedback(.impact, trigger: summary.isOn)
        .accessibilityLabel(name)
        .accessibilityValue(summary.isOn ? "An" : "Aus")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Weicher Lichtschein am oberen Rand in den Farben, die gerade leuchten.
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let colors: [Int]

    var body: some View {
        let strength = colorScheme == .dark ? 0.42 : 0.5
        ZStack {
            Color(.systemGroupedBackground)
            ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { index, rgb in
                RadialGradient(
                    colors: [LightStyle(rgb: rgb).glow.opacity(strength), .clear],
                    center: [UnitPoint(x: 0.15, y: 0), UnitPoint(x: 0.95, y: 0.08), UnitPoint(x: 0.5, y: 0.3)][index],
                    startRadius: 0, endRadius: 420
                )
            }
        }
        .ignoresSafeArea()
        .animation(.smooth, value: colors)
    }
}
