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

    /// Von tiefem Rot über Orange und Warmweiß zu hellem Weiß.
    static func sunrise(for bulbs: [Bulb], duration: TimeInterval) -> [FadeStep] {
        let times = times(duration, bulbs: bulbs.count)
        return staggered(bulbs, times) { bulb in
            // Kein Einschalten vorweg: Damit ginge die Lampe erst mit ihrer alten Helligkeit an und würde kurz blitzen.
            // Der Befehl „1 Prozent“ schaltet sie von selbst ein, geprüft an H60A1 und H6008. Modelle, die im Aus
            // nichts annehmen, bekommen das „An“ kurz danach und dann noch einmal 1 Prozent. Dazwischen liegen
            // zwei Sekunden, denn was dichter beieinander liegt, schickt iOS gleichzeitig und in beliebiger Folge.
            var steps: [FadeStep] = [.init(delay: bulb.supportsBrightness ? 2 : 0, bulb: bulb, command: .power(true))]
            if bulb.supportsBrightness { steps.append(.init(delay: 4, bulb: bulb, command: .brightness(1))) }
            var level: Int?, shade: BulbCommand?
            for time in times {
                let progress = time / duration
                let nextLevel = max(1, Int((1 + 99 * pow(progress, gamma)).rounded()))
                if bulb.supportsBrightness, nextLevel != level {
                    steps.append(.init(delay: time, bulb: bulb, command: .brightness(nextLevel)))
                    level = nextLevel
                }
                if let nextShade = dawn(at: progress, for: bulb), nextShade != shade {
                    steps.append(.init(delay: max(time, 4), bulb: bulb, command: nextShade))
                    shade = nextShade
                }
            }
            return steps.sorted { $0.delay < $1.delay }
        }
    }

    /// Farben der Dämmerung. Der Wechsel zum echten Weiß kommt früh, solange das Licht noch schwach ist.
    private static func dawn(at progress: Double, for bulb: Bulb) -> BulbCommand? {
        let whiteFrom = bulb.supportsColor ? 0.3 : 0
        if bulb.supportsKelvin, progress >= whiteFrom {
            let low = Double(bulb.clampKelvin(0)), high = Double(bulb.clampKelvin(4000))
            let share = pow((progress - whiteFrom) / (1 - whiteFrom), 1.2)
            return .kelvin(Int(((low + (high - low) * share) / 100).rounded()) * 100)
        }
        guard bulb.supportsColor else { return nil }
        let colors: [(Double, Int)] = [(0, 0xFF2A00), (0.12, 0xFF4E0E), (0.3, 0xFF8A30), (1, 0xFFC890)]
        let step = (progress / 0.03).rounded(.down) * 0.03
        let upper = colors.firstIndex { $0.0 > step } ?? colors.count - 1
        let from = colors[upper - 1], to = colors[upper]
        return .rgb(ColorMath.mix(from.1, to.1, min((step - from.0) / (to.0 - from.0), 1)))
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
