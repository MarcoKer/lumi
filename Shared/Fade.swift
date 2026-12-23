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
        let hasOthers = groups.contains { !$0.contains(where: \.fillsBySegments) }
        var slot = 0
        return groups.flatMap { bulbs in
            let isFiller = bulbs.contains(where: \.fillsBySegments)
            // Die Stehlampe füllt sich zuerst ganz, erst dann kommen die anderen Leuchten dazu.
            let offset = hasFillers && !isFiller ? duration * lateStart : 0
            let end = hasFillers && hasOthers && isFiller ? duration * lateStart : duration
            let window = end - offset
            return bulbs.enumerated().flatMap { index, bulb in
                // Jede Birne einen Augenblick versetzt, auch am Ende: Was zur selben Zeit fällig ist, schickt iOS
                // gleichzeitig, und Govee nimmt höchstens 12 Befehle pro Sekunde an.
                let shift = Double(slot) * 0.2
                slot += 1
                return rise(bulb, from: shift + offset + window * Double(index) / Double(bulbs.count), to: end + shift, peak: peak, coarsest: coarsest)
            }
        }
    }

    /// Bis hierhin füllt sich die Stehlampe, ab hier kommen die übrigen Leuchten dazu.
    static let lateStart = 0.7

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
    /// Echtes Schwarz (0) und Fast-Schwarz (1,1,1) übergeht die Lampe für sich als Ganzes, dieses sehr dunkle
    /// Grau nimmt sie an und ist damit praktisch aus, bis in die Spitze. (10,10,10) glimmt dagegen schon sichtbar.
    static let dusk = 0x040404
    /// Für einzelne Abschnitte reicht Fast-Schwarz, etwa um nach einem Abbruch aufzuräumen.
    static let nearBlack = 0x010101

    /// Stehlampen mit Abschnitten gehen nicht auf einmal an, sondern füllen sich langsam von unten nach oben.
    ///
    /// Es beginnt ganz dunkel. Jeder neue Abschnitt glimmt erst und leuchtet zwei Schritte später voll, bei der
    /// Zielhelligkeit der Lampe. Was die H6076 wirklich tut, an der Lampe gemessen: Helligkeit je Abschnitt
    /// ignoriert sie; Farben je Abschnitt nimmt sie nur im Farbmodus; Schwarz und Fast-Schwarz für die ganze
    /// Lampe übergeht sie, sehr dunkles Grau nicht; ist sie an, folgt ihre Spitze nur hellen Gesamtfarben; aus
    /// dem Aus heraus übernimmt sie eine Gesamtfarbe aber ganz, auch das dunkle Grau, und geht damit dunkel an.
    private static func fill(_ bulb: Bulb, from start: TimeInterval, to end: TimeInterval, peak: Int) -> [FadeStep] {
        let segments = bulb.segments ?? 0
        // Erst aus, falls sie noch an ist. Dann das dunkle Grau für die ganze Lampe, dreimal: Sie geht damit
        // dunkel an, bis in die Spitze, und ist im Farbmodus für die Abschnitte. Dann die Zielhelligkeit, die bei
        // dunkler Lampe nicht auffällt. iOS stellt Aufträge bis zu fünf Sekunden verspätet zu, darum die Abstände.
        var steps: [FadeStep] = [.init(delay: start, bulb: bulb, command: .power(false))]
        steps.append(.init(delay: start + 4, bulb: bulb, command: .rgb(dusk)))
        steps.append(.init(delay: start + 7, bulb: bulb, command: .rgb(dusk)))
        steps.append(.init(delay: start + 10, bulb: bulb, command: .rgb(dusk)))
        steps.append(.init(delay: start + 16, bulb: bulb, command: .brightness(1)))
        let span = end - start - 20
        guard span > 8, segments > 0 else { return steps + self.segments(0..<segments, rgb: warmYellow, of: bulb, at: end) }

        // Jeder Abschnitt geht direkt in sein Gelb, dunklere Gelbtöne wirken auf der Lampe weißlich. Die
        // Steigerung kommt aus der Gesamthelligkeit, die vor neuen Abschnitten eine Stufe hochgeht.
        var level = 1
        for segment in 0..<segments {
            let time = start + 20 + span * Double(segment + 1) / Double(segments)
            let next = 1 + Int((Double(peak - 1) * Double(segment + 1) / Double(segments)).rounded())
            if next > level {
                steps.append(.init(delay: time - 2, bulb: bulb, command: .brightness(next)))
                level = next
            }
            steps += self.segments(segment..<(segment + 1), rgb: warmYellow, of: bulb, at: time)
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
