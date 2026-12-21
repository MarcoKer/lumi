import Foundation

extension LightController {
    /// Lässt die Lampen dreimal rosa pulsieren und stellt danach das alte Licht wieder her.
    /// Noch ein Herz währenddessen verlängert das Pulsieren, ein anderer Befehl beendet es sofort.
    /// - Parameter known: Was gerade zu sehen ist, auch wenn der letzte Befehl noch unterwegs ist.
    func sendHeart(to target: LightTarget, known: [String: BulbState]? = nil, beat: Duration = .milliseconds(650)) async throws {
        let config = store.loadConfig()
        let bulbs = config.lamps(for: target).flatMap(config.bulbs)
        guard !bulbs.isEmpty else { throw LightError.nothingFound }
        let known = known ?? store.loadStates()
        let counts = bulbs.map { queue.commandCount(for: $0.id) }

        let current = (try? await refreshStates(of: bulbs)) ?? store.loadStates()
        let transport = transport
        let (results, continuation) = AsyncStream<(any Error)?>.makeStream()
        for (bulb, count) in zip(bulbs, counts) {
            // Der neuere Stand gilt: ein Befehl von eben oder das, was die Birne selbst meldet.
            var original = known[bulb.id] ?? BulbState()
            let effect = original.effect.flatMap { name in config.effects[bulb.sku]?.first { $0.name == name } }
            if let reported = current[bulb.id], reported.updatedAt >= original.updatedAt { original = reported }
            queue.pulse(
                bulb, original: original, effect: original.isOn == true ? effect : nil, beat: beat,
                ifCommandCountIs: count, via: transport
            ) { continuation.yield($0) }
        }

        var failures: [any Error] = []
        var finished = 0
        for await error in results {
            if let error { failures.append(error) }
            finished += 1
            if finished == bulbs.count { break }
        }
        if failures.count == bulbs.count, let first = failures.first {
            throw (first as? LightError)?.isOffline == true ? LightError.offline(bulbs.map(\.name)) : first
        }
    }
}
