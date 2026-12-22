import SwiftUI

/// Gezeichnetes Zimmer. Bei Licht sind alle wach, im Dunkeln schlafen sie.
/// Koordinaten: Das Zimmer ist 210 × 132 Punkte groß, der Boden beginnt bei y = 112.
struct RoomScene: View, Animatable {
    enum Kind {
        case bedroom, living, kitchen, bath, office, hall, plant

        init(symbol: String) {
            switch symbol {
            case "bed.double.fill": self = .bedroom
            case "sofa.fill", "figure.and.child.holdinghands", "house.fill": self = .living
            case "fork.knife": self = .kitchen
            case "shower.fill", "washer.fill": self = .bath
            case "desktopcomputer": self = .office
            case "door.left.hand.closed": self = .hall
            default: self = .plant
            }
        }
    }

    let kind: Kind
    /// 0 ist Nacht, 1 ist Licht an. Dazwischen wird weich überblendet.
    var lit: Double
    let rgb: Int
    var time: Double = 1
    /// Sekunden seit dem letzten Antippen, dann fliegen Herzen.
    var sincePoke: Double?
    var scale: CGFloat = 1
    /// Abstand der Zeichnung vom rechten Rand, `nil` zentriert sie.
    var trailing: CGFloat? = 22

    /// Schiebt das Zimmer nach unten, wenn die Fläche höher als breit ist.
    var drop: CGFloat = 0
    var decor = SceneDecor()
    /// Eingeschaltete Stimmung: Fernseher, Kerzen, Lichterkette oder ein Bild an der Wand.
    var mood: SceneMood?

    nonisolated var animatableData: Double {
        get { lit }
        set { lit = newValue }
    }

    var body: some View {
        Canvas { context, size in
            var painter = ScenePainter(context: context, lit: min(max(lit, 0), 1), rgb: rgb, time: time, decor: decor, mood: mood)
            painter.background(size, floor: 112 * scale + drop)
            let width = 210 * scale
            painter.c.translateBy(x: trailing.map { size.width - width - $0 } ?? (size.width - width) / 2, y: drop)
            painter.c.scaleBy(x: scale, y: scale)
            painter.draw(kind)
            if let sincePoke, sincePoke < 1.8 { painter.hearts(sincePoke) }
        }
        .accessibilityHidden(true)
    }
}

/// Lebendige Fassung für die App: atmet, blinzelt, schnarcht.
struct LivingScene: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let kind: RoomScene.Kind
    let isOn: Bool
    let rgb: Int
    var pokedAt: Date?
    var scale: CGFloat = 1
    var trailing: CGFloat? = 22
    var decor = SceneDecor()
    var mood: SceneMood?

    var body: some View {
        // 15 Bilder pro Sekunde reichen fürs Atmen und Blinzeln, im Hintergrund steht alles still.
        TimelineView(.animation(minimumInterval: 1 / 15, paused: reduceMotion || scenePhase != .active)) { timeline in
            RoomScene(
                kind: kind, lit: isOn ? 1 : 0, rgb: rgb,
                time: reduceMotion ? 1 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600),
                sincePoke: reduceMotion ? nil : pokedAt.map { timeline.date.timeIntervalSince($0) },
                scale: scale, trailing: trailing, decor: decor, mood: mood
            )
            .animation(.easeInOut(duration: 0.7), value: isOn)
        }
    }
}

/// Glühbirne mit Gesicht, für einzelne Lampen.
struct BulbBuddy: View {
    let isOn: Bool
    let rgb: Int

    var body: some View {
        Canvas { context, size in
            var painter = ScenePainter(context: context, lit: isOn ? 1 : 0, rgb: rgb, time: 1)
            painter.c.scaleBy(x: size.width / 40, y: size.height / 48)
            painter.bulb(20, 19, r: 17)
        }
        .aspectRatio(40 / 48, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Steckdose mit Gesicht: Die beiden Löcher sind die Augen. Aus schläft sie.
struct PlugBuddy: View {
    let isOn: Bool

    var body: some View {
        Canvas { context, size in
            var painter = ScenePainter(context: context, lit: isOn ? 1 : 0, rgb: 0xFFD9A0, time: 1)
            painter.c.scaleBy(x: size.width / 44, y: size.height / 44)
            painter.socket(22, 22)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Zeichnen

private struct ScenePainter {
    var c: GraphicsContext
    let lit: Double
    let rgb: Int
    let time: Double
    let decor: SceneDecor
    let mood: SceneMood?

    init(context: GraphicsContext, lit: Double, rgb: Int, time: Double, decor: SceneDecor = SceneDecor(), mood: SceneMood? = nil) {
        c = context
        self.lit = lit
        self.rgb = rgb
        self.time = time
        self.decor = decor
        self.mood = mood
    }

    private var isAwake: Bool { lit > 0.5 }
    private var breath: CGFloat { CGFloat(sin(time * 1.6)) }

    // MARK: Farben

    /// Nachts bläulich abgedunkelt, bei Licht leicht in der Lichtfarbe.
    private func tone(_ color: Int) -> Color {
        let night = ColorMath.mix(color, 0x1F1C45, 0.38)
        let day = ColorMath.mix(color, rgb, 0.1)
        return Color(rgb: ColorMath.mix(night, day, lit))
    }

    // MARK: Grundformen

    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 0) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous)
    }

    private func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }

    private func fill(_ path: Path, _ color: Int) { c.fill(path, with: .color(tone(color))) }

    private func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ cx: CGFloat, _ cy: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: x1, y: y1))
        path.addQuadCurve(to: CGPoint(x: x2, y: y2), control: CGPoint(x: cx, y: cy))
        return path
    }

    private func line(_ path: Path, _ color: Int, _ width: CGFloat) {
        c.stroke(path, with: .color(tone(color)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func heart(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: x, y: y + s * 0.9))
        path.addCurve(to: CGPoint(x: x, y: y - s * 0.35), control1: CGPoint(x: x - s * 1.5, y: y - s * 0.1), control2: CGPoint(x: x - s * 0.7, y: y - s * 1.2))
        path.addCurve(to: CGPoint(x: x, y: y + s * 0.9), control1: CGPoint(x: x + s * 0.7, y: y - s * 1.2), control2: CGPoint(x: x + s * 1.5, y: y - s * 0.1))
        return path
    }

    // MARK: Zimmer

    func background(_ size: CGSize, floor: CGFloat) {
        let all = Path(CGRect(origin: .zero, size: size))
        let ground = Path(CGRect(x: 0, y: floor, width: size.width, height: max(0, size.height - floor)))
        c.fill(all, with: .linearGradient(
            Gradient(colors: [Color(rgb: 0x23204A), Color(rgb: 0x34306A)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: floor)))
        c.fill(ground, with: .color(Color(rgb: 0x1B1938)))

        var day = c
        day.opacity = lit
        let soft = ColorMath.mix(rgb, 0xFFFFFF, 0.16)
        day.fill(all, with: .linearGradient(
            Gradient(colors: [Color(rgb: ColorMath.mix(soft, 0xFFFFFF, 0.14)), Color(rgb: soft)]),
            startPoint: .zero, endPoint: CGPoint(x: size.width, y: floor)))
        day.fill(ground, with: .color(Color(rgb: ColorMath.mix(soft, 0x2A1420, 0.2))))
    }

    mutating func draw(_ kind: RoomScene.Kind) {
        pendant()
        // Im Flur ist dort die Tür.
        if kind != .hall { window() }
        // An der Wand, also hinter Möbeln und Leuten.
        if let mood, lit > 0 { wallProps(mood) }
        switch kind {
        case .bedroom: bedroom()
        case .living: living()
        case .kitchen: kitchen()
        case .bath: bath()
        case .office: office()
        case .hall: hall()
        case .plant: plant()
        }
        if decor.pumpkin { pumpkin(198, 104) }
        if decor.hearts { garland() }
        if mood == .romance, lit > 0 {
            floatingHeart(78, 52)
            floatingHeart(132, 50, offset: 0.5)
        }
    }

    // MARK: Stimmungen

    private func wallProps(_ mood: SceneMood) {
        // Alles verblasst mit dem Licht.
        var props = self
        props.c.opacity = lit
        switch mood {
        case .film: props.television()
        case .cozy:
            props.fairyLights()
            props.candles()
        case .romance:
            props.candles()
            if !decor.hearts { props.garland() }
        default: break
        }
        if let symbol = mood.symbol { props.picture(symbol) }
    }

    /// Bild rechts neben dem Fenster mit dem Symbol der Stimmung. Weiter rechts sitzt in der App der Ein-Aus-Knopf.
    private func picture(_ symbol: String) {
        line(curve(142, 11, 164, 11, 153, 2), 0xF6E2CE, 1)
        fill(box(136, 10, 34, 26, 4), 0x6B5468)
        fill(box(139, 13, 28, 20, 2.5), 0xFFF6EA)
        var image = c.resolve(Image(systemName: symbol))
        image.shading = .color(tone(0x4A3A52))
        let scale = min(15 / max(image.size.width, 1), 13 / max(image.size.height, 1))
        let width = image.size.width * scale, height = image.size.height * scale
        c.draw(image, in: CGRect(x: 153 - width / 2, y: 23 - height / 2, width: width, height: height))
    }

    /// Fernseher rechts neben dem Fenster, der bläulich flackert.
    private func television() {
        let flicker = 0.55 + 0.45 * abs(sin(time * 6.3) * sin(time * 2.1 + 1))
        let glow = Color(rgb: 0x7FB7FF)
        c.fill(oval(152, 30, 46, 36), with: .radialGradient(
            Gradient(colors: [glow.opacity(0.3 * flicker), .clear]), center: CGPoint(x: 152, y: 30), startRadius: 8, endRadius: 46))
        fill(box(132, 12, 40, 30, 4), 0x2B2638)
        c.fill(box(135, 15, 34, 24, 2.5), with: .linearGradient(
            Gradient(colors: [glow.opacity(flicker), Color(rgb: 0x3C5BD8).opacity(flicker * 0.9)]),
            startPoint: CGPoint(x: 135, y: 15), endPoint: CGPoint(x: 169, y: 39)))
        // Ein paar helle Flecken, als liefe etwas.
        for (dx, dy, r) in [(-10.0, -3.0, 5.0), (6, 4, 7), (11, -6, 3.5)] {
            let shimmer = 0.12 + 0.12 * abs(sin(time * 3.7 + dx))
            c.fill(oval(152 + dx, 27 + dy, r, r * 0.7), with: .color(.white.opacity(shimmer)))
        }
    }

    /// Zwei Kerzen im Fenster.
    private func candles() {
        for (x, seed) in [(91.0, 0.0), (119.0, 1.9)] {
            fill(box(x - 2, 39, 4, 8, 1.2), 0xFFF3DF)
            let flick = sin(time * 9 + seed) * 0.6
            c.fill(oval(x, 35, 7, 7), with: .radialGradient(
                Gradient(colors: [Color(rgb: 0xFFC45A).opacity(0.4), .clear]), center: CGPoint(x: x, y: 35), startRadius: 0, endRadius: 7))
            c.fill(oval(x + flick * 0.4, 35.5, 1.6 + flick * 0.3, 2.6 + flick * 0.4), with: .color(Color(rgb: 0xFFB13A)))
            c.fill(oval(x, 36.5, 0.7, 1.2), with: .color(.white.opacity(0.9)))
        }
    }

    /// Lichterkette unter der Decke.
    private func fairyLights() {
        line(curve(8, 2, 202, 2, 105, 22), 0x9B8A92, 0.8)
        for index in 0..<11 {
            let t = CGFloat(index + 1) / 12
            let x = 8 + 194 * t, y = 2 + 2 * t * (1 - t) * 20 + 2.5
            let glow = 0.5 + 0.5 * abs(sin(time * 1.6 + Double(index) * 0.9))
            c.fill(oval(x, y, 5, 5), with: .color(Color(rgb: 0xFFD98A).opacity(glow * 0.25)))
            c.fill(oval(x, y, 2.2, 2.2), with: .color(Color(rgb: 0xFFD98A).opacity(glow)))
        }
    }

    private func pendant() {
        var cone = Path()
        cone.move(to: CGPoint(x: 26, y: 36))
        cone.addLine(to: CGPoint(x: 42, y: 36))
        cone.addLine(to: CGPoint(x: 86, y: 112))
        cone.addLine(to: CGPoint(x: -18, y: 112))
        cone.closeSubpath()
        c.fill(cone, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.4 * lit), .white.opacity(0)]), startPoint: CGPoint(x: 34, y: 36), endPoint: CGPoint(x: 34, y: 112)))
        c.stroke(curve(34, -200, 34, 24, 34, 12), with: .color(tone(0x5B4A5E)), lineWidth: 1.5)
        c.fill(oval(34, 36, 6, 5), with: .color(Color(rgb: ColorMath.mix(0x5A5684, 0xFFFFFF, lit))))
        var shade = Path()
        shade.move(to: CGPoint(x: 29, y: 22))
        shade.addLine(to: CGPoint(x: 39, y: 22))
        shade.addLine(to: CGPoint(x: 48, y: 36))
        shade.addLine(to: CGPoint(x: 20, y: 36))
        shade.closeSubpath()
        fill(shade, 0x6B5468)
    }

    private func window() {
        fill(box(82, 8, 46, 38, 8), 0xF6E2CE)
        let glass = box(86, 12, 38, 30, 5)
        var sky = c
        sky.clip(to: glass)
        if mood == .sunset, lit > 0 {
            sky.fill(glass, with: .linearGradient(
                Gradient(colors: [Color(rgb: 0x5B3A9E), Color(rgb: 0xFF6A4D), Color(rgb: 0xFFC24A)]),
                startPoint: CGPoint(x: 0, y: 12), endPoint: CGPoint(x: 0, y: 42)))
            sky.fill(oval(105, 37, 6, 6), with: .color(Color(rgb: 0xFFE08A)))
            sky.fill(oval(105, 48, 30, 9), with: .color(Color(rgb: 0x3A2A5E)))
        } else if decor.isDaytime, mood != .night {
            sky.fill(glass, with: .linearGradient(
                Gradient(colors: [Color(rgb: 0x6FBDF2), Color(rgb: 0xBFE5FF)]), startPoint: CGPoint(x: 0, y: 12), endPoint: CGPoint(x: 0, y: 42)))
            sky.fill(oval(114, 21, 5, 5), with: .color(Color(rgb: 0xFFD54A)))
            let drift = CGFloat((time * 2.5).truncatingRemainder(dividingBy: 60)) - 12
            for (dx, dy, r) in [(0.0, 0.0, 4.0), (5, -2, 5), (10, 0, 4)] {
                sky.fill(oval(86 + drift + dx, 33 + dy, r, r * 0.8), with: .color(.white.opacity(0.95)))
            }
        } else {
            let night = Color(rgb: ColorMath.mix(0x151233, 0x3C4A8C, lit))
            sky.fill(glass, with: .color(night))
            sky.fill(oval(113, 22, 5.5, 5.5), with: .color(Color(rgb: 0xFFE9A8)))
            sky.fill(oval(110.5, 20.5, 4.6, 4.6), with: .color(night))
            for (index, star) in [(93.0, 19.0), (101.0, 30.0), (95.0, 36.0), (117.0, 35.0)].enumerated() {
                let twinkle = 0.45 + 0.55 * abs(sin(time * 0.9 + Double(index) * 1.7))
                sky.fill(oval(star.0, star.1, 1, 1), with: .color(.white.opacity(twinkle)))
            }
        }
        if decor.snow {
            for index in 0..<12 {
                let i = Double(index)
                let fall = (i * 9.7 + time * (5 + i.truncatingRemainder(dividingBy: 3) * 2)).truncatingRemainder(dividingBy: 34)
                let x = 86 + (i * 13.3).truncatingRemainder(dividingBy: 38) + sin(time + i) * 1.5
                sky.fill(oval(x, 10 + fall, 1.1, 1.1), with: .color(.white.opacity(0.95)))
            }
        }
        if decor.leaves {
            for index in 0..<5 {
                let i = Double(index)
                let fall = (i * 7.1 + time * 4).truncatingRemainder(dividingBy: 36)
                var leaf = sky
                leaf.translateBy(x: 88 + (i * 8.3).truncatingRemainder(dividingBy: 34) + sin(time * 1.3 + i) * 3, y: 9 + fall)
                leaf.rotate(by: .degrees(time * 60 + i * 50))
                leaf.fill(Path(ellipseIn: CGRect(x: -2, y: -1.2, width: 4, height: 2.4)),
                          with: .color(Color(rgb: [0xE8742A, 0xC9452D, 0xF2A33A][index % 3])))
            }
        }
        line(curve(105, 12, 105, 42, 105, 27), 0xF6E2CE, 2)
        if decor.snow { fill(box(83, 41, 44, 4, 2), 0xFFFFFF) }
    }

    private mutating func bedroom() {
        fill(box(22, 54, 166, 62, 16), 0xA8657A)
        fill(box(30, 88, 150, 30, 8), 0xFFF3E6)
        fill(box(44, 62, 62, 30, 13), 0xFFFFFF)
        fill(box(104, 62, 62, 30, 13), 0xFFF0F3)

        // Die beiden rücken im Schlaf noch ein Stück näher zusammen.
        let cuddle = CGFloat(1 - lit) * 3
        person(85 + cuddle, 72, .curls, tilt: 7 + Double(cuddle) * 2, seed: 0, glasses: isAwake)
        person(121 - cuddle, 73, .waves, tilt: -7 - Double(cuddle) * 2, seed: 1.3)
        // Zum Schlafen liegt die Brille auf dem Bettrand.
        if !isAwake { spectacles(50, 52) }

        let lift = breath * 1.3
        var blanket = Path()
        blanket.move(to: CGPoint(x: 26, y: 96))
        blanket.addCurve(to: CGPoint(x: 105, y: 88 - lift), control1: CGPoint(x: 48, y: 84 - lift), control2: CGPoint(x: 78, y: 84 - lift))
        blanket.addCurve(to: CGPoint(x: 184, y: 96), control1: CGPoint(x: 132, y: 84 - lift), control2: CGPoint(x: 162, y: 84 - lift))
        blanket.addLine(to: CGPoint(x: 186, y: 117))
        blanket.addQuadCurve(to: CGPoint(x: 24, y: 117), control: CGPoint(x: 105, y: 124))
        blanket.closeSubpath()
        fill(blanket, 0xF07C9A)
        for (x, y) in [(48.0, 104.0), (74, 99), (99, 107), (126, 100), (152, 108)] {
            fill(heart(x, y, 3.2), 0xFFC4D2)
        }
        line(curve(30, 96, 180, 96, 105, 80 - lift), 0xFFE3EA, 4)
        fill(oval(80, 88 - lift, 4.4, 3.6), 0xF0C19C)
        fill(oval(130, 88 - lift, 4.4, 3.6), 0xFCDCC8)

        pet(163, 92 - lift * 0.6)
        snore(100, 52)
        if isAwake { floatingHeart(105, 54) }
    }

    private mutating func living() {
        if decor.tree { tree(-2) }
        fill(box(24, 58, 162, 48, 20), 0x3E8E8C)
        fill(box(34, 108, 8, 9, 2), 0x6B4A3A)
        fill(box(168, 108, 8, 9, 2), 0x6B4A3A)
        body(86, 96, color: 0x7C2F3D)
        body(122, 96, color: 0xF6EBDD)
        fill(box(32, 90, 146, 22, 10), 0x4FA5A2)
        fill(box(18, 76, 22, 38, 10), 0x348080)
        fill(box(170, 76, 22, 38, 10), 0x348080)
        person(84, 66, .curls, tilt: 5 + (1 - lit) * 7, seed: 0)
        person(122, 66, .waves, tilt: -5 - (1 - lit) * 9, seed: 1.3)

        // Popcorn
        for (x, y) in [(98.0, 88.0), (104, 85), (110, 88), (101, 84), (107, 83)] { fill(oval(x, y, 3.6, 3.4), 0xFFF3C9) }
        if isAwake {
            let jump = abs(sin(time * 2.2)) * 8
            fill(oval(104, 82 - jump, 2.8, 2.6), 0xFFF3C9)
        }
        var bucket = Path()
        bucket.move(to: CGPoint(x: 93, y: 88))
        bucket.addLine(to: CGPoint(x: 115, y: 88))
        bucket.addLine(to: CGPoint(x: 112, y: 106))
        bucket.addLine(to: CGPoint(x: 96, y: 106))
        bucket.closeSubpath()
        fill(bucket, 0xE8484F)
        line(curve(100.5, 89, 101, 105, 100.5, 97), 0xFFFFFF, 2.4)
        line(curve(107.5, 89, 107, 105, 107.5, 97), 0xFFFFFF, 2.4)
        pet(160, 86)
        snore(102, 46)
        if isAwake && decor.hearts { floatingHeart(103, 46) }
    }

    private mutating func kitchen() {
        body(128, 94, color: 0xFFFFFF)
        body(167, 94, color: 0x2B3558)
        person(128, 68, .curls, tilt: isAwake ? sin(time * 2) * 3 : 8, seed: 0, hat: true)
        person(167, 68, .waves, tilt: isAwake ? sin(time * 2 + 1) * -3 : -10, seed: 1.3)

        fill(box(18, 92, 174, 24, 6), 0xD9824F)
        fill(box(14, 88, 182, 7, 3), 0xFFE7CC)
        for x in [58.0, 104, 150] { fill(oval(x, 105, 2, 2), 0xFFE7CC) }

        // Topf mit Gesicht, der Deckel klappert beim Kochen.
        let rattle = isAwake ? CGFloat(abs(sin(time * 7)) * 1.8) : 0
        fill(box(40, 64, 50, 25, 8), 0x5A6ACF)
        fill(box(33, 70, 8, 5, 2.5), 0x47539F)
        fill(box(89, 70, 8, 5, 2.5), 0x47539F)
        fill(box(37, 59 - rattle, 56, 7, 3.5), 0x7482E0)
        fill(oval(65, 56 - rattle, 4, 3.4), 0xFFC857)
        face(65, 74, seed: 2, spread: 8)
        if isAwake {
            for index in 0..<3 {
                let phase = (time * 0.4 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                let x = 54 + Double(index) * 11 + sin(time * 2 + Double(index)) * 3
                c.fill(oval(x, 52 - phase * 26, 4 + phase * 3, 4 + phase * 3), with: .color(.white.opacity(0.5 * (1 - phase))))
            }
        }
        snore(148, 44)
    }

    private mutating func bath() {
        for (x, r) in [(46.0, 9.0), (60, 11), (76, 9), (92, 11), (108, 9), (124, 11), (140, 10), (154, 8)] {
            fill(oval(x, 82 + breath * 0.8, r, r * 0.8), 0xF4FBFF)
        }
        // Quietscheente mit Schaumkrone, die Katze schaut zu.
        let bob = CGFloat(sin(time * 2)) * 1.6
        fill(oval(84, 68 + bob, 22, 13), 0xFFD23F)
        fill(curve(70, 62 + bob, 88, 70 + bob, 74, 80 + bob), 0xF2B824)
        fill(oval(99, 50 + bob, 13, 12), 0xFFD23F)
        fill(box(109, 49 + bob, 12, 6, 3), 0xFF8A2B)
        eye(102, 48 + bob, seed: 3)
        for (x, y, r) in [(92.0, 39.0, 5.0), (99, 36, 6.5), (106, 39, 5)] { fill(oval(x, y + bob, r, r), 0xFFFFFF) }
        fill(box(34, 82, 138, 32, 16), 0xFFFFFF)
        fill(box(28, 80, 150, 8, 4), 0xE6F1F7)
        pet(154, 75)
        fill(box(52, 112, 12, 6, 3), 0xE3B155)
        fill(box(142, 112, 12, 6, 3), 0xE3B155)
        for index in 0..<4 where isAwake {
            let phase = (time * 0.22 + Double(index) / 4).truncatingRemainder(dividingBy: 1)
            let x = 60 + Double(index) * 30 + sin(time + Double(index) * 2) * 5
            let radius = 3 + Double(index % 2) * 1.5
            c.stroke(oval(x, 70 - phase * 50, radius, radius), with: .color(.white.opacity(0.9 * (1 - phase))), lineWidth: 1.4)
        }
        snore(116, 38)
    }

    private mutating func office() {
        body(96, 82, color: 0x7C2F3D)
        person(96, isAwake ? 56 : 62, .curls, tilt: isAwake ? 0 : 14, seed: 0)
        fill(box(72, 74, 48, 22, 4), 0x3C4058)
        fill(heart(96, 84, 3.6), isAwake ? 0xFF8FA8 : 0x6A6E8C)
        fill(box(16, 94, 178, 8, 4), 0xC98A58)
        fill(box(28, 102, 7, 15, 2), 0x9B6740)
        fill(box(175, 102, 7, 15, 2), 0x9B6740)
        // Tasse
        line(curve(49, 80, 49, 90, 42, 85), 0xF3A13C, 2.6)
        fill(box(48, 77, 15, 17, 4), 0xF3A13C)
        if isAwake {
            c.stroke(curve(55, 73, 55, 58, 55 + sin(time * 2) * 7, 66), with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        pet(152, 86)
        snore(114, 42)
    }

    private mutating func hall() {
        fill(box(122, 34, 52, 80, 6), 0x9C5F45)
        fill(box(130, 42, 36, 28, 4), 0xB87657)
        fill(box(130, 77, 36, 29, 4), 0xB87657)
        fill(oval(128, 75, 2.6, 2.6), 0xFFD36B)
        fill(box(44, 111, 70, 6, 3), 0xE27D60)
        switch decor.pet {
        case .dog: dog(78, 96)
        case .cat: cat(84, 104)
        case .none: break
        }
        snore(92, 62)
    }

    private mutating func plant() {
        let sway = sin(time * 1.3) * 4
        for (angle, length) in [(-48.0, 34.0), (-20, 44), (12, 46), (42, 36)] {
            var leaf = c
            leaf.translateBy(x: 104, y: 84)
            leaf.rotate(by: .degrees(angle + sway * (isAwake ? 1 : 0.4) + (1 - lit) * angle * 0.4))
            leaf.fill(Path(ellipseIn: CGRect(x: -9, y: -length, width: 18, height: length)), with: .color(tone(0x4DAE6B)))
            leaf.stroke(curve(0, -2, 0, -length + 6, 0, -length / 2), with: .color(tone(0x3A8E55)), lineWidth: 1.4)
        }
        var pot = Path()
        pot.move(to: CGPoint(x: 78, y: 82))
        pot.addLine(to: CGPoint(x: 130, y: 82))
        pot.addLine(to: CGPoint(x: 123, y: 117))
        pot.addLine(to: CGPoint(x: 85, y: 117))
        pot.closeSubpath()
        fill(pot, 0xE27D60)
        fill(box(74, 78, 60, 9, 4), 0xF0937A)
        face(104, 96, seed: 2, spread: 8)
        snore(124, 60)
    }

    // MARK: Figuren

    private func body(_ x: CGFloat, _ y: CGFloat, color: Int) { fill(box(x - 18, y - 18, 36, 32, 14), color) }

    enum Look { case curls, waves }

    private func person(_ x: CGFloat, _ y: CGFloat, _ look: Look, tilt: Double, seed: Double, glasses: Bool = true, hat: Bool = false) {
        var copy = self
        copy.c.translateBy(x: x, y: y)
        copy.c.rotate(by: .degrees(tilt))
        switch look {
        case .curls: copy.curls(seed: seed, glasses: glasses, hat: hat)
        case .waves: copy.waves(seed: seed)
        }
        if decor.santaHats && !hat {
            var cap = Path()
            cap.move(to: CGPoint(x: -15, y: -11))
            cap.addQuadCurve(to: CGPoint(x: 18, y: -24), control: CGPoint(x: 2, y: -34))
            cap.addLine(to: CGPoint(x: 15, y: -11))
            cap.closeSubpath()
            copy.fill(cap, 0xD8333F)
            copy.fill(box(-17, -14, 34, 7, 3.5), 0xFFFFFF)
            copy.fill(copy.oval(19, -24, 3.6, 3.6), 0xFFFFFF)
        }
        if hat {
            copy.fill(box(-13, -28, 26, 15, 4), 0xFFFFFF)
            for x in [-11.0, 0, 11] { copy.fill(oval(x, -29, 8, 7), 0xFFFFFF) }
        }
    }

    private func arc(_ from: Double, _ to: Double, radius: CGFloat) -> Path {
        var path = Path()
        path.addArc(center: .zero, radius: radius, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        return path
    }

    /// Dunkle Locken, Brille, Dreitagebart.
    private func curls(seed: Double, glasses: Bool, hat: Bool) {
        let r: CGFloat = 17, hair = 0x33241F, skin = 0xF0C19C
        fill(oval(-r + 0.5, 3, 3.2, 4), skin)
        fill(oval(r - 0.5, 3, 3.2, 4), skin)
        fill(oval(0, 0, r, r), skin)

        var beard = arc(8, 172, radius: r)
        beard.addQuadCurve(to: CGPoint(x: r * 0.99, y: 2.4), control: CGPoint(x: 0, y: 11))
        beard.closeSubpath()
        fill(beard, ColorMath.mix(skin, hair, 0.24))

        if !hat {
            var base = arc(186, 354, radius: r + 1)
            base.addQuadCurve(to: CGPoint(x: -r - 0.8, y: -2), control: CGPoint(x: 0, y: -15))
            base.closeSubpath()
            fill(base, hair)
            for angle in stride(from: 188.0, through: 352, by: 18.2) {
                let x = cos(angle * .pi / 180), y = sin(angle * .pi / 180)
                fill(oval(x * 17, y * 17 - 1, 5, 4.8), hair)
            }
            for (x, y) in [(-10.0, -11.0), (-3, -12.5), (4, -12), (10.5, -10.5)] { fill(oval(x, y, 4.2, 3.8), hair) }
            // Glanz auf den Locken
            for (x, y) in [(-12.0, -14.0), (-4, -18.5), (5, -18), (12.5, -13), (-7, -11.5), (2, -12.5)] {
                line(curve(x - 2.2, y, x + 2.2, y, x, y - 3), 0x5E463B, 1.1)
            }
        }
        if hat {
            for (x, y) in [(-17.0, -2.0), (-16, -8), (-12, -12), (-6, -12.5), (0, -13), (6, -12.5), (12, -12), (16, -8), (17, -2)] {
                fill(oval(x, y, 4.2, 4), hair)
            }
        }
        face(0, 2.4, seed: seed, spread: 6.6, grin: true)
        if glasses { spectacles(0, 2.4) }
    }

    private func spectacles(_ x: CGFloat, _ y: CGFloat) {
        for side in [-1.0, 1] {
            let lens = box(x + side * 6.6 - 5.2, y - 4.8, 10.4, 9.6, 4.4)
            c.fill(lens, with: .color(.white.opacity(0.14)))
            line(lens, 0x2B201D, 1.35)
            line(curve(x + side * 11.8, y - 1.6, x + side * 16, y - 1, x + side * 14, y - 2), 0x2B201D, 1.2)
        }
        line(curve(x - 1.5, y - 1.4, x + 1.5, y - 1.4, x, y - 2.8), 0x2B201D, 1.35)
    }

    /// Lange blonde Wellen, blaues Muster-Kopftuch, weiße Haarspangen.
    private func waves(seed: Double) {
        let r: CGFloat = 17, hair = 0xE6C07F, strand = 0xCB9C5C, scarf = 0x2F4F9A
        // Knoten und Zipfel des Tuchs
        var tail = Path()
        tail.move(to: CGPoint(x: 13, y: -6))
        tail.addQuadCurve(to: CGPoint(x: 27, y: 14), control: CGPoint(x: 27, y: -2))
        tail.addQuadCurve(to: CGPoint(x: 15, y: 4), control: CGPoint(x: 18, y: 12))
        tail.closeSubpath()
        fill(tail, 0xF6EBDD)
        line(curve(17, 0, 25, 11, 24, 3), 0xA6394A, 1.3)

        for side in [-1.0, 1] {
            fill(box(side * 14 - 6.5, -6, 13, 30, 6), hair)
            for (x, y) in [(18.0, 4.0), (19.5, 12), (17.5, 20), (14, 25)] { fill(oval(side * x, y, 4.6, 5.4), hair) }
        }
        fill(oval(0, 0, r, r), 0xFCDCC8)

        // Strähnen rahmen das Gesicht, Scheitel in der Mitte
        for side in [-1.0, 1] {
            var lock = Path()
            lock.move(to: CGPoint(x: 0, y: -15))
            lock.addQuadCurve(to: CGPoint(x: side * 14.5, y: 12), control: CGPoint(x: side * 13, y: -10))
            lock.addQuadCurve(to: CGPoint(x: side * 19, y: 2), control: CGPoint(x: side * 20, y: 10))
            lock.addQuadCurve(to: CGPoint(x: 0, y: -18), control: CGPoint(x: side * 18, y: -18))
            lock.closeSubpath()
            fill(lock, hair)
            line(curve(side * 17, 3, side * 16, 21, side * 22, 12), strand, 1.1)
        }

        var cloth = arc(196, 344, radius: r + 2)
        cloth.addQuadCurve(to: CGPoint(x: -18.2, y: -5.2), control: CGPoint(x: 0, y: -17))
        cloth.closeSubpath()
        fill(cloth, scarf)
        for (x, y) in [(-12.0, -10.5), (-7, -14.5), (-1.5, -16.5), (4.5, -15.5), (10, -12.5), (14.5, -8)] {
            fill(oval(x, y, 1.5, 1.5), 0xFFFFFF)
            fill(oval(x, y, 0.6, 0.6), 0xA6394A)
        }
        line(curve(-18, -5.2, 18, -5.2, 0, -17), 0xF6EBDD, 1.5)
        for side in [-1.0, 1] {
            for step in 0..<3 { fill(oval(side * (13.5 + CGFloat(step) * 1.3), -5.5 + CGFloat(step) * 2.2, 1.5, 1.5), 0xFFFFFF) }
        }
        face(0, 3, seed: seed, spread: 6.2, grin: true)
    }

    private func face(_ x: CGFloat, _ y: CGFloat, seed: Double, spread: CGFloat, grin: Bool = false) {
        eye(x - spread, y, seed: seed)
        eye(x + spread, y, seed: seed)
        for side in [-1.0, 1] {
            c.fill(oval(x + side * (spread + 3.6), y + 4.6, 3, 2), with: .color(Color(rgb: 0xFF6F7D).opacity(0.28 + 0.2 * lit)))
        }
        if grin && isAwake {
            var mouth = curve(x - 4.4, y + 4.8, x + 4.4, y + 4.8, x, y + 13)
            mouth.addQuadCurve(to: CGPoint(x: x - 4.4, y: y + 4.8), control: CGPoint(x: x, y: y + 6))
            mouth.closeSubpath()
            fill(mouth, 0xFFFFFF)
            line(mouth, 0xB5484F, 1.1)
            return
        }
        let smile: CGFloat = isAwake ? 4.2 : 2.6
        line(curve(x - 2.8, y + 5, x + 2.8, y + 5, x, y + 5 + smile), 0x4A2A2A, 1.5)
    }

    private func eye(_ x: CGFloat, _ y: CGFloat, seed: Double) {
        let blinks = (time + seed * 1.7).truncatingRemainder(dividingBy: 3.8) < 0.14
        if isAwake && !blinks {
            fill(oval(x, y, 1.9, 2.4), 0x33222B)
            c.fill(oval(x + 0.6, y - 0.8, 0.65, 0.65), with: .color(.white))
        } else {
            line(curve(x - 2.6, y, x + 2.6, y, x, y + 2.8), 0x33222B, 1.5)
        }
    }

    private func pet(_ x: CGFloat, _ y: CGFloat) {
        switch decor.pet {
        case .cat: cat(x, y)
        case .dog: puppy(x, y)
        case .none: break
        }
    }

    /// Kleiner Hund im Liegen, gleich groß wie die Katze.
    private func puppy(_ x: CGFloat, _ y: CGFloat) {
        let wag = isAwake ? CGFloat(sin(time * 9)) * 4 : 0
        line(curve(x + 15, y + 1, x + 24, y - 7 + wag, x + 22, y + 3), 0xB98255, 3.6)
        fill(oval(x + 4, y - 1 - breath * 0.4, 16, 8.5 + breath * 0.4), 0xD9A273)
        fill(oval(x - 10, y - 4, 9.5, 8.5), 0xE5B487)
        for side in [-1.0, 1] { fill(oval(x - 10 + side * 8.5, y - 2, 3.6, 6.5), 0x9C6A43) }
        fill(oval(x - 10, y - 0.5, 5, 3.6), 0xFBE6CF)
        eye(x - 13.5, y - 5.5, seed: 2.6)
        eye(x - 6.5, y - 5.5, seed: 2.6)
        fill(oval(x - 10, y - 2, 1.8, 1.3), 0x33222B)
    }

    private func tree(_ x: CGFloat) {
        fill(box(x - 3, 102, 6, 10, 1.5), 0x7A4E34)
        for (top, bottom, half) in [(58.0, 80.0, 13.0), (68.0, 92.0, 16.0), (80.0, 105.0, 19.0)] {
            var layer = Path()
            layer.move(to: CGPoint(x: x, y: top))
            layer.addLine(to: CGPoint(x: x + half, y: bottom))
            layer.addQuadCurve(to: CGPoint(x: x - half, y: bottom), control: CGPoint(x: x, y: bottom + 3))
            layer.closeSubpath()
            fill(layer, 0x2F8F5B)
        }
        for (dx, y, color) in [(-6.0, 77.0, 0xE8484F), (7, 86, 0xFFC857), (-9, 97, 0x5B8DEF), (10, 100, 0xE8484F), (1, 92, 0xFFFFFF)] {
            fill(oval(x + dx, y, 2.4, 2.4), color)
        }
        // Lichterkette leuchtet auch im Dunkeln.
        for index in 0..<9 {
            let i = Double(index)
            let glow = 0.4 + 0.6 * abs(sin(time * 1.8 + i * 1.3))
            let y = 66 + i * 4.4
            let dx = sin(i * 2.1) * (6 + i * 1.4)
            c.fill(oval(x + dx, y, 1.3, 1.3), with: .color(Color(rgb: [0xFFE27A, 0xFF8FA8, 0x9FD8FF][index % 3]).opacity(glow)))
        }
        var star = Path()
        for point in 0..<10 {
            let radius: CGFloat = point.isMultiple(of: 2) ? 5 : 2.2
            let angle = Double(point) * .pi / 5 - .pi / 2
            let p = CGPoint(x: x + cos(angle) * radius, y: 57 + sin(angle) * radius)
            if point == 0 { star.move(to: p) } else { star.addLine(to: p) }
        }
        star.closeSubpath()
        c.fill(star, with: .color(Color(rgb: 0xFFD54A)))
    }

    private func pumpkin(_ x: CGFloat, _ y: CGFloat) {
        fill(box(x - 1.5, y - 11, 3, 5, 1), 0x5C7A35)
        for dx in [-5.0, 5, 0] { fill(oval(x + dx, y, 7, 7.5), 0xF28A1E) }
        let glow = Color(rgb: 0xFFD54A).opacity(0.6 + 0.4 * (1 - lit))
        for side in [-1.0, 1] {
            var eye = Path()
            eye.move(to: CGPoint(x: x + side * 3, y: y - 3))
            eye.addLine(to: CGPoint(x: x + side * 5.5, y: y))
            eye.addLine(to: CGPoint(x: x + side * 1, y: y))
            eye.closeSubpath()
            c.fill(eye, with: .color(glow))
        }
        c.fill(curve(x - 4.5, y + 2.5, x + 4.5, y + 2.5, x, y + 7), with: .color(glow))
    }

    private func garland() {
        let rope = curve(48, 6, 166, 6, 107, 26)
        line(rope, 0xF6E2CE, 1)
        for index in 0..<7 {
            let t = CGFloat(index + 1) / 8
            let x = 48 + (166 - 48) * t
            let y = 6 + 2 * t * (1 - t) * 20 + 3
            c.fill(heart(x, y, 3.2), with: .color(Color(rgb: [0xFF4D73, 0xFF8FA8][index % 2])))
        }
    }

    private func cat(_ x: CGFloat, _ y: CGFloat) {
        let wag = isAwake ? CGFloat(sin(time * 2.4)) * 5 : 0
        line(curve(x + 14, y + 2, x + 22, y - 8 + wag, x + 26, y + 4), 0xE8913F, 4)
        fill(oval(x + 4, y - 1 - breath * 0.4, 16, 8.5 + breath * 0.4), 0xF2A65A)
        for (offset, lean) in [(-15.0, -2.0), (-6, 2)] {
            var ear = Path()
            ear.move(to: CGPoint(x: x + offset - 3.4, y: y - 8))
            ear.addLine(to: CGPoint(x: x + offset + lean, y: y - 16))
            ear.addLine(to: CGPoint(x: x + offset + 3.4, y: y - 8))
            ear.closeSubpath()
            fill(ear, 0xE8913F)
        }
        fill(oval(x - 10.5, y - 3, 9, 7.8), 0xF7B56F)
        eye(x - 14, y - 4, seed: 2.2)
        eye(x - 7, y - 4, seed: 2.2)
        fill(oval(x - 10.5, y - 1, 1.3, 1), 0xE0607A)
    }

    private func dog(_ x: CGFloat, _ y: CGFloat) {
        let wag = isAwake ? CGFloat(sin(time * 11)) * 7 : 0
        line(curve(x - 16, y + 10, x - 30, y - 4 + wag, x - 30, y + 10), 0xB98255, 5)
        fill(oval(x, y + 6, 20, 13), 0xD9A273)
        let nod: CGFloat = isAwake ? 0 : 8
        fill(oval(x + 12, y - 12 + nod, 16, 14), 0xE5B487)
        for side in [-1.0, 1] { fill(oval(x + 12 + side * 15, y - 10 + nod, 5, 10), 0x9C6A43) }
        fill(oval(x + 12, y - 5 + nod, 7.5, 5.5), 0xFBE6CF)
        eye(x + 6, y - 13 + nod, seed: 1)
        eye(x + 18, y - 13 + nod, seed: 1)
        fill(oval(x + 12, y - 7 + nod, 2.6, 2), 0x33222B)
        if isAwake { fill(box(x + 10, y - 3, 4.4, 6, 2.2), 0xF2768A) }
        fill(oval(x + 4, y + 17, 6, 3.6), 0xE5B487)
        fill(oval(x + 16, y + 17, 6, 3.6), 0xE5B487)
    }

    func bulb(_ x: CGFloat, _ y: CGFloat, r: CGFloat) {
        let glass = Color(rgb: ColorMath.mix(0x8E8BAE, ColorMath.mix(rgb, 0xFFFFFF, 0.55), lit))
        c.fill(oval(x, y, r, r), with: .color(glass))
        c.fill(box(x - r * 0.5, y + r * 0.55, r, r * 0.7, 4), with: .color(glass))
        c.fill(box(x - r * 0.46, y + r * 1.22, r * 0.92, 4, 2), with: .color(Color(rgb: 0x77728F)))
        c.fill(box(x - r * 0.34, y + r * 1.5, r * 0.68, 3.4, 1.7), with: .color(Color(rgb: 0x5F5A78)))
        c.fill(oval(x - r * 0.42, y - r * 0.5, r * 0.2, r * 0.13), with: .color(.white.opacity(0.35 + 0.5 * lit)))
        face(x, y, seed: 0, spread: 6.2)
    }

    func socket(_ x: CGFloat, _ y: CGFloat) {
        c.fill(box(x - 20, y - 20, 40, 40, 11), with: .color(Color(rgb: ColorMath.mix(0x8E8BAE, 0xFFFFFF, lit))))
        c.fill(oval(x, y, 15, 15), with: .color(Color(rgb: ColorMath.mix(0x77728F, 0xFFE9C9, lit))))
        let dark = GraphicsContext.Shading.color(Color(rgb: 0x2E2A44))
        let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round)
        for side in [-1.0, 1.0] {
            if isAwake {
                c.fill(oval(x + side * 6, y - 1, 2.4, 2.4), with: dark)
                c.fill(oval(x + side * 6 + 0.8, y - 1.8, 0.8, 0.8), with: .color(.white))
                c.fill(oval(x + side * 9, y + 4.5, 2, 1.3), with: .color(Color(rgb: 0xFF8FA8).opacity(0.7)))
            } else {
                c.stroke(curve(x + side * 6 - 2.6, y - 1, x + side * 6 + 2.6, y - 1, x + side * 6, y + 2), with: dark, style: stroke)
            }
        }
        c.stroke(curve(x - 3.4, y + 5, x + 3.4, y + 5, x, y + (isAwake ? 9 : 6.6)), with: dark, style: stroke)
    }

    // MARK: Kleinigkeiten

    private func snore(_ x: CGFloat, _ y: CGFloat) {
        guard lit < 0.5 else { return }
        // Als Linienzug statt Text: Text bei jedem Bild neu zu setzen kostet viel Rechenzeit.
        for index in 0..<3 {
            let phase = (time * 0.28 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
            let size = 5 + 4 * phase
            let cx = x + phase * 16 + sin(phase * 7) * 3, cy = y - phase * 30
            var z = Path()
            z.move(to: CGPoint(x: cx - size / 2, y: cy - size / 2))
            z.addLine(to: CGPoint(x: cx + size / 2, y: cy - size / 2))
            z.addLine(to: CGPoint(x: cx - size / 2, y: cy + size / 2))
            z.addLine(to: CGPoint(x: cx + size / 2, y: cy + size / 2))
            c.stroke(z, with: .color(.white.opacity(sin(.pi * phase) * (1 - lit * 2))),
                     style: StrokeStyle(lineWidth: 1.2 + size * 0.14, lineCap: .round, lineJoin: .round))
        }
    }

    private func floatingHeart(_ x: CGFloat, _ y: CGFloat, offset: Double = 0) {
        let phase = (time * 0.3 + offset).truncatingRemainder(dividingBy: 1)
        c.fill(heart(x + sin(phase * 6) * 4, y - phase * 24, 4 + phase * 2),
               with: .color(Color(rgb: 0xFF4D73).opacity(sin(.pi * phase) * lit)))
    }

    func hearts(_ elapsed: Double) {
        for index in 0..<9 {
            let delay = Double(index % 3) * 0.12
            let phase = (elapsed - delay) / 1.5
            guard phase > 0, phase < 1 else { continue }
            let spread = (Double(index) - 4) * 15
            let x = 104 + spread * (0.4 + phase * 0.6) + sin(phase * 8 + Double(index)) * 4
            let color = [0xFF4D73, 0xFF8FA8, 0xFFFFFF][index % 3]
            c.fill(heart(x, 66 - phase * 58, 5 + Double(index % 3) * 1.6), with: .color(Color(rgb: color).opacity(1 - phase)))
        }
    }
}
