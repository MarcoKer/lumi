import UIKit

/// Wenn während des Einschlafens oder Aufwachens jemand selbst schaltet.
///
/// Govee-Lampen gehen durch jeden Helligkeitsbefehl wieder an. Ohne das hier holte der nächste Schritt
/// eine gerade ausgeschaltete Lampe zurück.
enum Fades {
    /// Nur was bei offener App geplant wird, schickt iOS pünktlich ab.
    @MainActor static func isAppOpen() -> Bool { UIApplication.shared.applicationState != .background }

    /// Hält laufende Verläufe für diese Birnen sofort an.
    static func interrupt(_ bulbIDs: Set<String>, store: HomeStore = .shared) async -> Bool {
        // Meist läuft keiner. Das zeigt schon der Speicher, ohne iOS nach hunderten Aufträgen zu fragen.
        let isRising = WakeUpScheduler.isTrialRunning || !WakeUpScheduler.bulbIDs(risingAt: .now, store: store).isDisjoint(with: bulbIDs)
        guard isRising || !store.loadTimers().isEmpty else { return false }
        async let sleep = SleepScheduler.interrupt(bulbIDs)
        async let wake = WakeUpScheduler.interrupt(bulbIDs)
        let (isFallingAsleep, isWakingUp) = await (sleep, wake)
        return isFallingAsleep || isWakingUp
    }

    /// Nach dem Befehl: den Einschlaf-Timer vom neuen Licht aus weiterführen und prüfen, ob Ausgeschaltetes aus ist.
    static func settle(_ bulbIDs: Set<String>, with controller: LightController) async {
        let task = await MainActor.run { UIApplication.shared.beginBackgroundTask() }
        defer { Task { @MainActor in UIApplication.shared.endBackgroundTask(task) } }

        let store = controller.store, config = store.loadConfig()
        let off = config.bulbs.filter { bulbIDs.contains($0.id) && store.loadStates()[$0.id]?.isOn == false }
        // Lumi hat die einzelnen Schritte nicht mitbekommen. Ohne echte Helligkeit spränge das Licht wieder hoch.
        let fading = store.loadTimers().compactMap { LightTarget(id: $0.targetID) }.flatMap(config.backgroundLights(for:))
        let others = fading.filter { bulb in !off.contains { $0.id == bulb.id } }
        if !others.isEmpty { _ = try? await controller.refreshStates(of: others) }
        await SleepScheduler.refit(bulbIDs, store: store, isForeground: await isAppOpen())
        // Ein abgebrochener Aufgang lässt bei Stehlampen Abschnitte dunkel. Danach soll die Lampe ganz leuchten.
        let partial = config.bulbs.filter { bulb in bulbIDs.contains(bulb.id) && bulb.fillsBySegments && !off.contains { $0.id == bulb.id } }
        if !partial.isEmpty {
            try? await controller.execute(LightPlan(steps: partial.map { .init(bulb: $0, commands: Fade.allSegmentsOn($0)) }))
        }

        guard !off.isEmpty else { return }
        // Ein Schritt, der schon unterwegs war, kann die Lampe noch einmal eingeschaltet haben.
        try? await Task.sleep(for: .seconds(1.5))
        guard let states = try? await controller.refreshStates(of: off) else { return }
        let awake = off.filter { states[$0.id]?.isOn == true }
        guard !awake.isEmpty else { return }
        try? await controller.execute(LightPlan(steps: awake.map { .init(bulb: $0, commands: [.power(false)]) }))
    }
}
