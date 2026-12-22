import Foundation

/// Ein Befehl zu seiner Zeit, gerechnet ab dem Beginn eines Verlaufs.
struct FadeStep: Equatable, Sendable {
    var delay: TimeInterval
    var bulb: Bulb
    var command: BulbCommand
}

/// Weiche Verläufe fürs Einschlafen und Aufwachen, wie bei einem Lichtwecker.
///
/// Govee kennt keine Übergänge, nur feste Werte. Deshalb viele kleine Schritte, meist um 1 bis 2 Prozent.
enum Fade {
    /// Das Auge sieht den Unterschied von 1 auf 2 Prozent stärker als den von 90 auf 100.
    /// Mit dieser Kurve wirkt der Verlauf gleichmäßig.
    private static let gamma = 2.2

    private static func times(_ duration: TimeInterval, bulbs: Int) -> [TimeInterval] {
        // Bei vielen Birnen etwas gröber, sonst werden es zu viele Befehle für iOS und Govee.
        let count = Double(min(max(240 / max(bulbs, 1), 40), 100))
        let gap = max(duration / count, duration < 300 ? 2 : 4)
        return Array(stride(from: 0, to: duration, by: gap)) + [duration]
    }

    /// Birnen kurz nacheinander statt alle im selben Augenblick, Govee nimmt höchstens 12 Befehle pro Sekunde an.
    private static func staggered(_ bulbs: [Bulb], _ times: [TimeInterval], _ steps: (Bulb) -> [FadeStep]) -> [FadeStep] {
        let gap = times.count > 1 ? min(1, (times[1] - times[0]) / Double(max(bulbs.count, 1))) : 0
        return bulbs.enumerated().flatMap { index, bulb in
            steps(bulb).map { FadeStep(delay: $0.delay + Double(index) * gap, bulb: $0.bulb, command: $0.command) }
        }
    }

    // MARK: Aufwachen

    /// Warmes Gelb wie bei „Alltag“, das gleichmäßig heller wird, bis `peak` Prozent.
    ///
    /// Jede Leuchte beginnt mit einer Birne. Hat sie mehrere, kommen die übrigen nach und nach dazu,
    /// denn vier Birnen in einer Leuchte sind schon bei 1 Prozent zusammen zu hell.
    /// Gibt es eine Stehlampe mit Abschnitten, macht sie den Anfang allein, wie das erste Tageslicht;
    /// die anderen Leuchten kommen erst im letzten Teil dazu.
    static func sunrise(for groups: [[Bulb]], duration: TimeInterval, peak: Int = 10) -> [FadeStep] {
        let peak = min(max(peak, 1), 100)
        let total = groups.reduce(0) { $0 + $1.count }
        // Bei vielen Birnen etwas gröber, sonst werden es zu viele Befehle für iOS und Govee.
        let coarsest = duration / Double(min(max(240 / max(total, 1), 40), 100))
        let hasFillers = groups.contains { $0.contains(where: \.fillsBySegments) }
        var slot = 0
        return groups.flatMap { bulbs in
            let offset = hasFillers && !bulbs.contains(where: \.fillsBySegments) ? duration * lateStart : 0
            let window = duration - offset
            return bulbs.enumerated().flatMap { index, bulb in
                // Jede Birne einen Augenblick versetzt, auch am Ende: Was zur selben Zeit fällig ist, schickt iOS
                // gleichzeitig, und Govee nimmt höchstens 12 Befehle pro Sekunde an.
                let shift = Double(slot) * 0.2
                slot += 1
                return rise(bulb, from: shift + offset + window * Double(index) / Double(bulbs.count), to: duration + shift, peak: peak, coarsest: coarsest)
            }
        }
    }

    /// Ab hier kommen die übrigen Leuchten dazu, wenn eine Stehlampe den Anfang macht.
    static let lateStart = 0.6

    /// Eine Birne allein, zum Beispiel für Tests.
    static func sunrise(for bulbs: [Bulb], duration: TimeInterval, peak: Int = 10) -> [FadeStep] {
        sunrise(for: bulbs.map { [$0] }, duration: duration, peak: peak)
    }

    private static func rise(_ bulb: Bulb, from start: TimeInterval, to end: TimeInterval, peak: Int, coarsest: TimeInterval) -> [FadeStep] {
        if bulb.fillsBySegments { return fill(bulb, from: start, to: end, peak: peak) }
        var steps: [FadeStep] = []
        if bulb.supportsBrightness {
            // Kein Einschalten vorweg: Damit ginge die Lampe erst mit ihrer alten Helligkeit an und würde kurz blitzen.
            // Der Befehl „1 Prozent“ schaltet sie von selbst ein, geprüft an H60A1 und H6008. Modelle, die im Aus
            // nichts annehmen, bekommen das „An“ kurz danach und dann noch einmal 1 Prozent. Dazwischen liegen
            // zwei Sekunden, denn was dichter beieinander liegt, schickt iOS gleichzeitig und in beliebiger Folge.
            steps.append(.init(delay: start, bulb: bulb, command: .brightness(1)))
            steps.append(.init(delay: start + 2, bulb: bulb, command: .power(true)))
            steps.append(.init(delay: start + 4, bulb: bulb, command: .brightness(1)))
        } else {
            steps.append(.init(delay: start, bulb: bulb, command: .power(true)))
        }
        // Die Farbe einmal, sobald die Lampe an ist. Bei 1 Prozent fällt der Wechsel kaum auf.
        if bulb.supportsKelvin { steps.append(.init(delay: start + 6, bulb: bulb, command: .kelvin(bulb.clampKelvin(2700)))) }
        guard bulb.supportsBrightness, peak > 1, end > start + 8 else { return steps }

        // Gleichmäßig von 1 bis `peak` auf einem festen Raster, die letzte Stufe genau am Ende.
        let span = end - start
        let gap = max(span / Double(peak - 1), 2, coarsest)
        let count = max(Int((span / gap).rounded()), 1)
        var level = 1
        for k in 1...count {
            let time = start + span * Double(k) / Double(count)
            // Die ersten Sekunden gehören dem Einschalten.
            guard time >= start + 8 else { continue }
            let next = Int((1 + Double(peak - 1) * Double(k) / Double(count)).rounded())
            guard next > level else { continue }
            steps.append(.init(delay: time, bulb: bulb, command: .brightness(next)))
            level = next
        }
        if level < peak { steps.append(.init(delay: end, bulb: bulb, command: .brightness(peak))) }
        return steps
    }

    /// Warmes Gelb für Abschnitte, die nur Farben kennen; etwa wie 2700 Kelvin.
    static let warmYellow = 0xFFA657
    /// Dasselbe Gelb, nur glimmend.
    static let glow = ColorMath.mix(0, warmYellow, 0.35)

    /// Stehlampen mit Abschnitten gehen nicht auf einmal an, sondern füllen sich langsam von unten nach oben.
    ///
    /// Es beginnt ganz dunkel: die Lampe bei 1 Prozent, alle Abschnitte schwarz. Jeder neue Abschnitt glimmt erst
    /// und leuchtet einen Schritt später voll, die Gesamthelligkeit steigt nebenher bis zur Zielhelligkeit.
    /// Ein Weißton-Befehl für die ganze Lampe würde die Abschnitte wieder gleichschalten, darum nur Farben.
    private static func fill(_ bulb: Bulb, from start: TimeInterval, to end: TimeInterval, peak: Int) -> [FadeStep] {
        let segments = bulb.segments ?? 0
        // Erst 1 Prozent: Jeder Befehl schaltet die Lampe ein, dieser wenigstens dunkel. Dann alle Abschnitte schwarz.
        var steps: [FadeStep] = [.init(delay: start, bulb: bulb, command: .brightness(1))]
        steps.append(.init(delay: start + 2, bulb: bulb, command: .power(true)))
        steps += self.segments(0..<segments, rgb: 0, of: bulb, at: start + 4)
        let span = end - start - 8
        guard span > 8 else { return steps + self.segments(0..<segments, rgb: warmYellow, of: bulb, at: end) }

        // Morgens ein Abschnitt nach dem anderen, erst glimmend. Im kurzen Probelauf mehrere auf einmal und
        // ohne Glimmen, sonst werden es zu viele Befehle für Govee.
        let isLong = span >= 600
        let count = min(segments, max(1, Int(span / (isLong ? 24 : 12))))
        let slots = Double(isLong ? count + 1 : count)
        let perStep = Int((Double(segments) / Double(count)).rounded(.up))
        var lit = 0
        for step in 1...count {
            let upper = step == count ? segments : min(segments, lit + perStep)
            guard upper > lit else { continue }
            let time = start + 8 + span * Double(step) / slots
            if isLong {
                steps += self.segments(lit..<upper, rgb: glow, of: bulb, at: time)
                steps += self.segments(lit..<upper, rgb: warmYellow, of: bulb, at: start + 8 + span * Double(step + 1) / slots)
            } else {
                steps += self.segments(lit..<upper, rgb: warmYellow, of: bulb, at: time)
            }
            lit = upper
        }
        // Die Gesamthelligkeit steigt in wenigen Stufen, jeweils eine Sekunde vor den Abschnitten.
        let levels = min(peak - 1, 5)
        if levels > 0 {
            for index in 1...levels {
                let level = 1 + Int((Double(peak - 1) * Double(index) / Double(levels)).rounded())
                steps.append(.init(delay: start + 8 + span * Double(index) / Double(levels) - 1, bulb: bulb, command: .brightness(level)))
            }
        }
        return steps
    }

    /// Abschnittsbefehle in Portionen zu höchstens 7, kurz nacheinander.
    private static func segments(_ range: Range<Int>, rgb: Int, of bulb: Bulb, at time: TimeInterval) -> [FadeStep] {
        stride(from: range.lowerBound, to: range.upperBound, by: 7).enumerated().map { index, lower in
            .init(delay: time + Double(index) * 0.5, bulb: bulb,
                  command: .segments(Array(lower..<min(lower + 7, range.upperBound)), rgb: rgb))
        }
    }

    /// Alle Abschnitte wieder gleich, nachdem ein Verlauf abgebrochen wurde.
    static func allSegmentsOn(_ bulb: Bulb) -> [BulbCommand] {
        segments(0..<(bulb.segments ?? 0), rgb: warmYellow, of: bulb, at: 0).map(\.command)
    }

    // MARK: Einschlafen

    /// Vom jetzigen Licht langsam dunkler und wärmer bis 1 Prozent, dann aus.
    static func sunset(for bulbs: [Bulb], states: [String: BulbState], duration: TimeInterval) -> [FadeStep] {
        let lit = bulbs.filter { states[$0.id]?.isOn == true && states[$0.id]?.isOnline != false }
        let times = times(duration, bulbs: lit.count)
        return staggered(lit, times) { bulb in
            guard let state = states[bulb.id] else { return [] }
            var steps: [FadeStep] = []
            let first = state.brightness ?? 100
            var level = first, kelvin = state.kelvin
            for time in times.dropFirst().dropLast() {
                // Die letzten Augenblicke bleibt es bei 1 Prozent, damit das Ausschalten kaum auffällt.
                let progress = min(time / duration / 0.96, 1)
                let nextLevel = max(1, Int((Double(first) * pow(1 - progress, gamma)).rounded()))
                if bulb.supportsBrightness, nextLevel < level {
                    steps.append(.init(delay: time, bulb: bulb, command: .brightness(nextLevel)))
                    level = nextLevel
                }
                if bulb.supportsKelvin, let start = state.kelvin, let current = kelvin {
                    let low = min(bulb.clampKelvin(0), start)
                    let next = Int((Double(start) - Double(start - low) * min(progress / 0.6, 1)) / 100) * 100
                    if next < current, next >= low {
                        steps.append(.init(delay: time, bulb: bulb, command: .kelvin(next)))
                        kelvin = next
                    }
                }
            }
            return steps + [.init(delay: duration, bulb: bulb, command: .power(false))]
        }
    }

    /// Gleichzeitige Schritte derselben Birne gehen kurz versetzt raus. Verlassen darf man sich darauf nicht.
    static func spread(_ steps: [FadeStep], gap: TimeInterval = 0.15) -> [(step: FadeStep, delay: TimeInterval)] {
        var used: [TimeInterval: Int] = [:]
        return steps.map { step in
            let index = used[step.delay, default: 0]
            used[step.delay] = index + 1
            return (step, step.delay + Double(index) * gap)
        }
    }
}
