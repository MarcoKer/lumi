import Foundation
import os

/// Eine Warteschlange pro Birne: Es ist immer nur ein Befehl unterwegs, und der neueste Wunsch gewinnt.
///
/// Auch der Herzschlag läuft hier durch. Kommt währenddessen ein Befehl, endet das Herz für diese Birne sofort,
/// und das alte Licht geht zusammen mit dem Befehl raus. So können sich Herz und Schalter nicht mehr überschreiben.
final class LightQueue: Sendable {
    static let shared = LightQueue()

    /// Wie Befehle zur Birne kommen und was danach passiert.
    struct Transport: Sendable {
        /// Direkt im WLAN. Liefert die Befehle, die nicht angekommen sind.
        var local: @Sendable (_ commands: [BulbCommand], _ bulb: Bulb, _ verify: Bool) async -> [BulbCommand]
        var cloud: @Sendable (_ command: BulbCommand, _ bulb: Bulb) async throws -> Void
        /// Einmal pro Sendung, in der Reihenfolge, in der die Birne sie bekommen hat.
        var finished: @Sendable (_ bulb: Bulb, _ delivered: [BulbCommand], _ error: (any Error)?) -> Void
    }

    typealias Completion = @Sendable ((any Error)?) -> Void

    private struct Pulse {
        var original: BulbState
        /// Setzt das alte Licht wieder ein, ohne An und Aus.
        var restore: [BulbCommand]
        var beat: Duration
        var beatsLeft = LightQueue.beats
        var hasStarted = false
        var completions: [Completion]
    }

    private struct Lane {
        var pending: [BulbCommand] = []
        /// `false`, solange nur Vorschauwerte vom Ziehen eines Reglers warten.
        var mustArrive = false
        var completions: [Completion] = []
        var pulse: Pulse?
        var isWorking = false
        /// Pause zwischen zwei Herzschlägen. Ein neuer Befehl beendet sie vorzeitig.
        var pause: Task<Void, Never>?
    }

    private enum Job {
        case deliver([BulbCommand], mustArrive: Bool, [Completion])
        case beat([BulbCommand], pause: Duration, isFirst: Bool)
    }

    /// Dreimal dunkel und wieder hell.
    static let beats = 6

    private struct State {
        var lanes: [String: Lane] = [:]
        /// Wie viele Befehle eine Birne schon bekommen hat.
        var commandCounts: [String: Int] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    // MARK: Aufträge

    /// Reiht Befehle ein. Kehrt sofort zurück, damit die Reihenfolge der Aufrufe erhalten bleibt.
    func send(_ commands: [BulbCommand], to bulb: Bulb, via transport: Transport, completion: @escaping Completion) {
        add(commands, to: bulb, mustArrive: true, via: transport, completion: completion)
    }

    /// Zwischenwerte beim Ziehen: nur der neueste zählt, und nur auf dem schnellen Weg im WLAN.
    func preview(_ commands: [BulbCommand], to bulb: Bulb, via transport: Transport) {
        add(commands, to: bulb, mustArrive: false, via: transport, completion: nil)
    }

    private func add(
        _ commands: [BulbCommand], to bulb: Bulb, mustArrive: Bool, via transport: Transport, completion: Completion?
    ) {
        let (interrupted, startsWork) = state.withLock { state in
            var lane = state.lanes[bulb.id] ?? Lane()
            var commands = commands
            var interrupted: [Completion] = []
            if let pulse = lane.pulse {
                if pulse.hasStarted {
                    commands = Self.merge(pulse.restore, commands)
                    lane.mustArrive = true
                }
                interrupted = pulse.completions
                lane.pulse = nil
            }
            lane.pending = Self.merge(lane.pending, commands)
            lane.mustArrive = lane.mustArrive || mustArrive
            if let completion { lane.completions.append(completion) }
            lane.pause?.cancel()
            let startsWork = !lane.isWorking
            lane.isWorking = true
            state.lanes[bulb.id] = lane
            state.commandCounts[bulb.id, default: 0] += 1
            return (interrupted, startsWork)
        }
        interrupted.forEach { $0(nil) }
        if startsWork { Task(priority: .userInitiated) { await work(on: bulb, via: transport) } }
    }

    /// Merkt sich den Stand vor einem Herz, siehe `pulse(ifCommandCountIs:)`.
    func commandCount(for bulbID: String) -> Int { state.withLock { $0.commandCounts[bulbID, default: 0] } }

    /// Startet den Herzschlag. Läuft schon einer, geht er weiter und behält das Licht von davor im Kopf.
    /// - Parameter ifCommandCountIs: Kam seitdem ein anderer Befehl, gilt der, und das Herz fällt für diese Birne aus.
    func pulse(
        _ bulb: Bulb, original: BulbState, effect: LightEffect?, beat: Duration, ifCommandCountIs count: Int,
        via transport: Transport, completion: @escaping Completion
    ) {
        let startsWork: Bool? = state.withLock { state in
            guard state.commandCounts[bulb.id, default: 0] == count else { return nil }
            var lane = state.lanes[bulb.id] ?? Lane()
            if var running = lane.pulse {
                // Ungerade heißt: gerade dunkel, der nächste Schlag muss hell sein.
                running.beatsLeft = Self.beats + running.beatsLeft % 2
                running.completions.append(completion)
                lane.pulse = running
            } else {
                // Was noch wartet, gehört schon zum Licht, das nachher wieder leuchten soll.
                var original = original
                lane.pending.forEach { $0.apply(to: &original) }
                lane.pulse = Pulse(
                    original: original, restore: Self.restore(original, on: bulb, effect: effect),
                    beat: beat, completions: [completion]
                )
            }
            let startsWork = !lane.isWorking
            lane.isWorking = true
            state.lanes[bulb.id] = lane
            return startsWork
        }
        guard let startsWork else { return completion(nil) }
        if startsWork { Task(priority: .userInitiated) { await work(on: bulb, via: transport) } }
    }

    /// Ob gerade etwas unterwegs ist. Dann zählt nicht, was die Birne von sich selbst meldet.
    func isBusy(_ bulbID: String) -> Bool { state.withLock { $0.lanes[bulbID] != nil } }

    // MARK: Abarbeiten

    private func work(on bulb: Bulb, via transport: Transport) async {
        while let job = nextJob(for: bulb) {
            switch job {
            case .deliver(let commands, let mustArrive, let completions):
                let error = await deliver(commands, to: bulb, mustArrive: mustArrive, via: transport)
                completions.forEach { $0(error) }
            case .beat(let commands, let pause, let isFirst):
                do {
                    // Beim ersten Mal mit Bestätigung, damit eine unerreichbare Birne sofort auffällt.
                    for command in await transport.local(commands, bulb, isFirst) { try await transport.cloud(command, bulb) }
                } catch where isFirst {
                    endPulse(of: bulb, error: error)
                    continue
                } catch {}
                await rest(pause, on: bulb)
            }
        }
    }

    /// Der nächste Auftrag: erst alles, was wartet, dann der Herzschlag.
    private func nextJob(for bulb: Bulb) -> Job? {
        state.withLock { state in
            guard var lane = state.lanes[bulb.id] else { return nil }
            defer { state.lanes[bulb.id] = lane.isWorking ? lane : nil }

            if !lane.pending.isEmpty {
                let job = Job.deliver(lane.pending, mustArrive: lane.mustArrive, lane.completions)
                lane.pending = []
                lane.mustArrive = false
                lane.completions = []
                return job
            }
            guard var pulse = lane.pulse else {
                lane.isWorking = false
                return nil
            }
            if !pulse.hasStarted {
                pulse.hasStarted = true
                lane.pulse = pulse
                var commands: [BulbCommand] = [.power(true)]
                if bulb.supportsColor { commands.append(.rgb(0xFF2E6E)) }
                if bulb.supportsBrightness { commands.append(.brightness(100)) }
                return .beat(commands, pause: pulse.beat, isFirst: true)
            }
            guard pulse.beatsLeft > 0 else {
                lane.pulse = nil
                let power: [BulbCommand] = pulse.original.isOn == true ? [] : [.power(false)]
                return .deliver(Self.merge(pulse.restore, power), mustArrive: true, pulse.completions)
            }
            let level = pulse.beatsLeft % 2 == 0 ? 12 : 100
            pulse.beatsLeft -= 1
            lane.pulse = pulse
            return .beat(bulb.supportsBrightness ? [.brightness(level)] : [], pause: pulse.beat, isFirst: false)
        }
    }

    private func deliver(
        _ commands: [BulbCommand], to bulb: Bulb, mustArrive: Bool, via transport: Transport
    ) async -> (any Error)? {
        let remaining = await transport.local(commands, bulb, mustArrive)
        guard mustArrive else { return nil }
        var skipped: [BulbCommand] = []
        do {
            for command in remaining {
                // Die Cloud ist langsam. Was inzwischen überholt ist, muss sie nicht mehr erledigen.
                if isOutdated(command, for: bulb) {
                    skipped.append(command)
                } else {
                    try await transport.cloud(command, bulb)
                }
            }
        } catch {
            transport.finished(bulb, [], error)
            return error
        }
        transport.finished(bulb, commands.filter { !skipped.contains($0) }, nil)
        return nil
    }

    private func isOutdated(_ command: BulbCommand, for bulb: Bulb) -> Bool {
        state.withLock { state in
            guard let lane = state.lanes[bulb.id], lane.mustArrive else { return false }
            return lane.pending.contains { $0.kind == command.kind }
        }
    }

    private func rest(_ duration: Duration, on bulb: Bulb) async {
        let pause = Task { _ = try? await Task.sleep(for: duration) }
        state.withLock { state in
            state.lanes[bulb.id]?.pause = pause
            if state.lanes[bulb.id]?.pending.isEmpty == false { pause.cancel() }
        }
        await pause.value
        state.withLock { $0.lanes[bulb.id]?.pause = nil }
    }

    /// Das Herz kam nicht an. Eine Birne, die noch erreichbar sein könnte, bekommt trotzdem ihr altes Licht zurück.
    private func endPulse(of bulb: Bulb, error: any Error) {
        let isOffline = (error as? LightError)?.isOffline == true
        let completions = state.withLock { state in
            guard isOffline else {
                state.lanes[bulb.id]?.pulse?.beatsLeft = 0
                return [Completion]()
            }
            let completions = state.lanes[bulb.id]?.pulse?.completions ?? []
            state.lanes[bulb.id]?.pulse = nil
            return completions
        }
        completions.forEach { $0(error) }
    }

    // MARK: Zusammenfassen

    /// Fasst alte und neue Befehle zusammen: pro Art gilt der neueste, An zuerst, Aus zuletzt.
    static func merge(_ old: [BulbCommand], _ new: [BulbCommand]) -> [BulbCommand] {
        let replaced = Set(new.map(\.kind))
        let all = old.filter { !replaced.contains($0.kind) } + new
        return all.filter { $0 == .power(true) }
            + all.filter { $0.kind == .tone }
            + all.filter { $0.kind == .brightness }
            + all.filter { $0.kind == .segments }
            + all.filter { $0 == .power(false) }
    }

    /// Befehle, die Farbe und Helligkeit eines Zustands wiederherstellen.
    static func restore(_ state: BulbState, on bulb: Bulb, effect: LightEffect?) -> [BulbCommand] {
        var commands: [BulbCommand] = []
        if let effect {
            commands.append(.effect(effect))
        } else if let kelvin = state.kelvin, bulb.supportsKelvin {
            commands.append(.kelvin(kelvin))
        } else if let rgb = state.rgb, bulb.supportsColor {
            commands.append(.rgb(rgb))
        }
        if let brightness = state.brightness, bulb.supportsBrightness { commands.append(.brightness(brightness)) }
        return commands
    }
}

extension BulbCommand {
    enum Kind { case power, tone, brightness, segments }

    /// Befehle derselben Art ersetzen einander.
    var kind: Kind {
        switch self {
        case .power: .power
        case .rgb, .kelvin, .effect: .tone
        case .brightness: .brightness
        case .segments: .segments
        }
    }
}
